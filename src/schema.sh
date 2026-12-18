#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_SCHEMA_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SCHEMA_SH=1

SCHEMA_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SCHEMA_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/ui.sh"
source "$MINIDB_ROOT/lib/validation.sh"

schema_validate_table_name() {
    validate_identifier "${1-}" "Table"
}

schema_validate_new_table_name() {
    validate_new_identifier "${1-}" "Table"
}

schema_validate_column_name() {
    validate_identifier "${1-}" "Column"
}

schema_validate_new_column_name() {
    validate_new_identifier "${1-}" "Column"
}

schema_validate_column() {
    local column_name="${1-}"
    local column_type="${2-}"

    schema_validate_new_column_name "$column_name" || return 1
    validate_supported_type "$column_type" "$column_name"
}

_validate_primary_key() {
    local primary_key="${1-}"
    local columns_name="${2-}"
    local column_name

    assert_indexed_array "$columns_name" 'Column order must be stored in an indexed array' || return 2
    local -n _pk_columns_ref="$columns_name"

    if [[ -z "$primary_key" ]]; then
        log_error 'Primary key cannot be empty'
        return 1
    fi

    for column_name in "${_pk_columns_ref[@]}"; do
        [[ "$column_name" == "$primary_key" ]] && return 0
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
}

_table_exists() {
    local table_name="${1-}"

    awk -v table_name="$table_name" -F '(' \
        '$1 == table_name { found = 1; exit } END { exit !found }' \
        "$current_db/.metadata"
}

