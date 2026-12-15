#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_ROW_CODEC_SH:-}" ]] && return 0
readonly _MINIDB_SRC_ROW_CODEC_SH=1

ROW_CODEC_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$ROW_CODEC_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/typing.sh"
source "$MINIDB_ROOT/lib/validation.sh"

_require_table_file() {
    local table_name="$1"
    local table_path="$current_db/$table_name"

    if [[ ! -f "$table_path" ]]; then
        log_error "Table data file is missing: $table_name"
        return 1
    fi
}

_split_row() {
    if (($# != 2)); then
        log_error 'Usage: _split_row ROW CELLS_ARRAY'
        return 2
    fi

    local _sr_remaining="$1"
    local _sr_cells_name="$2"

    assert_indexed_array "$_sr_cells_name" 'Row cells must be stored in an indexed array' || return 2

    local -n _sr_cells_ref="$_sr_cells_name"
    _sr_cells_ref=()

    # Consume one delimiter at a time so leading, adjacent, and trailing empty fields stay intact.
    while [[ "$_sr_remaining" == *'|'* ]]; do
        _sr_cells_ref+=("${_sr_remaining%%|*}")
        _sr_remaining="${_sr_remaining#*|}"
    done
    _sr_cells_ref+=("$_sr_remaining")
}

_join_row() {
    if (($# != 2)); then
        log_error 'Usage: _join_row CELLS_ARRAY OUTPUT_VARIABLE'
        return 2
    fi

    local _jr_cells_name="$1"
    local _jr_output_name="$2"
    local _jr_value _jr_separator='' _jr_serialized_row=''

    assert_indexed_array "$_jr_cells_name" 'Row serialization requires an indexed cells array' || return 2
    validate_var_name "$_jr_output_name" 'Row serialization output' || return 2

    local -n _jr_cells_ref="$_jr_cells_name"
    local -n _jr_output_ref="$_jr_output_name"

    for _jr_value in "${_jr_cells_ref[@]}"; do
        # Rows are pipe-delimited without escaping, so delimiters and line breaks cannot be stored.
        if ! validate_string "$_jr_value"; then
            return 1
        fi
        _jr_serialized_row+="${_jr_separator}${_jr_value}"
        _jr_separator='|'
    done
    _jr_output_ref="$_jr_serialized_row"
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
    local column_index column_name

    assert_indexed_array "$cells_name" 'Stored-row validation requires an indexed cells array' || return 2
    assert_assoc_array "$types_name" 'Stored-row validation requires an associative types map' || return 2
    assert_indexed_array "$order_name" 'Stored-row validation requires an indexed column order' || return 2

    local -n _vsr_cells_ref="$cells_name"
    local -n _vsr_types_ref="$types_name"
    local -n _vsr_order_ref="$order_name"

    if ((${#_vsr_cells_ref[@]} != ${#_vsr_order_ref[@]})); then
        log_error "Malformed row found in table: $table_name"
        return 1
    fi

    for ((column_index = 0; column_index < ${#_vsr_order_ref[@]}; column_index++)); do
        column_name="${_vsr_order_ref[column_index]}"
        if ! validate_type "${_vsr_cells_ref[column_index]}" "${_vsr_types_ref[$column_name]}"; then
            log_error "Invalid stored value in table: $table_name"
            return 1
        fi
    done
}

_read_table_rows() {
    if (($# != 4)); then
        log_error 'Usage: _read_table_rows TABLE_NAME TYPES_ARRAY ORDER_ARRAY OUT_CELLS_ARRAY'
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
    _require_table_file "$table_name" || return 1

    local -n _rtr_out_ref="$out_rows_name"
    _rtr_out_ref=()

    while IFS= read -r stored_row || [[ -n "$stored_row" ]]; do
        if ! _split_row "$stored_row" row_cells ||
           ! _validate_stored_row "$table_name" row_cells "$types_name" "$order_name"; then
            return 1
        fi
        _rtr_out_ref+=("${row_cells[@]}")
    done < "$current_db/$table_name"
}
