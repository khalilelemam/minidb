#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_ROW_CODEC_SH:-}" ]] && return 0
readonly _MINIDB_SRC_ROW_CODEC_SH=1

ROW_CODEC_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$ROW_CODEC_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/typing.sh"
source "$MINIDB_ROOT/lib/validation.sh"

row_require_table_file() {
    local table_name="$1"
    local table_path="$current_db/$table_name"

    if [[ ! -f "$table_path" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi
}

row_split() {
    if (($# != 2)); then
        log_error 'Usage: row_split ROW CELLS_ARRAY'
        return 2
    fi

    local _rs_remaining="$1"
    local _rs_cells_name="$2"

    assert_indexed_array "$_rs_cells_name" 'Row cells must be stored in an indexed array' || return 2

    local -n _rs_cells_ref="$_rs_cells_name"
    _rs_cells_ref=()

    # Consume one delimiter at a time so leading, adjacent, and trailing empty fields stay intact.
    while [[ "$_rs_remaining" == *'|'* ]]; do
        _rs_cells_ref+=("${_rs_remaining%%|*}")
        _rs_remaining="${_rs_remaining#*|}"
    done
    _rs_cells_ref+=("$_rs_remaining")
}

row_join() {
    if (($# != 2)); then
        log_error 'Usage: row_join CELLS_ARRAY OUTPUT_VARIABLE'
        return 2
    fi

    local _rj_cells_name="$1"
    local _rj_output_name="$2"
    local _rj_value _rj_separator='' _rj_serialized_row=''

    assert_indexed_array "$_rj_cells_name" 'Row serialization requires an indexed cells array' || return 2
    validate_var_name "$_rj_output_name" 'Row serialization output' || return 2

    local -n _rj_cells_ref="$_rj_cells_name"
    local -n _rj_output_ref="$_rj_output_name"

    for _rj_value in "${_rj_cells_ref[@]}"; do
        # Rows are pipe-delimited without escaping, so delimiters and line breaks cannot be stored.
        if ! validate_string "$_rj_value"; then
            return 1
        fi
        _rj_serialized_row+="${_rj_separator}${_rj_value}"
        _rj_separator='|'
    done
    _rj_output_ref="$_rj_serialized_row"
}

row_validate_stored() {
    if (($# != 4)); then
        log_error 'Usage: row_validate_stored TABLE_NAME CELLS_ARRAY TYPES_ARRAY ORDER_ARRAY'
        return 2
    fi

    local table_name="$1"
    local cells_name="$2"
    local types_name="$3"
    local order_name="$4"
    local column_index column_name

    assert_indexed_array "$cells_name" 'Stored-row validation requires an indexed cells array' || return 2
    assert_assoc_array "$types_name" 'Stored-row validation requires an associative types map' || return 2
    assert_indexed_array "$order_name" 'Stored-row validation requires an indexed column order' || return 2

    local -n _rvs_cells_ref="$cells_name"
    local -n _rvs_types_ref="$types_name"
    local -n _rvs_order_ref="$order_name"

    if ((${#_rvs_cells_ref[@]} != ${#_rvs_order_ref[@]})); then
        log_error "Malformed row found in table: $table_name"
        return 1
    fi

    for ((column_index = 0; column_index < ${#_rvs_order_ref[@]}; column_index++)); do
        column_name="${_rvs_order_ref[column_index]}"
        if ! validate_type "${_rvs_cells_ref[column_index]}" "${_rvs_types_ref[$column_name]}"; then
            log_error "Invalid stored value in table: $table_name"
            return 1
        fi
    done
}

row_read_all() {
    if (($# != 4)); then
        log_error 'Usage: row_read_all TABLE_NAME TYPES_ARRAY ORDER_ARRAY OUT_CELLS_ARRAY'
        return 2
    fi

    local table_name="$1"
    local types_name="$2"
    local order_name="$3"
    local out_rows_name="$4"
    local stored_row
    local -a row_cells=()

    assert_assoc_array "$types_name" 'Column types must be an associative array' || return 2
    assert_indexed_array "$order_name" 'Column order must be an indexed array' || return 2
    assert_indexed_array "$out_rows_name" 'Rows output must be an indexed array' || return 2
    row_require_table_file "$table_name" || return 1

    local -n _rra_out_ref="$out_rows_name"
    _rra_out_ref=()

    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! row_split "$stored_row" row_cells ||
           ! row_validate_stored "$table_name" row_cells "$types_name" "$order_name"; then
            return 1
        fi
        _rra_out_ref+=("${row_cells[@]}")
    done < "$current_db/$table_name"
}
