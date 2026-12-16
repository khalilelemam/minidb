#!/usr/bin/env bash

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

_contains_exact_value() {
    local target="$1"
    local array_name="$2"
    local item
    local -n _cev_array_ref="$array_name"

    for item in "${_cev_array_ref[@]}"; do
        [[ "$item" == "$target" ]] && return 0
    done
    return 1
}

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
    local match_count="$3"
    local table_name="$4"
    local action_label="$5"

    if ((match_count == 0)); then
        rm -f -- "$temp_file"
        log_warn "No row found with that primary key in table: $table_name"
        return 1
    fi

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
    local stored_row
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

    # Check uniqueness against persisted rows before appending the new record.
    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! row_split "$stored_row" stored_values ||
           ! row_validate_stored "$table_name" stored_values column_types column_order; then
            return 1
        elif [[ "${stored_values[primary_key_index]}" == "${_iit_values_ref[$primary_key]}" ]]; then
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
    local primary_key
    local -a column_order=() rows=()
    local -A column_types=()

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    row_read_all "$table_name" column_types column_order rows || return 1

    if ((${#rows[@]} == 0)); then
        log_info "No rows found in table: $table_name"
        return 0
    fi

    print_table column_order rows
}

delete_from_table() {
    if (($# != 2)); then
        log_error 'Usage: delete_from_table TABLE_NAME PRIMARY_KEY_VALUE'
        return 2
    fi

    local table_name="$1"
    local key_value="$2"
    local primary_key primary_key_index table_path temp_file stored_row
    local match_count=0
    local -a column_order=() row_cells=()
    local -A column_types=()

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    schema_get_primary_key_index "$primary_key" column_order primary_key_index || return 1
    _validate_pk_target_value "$key_value" "${column_types[$primary_key]}" || return 1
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

        if [[ "${row_cells[primary_key_index]}" == "$key_value" ]]; then
            ((match_count += 1))
            if ((match_count > 1)); then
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
    done < "$table_path"

    _commit_table_rewrite "$temp_file" "$table_path" "$match_count" "$table_name" 'deletion' || return 1
    log_success "Deleted one row from table: $table_name"
}

update_table() {
    if (($# != 3)); then
        log_error 'Usage: update_table TABLE_NAME PRIMARY_KEY_VALUE CHANGES_ASSOCIATIVE_ARRAY'
        return 2
    fi

    local table_name="$1"
    local key_value="$2"
    local changes_name="$3"
    local primary_key column_name primary_key_index
    local table_path temp_file stored_row updated_key match_count=0
    local -a column_order=() row_cells=() seen_keys=()
    local -A column_types=() column_indices=()

    get_table_schema "$table_name" column_types column_order primary_key || return 1
    assert_assoc_array "$changes_name" 'Updates must be passed as an associative array variable name' || return 2
    local -n _ut_changes_ref="$changes_name"

    if ((${#_ut_changes_ref[@]} == 0)); then
        log_error 'At least one column value must be provided for update'
        return 1
    fi

    schema_get_primary_key_index "$primary_key" column_order primary_key_index || return 1
    _validate_pk_target_value "$key_value" "${column_types[$primary_key]}" || return 1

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
    schema_build_column_indices column_order column_indices || return 2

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

        if [[ "${row_cells[primary_key_index]}" == "$key_value" ]]; then
            ((match_count += 1))
            if ((match_count > 1)); then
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
        elif _contains_exact_value "$updated_key" seen_keys; then
            rm -f -- "$temp_file"
            log_error "Duplicate primary-key value for column: $primary_key"
            return 1
        fi
        seen_keys+=("$updated_key")

        if ! row_join row_cells stored_row || ! printf '%s\n' "$stored_row" >> "$temp_file"; then
            rm -f -- "$temp_file"
            log_error "Failed to prepare update for table: $table_name"
            return 1
        fi
    done < "$table_path"

    _commit_table_rewrite "$temp_file" "$table_path" "$match_count" "$table_name" 'update' || return 1
    log_success "Updated one row in table: $table_name"
}
