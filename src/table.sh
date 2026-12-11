#!/usr/bin/env bash

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/logging.sh"
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/typing.sh"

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

    # Arrays are passed by variable name so this operation remains callable without an interactive form.
    local -n column_types_ref="$column_types_name"
    local -n column_order_ref="$column_order_name"

    if ((${#column_order_ref[@]} == 0)); then
        log_error 'A table must have at least one column'
        return 1
    elif ((${#column_order_ref[@]} != ${#column_types_ref[@]})); then
        log_error 'Column order and column types do not match'
        return 1
    fi

    # Keep schema order from the indexed array; associative-array iteration is not an ordering contract.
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

    # Prepare a same-directory replacement so readers never observe partially appended metadata.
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

insert_into_table() {
    if (($# != 2)); then
        log_error 'Usage: insert_into_table TABLE_NAME VALUES_ASSOCIATIVE_ARRAY'
        return 2
    fi

    local table_name="$1"
    local values_name="$2"
    local types_declaration column_name value row table_path
    local primary_key primary_key_index=-1 row_number=0 stored_row
    local -a column_order=() stored_values=() row_cells=()

    if ! _validate_table_name "$table_name" || ! _require_table_storage; then
        return 1
    fi
    if [[ ! "$values_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] ||
       ! types_declaration=$(declare -p "$values_name" 2>/dev/null) ||
       [[ "$types_declaration" != 'declare -A '* ]]; then
        log_error 'Row values must be passed as an associative array variable name'
        return 2
    fi

    # The caller supplies an associative-array variable name; values are never parsed as shell code.
    local -A column_types=()
    local -n values_ref="$values_name"
    if ! get_table_schema "$table_name" column_types column_order primary_key; then
        return 1
    fi

    if ((${#values_ref[@]} != ${#column_order[@]})); then
        log_error 'A value must be provided for every table column, with no extra columns'
        return 1
    fi

    for column_name in "${column_order[@]}"; do
        if [[ ! -v "values_ref[$column_name]" ]]; then
            log_error "Missing value for column: $column_name"
            return 1
        fi

        value="${values_ref[$column_name]}"
        if ! validate_type "$value" "${column_types[$column_name]}"; then
            return 1
        fi

        # Store the key's position in the ordered row so persisted records can be checked without parsing metadata again.
        if [[ "$column_name" == "$primary_key" ]]; then
            primary_key_index="$row_number"
            if [[ -z "$value" ]]; then
                log_error 'Primary-key values cannot be empty'
                return 1
            fi
        fi
        ((row_number += 1))
    done

    table_path="$current_db/$table_name"
    if [[ ! -f "$table_path" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi

    for column_name in "${column_order[@]}"; do
        row_cells+=("${values_ref[$column_name]}")
    done
    if ! _join_row row_cells row; then
        return 1
    fi

    # Check uniqueness against persisted rows before appending the new record.
    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! _split_row "$stored_row" stored_values ||
           ! _validate_stored_row "$table_name" stored_values column_types column_order; then
            return 1
        elif [[ "${stored_values[primary_key_index]}" == "${values_ref[$primary_key]}" ]]; then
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
    local stored_row
    local -a column_order=() row_cells=() rows=()
    local -A column_types=()
    local primary_key

    if ! _validate_table_name "$table_name" || ! _require_table_storage; then
        return 1
    elif ! get_table_schema "$table_name" column_types column_order primary_key; then
        return 1
    elif [[ ! -f "$current_db/$table_name" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi

    # A physical line is one encoded row; expand it into cells before calling the table formatter.
    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! _split_row "$stored_row" row_cells ||
           ! _validate_stored_row "$table_name" row_cells column_types column_order; then
            return 1
        fi
        rows+=("${row_cells[@]}")
    done < "$current_db/$table_name"

    if ((${#rows[@]} == 0)); then
        log_info "No rows found in table: $table_name"
        return 0
    fi

    print_table column_order rows
}

describe_table() {
    local table_name="${1-}"
    local column_name key_label
    local -a column_order=() rows=()
    local -A column_types=()
    local primary_key
    local -a headers=("Column" "Type" "Constraint")

    if ! get_table_schema "$table_name" column_types column_order primary_key; then
        return 1
    fi

    for column_name in "${column_order[@]}"; do
        key_label='-'
        [[ "$column_name" == "$primary_key" ]] && key_label='PRIMARY KEY'
        rows+=("$column_name" "${column_types[$column_name]}" "$key_label")
    done

    log_info "Schema for table: $table_name"
    print_table headers rows
}

delete_from_table() {
    if (($# != 2)); then
        log_error 'Usage: delete_from_table TABLE_NAME PRIMARY_KEY_VALUE'
        return 2
    fi

    local table_name="$1"
    local key_value="$2"
    local primary_key column_name key_type primary_key_index=-1 column_index
    local table_path temp_file stored_row row_key match_count=0
    local -a column_order=() row_cells=()
    local -A column_types=()

    if ! get_table_schema "$table_name" column_types column_order primary_key; then
        return 1
    fi

    for ((column_index = 0; column_index < ${#column_order[@]}; column_index++)); do
        column_name="${column_order[column_index]}"
        if [[ "$column_name" == "$primary_key" ]]; then
            primary_key_index="$column_index"
            key_type="${column_types[$column_name]}"
            break
        fi
    done
    if ((primary_key_index < 0)); then
        log_error "Primary key is missing from schema for table: $table_name"
        return 1
    fi

    if [[ -z "$key_value" ]] || ! validate_type "$key_value" "$key_type"; then
        log_error 'A valid, non-empty primary-key value is required'
        return 1
    fi

    table_path="$current_db/$table_name"
    if [[ ! -f "$table_path" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi
    if ! temp_file=$(mktemp "$current_db/.delete.XXXXXX"); then
        log_error "Failed to prepare deletion for table: $table_name"
        return 1
    fi

    # Write retained records elsewhere first so a validation or write error leaves the original table intact.
    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! _split_row "$stored_row" row_cells ||
           ! _validate_stored_row "$table_name" row_cells column_types column_order; then
            rm -f -- "$temp_file"
            return 1
        fi

        row_key="${row_cells[primary_key_index]}"
        if [[ "$row_key" == "$key_value" ]]; then
            ((match_count += 1))
            if ((match_count > 1)); then
                rm -f -- "$temp_file"
                log_error "Duplicate primary keys found in table: $table_name"
                return 1
            fi
            continue
        fi

        if ! _join_row row_cells stored_row || ! printf '%s\n' "$stored_row" >> "$temp_file"; then
            rm -f -- "$temp_file"
            log_error "Failed to prepare deletion for table: $table_name"
            return 1
        fi
    done < "$table_path"

    if ((match_count == 0)); then
        rm -f -- "$temp_file"
        log_warn "No row found with that primary key in table: $table_name"
        return 1
    fi

    # Replace the table only after every retained row has been validated and written.
    if ! mv -f -- "$temp_file" "$table_path"; then
        rm -f -- "$temp_file"
        log_error "Failed to save deletion for table: $table_name"
        return 1
    fi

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
    local changes_declaration primary_key column_name key_type primary_key_index=-1 column_index
    local table_path temp_file stored_row row_key updated_key seen_key match_count=0
    local -a column_order=() row_cells=() seen_keys=()
    local -A column_types=()

    if ! get_table_schema "$table_name" column_types column_order primary_key; then
        return 1
    fi

    if [[ ! "$changes_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] ||
       ! changes_declaration=$(declare -p "$changes_name" 2>/dev/null) ||
       [[ "$changes_declaration" != 'declare -A '* ]]; then
        log_error 'Updates must be passed as an associative array variable name'
        return 2
    fi
    local -n changes_ref="$changes_name"
    if ((${#changes_ref[@]} == 0)); then
        log_error 'At least one column value must be provided for update'
        return 1
    fi

    for ((column_index = 0; column_index < ${#column_order[@]}; column_index++)); do
        column_name="${column_order[column_index]}"
        if [[ "$column_name" == "$primary_key" ]]; then
            primary_key_index="$column_index"
            key_type="${column_types[$column_name]}"
            break
        fi
    done
    if ((primary_key_index < 0)); then
        log_error "Primary key is missing from schema for table: $table_name"
        return 1
    fi

    if [[ -z "$key_value" ]] || ! validate_type "$key_value" "$key_type"; then
        log_error 'A valid, non-empty primary-key value is required'
        return 1
    fi

    # Validate every requested change before creating a replacement file.
    for column_name in "${!changes_ref[@]}"; do
        if ! _validate_column_name "$column_name"; then
            return 1
        elif [[ ! -v "column_types[$column_name]" ]]; then
            log_error "Column not found in table: $column_name"
            return 1
        elif ! validate_type "${changes_ref[$column_name]}" "${column_types[$column_name]}"; then
            return 1
        fi
    done

    table_path="$current_db/$table_name"
    if [[ ! -f "$table_path" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi
    if ! temp_file=$(mktemp "$current_db/.update.XXXXXX"); then
        log_error "Failed to prepare update for table: $table_name"
        return 1
    fi

    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! _split_row "$stored_row" row_cells ||
           ! _validate_stored_row "$table_name" row_cells column_types column_order; then
            rm -f -- "$temp_file"
            return 1
        fi

        row_key="${row_cells[primary_key_index]}"
        if [[ "$row_key" == "$key_value" ]]; then
            ((match_count += 1))
            if ((match_count > 1)); then
                rm -f -- "$temp_file"
                log_error "Duplicate primary keys found in table: $table_name"
                return 1
            fi
            for column_name in "${!changes_ref[@]}"; do
                for ((column_index = 0; column_index < ${#column_order[@]}; column_index++)); do
                    if [[ "${column_order[column_index]}" == "$column_name" ]]; then
                        row_cells[column_index]="${changes_ref[$column_name]}"
                        break
                    fi
                done
            done
        fi

        updated_key="${row_cells[primary_key_index]}"
        if [[ -z "$updated_key" ]]; then
            rm -f -- "$temp_file"
            log_error 'Primary-key values cannot be empty'
            return 1
        fi
        # A list preserves exact string-key comparison without treating user values as array subscripts.
        for seen_key in "${seen_keys[@]}"; do
            if [[ "$seen_key" == "$updated_key" ]]; then
                rm -f -- "$temp_file"
                log_error "Duplicate primary-key value for column: $primary_key"
                return 1
            fi
        done
        seen_keys+=("$updated_key")

        if ! _join_row row_cells stored_row || ! printf '%s\n' "$stored_row" >> "$temp_file"; then
            rm -f -- "$temp_file"
            log_error "Failed to prepare update for table: $table_name"
            return 1
        fi
    done < "$table_path"

    if ((match_count == 0)); then
        rm -f -- "$temp_file"
        log_warn "No row found with that primary key in table: $table_name"
        return 1
    fi

    # Swapping a fully validated replacement avoids leaving a partially rewritten table.
    if ! mv -f -- "$temp_file" "$table_path"; then
        rm -f -- "$temp_file"
        log_error "Failed to save update for table: $table_name"
        return 1
    fi

    log_success "Updated one row in table: $table_name"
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

    # Build the replacement separately; the original schema remains intact until it is complete.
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

    # Keep the data recoverable until the replacement metadata is installed.
    if ! mv -- "$table_path" "$backup_table"; then
        rm -f -- "$metadata_tmp"
        rmdir -- "$backup_dir"
        log_error "Failed to move table data for removal: $table_name"
        return 1
    fi

    # If installing the schema fails, restore the data file before reporting failure.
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

get_table_schema() {
    if (($# != 4)); then
        log_error 'Usage: get_table_schema TABLE_NAME TYPES_ARRAY ORDER_ARRAY PRIMARY_KEY_VARIABLE'
        return 2
    fi

    local table_name="$1"
    local types_name="$2"
    local order_name="$3"
    local primary_key_name="$4"
    local types_declaration order_declaration schema_line schema_columns
    local schema_primary_key column_definition column_name column_type
    local -A seen_columns=()
    local -a schema_definitions=()

    if ! _validate_table_name "$table_name" || ! _require_table_storage; then
        return 1
    elif ! _table_exists "$table_name"; then
        log_warn "Table does not exist: $table_name"
        return 1
    fi

    if [[ ! "$types_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ||
          ! "$order_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ||
          ! "$primary_key_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        log_error 'Schema outputs must be valid Bash variable names'
        return 2
    fi

    if ! types_declaration=$(declare -p "$types_name" 2>/dev/null) ||
       [[ "$types_declaration" != 'declare -A '* ]] ||
       ! order_declaration=$(declare -p "$order_name" 2>/dev/null) ||
       [[ "$order_declaration" != 'declare -a '* ]]; then
        log_error 'Schema outputs must be an associative array and indexed array'
        return 2
    fi

    # Output arrays are populated by nameref, preserving the structured schema for non-CLI callers.
    local -n types_ref="$types_name"
    local -n order_ref="$order_name"
    local -n primary_key_ref="$primary_key_name"

    # Parse one canonical metadata row into real Bash arrays instead of flattening arrays into text.
    schema_line=$(awk -v table_name="$table_name" -F '(' \
        '$1 == table_name { print; exit }' "$current_db/.metadata") || {
        log_error "Failed to read schema for table: $table_name"
        return 1
    }

    if [[ ! "$schema_line" =~ ^([a-zA-Z_][a-zA-Z0-9_]*)\(([^()]*)\)PK\[([a-zA-Z_][a-zA-Z0-9_]*)\]\;$ ]]; then
        log_error "Malformed schema metadata for table: $table_name"
        return 1
    fi
    schema_columns="${BASH_REMATCH[2]}"
    schema_primary_key="${BASH_REMATCH[3]}"

    types_ref=()
    order_ref=()
    IFS=',' read -r -a schema_definitions <<< "$schema_columns"
    for column_definition in "${schema_definitions[@]}"; do
        if [[ ! "$column_definition" =~ ^([a-zA-Z_][a-zA-Z0-9_]*):(int|decimal|string|boolean)$ ]]; then
            log_error "Malformed column definition in table: $table_name"
            return 1
        fi

        column_name="${BASH_REMATCH[1]}"
        column_type="${BASH_REMATCH[2]}"
        if [[ -v "seen_columns[$column_name]" ]]; then
            log_error "Duplicate column in schema for table: $table_name"
            return 1
        fi

        types_ref["$column_name"]="$column_type"
        order_ref+=("$column_name")
        seen_columns["$column_name"]=1
    done

    if [[ ! -v "seen_columns[$schema_primary_key]" ]]; then
        log_error "Primary key is not a column in table: $table_name"
        return 1
    fi
    primary_key_ref="$schema_primary_key"
}

_split_row() {
    if (($# != 2)); then
        log_error 'Usage: _split_row ROW CELLS_ARRAY'
        return 2
    fi

    local remaining="$1"
    local cells_name="$2"
    local cells_declaration

    if [[ ! "$cells_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] ||
       ! cells_declaration=$(declare -p "$cells_name" 2>/dev/null) ||
       [[ "$cells_declaration" != 'declare -a '* ]]; then
        log_error 'Row cells must be stored in an indexed array'
        return 2
    fi

    local -n cells_ref="$cells_name"
    cells_ref=()

    # This preserves empty fields at the start, between delimiters, and at the end.
    while [[ "$remaining" == *'|'* ]]; do
        cells_ref+=("${remaining%%|*}")
        remaining="${remaining#*|}"
    done
    cells_ref+=("$remaining")
}


_validate_stored_row() {
    if (($# != 4)); then
        log_error 'Usage: _validate_stored_row TABLE_NAME CELLS_ARRAY TYPES_ARRAY ORDER_ARRAY'
        return 2
    fi

    local table_name="$1"
    local cells_name="$2"
    local types_name="$3"
    local order_name="$4"
    local cells_declaration types_declaration order_declaration column_index column_name

    if ! cells_declaration=$(declare -p "$cells_name" 2>/dev/null) ||
       [[ "$cells_declaration" != 'declare -a '* ]] ||
       ! types_declaration=$(declare -p "$types_name" 2>/dev/null) ||
       [[ "$types_declaration" != 'declare -A '* ]] ||
       ! order_declaration=$(declare -p "$order_name" 2>/dev/null) ||
       [[ "$order_declaration" != 'declare -a '* ]]; then
        log_error 'Stored-row validation requires an indexed cells array, associative types map, and indexed column order'
        return 2
    fi

    local -n cells_ref="$cells_name"
    local -n types_ref="$types_name"
    local -n order_ref="$order_name"

    if ((${#cells_ref[@]} != ${#order_ref[@]})); then
        log_error "Malformed row found in table: $table_name"
        return 1
    fi
    # Validate persisted data before any operation displays or rewrites it.
    for ((column_index = 0; column_index < ${#order_ref[@]}; column_index++)); do
        column_name="${order_ref[column_index]}"
        if ! validate_type "${cells_ref[column_index]}" "${types_ref[$column_name]}"; then
            log_error "Invalid stored value in table: $table_name"
            return 1
        fi
    done
}

_join_row() {
    if (($# != 2)); then
        log_error 'Usage: _join_row CELLS_ARRAY OUTPUT_VARIABLE'
        return 2
    fi

    local cells_name="$1"
    local output_name="$2"
    local cells_declaration value separator='' serialized_row=''

    if [[ ! "$output_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]] ||
       ! cells_declaration=$(declare -p "$cells_name" 2>/dev/null) ||
       [[ "$cells_declaration" != 'declare -a '* ]]; then
        log_error 'Row serialization requires an indexed cells array and valid output variable name'
        return 2
    fi

    local -n cells_ref="$cells_name"
    local -n output_ref="$output_name"
    for value in "${cells_ref[@]}"; do
        # The file format has no escaping, so these characters cannot be stored unambiguously.
        if [[ "$value" == *'|'* || "$value" == *$'\t'* ||
              "$value" == *$'\r'* || "$value" == *$'\n'* ]]; then
            log_error 'A row value contains a reserved delimiter or line break'
            return 1
        fi
        serialized_row+="${separator}${value}"
        separator='|'
    done
    output_ref="$serialized_row"
}