schema_get_primary_key_index() {
    if (($# != 3)); then
        log_error 'Usage: schema_get_primary_key_index PRIMARY_KEY ORDER_ARRAY OUT_INDEX_VAR'
        return 2
    fi

    local primary_key="$1"
    local order_name="$2"
    local out_index_name="$3"
    local i

    assert_indexed_array "$order_name" 'Column order must be stored in an indexed array' || return 2
    validate_var_name "$out_index_name" 'Output index' || return 2

    local -n _sgpk_order_ref="$order_name"
    local -n _sgpk_out_ref="$out_index_name"

    for ((i = 0; i < ${#_sgpk_order_ref[@]}; i++)); do
        if [[ "${_sgpk_order_ref[i]}" == "$primary_key" ]]; then
            _sgpk_out_ref="$i"
            return 0
        fi
    done

    log_error "Primary key is missing from schema: $primary_key"
    return 1
}

schema_build_column_indices() {
    if (($# != 2)); then
        log_error 'Usage: schema_build_column_indices ORDER_ARRAY OUT_ASSOC_ARRAY'
        return 2
    fi

    local order_name="$1"
    local out_map_name="$2"
    local i

    assert_indexed_array "$order_name" 'Column order must be stored in an indexed array' || return 2
    assert_assoc_array "$out_map_name" 'Column indices output must be an associative array' || return 2

    local -n _sbci_order_ref="$order_name"
    local -n _sbci_map_ref="$out_map_name"

    _sbci_map_ref=()
    for ((i = 0; i < ${#_sbci_order_ref[@]}; i++)); do
        _sbci_map_ref["${_sbci_order_ref[i]}"]="$i"
    done
}

schema_resolve_projection() {
    if (($# != 5)); then
        log_error 'Usage: schema_resolve_projection TABLE_NAME ORDER_ARRAY SELECTED_COLS OUT_HEADERS OUT_INDICES'
        return 2
    fi

    local _srp_table_name="$1"
    local _srp_order_name="$2"
    local _srp_selected_name="$3"
    local _srp_headers_name="$4"
    local _srp_indices_name="$5"
    local _srp_col _srp_i
    local -A _srp_col_map=()

    assert_indexed_array "$_srp_order_name" 'Column order must be an indexed array' || return 2
    assert_indexed_array "$_srp_selected_name" 'Selected columns must be an indexed array' || return 2
    assert_indexed_array "$_srp_headers_name" 'Output headers must be an indexed array' || return 2
    assert_indexed_array "$_srp_indices_name" 'Output indices must be an indexed array' || return 2

    local -n _srp_order_ref="$_srp_order_name"
    local -n _srp_selected_ref="$_srp_selected_name"
    local -n _srp_headers_ref="$_srp_headers_name"
    local -n _srp_indices_ref="$_srp_indices_name"

    schema_build_column_indices "$_srp_order_name" _srp_col_map || return 2
    _srp_headers_ref=()
    _srp_indices_ref=()

    if ((${#_srp_selected_ref[@]} == 0)); then
        for ((_srp_i = 0; _srp_i < ${#_srp_order_ref[@]}; _srp_i++)); do
            _srp_headers_ref+=("${_srp_order_ref[_srp_i]}")
            _srp_indices_ref+=("$_srp_i")
        done
        return 0
    fi

    for _srp_col in "${_srp_selected_ref[@]}"; do
        schema_validate_column_name "$_srp_col" || return 1
        if [[ ! -v "_srp_col_map[$_srp_col]" ]]; then
            log_error "Column '$_srp_col' not found in table: $_srp_table_name"
            return 1
        fi
        _srp_headers_ref+=("$_srp_col")
        _srp_indices_ref+=("${_srp_col_map[$_srp_col]}")
    done
}

list_tables() {
    _require_table_storage || return 1

    awk -F '(' 'NF > 1 && $1 ~ /^[a-zA-Z_][a-zA-Z0-9_]*$/ { print $1 }' \
        "$current_db/.metadata"
}

print_tables() {
    _require_table_storage || return 1

    local table_list
    table_list=$(list_tables) || return 1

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

get_table_schema() {
    if (($# != 4)); then
        log_error 'Usage: get_table_schema TABLE_NAME TYPES_ARRAY ORDER_ARRAY PRIMARY_KEY_VARIABLE'
        return 2
    fi

    local table_name="$1"
    local types_name="$2"
    local order_name="$3"
    local primary_key_name="$4"
    local schema_line schema_columns schema_primary_key
    local column_definition column_name column_type
    local -A seen_columns=()
    local -a schema_definitions=()

    if ! schema_validate_table_name "$table_name" || ! _require_table_storage; then
        return 1
    elif ! _table_exists "$table_name"; then
        log_warn "Table does not exist: $table_name"
        return 1
    fi

    assert_assoc_array "$types_name" 'Schema outputs must be an associative array and indexed array' || return 2
    assert_indexed_array "$order_name" 'Schema outputs must be an associative array and indexed array' || return 2
    validate_var_name "$primary_key_name" 'Schema primary key output' || return 2

    local -n _gts_types_ref="$types_name"
    local -n _gts_order_ref="$order_name"
    local -n _gts_pk_ref="$primary_key_name"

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

    _gts_types_ref=()
    _gts_order_ref=()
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

        _gts_types_ref["$column_name"]="$column_type"
        _gts_order_ref+=("$column_name")
        seen_columns["$column_name"]=1
    done

    if [[ ! -v "seen_columns[$schema_primary_key]" ]]; then
        log_error "Primary key is not a column in table: $table_name"
        return 1
    fi
    _gts_pk_ref="$schema_primary_key"
}

describe_table() {
    local table_name="${1-}"
    local column_name key_label primary_key
    local -a column_order=() rows=()
    local -A column_types=()
    # passed by name to print_table
    # shellcheck disable=SC2034
    local -a headers=("Column" "Type" "Constraint")

    get_table_schema "$table_name" column_types column_order primary_key || return 1

    for column_name in "${column_order[@]}"; do
        key_label='-'
        [[ "$column_name" == "$primary_key" ]] && key_label='PRIMARY KEY'
        rows+=("$column_name" "${column_types[$column_name]}" "$key_label")
    done

    log_info "Schema for table: $table_name"
    print_table headers rows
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
    local -A seen_columns=()

    if ! schema_validate_new_table_name "$table_name"; then
        return 1
    elif ! _require_table_storage; then
        return 1
    elif _table_exists "$table_name"; then
        log_warn "Table already exists: $table_name"
        return 1
    fi

    assert_assoc_array "$column_types_name" 'Column types must be stored in an associative array' || return 2
    assert_indexed_array "$column_order_name" 'Column order must be stored in an indexed array' || return 2

    local -n _ct_types_ref="$column_types_name"
    local -n _ct_order_ref="$column_order_name"

    if ((${#_ct_order_ref[@]} == 0)); then
        log_error 'A table must have at least one column'
        return 1
    elif ((${#_ct_order_ref[@]} != ${#_ct_types_ref[@]})); then
        log_error 'Column order and column types do not match'
        return 1
    fi

    for column_name in "${_ct_order_ref[@]}"; do
        if ! schema_validate_column_name "$column_name"; then
            return 1
        elif [[ -v "seen_columns[$column_name]" ]]; then
            log_error "Column appears more than once: $column_name"
            return 1
        elif [[ ! -v "_ct_types_ref[$column_name]" ]]; then
            log_error "Column type is missing for: $column_name"
            return 1
        fi

        column_type="${_ct_types_ref[$column_name]}"
        schema_validate_column "$column_name" "$column_type" || return 1
        seen_columns["$column_name"]=1
    done

    _validate_primary_key "$primary_key" "$column_order_name" || return 1

    metadata_entry="$table_name("
    for column_name in "${_ct_order_ref[@]}"; do
        column_type="${_ct_types_ref[$column_name]}"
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

drop_table() {
    local table_name="${1-}"
    local metadata_tmp backup_dir backup_table table_path

    if ! schema_validate_table_name "$table_name"; then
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
