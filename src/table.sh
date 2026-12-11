#!/usr/bin/env bash

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/logging.sh"

create_table_form() {
    local table_name column_name column_type existing_column primary_key
    local -A column_types=()
    local -a column_order=()

    if ! read -r -p 'Enter table name: ' table_name; then
        log_warn 'Table creation cancelled.'
        return 0
    fi

    if ! _validate_table_name "$table_name"; then
        return 1
    fi

    while true; do
        if ! read -r -p 'Enter column name (or leave empty to finish): ' column_name; then
            log_warn 'Table creation cancelled.'
            return 0
        fi

        if [[ -z "$column_name" ]]; then
            break
        fi

        if ! _validate_column_name "$column_name"; then
            continue
        fi

        for existing_column in "${column_order[@]}"; do
            if [[ "$existing_column" == "$column_name" ]]; then
                log_warn "Column already exists: $column_name"
                continue 2
            fi
        done

        if ! read -r -p 'Enter column type (int, decimal, string, boolean): ' column_type; then
            log_warn 'Table creation cancelled.'
            return 0
        fi

        if ! _validate_column "$column_name" "$column_type"; then
            continue
        fi

        column_types["$column_name"]="$column_type"
        column_order+=("$column_name")
    done

    if ! read -r -p 'Enter primary key column name: ' primary_key; then
        log_warn 'Table creation cancelled.'
        return 0
    fi

    create_table "$table_name" column_types column_order "$primary_key"
}

