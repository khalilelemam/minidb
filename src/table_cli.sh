#!/usr/bin/env bash

TABLE_CLI_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$TABLE_CLI_DIR/../lib/ui.sh"
source "$TABLE_CLI_DIR/table.sh"

create_table_form() {
    local table_name column_name column_type existing_column primary_key
    local -A column_types=()
    local -a column_order=()

    ui_print_form_header 'Create Table' 'Define columns in storage order; leave the column name empty when finished.'

    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Table creation cancelled.'
        return 0
    fi
    if ! _validate_table_name "$table_name"; then
        return 1
    fi

    while true; do
        if ! ui_read_prompt 'Column name (empty to finish):' column_name; then
            log_warn 'Table creation cancelled.'
            return 0
        fi

        [[ -z "$column_name" ]] && break

        if ! _validate_column_name "$column_name"; then
            continue
        fi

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
        if ! _validate_column "$column_name" "$column_type"; then
            continue
        fi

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
    local table_name primary_key column_name prompt value answer row_number=1 inserted_rows=0
    local -A column_types=() values=()
    local -a column_order=()

    ui_print_form_header 'Insert Rows' 'Choose a table, enter a complete row, then choose whether to add another.'

    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Insert cancelled.'
        return 0
    fi

    if ! get_table_schema "$table_name" column_types column_order primary_key; then
        return 1
    fi

    while true; do
        ui_print_form_header "Row $row_number" "Table: $table_name | Values marked primary key must be unique."
        values=()

        for column_name in "${column_order[@]}"; do
            if [[ "$column_name" == "$primary_key" ]]; then
                prompt="$column_name (${column_types[$column_name]}, primary key):"
            else
                prompt="$column_name (${column_types[$column_name]}):"
            fi

            while true; do
                if ! ui_read_prompt "$prompt" value; then
                    log_warn 'Insert session cancelled; any earlier rows remain inserted.'
                    return 0
                fi
                if validate_type "$value" "${column_types[$column_name]}"; then
                    values["$column_name"]="$value"
                    break
                fi
            done
        done

        if insert_into_table "$table_name" values; then
            ((inserted_rows += 1))
        else
            log_warn "Row $row_number was not inserted."
        fi

        while true; do
            if ! ui_read_prompt 'Add another row? [y/N]:' answer; then
                log_info "Insert session ended; $inserted_rows row(s) inserted."
                return 0
            fi
            case "$answer" in
                [Yy]|[Yy][Ee][Ss])
                    ((row_number += 1))
                    break
                    ;;
                ''|[Nn]|[Nn][Oo])
                    log_info "Insert session finished; $inserted_rows row(s) inserted."
                    return 0
                    ;;
                *)
                    log_warn 'Please answer yes or no.'
                    ;;
            esac
        done
    done
}

select_table_form() {
    local table_name

    ui_print_form_header 'Select From Table' 'Display all rows using the stored column order.'
    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Select cancelled.'
        return 0
    fi

    select_from_table "$table_name"
}

drop_table_form() {
    local table_name

    ui_print_form_header 'Drop Table' 'This removes the table data and its schema entry.'
    if ! ui_read_prompt 'Table name:' table_name; then
        log_warn 'Drop cancelled.'
        return 0
    fi

    drop_table "$table_name"
}
