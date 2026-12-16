#!/usr/bin/env bash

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

_prompt_table_and_pk() {
    local title="$1"
    local description="$2"
    local cancel_msg="$3"
    local out_table_name="$4"
    local out_types_name="$5"
    local out_order_name="$6"
    local out_pk_col_name="$7"
    local out_pk_val_name="$8"
    local key_type

    local -n _ptp_table_ref="$out_table_name"
    local -n _ptp_types_ref="$out_types_name"
    local -n _ptp_pk_col_ref="$out_pk_col_name"
    local -n _ptp_pk_val_ref="$out_pk_val_name"

    ui_print_form_header "$title" "$description"
    if ! ui_read_prompt 'Table name:' "$out_table_name"; then
        log_warn "$cancel_msg"
        return 2
    fi
    if ! get_table_schema "$_ptp_table_ref" "$out_types_name" "$out_order_name" "$out_pk_col_name"; then
        return 1
    fi

    key_type="${_ptp_types_ref[$_ptp_pk_col_ref]}"
    if ! ui_read_prompt "Primary key $_ptp_pk_col_ref ($key_type):" "$out_pk_val_name"; then
        log_warn "$cancel_msg"
        return 2
    fi
}

_prompt_column_value() {
    local _pcv_prompt="$1"
    local _pcv_type="$2"
    local _pcv_is_pk="$3"
    local _pcv_cancel_msg="$4"
    local _pcv_out_name="$5"
    local _pcv_input
    local -n _pcv_out_ref="$_pcv_out_name"

    while true; do
        if ! ui_read_prompt "$_pcv_prompt" _pcv_input; then
            log_warn "$_pcv_cancel_msg"
            return 1
        fi
        if ((_pcv_is_pk)) && [[ -z "$_pcv_input" ]]; then
            log_error 'Primary-key values cannot be empty'
            continue
        fi
        if validate_type "$_pcv_input" "$_pcv_type"; then
            _pcv_out_ref="$_pcv_input"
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
    schema_validate_table_name "$table_name" || return 1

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

        schema_validate_column_name "$column_name" || continue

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

    ui_print_form_header 'Insert Rows' 'Choose a table, enter a complete row, then choose whether to add another.'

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
    _run_single_table_form \
        'Select From Table' \
        'Display all rows using the stored column order.' \
        'Select cancelled.' \
        select_from_table
}

describe_table_form() {
    _run_single_table_form \
        'Describe Table' \
        'Show each column type and primary-key constraint.' \
        'Describe cancelled.' \
        describe_table
}

delete_from_table_form() {
    local table_name primary_key key_value confirm_status prep_status
    local -A column_types=()
    local -a column_order=()

    if ! _prompt_table_and_pk \
        'Delete Row' \
        'Delete exactly one row by its primary-key value.' \
        'Delete cancelled.' \
        table_name column_types column_order primary_key key_value; then
        prep_status=$?
        ((prep_status == 2)) && return 0
        return 1
    fi

    if ! ui_confirm 'Confirm delete? [y/N]:' 0; then
        confirm_status=$?
        if ((confirm_status == 2)); then
            log_warn 'Delete cancelled.'
        else
            log_info 'Delete cancelled; no rows changed.'
        fi
        return 0
    fi

    delete_from_table "$table_name" "$key_value"
}

update_table_form() {
    local table_name primary_key key_value column_name column_type value is_pk prep_status
    local -A column_types=() changes=()
    local -a column_order=()

    if ! _prompt_table_and_pk \
        'Update Row' \
        'Choose a row by primary key, then enter one or more column changes.' \
        'Update cancelled.' \
        table_name column_types column_order primary_key key_value; then
        prep_status=$?
        ((prep_status == 2)) && return 0
        return 1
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

    update_table "$table_name" "$key_value" changes
}

drop_table_form() {
    _run_single_table_form \
        'Drop Table' \
        'This removes the table data and its schema entry.' \
        'Drop cancelled.' \
        drop_table
}