create_table() {
    if (($# != 4)); then
        log_error 'Usage: create_table TABLE_NAME COLUMN_TYPES COLUMN_ORDER PRIMARY_KEY'
        return 2
    fi

    local table_name="$1"
    local column_types_name="$2"
    local column_order_name="$3"
    local primary_key="$4"
    local column_name column_type separator='' metadata_entry metadata_tmp table_path
    local types_declaration order_declaration
    local -A seen_columns=()

    if ! _validate_table_name "$table_name"; then
        return 1
    elif ! _require_table_storage; then
        return 1
    elif _table_exists "$table_name"; then
        log_warn "Table already exists: $table_name"
        return 1
    fi

    if [[ ! "$column_types_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ||
          ! "$column_order_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        log_error 'Column collections must be passed by valid Bash variable names'
        return 2
    fi

    if ! types_declaration=$(declare -p "$column_types_name" 2>/dev/null) ||
       [[ "$types_declaration" != 'declare -A '* ]]; then
        log_error 'Column types must be stored in an associative array'
        return 2
    fi

    if ! order_declaration=$(declare -p "$column_order_name" 2>/dev/null) ||
       [[ "$order_declaration" != 'declare -a '* ]]; then
        log_error 'Column order must be stored in an indexed array'
        return 2
    fi

    local -n column_types_ref="$column_types_name"
    local -n column_order_ref="$column_order_name"

    if ((${#column_order_ref[@]} == 0)); then
        log_error 'A table must have at least one column'
        return 1
    elif ((${#column_order_ref[@]} != ${#column_types_ref[@]})); then
        log_error 'Column order and column types do not match'
        return 1
    fi

    for column_name in "${column_order_ref[@]}"; do
        if ! _validate_column_name "$column_name"; then
            return 1
        elif [[ -v "seen_columns[$column_name]" ]]; then
            log_error "Column appears more than once: $column_name"
            return 1
        elif [[ ! -v "column_types_ref[$column_name]" ]]; then
            log_error "Column type is missing for: $column_name"
            return 1
        fi

        column_type="${column_types_ref[$column_name]}"
        if ! _validate_column "$column_name" "$column_type"; then
            return 1
        fi
        seen_columns["$column_name"]=1
    done

    if ! _validate_primary_key "$primary_key" column_order_ref; then
        return 1
    fi

    metadata_entry="$table_name("
    for column_name in "${column_order_ref[@]}"; do
        column_type="${column_types_ref[$column_name]}"
        metadata_entry+="${separator}${column_name}:${column_type}"
        separator=','
    done
    metadata_entry+=")PK[$primary_key];"

    table_path="$current_db/$table_name"
    if [[ -e "$table_path" ]]; then
        log_error "A file already exists for table: $table_name"
        return 1
    fi

    if ! metadata_tmp=$(mktemp "$current_db/.metadata.XXXXXX"); then
        log_error 'Failed to prepare table metadata'
        return 1
    fi

    if ! cat -- "$current_db/.metadata" > "$metadata_tmp" ||
       ! printf '%s\n' "$metadata_entry" >> "$metadata_tmp"; then
        rm -f -- "$metadata_tmp"
        log_error 'Failed to prepare table metadata'
        return 1
    fi

    if ! : > "$table_path"; then
        rm -f -- "$metadata_tmp"
        log_error "Failed to create table file: $table_name"
        return 1
    fi

    if ! mv -f -- "$metadata_tmp" "$current_db/.metadata"; then
        rm -f -- "$metadata_tmp" "$table_path"
        log_error 'Failed to save table metadata'
        return 1
    fi

    log_success "Table created: $table_name"
}

list_tables() {
    if ! _require_table_storage; then
        return 1
    fi

    awk -F '(' 'NF > 1 && $1 ~ /^[a-zA-Z_][a-zA-Z0-9_]*$/ { print $1 }' \
        "$current_db/.metadata"
}

print_tables() {
    if ! _require_table_storage; then
        return 1
    fi

    local table_list
    if ! table_list=$(list_tables); then
        return 1
    fi

    local -a rows=()
    if [[ -n "$table_list" ]]; then
        mapfile -t rows <<< "$table_list"
    fi

    if ((${#rows[@]} == 0)); then
        log_info 'No tables found.'
        return 0
    fi

    local -a headers=("Tables")
    print_table headers rows
}

drop_table() {
    local table_name="${1-}"
    local metadata_tmp backup_dir backup_table table_path

    if ! _validate_table_name "$table_name"; then
        return 1
    elif ! _require_table_storage; then
        return 1
    elif ! _table_exists "$table_name"; then
        log_warn "Table does not exist: $table_name"
        return 1
    fi

    table_path="$current_db/$table_name"
    if [[ ! -f "$table_path" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi

    if ! metadata_tmp=$(mktemp "$current_db/.metadata.XXXXXX"); then
        log_error 'Failed to prepare table metadata'
        return 1
    fi

    if ! awk -v table_name="$table_name" -F '(' \
        '$1 != table_name { print }' "$current_db/.metadata" > "$metadata_tmp"; then
        rm -f -- "$metadata_tmp"
        log_error 'Failed to prepare table metadata'
        return 1
    fi

    if ! backup_dir=$(mktemp -d "$current_db/.drop.XXXXXX"); then
        rm -f -- "$metadata_tmp"
        log_error 'Failed to prepare table removal'
        return 1
    fi
    backup_table="$backup_dir/$table_name"

    if ! mv -- "$table_path" "$backup_table"; then
        rm -f -- "$metadata_tmp"
        rmdir -- "$backup_dir"
        log_error "Failed to move table data for removal: $table_name"
        return 1
    fi

    if ! mv -f -- "$metadata_tmp" "$current_db/.metadata"; then
        if ! mv -- "$backup_table" "$table_path"; then
            log_error "Failed to update metadata and restore table data: $table_name"
            return 1
        fi
        rm -f -- "$metadata_tmp"
        rmdir -- "$backup_dir"
        log_error 'Failed to update table metadata'
        return 1
    fi

    if ! rm -- "$backup_table" || ! rmdir -- "$backup_dir"; then
        log_error "Table dropped, but temporary table data could not be removed: $backup_dir"
        return 1
    fi

    log_success "Table dropped: $table_name"
}

_validate_table_name() {
    local table_name="${1-}"

    if [[ -z "$table_name" ]]; then
        log_error 'Table name cannot be empty'
        return 1
    elif [[ "$table_name" =~ ^[0-9] ]]; then
        log_error 'Table name cannot start with a number'
        return 1
    elif [[ ! "$table_name" =~ ^[a-zA-Z0-9_]+$ ]]; then
        log_error 'Invalid table name. Only alphanumeric characters and underscores are allowed.'
        return 1
    fi

    return 0
}

_validate_column_name() {
    local column_name="${1-}"

    if [[ -z "$column_name" ]]; then
        log_error 'Column name cannot be empty'
        return 1
    elif [[ "$column_name" =~ ^[0-9] ]]; then
        log_error 'Column name cannot start with a number'
        return 1
    elif [[ ! "$column_name" =~ ^[a-zA-Z0-9_]+$ ]]; then
        log_error 'Invalid column name. Only alphanumeric characters and underscores are allowed.'
        return 1
    fi

    return 0
}

_validate_column() {
    local column_name="${1-}"
    local column_type="${2-}"

    if ! _validate_column_name "$column_name"; then
        return 1
    elif [[ -z "$column_type" ]]; then
        log_error 'Column type cannot be empty'
        return 1
    elif [[ ! "$column_type" =~ ^(int|decimal|string|boolean)$ ]]; then
        log_error "Invalid column type: $column_type for column: $column_name. Expected one of: int, decimal, string, boolean."
        return 1
    fi

    return 0
}

_validate_primary_key() {
    local primary_key="${1-}"
    local column_name
    local -n columns_ref="$2"

    if [[ -z "$primary_key" ]]; then
        log_error 'Primary key cannot be empty'
        return 1
    fi

    for column_name in "${columns_ref[@]}"; do
        if [[ "$column_name" == "$primary_key" ]]; then
            return 0
        fi
    done

    log_error "Primary key: $primary_key is not a valid column name"
    return 1
}

_require_table_storage() {
    if [[ -z "${current_db-}" || ! -d "$current_db" ]]; then
        log_error 'No valid database is currently connected'
        return 1
    elif [[ ! -f "$current_db/.metadata" ]]; then
        log_error "Database metadata file is missing: $current_db/.metadata"
        return 1
    fi

    return 0
}

_table_exists() {
    local table_name="${1-}"

    awk -v table_name="$table_name" -F '(' \
        '$1 == table_name { found = 1; exit } END { exit !found }' \
        "$current_db/.metadata"
}
