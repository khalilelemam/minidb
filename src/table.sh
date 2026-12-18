#!/usr/bin/env bash
# shellcheck disable=SC2154
# current_db is defined by src/database.sh.

[[ -n "${_MINIDB_SRC_TABLE_SH:-}" ]] && return 0
readonly _MINIDB_SRC_TABLE_SH=1

TABLE_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$TABLE_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/typing.sh"
source "$MINIDB_ROOT/lib/ui.sh"
source "$MINIDB_ROOT/lib/validation.sh"
source "$TABLE_MODULE_DIR/schema.sh"
source "$TABLE_MODULE_DIR/row_codec.sh"
source "$TABLE_MODULE_DIR/where.sh"

_validate_pk_target_value() {
    local key_value="$1"
    local key_type="$2"

    if [[ -z "$key_value" ]] || ! validate_type "$key_value" "$key_type"; then
        log_error 'A valid, non-empty primary-key value is required'
        return 1
    fi
}

_commit_table_rewrite() {
    local temp_file="$1"
    local table_path="$2"
    local table_name="$3"
    local action_label="$4"

    # Replace the target file only after every row has been validated and written.
    if ! mv -f -- "$temp_file" "$table_path"; then
        rm -f -- "$temp_file"
        log_error "Failed to save $action_label for table: $table_name"
        return 1
    fi
}

insert_into_table() {
    if (($# != 2)); then
        log_error 'Usage: insert_into_table TABLE_NAME VALUES_ASSOCIATIVE_ARRAY'
        return 2
    fi

    local table_name="$1"
    local values_name="$2"
    local column_name value row table_path primary_key primary_key_index
    local stored_row key_type target_key stored_key
    local -a column_order=() stored_values=() row_cells=()
    local -A column_types=()

    assert_assoc_array "$values_name" 'Row values must be passed as an associative array variable name' || return 2
    local -n _iit_values_ref="$values_name"

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    schema_get_primary_key_index "$primary_key" column_order primary_key_index || return 1

    if ((${#_iit_values_ref[@]} != ${#column_order[@]})); then
        log_error 'A value must be provided for every table column, with no extra columns'
        return 1
    fi

    for column_name in "${column_order[@]}"; do
        if [[ ! -v "_iit_values_ref[$column_name]" ]]; then
            log_error "Missing value for column: $column_name"
            return 1
        fi

        value="${_iit_values_ref[$column_name]}"
        validate_type "$value" "${column_types[$column_name]}" || return 1

        if [[ "$column_name" == "$primary_key" && -z "$value" ]]; then
            log_error 'Primary-key values cannot be empty'
            return 1
        fi
        row_cells+=("$value")
    done

    row_require_table_file "$table_name" || return 1
    row_join row_cells row || return 1
    table_path="$current_db/$table_name"
    key_type="${column_types[$primary_key]}"

    if ! where_canonicalize_value "${_iit_values_ref[$primary_key]}" "$key_type" target_key; then
        log_error "Invalid primary-key value for column: $primary_key"
        return 1
    fi

    # Check uniqueness against persisted rows before appending the new record.
    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! row_split "$stored_row" stored_values ||
            ! row_validate_stored "$table_name" stored_values column_types column_order; then
            return 1
        fi

        if ! where_canonicalize_value "${stored_values[primary_key_index]}" "$key_type" stored_key; then
            log_error "Invalid stored primary-key value in table: $table_name"
            return 1
        elif [[ "$stored_key" == "$target_key" ]]; then
            log_error "Duplicate primary-key value for column: $primary_key"
            return 1
        fi
    done < "$table_path"

    if ! printf '%s\n' "$row" >> "$table_path"; then
        log_error "Failed to write row to table: $table_name"
        return 1
    fi

    log_success "Row inserted into table: $table_name"
}

select_from_table() {
    local table_name="${1-}"
    local columns_name='' has_where=0
    local where_col='' where_op='' where_val=''
    local primary_key stored_row where_index=-1 where_type='' col_index match_status
    # empty_cols and display_headers are output arrays filled by schema_resolve_projection.
    # shellcheck disable=SC2034
    local -a column_order=() empty_cols=() display_headers=() projected_indices=()
    local -a row_cells=() display_rows=()
    local -A column_types=() column_indices=()

    case "$#" in
        1) ;;
        2)
            columns_name="$2"
            ;;
        4)
            has_where=1
            where_col="$2"
            where_op="$3"
            where_val="$4"
            ;;
        5)
            columns_name="$2"
            has_where=1
            where_col="$3"
            where_op="$4"
            where_val="$5"
            ;;
        *)
            log_error 'Usage: select_from_table TABLE_NAME [COLUMNS_ARRAY] [WHERE_COL WHERE_OP WHERE_VAL]'
            return 2
            ;;
    esac

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    schema_build_column_indices column_order column_indices || return 2

    if [[ -n "$columns_name" ]]; then
        assert_indexed_array "$columns_name" 'Selected columns must be stored in an indexed array' || return 2
        schema_resolve_projection "$table_name" column_order "$columns_name" display_headers projected_indices || return 1
    else
        schema_resolve_projection "$table_name" column_order empty_cols display_headers projected_indices || return 1
    fi

    if ((has_where)); then
        where_validate_clause "$table_name" "$where_col" "$where_op" "$where_val" column_types || return 1
        where_index="${column_indices[$where_col]}"
        where_type="${column_types[$where_col]}"
    fi

    row_require_table_file "$table_name" || return 1

    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! row_split "$stored_row" row_cells ||
            ! row_validate_stored "$table_name" row_cells column_types column_order; then
            return 1
        fi

        if ((has_where)); then
            match_status=0
            where_matches_value "${row_cells[where_index]}" "$where_op" "$where_val" "$where_type" || match_status=$?
            if ((match_status == 2)); then
                log_error "Failed to evaluate WHERE filter for table: $table_name"
                return 1
            elif ((match_status != 0)); then
                continue
            fi
        fi

        for col_index in "${projected_indices[@]}"; do
            display_rows+=("${row_cells[col_index]}")
        done
    done < "$current_db/$table_name" || {
        log_error "Failed to read table: $table_name"
        return 1
    }

    if ((${#display_rows[@]} == 0)); then
        if ((has_where)); then
            log_info "No matching rows found in table: $table_name"
        else
            log_info "No rows found in table: $table_name"
        fi
        return 0
    fi

    print_table display_headers display_rows
}

# Delete by primary key, or by a WHERE clause. An omitted selector is a usage
# error; deleting every row requires the explicit delete_all_rows entry point.
delete_from_table() {
    case "$#" in
        2)
            _delete_rows "$1" 'pk' "$2"
            ;;
        4)
            _delete_rows "$1" 'where' "$2" "$3" "$4"
            ;;
        *)
            log_error 'Usage: delete_from_table TABLE_NAME PRIMARY_KEY_VALUE | delete_from_table TABLE_NAME WHERE_COL WHERE_OP WHERE_VAL'
            return 2
            ;;
    esac
}

