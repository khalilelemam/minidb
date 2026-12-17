#!/usr/bin/env bash
# shellcheck disable=SC2034
# Arrays passed by name to storage helpers are used indirectly.

[[ -n "${_MINIDB_SRC_TABLE_CLI_SH:-}" ]] && return 0
readonly _MINIDB_SRC_TABLE_CLI_SH=1

TABLE_CLI_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$TABLE_CLI_DIR/../lib/ui.sh"
source "$TABLE_CLI_DIR/table.sh"

_run_single_table_form() {
    local title="$1"
    local description="$2"
    local cancel_msg="$3"
    local action="$4"
    local table_name

    ui_print_form_header "$title" "$description"
    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn "$cancel_msg"
        return 0
    fi

    "$action" "$table_name"
}

_prompt_table_and_schema() {
    local _pts_title="$1"
    local _pts_desc="$2"
    local _pts_cancel_msg="$3"
    local _pts_out_table="$4"
    local _pts_out_types="$5"
    local _pts_out_order="$6"
    local _pts_out_pk="$7"
    local -n _pts_table_ref="$_pts_out_table"

    ui_print_form_header "$_pts_title" "$_pts_desc"
    if ! ui_read_prompt 'Table name:' "$_pts_out_table"; then
        log_warn "$_pts_cancel_msg"
        return 2
    fi
    if ! get_table_schema "$_pts_table_ref" "$_pts_out_types" "$_pts_out_order" "$_pts_out_pk"; then
        return 1
    fi
}

_prompt_where_filter() {
    local _pwf_table="$1"
    local _pwf_types_name="$2"
    local _pwf_cancel_msg="$3"
    local _pwf_out_has="$4"
    local _pwf_out_col="$5"
    local _pwf_out_op="$6"
    local _pwf_out_val="$7"
    local _pwf_col _pwf_op _pwf_val _pwf_val_decoded _pwf_type

    local -n _pwf_types_ref="$_pwf_types_name"
    local -n _pwf_has_ref="$_pwf_out_has"
    local -n _pwf_col_ref="$_pwf_out_col"
    local -n _pwf_op_ref="$_pwf_out_op"
    local -n _pwf_val_ref="$_pwf_out_val"

    _pwf_has_ref=0
    _pwf_col_ref=''
    _pwf_op_ref=''
    _pwf_val_ref=''

    while true; do
        if ! ui_read_prompt 'Filter column (empty for all rows):' _pwf_col; then
            log_warn "$_pwf_cancel_msg"
            return 2
        fi
        [[ -z "$_pwf_col" ]] && return 0

        if ! schema_validate_column_name "$_pwf_col" || [[ ! -v "_pwf_types_ref[$_pwf_col]" ]]; then
            log_warn "Column '$_pwf_col' not found in table: $_pwf_table"
            continue
        fi
        break
    done

    _pwf_type="${_pwf_types_ref[$_pwf_col]}"
    while true; do
        if ! ui_read_prompt 'Operator (=, !=, <, >, <=, >=):' _pwf_op; then
            log_warn "$_pwf_cancel_msg"
            return 2
        fi
        case "$_pwf_op" in
            '=' | '!=' | '<' | '>' | '<=' | '>=')
                if [[ "$_pwf_type" == 'boolean' && "$_pwf_op" != '=' && "$_pwf_op" != '!=' ]]; then
                    log_warn "Ordering operator '$_pwf_op' is not supported for boolean columns."
                    continue
                fi
                break
                ;;
            *)
                log_warn 'Unsupported operator. Choose one of: =, !=, <, >, <=, >='
                ;;
        esac
    done

    while true; do
        if ! ui_read_prompt "Filter value ($_pwf_type; escapes: \\n \\r \\t \\\\):" _pwf_val; then
            log_warn "$_pwf_cancel_msg"
            return 2
        fi
        if ! ui_decode_escapes "$_pwf_val" _pwf_val_decoded; then
            log_warn 'Enter a value with complete escape sequences.'
            continue
        fi
        if validate_type "$_pwf_val_decoded" "$_pwf_type"; then
            _pwf_val="$_pwf_val_decoded"
            break
        fi
    done

    _pwf_has_ref=1
    _pwf_col_ref="$_pwf_col"
    _pwf_op_ref="$_pwf_op"
    _pwf_val_ref="$_pwf_val"
}

_prompt_column_value() {
    local _pcv_prompt="$1"
    local _pcv_type="$2"
    local _pcv_is_pk="$3"
    local _pcv_cancel_msg="$4"
    local _pcv_out_name="$5"
    local _pcv_input _pcv_decoded
    local -n _pcv_out_ref="$_pcv_out_name"

    while true; do
        if ! ui_read_prompt "$_pcv_prompt" _pcv_input; then
            log_warn "$_pcv_cancel_msg"
            return 1
        fi
        if ! ui_decode_escapes "$_pcv_input" _pcv_decoded; then
            log_warn 'Enter a value with complete escape sequences.'
            continue
        fi
        if ((_pcv_is_pk)) && [[ -z "$_pcv_decoded" ]]; then
            log_error 'Primary-key values cannot be empty'
            continue
        fi
        if validate_type "$_pcv_decoded" "$_pcv_type"; then
            _pcv_out_ref="$_pcv_decoded"
            return 0
        fi
    done
}

