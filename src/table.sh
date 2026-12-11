#!/usr/bin/env bash

create_table_form() {
    local table_name column_name column_type existing_column primary_key
    local -A column_types=()
    local -a column_order=()

    if ! read -r -p 'Enter table name: ' table_name; then
        printf '\nTable creation cancelled.\n'
        return 0
    fi

    if ! _validate_table_name "$table_name"; then
        return 1
    fi

    while true; do
        if ! read -r -p 'Enter column name (or leave empty to finish): ' column_name; then
            printf '\nTable creation cancelled.\n'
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
                printf 'Column already exists: %s\n' "$column_name" >&2
                continue 2
            fi
        done

        if ! read -r -p 'Enter column type (int, decimal, string, boolean): ' column_type; then
            printf '\nTable creation cancelled.\n'
            return 0
        fi

        if ! _validate_column "$column_name" "$column_type"; then
            continue
        fi

        column_types["$column_name"]="$column_type"
        column_order+=("$column_name")
    done

    if ! read -r -p 'Enter primary key column name: ' primary_key; then
        printf '\nTable creation cancelled.\n'
        return 0
    fi

    create_table "$table_name" column_types column_order "$primary_key"
}

create_table() {
    if (($# != 4)); then
        printf 'Usage: create_table TABLE_NAME COLUMN_TYPES COLUMN_ORDER PRIMARY_KEY\n' >&2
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
        printf 'Table already exists: %s\n' "$table_name" >&2
        return 1
    fi

    if [[ ! "$column_types_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ||
          ! "$column_order_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        printf 'Column collections must be passed by valid Bash variable names\n' >&2
        return 2
    fi

    if ! types_declaration=$(declare -p "$column_types_name" 2>/dev/null) ||
       [[ "$types_declaration" != 'declare -A '* ]]; then
        printf 'Column types must be stored in an associative array\n' >&2
        return 2
    fi

    if ! order_declaration=$(declare -p "$column_order_name" 2>/dev/null) ||
       [[ "$order_declaration" != 'declare -a '* ]]; then
        printf 'Column order must be stored in an indexed array\n' >&2
        return 2
    fi

    local -n column_types_ref="$column_types_name"
    local -n column_order_ref="$column_order_name"

    if ((${#column_order_ref[@]} == 0)); then
        printf 'A table must have at least one column\n' >&2
        return 1
    elif ((${#column_order_ref[@]} != ${#column_types_ref[@]})); then
        printf 'Column order and column types do not match\n' >&2
        return 1
    fi

    for column_name in "${column_order_ref[@]}"; do
        if ! _validate_column_name "$column_name"; then
            return 1
        elif [[ -v "seen_columns[$column_name]" ]]; then
            printf 'Column appears more than once: %s\n' "$column_name" >&2
            return 1
        elif [[ ! -v "column_types_ref[$column_name]" ]]; then
            printf 'Column type is missing for: %s\n' "$column_name" >&2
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
        printf 'A file already exists for table: %s\n' "$table_name" >&2
        return 1
    fi

    if ! metadata_tmp=$(mktemp "$current_db/.metadata.XXXXXX"); then
        printf 'Failed to prepare table metadata\n' >&2
        return 1
    fi

    if ! cat -- "$current_db/.metadata" > "$metadata_tmp" ||
       ! printf '%s\n' "$metadata_entry" >> "$metadata_tmp"; then
        rm -f -- "$metadata_tmp"
        printf 'Failed to prepare table metadata\n' >&2
        return 1
    fi

    if ! : > "$table_path"; then
        rm -f -- "$metadata_tmp"
        printf 'Failed to create table file: %s\n' "$table_name" >&2
        return 1
    fi

    if ! mv -f -- "$metadata_tmp" "$current_db/.metadata"; then
        rm -f -- "$metadata_tmp" "$table_path"
        printf 'Failed to save table metadata\n' >&2
        return 1
    fi

    printf 'Table created: %s\n' "$table_name"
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
        printf 'No tables found\n'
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
        printf 'Table does not exist: %s\n' "$table_name" >&2
        return 1
    fi

    table_path="$current_db/$table_name"
    if [[ ! -f "$table_path" ]]; then
        printf 'Table data file is missing: %s\n' "$table_name" >&2
        return 1
    fi

    if ! metadata_tmp=$(mktemp "$current_db/.metadata.XXXXXX"); then
        printf 'Failed to prepare table metadata\n' >&2
        return 1
    fi

    if ! awk -v table_name="$table_name" -F '(' \
        '$1 != table_name { print }' "$current_db/.metadata" > "$metadata_tmp"; then
        rm -f -- "$metadata_tmp"
        printf 'Failed to prepare table metadata\n' >&2
        return 1
    fi

    if ! backup_dir=$(mktemp -d "$current_db/.drop.XXXXXX"); then
        rm -f -- "$metadata_tmp"
        printf 'Failed to prepare table removal\n' >&2
        return 1
    fi
    backup_table="$backup_dir/$table_name"

    if ! mv -- "$table_path" "$backup_table"; then
        rm -f -- "$metadata_tmp"
        rmdir -- "$backup_dir"
        printf 'Failed to move table data for removal: %s\n' "$table_name" >&2
        return 1
    fi

    if ! mv -f -- "$metadata_tmp" "$current_db/.metadata"; then
        if ! mv -- "$backup_table" "$table_path"; then
            printf 'Failed to update metadata and restore table data: %s\n' "$table_name" >&2
            return 1
        fi
        rm -f -- "$metadata_tmp"
        rmdir -- "$backup_dir"
        printf 'Failed to update table metadata\n' >&2
        return 1
    fi

    if ! rm -- "$backup_table" || ! rmdir -- "$backup_dir"; then
        printf 'Table dropped, but temporary table data could not be removed: %s\n' \
            "$backup_dir" >&2
        return 1
    fi

    printf 'Table dropped: %s\n' "$table_name"
}

_validate_table_name() {
    local table_name="${1-}"

    if [[ -z "$table_name" ]]; then
        printf 'Table name cannot be empty\n' >&2
        return 1
    elif [[ "$table_name" =~ ^[0-9] ]]; then
        printf 'Table name cannot start with a number\n' >&2
        return 1
    elif [[ ! "$table_name" =~ ^[a-zA-Z0-9_]+$ ]]; then
        printf 'Invalid table name. Only alphanumeric characters and underscores are allowed.\n' >&2
        return 1
    fi

    return 0
}

_validate_column_name() {
    local column_name="${1-}"

    if [[ -z "$column_name" ]]; then
        printf 'Column name cannot be empty\n' >&2
        return 1
    elif [[ "$column_name" =~ ^[0-9] ]]; then
        printf 'Column name cannot start with a number\n' >&2
        return 1
    elif [[ ! "$column_name" =~ ^[a-zA-Z0-9_]+$ ]]; then
        printf 'Invalid column name. Only alphanumeric characters and underscores are allowed.\n' >&2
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
        printf 'Column type cannot be empty\n' >&2
        return 1
    elif [[ ! "$column_type" =~ ^(int|decimal|string|boolean)$ ]]; then
        printf 'Invalid column type: %s for column: %s. Expected one of: int, decimal, string, boolean.\n' \
            "$column_type" "$column_name" >&2
        return 1
    fi

    return 0
}

_validate_primary_key() {
    local primary_key="${1-}"
    local column_name
    local -n columns_ref="$2"

    if [[ -z "$primary_key" ]]; then
        printf 'Primary key cannot be empty\n' >&2
        return 1
    fi

    for column_name in "${columns_ref[@]}"; do
        if [[ "$column_name" == "$primary_key" ]]; then
            return 0
        fi
    done

    printf 'Primary key: %s is not a valid column name\n' "$primary_key" >&2
    return 1
}

_require_table_storage() {
    if [[ -z "${current_db-}" || ! -d "$current_db" ]]; then
        printf 'No valid database is currently connected\n' >&2
        return 1
    elif [[ ! -f "$current_db/.metadata" ]]; then
        printf 'Database metadata file is missing: %s\n' "$current_db/.metadata" >&2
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