delete_all_rows() {
    if (($# != 1)); then
        log_error 'Usage: delete_all_rows TABLE_NAME'
        return 2
    fi

    _delete_rows "$1" 'all'
}

_delete_rows() {
    local table_name="${1-}"
    local mode="${2-}"
    local key_value='' where_col='' where_op='' where_val=''
    local primary_key primary_key_index key_type table_path temp_file stored_row
    local where_index=-1 where_type='' is_match=0 match_count=0 match_status=0
    local -a column_order=() row_cells=()
    local -A column_types=() column_indices=()

    case "$mode" in
        all)
            if (($# != 2)); then
                log_error 'Internal error: delete-all received unexpected arguments'
                return 2
            fi
            ;;
        pk)
            if (($# != 3)); then
                log_error 'Internal error: delete-by-key received unexpected arguments'
                return 2
            fi
            key_value="$3"
            ;;
        where)
            if (($# != 5)); then
                log_error 'Internal error: delete-by-filter received unexpected arguments'
                return 2
            fi
            where_col="$3"
            where_op="$4"
            where_val="$5"
            ;;
        *)
            log_error "Internal error: unsupported delete mode: $mode"
            return 2
            ;;
    esac

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    schema_get_primary_key_index "$primary_key" column_order primary_key_index || return 1
    schema_build_column_indices column_order column_indices || return 2
    key_type="${column_types[$primary_key]}"

    if [[ "$mode" == 'pk' ]]; then
        _validate_pk_target_value "$key_value" "$key_type" || return 1
    elif [[ "$mode" == 'where' ]]; then
        where_validate_clause "$table_name" "$where_col" "$where_op" "$where_val" column_types || return 1
        where_index="${column_indices[$where_col]}"
        where_type="${column_types[$where_col]}"
    fi

    row_require_table_file "$table_name" || return 1
    table_path="$current_db/$table_name"

    if ! temp_file=$(mktemp "$current_db/.delete.XXXXXX"); then
        log_error "Failed to prepare deletion for table: $table_name"
        return 1
    fi

    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! row_split "$stored_row" row_cells ||
            ! row_validate_stored "$table_name" row_cells column_types column_order; then
            rm -f -- "$temp_file"
            return 1
        fi

        is_match=0
        if [[ "$mode" == 'all' ]]; then
            is_match=1
        else
            match_status=0
            if [[ "$mode" == 'pk' ]]; then
                where_matches_value "${row_cells[primary_key_index]}" '=' "$key_value" "$key_type" || match_status=$?
            else
                where_matches_value "${row_cells[where_index]}" "$where_op" "$where_val" "$where_type" || match_status=$?
            fi

            if ((match_status == 2)); then
                rm -f -- "$temp_file"
                log_error "Failed to evaluate deletion filter for table: $table_name"
                return 1
            elif ((match_status == 0)); then
                is_match=1
            fi
        fi

        if ((is_match)); then
            ((match_count += 1))
            if [[ "$mode" == 'pk' ]] && ((match_count > 1)); then
                rm -f -- "$temp_file"
                log_error "Duplicate primary keys found in table: $table_name"
                return 1
            fi
            continue
        fi

        if ! row_join row_cells stored_row || ! printf '%s\n' "$stored_row" >> "$temp_file"; then
            rm -f -- "$temp_file"
            log_error "Failed to prepare deletion for table: $table_name"
            return 1
        fi
    done < "$table_path" || {
        rm -f -- "$temp_file"
        log_error "Failed to read table: $table_name"
        return 1
    }

    # Equality on the primary key must never bulk-mutate a table whose stored
    # keys collide under typed comparison (for example legacy 1 and 01 rows).
    if [[ "$mode" == 'where' && "$where_col" == "$primary_key" && "$where_op" == '=' ]] &&
        ((match_count > 1)); then
        rm -f -- "$temp_file"
        log_error "Multiple rows share the primary-key value '$where_val' in table: $table_name"
        return 1
    fi

    if ((match_count == 0)); then
        rm -f -- "$temp_file"
        if [[ "$mode" == 'pk' ]]; then
            log_warn "No row found with that primary key in table: $table_name"
            return 1
        fi
        log_info "No matching rows found in table: $table_name"
        return 0
    fi

    _commit_table_rewrite "$temp_file" "$table_path" "$table_name" 'deletion' || return 1

    if [[ "$mode" == 'pk' ]]; then
        log_success "Deleted one row from table: $table_name"
    else
        log_success "Deleted $match_count row(s) from table: $table_name"
    fi
}

# Update by primary key, or by a WHERE clause. An omitted selector is a usage
# error; updating every row requires the explicit update_all_rows entry point.
update_table() {
    case "$#" in
        3)
            _update_rows "$1" 'pk' "$3" "$2"
            ;;
        5)
            _update_rows "$1" 'where' "$2" "$3" "$4" "$5"
            ;;
        *)
            log_error 'Usage: update_table TABLE_NAME PRIMARY_KEY_VALUE CHANGES_ARRAY | update_table TABLE_NAME CHANGES_ARRAY WHERE_COL WHERE_OP WHERE_VAL'
            return 2
            ;;
    esac
}

update_all_rows() {
    if (($# != 2)); then
        log_error 'Usage: update_all_rows TABLE_NAME CHANGES_ASSOCIATIVE_ARRAY'
        return 2
    fi

    _update_rows "$1" 'all' "$2"
}

_update_rows() {
    local table_name="${1-}"
    local mode="${2-}"
    local changes_name="${3-}"
    local key_value='' where_col='' where_op='' where_val=''
    local primary_key column_name primary_key_index key_type canonical_key
    local where_index=-1 where_type='' is_match=0 match_status=0
    local table_path temp_file stored_row updated_key match_count=0
    local -a column_order=() row_cells=()
    local -A column_types=() column_indices=() seen_keys=()

    case "$mode" in
        all)
            if (($# != 3)); then
                log_error 'Internal error: update-all received unexpected arguments'
                return 2
            fi
            ;;
        pk)
            if (($# != 4)); then
                log_error 'Internal error: update-by-key received unexpected arguments'
                return 2
            fi
            key_value="$4"
            ;;
        where)
            if (($# != 6)); then
                log_error 'Internal error: update-by-filter received unexpected arguments'
                return 2
            fi
            where_col="$4"
            where_op="$5"
            where_val="$6"
            ;;
        *)
            log_error "Internal error: unsupported update mode: $mode"
            return 2
            ;;
    esac

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    assert_assoc_array "$changes_name" 'Updates must be passed as an associative array variable name' || return 2
    local -n _ut_changes_ref="$changes_name"

    if ((${#_ut_changes_ref[@]} == 0)); then
        log_error 'At least one column value must be provided for update'
        return 1
    fi

    schema_get_primary_key_index "$primary_key" column_order primary_key_index || return 1
    schema_build_column_indices column_order column_indices || return 2
    key_type="${column_types[$primary_key]}"

    if [[ "$mode" == 'pk' ]]; then
        _validate_pk_target_value "$key_value" "$key_type" || return 1
    elif [[ "$mode" == 'where' ]]; then
        where_validate_clause "$table_name" "$where_col" "$where_op" "$where_val" column_types || return 1
        where_index="${column_indices[$where_col]}"
        where_type="${column_types[$where_col]}"
    fi

    # Validate every requested change before creating a replacement file.
    for column_name in "${!_ut_changes_ref[@]}"; do
        schema_validate_column_name "$column_name" || return 1
        if [[ ! -v "column_types[$column_name]" ]]; then
            log_error "Column not found in table: $column_name"
            return 1
        fi
        validate_type "${_ut_changes_ref[$column_name]}" "${column_types[$column_name]}" || return 1
    done

    row_require_table_file "$table_name" || return 1
    table_path="$current_db/$table_name"

    if ! temp_file=$(mktemp "$current_db/.update.XXXXXX"); then
        log_error "Failed to prepare update for table: $table_name"
        return 1
    fi

    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! row_split "$stored_row" row_cells ||
            ! row_validate_stored "$table_name" row_cells column_types column_order; then
            rm -f -- "$temp_file"
            return 1
        fi

        is_match=0
        if [[ "$mode" == 'all' ]]; then
            is_match=1
        else
            match_status=0
            if [[ "$mode" == 'pk' ]]; then
                where_matches_value "${row_cells[primary_key_index]}" '=' "$key_value" "$key_type" || match_status=$?
            else
                where_matches_value "${row_cells[where_index]}" "$where_op" "$where_val" "$where_type" || match_status=$?
            fi

            if ((match_status == 2)); then
                rm -f -- "$temp_file"
                log_error "Failed to evaluate update filter for table: $table_name"
                return 1
            elif ((match_status == 0)); then
                is_match=1
            fi
        fi

        if ((is_match)); then
            ((match_count += 1))
            if [[ "$mode" == 'pk' ]] && ((match_count > 1)); then
                rm -f -- "$temp_file"
                log_error "Duplicate primary keys found in table: $table_name"
                return 1
            fi
            for column_name in "${!_ut_changes_ref[@]}"; do
                row_cells[${column_indices[$column_name]}]="${_ut_changes_ref[$column_name]}"
            done
        fi

        updated_key="${row_cells[primary_key_index]}"
        if [[ -z "$updated_key" ]]; then
            rm -f -- "$temp_file"
            log_error 'Primary-key values cannot be empty'
            return 1
        fi
        if ! where_canonicalize_value "$updated_key" "$key_type" canonical_key; then
            rm -f -- "$temp_file"
            log_error "Invalid primary-key value in table: $table_name"
            return 1
        fi
        if [[ -n "${seen_keys["$canonical_key"]+_}" ]]; then
            rm -f -- "$temp_file"
            log_error "Duplicate primary-key value for column: $primary_key"
            return 1
        fi
        seen_keys["$canonical_key"]=1

        if ! row_join row_cells stored_row || ! printf '%s\n' "$stored_row" >> "$temp_file"; then
            rm -f -- "$temp_file"
            log_error "Failed to prepare update for table: $table_name"
            return 1
        fi
    done < "$table_path" || {
        rm -f -- "$temp_file"
        log_error "Failed to read table: $table_name"
        return 1
    }

    # Equality on the primary key must never bulk-mutate a table whose stored
    # keys collide under typed comparison (for example legacy 1 and 01 rows).
    if [[ "$mode" == 'where' && "$where_col" == "$primary_key" && "$where_op" == '=' ]] &&
        ((match_count > 1)); then
        rm -f -- "$temp_file"
        log_error "Multiple rows share the primary-key value '$where_val' in table: $table_name"
        return 1
    fi

    if ((match_count == 0)); then
        rm -f -- "$temp_file"
        if [[ "$mode" == 'pk' ]]; then
            log_warn "No row found with that primary key in table: $table_name"
            return 1
        fi
        log_info "No matching rows found in table: $table_name"
        return 0
    fi

    _commit_table_rewrite "$temp_file" "$table_path" "$table_name" 'update' || return 1

    if [[ "$mode" == 'pk' ]]; then
        log_success "Updated one row in table: $table_name"
    else
        log_success "Updated $match_count row(s) in table: $table_name"
    fi
}