create_table_form() {
    local table_name column_name column_type existing_column primary_key
    local -A column_types=()
    local -a column_order=()

    ui_print_form_header 'Create Table' 'Define columns in storage order; leave the column name empty when finished.'

    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Table creation cancelled.'
        return 0
    fi
    schema_validate_new_table_name "$table_name" || return 1

    while true; do
        if ! ui_read_prompt 'Column name (empty to finish):' column_name; then
            log_warn 'Table creation cancelled.'
            return 0
        fi

        if [[ -z "$column_name" ]]; then
            if ((${#column_order[@]} == 0)); then
                log_warn 'At least one column is required.'
                continue
            fi
            break
        fi

        schema_validate_new_column_name "$column_name" || continue

        for existing_column in "${column_order[@]}"; do
            if [[ "$existing_column" == "$column_name" ]]; then
                log_warn "Column already exists: $column_name"
                continue 2
            fi
        done

        if ! ui_read_prompt 'Column type (int, decimal, string, boolean):' column_type; then
            log_warn 'Table creation cancelled.'
            return 0
        fi
        schema_validate_column "$column_name" "$column_type" || continue

        column_types["$column_name"]="$column_type"
        column_order+=("$column_name")
    done

    if ! ui_read_prompt 'Primary key column:' primary_key; then
        log_warn 'Table creation cancelled.'
        return 0
    fi

    create_table "$table_name" column_types column_order "$primary_key"
}

insert_into_table_form() {
    local table_name primary_key column_name prompt value is_pk
    local row_number=1 inserted_rows=0 confirm_status
    local -A column_types=() values=()
    local -a column_order=()

    ui_print_form_header 'Insert Rows' \
        'Enter a row, then choose whether to add another. Escapes: \n \r \t \\'

    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Insert cancelled.'
        return 0
    fi
    get_table_schema "$table_name" column_types column_order primary_key || return 1

    while true; do
        ui_print_form_header "Row $row_number" "Table: $table_name | Values marked primary key must be unique."
        values=()

        for column_name in "${column_order[@]}"; do
            is_pk=0
            if [[ "$column_name" == "$primary_key" ]]; then
                is_pk=1
                prompt="$column_name (${column_types[$column_name]}, primary key):"
            else
                prompt="$column_name (${column_types[$column_name]}):"
            fi

            if ! _prompt_column_value "$prompt" "${column_types[$column_name]}" "$is_pk" \
                'Insert session cancelled; any earlier rows remain inserted.' value; then
                return 0
            fi
            values["$column_name"]="$value"
        done

        if insert_into_table "$table_name" values; then
            ((inserted_rows += 1))
        else
            log_warn "Row $row_number was not inserted."
        fi

        if ui_confirm 'Add another row? [y/N]:' 1; then
            ((row_number += 1))
        else
            confirm_status=$?
            if ((confirm_status == 2)); then
                log_info "Insert session ended; $inserted_rows row(s) inserted."
            else
                log_info "Insert session finished; $inserted_rows row(s) inserted."
            fi
            return 0
        fi
    done
}

select_table_form() {
    local table_name primary_key columns_input raw_col trimmed_col prep_status
    local has_where=0 where_col='' where_op='' where_val=''
    local -A column_types=()
    local -a column_order=() raw_cols=() selected_cols=() dummy_headers=() dummy_indices=()

    if ! _prompt_table_and_schema \
        'Select From Table' \
        'Choose columns and an optional WHERE filter (leave empty for all).' \
        'Select cancelled.' \
        table_name column_types column_order primary_key; then
        prep_status=$?
        ((prep_status == 2)) && return 0
        return 1
    fi

    while true; do
        if ! ui_read_prompt 'Columns (comma-separated, empty for all):' columns_input; then
            log_warn 'Select cancelled.'
            return 0
        fi
        selected_cols=()
        if [[ -n "$columns_input" ]]; then
            IFS=',' read -r -a raw_cols <<< "$columns_input"
            for raw_col in "${raw_cols[@]}"; do
                trimmed_col="${raw_col#"${raw_col%%[![:space:]]*}"}"
                trimmed_col="${trimmed_col%"${trimmed_col##*[![:space:]]}"}"
                [[ -n "$trimmed_col" ]] && selected_cols+=("$trimmed_col")
            done
            if ((${#selected_cols[@]} == 0)); then
                log_warn 'Enter at least one column name or leave empty for all columns.'
                continue
            fi
            if ! schema_resolve_projection "$table_name" column_order selected_cols dummy_headers dummy_indices; then
                continue
            fi
        fi
        break
    done

    if ! _prompt_where_filter "$table_name" column_types 'Select cancelled.' \
        has_where where_col where_op where_val; then
        return 0
    fi

    if ((has_where)); then
        select_from_table "$table_name" selected_cols "$where_col" "$where_op" "$where_val"
    else
        select_from_table "$table_name" selected_cols
    fi
}

describe_table_form() {
    _run_single_table_form \
        'Describe Table' \
        'Show each column type and primary-key constraint.' \
        'Describe cancelled.' \
        describe_table
}

delete_from_table_form() {
    local table_name primary_key confirm_status prep_status
    local has_where=0 where_col='' where_op='' where_val='' confirm_prompt where_display
    local -A column_types=()
    local -a column_order=()

    if ! _prompt_table_and_schema \
        'Delete Rows' \
        'Delete rows matching an optional WHERE filter (empty deletes all rows).' \
        'Delete cancelled.' \
        table_name column_types column_order primary_key; then
        prep_status=$?
        ((prep_status == 2)) && return 0
        return 1
    fi

    if ! _prompt_where_filter "$table_name" column_types 'Delete cancelled.' \
        has_where where_col where_op where_val; then
        return 0
    fi

    if ((has_where)); then
        ui_escape_for_display "$where_val" where_display
        confirm_prompt="Confirm delete rows matching $where_col $where_op '$where_display'? [y/N]:"
    else
        confirm_prompt="Confirm delete ALL rows from '$table_name'? [y/N]:"
    fi

    if ! ui_confirm "$confirm_prompt" 0; then
        confirm_status=$?
        if ((confirm_status == 2)); then
            log_warn 'Delete cancelled.'
        else
            log_info 'Delete cancelled; no rows changed.'
        fi
        return 0
    fi

    if ((has_where)); then
        delete_from_table "$table_name" "$where_col" "$where_op" "$where_val"
    else
        delete_all_rows "$table_name"
    fi
}

update_table_form() {
    local table_name primary_key column_name column_type value is_pk prep_status confirm_status
    local has_where=0 where_col='' where_op='' where_val='' confirm_prompt where_display
    local -A column_types=() changes=()
    local -a column_order=()

    if ! _prompt_table_and_schema \
        'Update Rows' \
        'Filter rows, then enter column changes. Escapes: \n \r \t \\' \
        'Update cancelled.' \
        table_name column_types column_order primary_key; then
        prep_status=$?
        ((prep_status == 2)) && return 0
        return 1
    fi

    if ! _prompt_where_filter "$table_name" column_types 'Update cancelled.' \
        has_where where_col where_op where_val; then
        return 0
    fi

    while true; do
        if ! ui_read_prompt 'Column to change (empty to finish):' column_name; then
            log_warn 'Update cancelled.'
            return 0
        fi
        [[ -z "$column_name" ]] && break

        if ! schema_validate_column_name "$column_name" || [[ ! -v "column_types[$column_name]" ]]; then
            log_warn "Column not found in table: $column_name"
            continue
        fi

        column_type="${column_types[$column_name]}"
        is_pk=0
        [[ "$column_name" == "$primary_key" ]] && is_pk=1

        if ! _prompt_column_value "New $column_name value ($column_type):" "$column_type" "$is_pk" \
            'Update cancelled.' value; then
            return 0
        fi
        changes["$column_name"]="$value"
    done

    if ((${#changes[@]} == 0)); then
        log_info 'No column changes entered; update cancelled.'
        return 0
    fi

    if ((has_where)); then
        ui_escape_for_display "$where_val" where_display
        confirm_prompt="Confirm update rows matching $where_col $where_op '$where_display'? [y/N]:"
    else
        confirm_prompt="Confirm update ALL rows in '$table_name'? [y/N]:"
    fi

    if ! ui_confirm "$confirm_prompt" 0; then
        confirm_status=$?
        if ((confirm_status == 2)); then
            log_warn 'Update cancelled.'
        else
            log_info 'Update cancelled; no rows changed.'
        fi
        return 0
    fi

    if ((has_where)); then
        update_table "$table_name" changes "$where_col" "$where_op" "$where_val"
    else
        update_all_rows "$table_name" changes
    fi
}

drop_table_form() {
    local table_name confirm_status

    ui_print_form_header 'Drop Table' 'This removes the table data and its schema entry.'
    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Drop cancelled.'
        return 0
    fi

    if ! ui_confirm "Confirm drop table '$table_name'? [y/N]:" 0; then
        confirm_status=$?
        if ((confirm_status == 2)); then
            log_warn 'Drop cancelled.'
        else
            log_info 'Drop cancelled; table was not removed.'
        fi
        return 0
    fi

    drop_table "$table_name"
}
