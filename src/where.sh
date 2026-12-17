#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_WHERE_SH:-}" ]] && return 0
readonly _MINIDB_SRC_WHERE_SH=1

WHERE_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$WHERE_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/typing.sh"
source "$MINIDB_ROOT/lib/validation.sh"
source "$WHERE_MODULE_DIR/schema.sh"

# Convert a value to its canonical comparison form without spawning subprocesses.
# Returns 0 on success, 1 for an invalid value/type, and 2 for a usage error.
where_canonicalize_value() {
    if (($# != 3)); then
        log_error 'Usage: where_canonicalize_value VALUE COLUMN_TYPE OUTPUT_VARIABLE'
        return 2
    fi

    local _wcv_val="$1"
    local _wcv_type="$2"
    local _wcv_out_name="$3"
    local _wcv_sign='' _wcv_int _wcv_frac

    validate_var_name "$_wcv_out_name" 'Canonical value output' || return 2
    local -n _wcv_out_ref="$_wcv_out_name"

    case "$_wcv_type" in
        int)
            if [[ ! "$_wcv_val" =~ ^-?[0-9]+$ ]]; then
                return 1
            fi

            if [[ "$_wcv_val" == -* ]]; then
                _wcv_sign='-'
                _wcv_val="${_wcv_val#-}"
            fi
            _wcv_val="${_wcv_val#"${_wcv_val%%[!0]*}"}"
            if [[ -z "$_wcv_val" ]]; then
                _wcv_out_ref='0'
            else
                _wcv_out_ref="${_wcv_sign}${_wcv_val}"
            fi
            ;;
        decimal)
            if [[ ! "$_wcv_val" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
                return 1
            fi

            if [[ "$_wcv_val" == -* ]]; then
                _wcv_sign='-'
                _wcv_val="${_wcv_val#-}"
            fi

            _wcv_int="${_wcv_val%%.*}"
            _wcv_frac=''
            if [[ "$_wcv_val" == *.* ]]; then
                _wcv_frac="${_wcv_val#*.}"
            fi

            _wcv_int="${_wcv_int#"${_wcv_int%%[!0]*}"}"
            [[ -z "$_wcv_int" ]] && _wcv_int='0'

            # Trailing fractional zeros do not change the numeric value.
            if [[ -n "$_wcv_frac" ]]; then
                _wcv_frac="${_wcv_frac%"${_wcv_frac##*[!0]}"}"
            fi

            if [[ "$_wcv_int" == '0' && -z "$_wcv_frac" ]]; then
                _wcv_out_ref='0'
            else
                _wcv_out_ref="${_wcv_sign}${_wcv_int}"
                [[ -n "$_wcv_frac" ]] && _wcv_out_ref+=".${_wcv_frac}"
            fi
            ;;
        boolean)
            case "$_wcv_val" in
                true | false | TRUE | FALSE)
                    _wcv_out_ref="${_wcv_val,,}"
                    ;;
                *)
                    return 1
                    ;;
            esac
            ;;
        string)
            _wcv_out_ref="$_wcv_val"
            ;;
        *)
            return 1
            ;;
    esac

    return 0
}

# Compare canonical integer strings by sign, length, and digits. Never uses
# fixed-width arithmetic, so arbitrarily large values compare correctly.
_where_compare_integer_values() {
    local _wciv_a="$1"
    local _wciv_b="$2"
    local _wciv_out_name="$3"
    local _wciv_a_neg=0 _wciv_b_neg=0 _wciv_a_abs _wciv_b_abs _wciv_cmp
    local LC_ALL=C

    local -n _wciv_out_ref="$_wciv_out_name"

    if [[ "$_wciv_a" == -* ]]; then
        _wciv_a_neg=1
        _wciv_a_abs="${_wciv_a#-}"
    else
        _wciv_a_abs="$_wciv_a"
    fi

    if [[ "$_wciv_b" == -* ]]; then
        _wciv_b_neg=1
        _wciv_b_abs="${_wciv_b#-}"
    else
        _wciv_b_abs="$_wciv_b"
    fi

    if ((_wciv_a_neg != _wciv_b_neg)); then
        if ((_wciv_a_neg)); then
            _wciv_out_ref=-1
        else
            _wciv_out_ref=1
        fi
        return 0
    fi

    if ((${#_wciv_a_abs} < ${#_wciv_b_abs})); then
        _wciv_cmp=-1
    elif ((${#_wciv_a_abs} > ${#_wciv_b_abs})); then
        _wciv_cmp=1
    elif [[ "$_wciv_a_abs" == "$_wciv_b_abs" ]]; then
        _wciv_cmp=0
    elif [[ "$_wciv_a_abs" < "$_wciv_b_abs" ]]; then
        _wciv_cmp=-1
    else
        _wciv_cmp=1
    fi

    if ((_wciv_a_neg)); then
        _wciv_cmp=$((-_wciv_cmp))
    fi
    _wciv_out_ref=$_wciv_cmp
}

# Compare canonical decimal strings exactly. Fractional parts are compared
# lexicographically after trailing zeros are stripped, which preserves order.
_where_compare_decimal_values() {
    local _wcdv_a="$1"
    local _wcdv_b="$2"
    local _wcdv_out_name="$3"
    local _wcdv_a_neg=0 _wcdv_b_neg=0
    local _wcdv_a_int _wcdv_a_frac _wcdv_b_int _wcdv_b_frac _wcdv_cmp
    local LC_ALL=C

    local -n _wcdv_out_ref="$_wcdv_out_name"

    if [[ "$_wcdv_a" == -* ]]; then
        _wcdv_a_neg=1
        _wcdv_a="${_wcdv_a#-}"
    fi
    if [[ "$_wcdv_b" == -* ]]; then
        _wcdv_b_neg=1
        _wcdv_b="${_wcdv_b#-}"
    fi

    _wcdv_a_int="${_wcdv_a%%.*}"
    _wcdv_a_frac=''
    [[ "$_wcdv_a" == *.* ]] && _wcdv_a_frac="${_wcdv_a#*.}"

    _wcdv_b_int="${_wcdv_b%%.*}"
    _wcdv_b_frac=''
    [[ "$_wcdv_b" == *.* ]] && _wcdv_b_frac="${_wcdv_b#*.}"

    if ((_wcdv_a_neg != _wcdv_b_neg)); then
        if ((_wcdv_a_neg)); then
            _wcdv_out_ref=-1
        else
            _wcdv_out_ref=1
        fi
        return 0
    fi

    if ((${#_wcdv_a_int} < ${#_wcdv_b_int})); then
        _wcdv_cmp=-1
    elif ((${#_wcdv_a_int} > ${#_wcdv_b_int})); then
        _wcdv_cmp=1
    elif [[ "$_wcdv_a_int" < "$_wcdv_b_int" ]]; then
        _wcdv_cmp=-1
    elif [[ "$_wcdv_a_int" > "$_wcdv_b_int" ]]; then
        _wcdv_cmp=1
    elif [[ "$_wcdv_a_frac" == "$_wcdv_b_frac" ]]; then
        _wcdv_cmp=0
    elif [[ "$_wcdv_a_frac" < "$_wcdv_b_frac" ]]; then
        _wcdv_cmp=-1
    else
        _wcdv_cmp=1
    fi

    if ((_wcdv_a_neg)); then
        _wcdv_cmp=$((-_wcdv_cmp))
    fi
    _wcdv_out_ref=$_wcdv_cmp
}

# Compare two canonical values of the same type. Sets OUTPUT_VARIABLE to -1, 0, or 1.
_where_compare_canonical_values() {
    if (($# != 4)); then
        log_error 'Usage: _where_compare_canonical_values COLUMN_TYPE LEFT_VALUE RIGHT_VALUE OUTPUT_VARIABLE'
        return 2
    fi

    local _wccv_type="$1"
    local _wccv_left="$2"
    local _wccv_right="$3"
    local _wccv_out_name="$4"
    local _wccv_cmp=0
    local LC_ALL=C

    validate_var_name "$_wccv_out_name" 'Comparison output' || return 2
    local -n _wccv_out_ref="$_wccv_out_name"

    case "$_wccv_type" in
        int)
            _where_compare_integer_values "$_wccv_left" "$_wccv_right" _wccv_cmp || return 1
            ;;
        decimal)
            _where_compare_decimal_values "$_wccv_left" "$_wccv_right" _wccv_cmp || return 1
            ;;
        boolean | string)
            if [[ "$_wccv_left" == "$_wccv_right" ]]; then
                _wccv_cmp=0
            elif [[ "$_wccv_left" < "$_wccv_right" ]]; then
                _wccv_cmp=-1
            else
                _wccv_cmp=1
            fi
            ;;
        *)
            return 1
            ;;
    esac

    _wccv_out_ref=$_wccv_cmp
}

where_validate_clause() {
    if (($# != 5)); then
        log_error 'Usage: where_validate_clause TABLE_NAME COLUMN_NAME OP VALUE TYPES_ARRAY'
        return 2
    fi

    local table_name="$1"
    local where_col="$2"
    local where_op="$3"
    local where_val="$4"
    local types_name="$5"
    local col_type

    assert_assoc_array "$types_name" 'Column types must be an associative array' || return 2
    local -n _wvc_types_ref="$types_name"

    schema_validate_column_name "$where_col" || return 1
    if [[ ! -v "_wvc_types_ref[$where_col]" ]]; then
        log_error "Column '$where_col' not found in table: $table_name"
        return 1
    fi

    case "$where_op" in
        '=' | '!=' | '<' | '>' | '<=' | '>=') ;;
        *)
            log_error "Unsupported WHERE operator: $where_op. Expected one of: =, !=, <, >, <=, >="
            return 1
            ;;
    esac

    col_type="${_wvc_types_ref[$where_col]}"
    if [[ "$col_type" == 'boolean' && "$where_op" != '=' && "$where_op" != '!=' ]]; then
        log_error "Ordering operator '$where_op' is not supported for boolean column: $where_col"
        return 1
    fi

    validate_type "$where_val" "$col_type" || return 1
}

# Evaluate a WHERE comparison.
# Returns 0 for a match, 1 for a non-match, and 2 when evaluation fails.
where_matches_value() {
    if (($# != 4)); then
        log_error 'Usage: where_matches_value CELL_VALUE OP TARGET_VALUE COLUMN_TYPE'
        return 2
    fi

    local cell="$1"
    local op="$2"
    local target="$3"
    local col_type="$4"
    local cell_canonical target_canonical comparison
    local LC_ALL=C

    case "$op" in
        '=' | '!=' | '<' | '>' | '<=' | '>=') ;;
        *)
            log_error "Unsupported WHERE operator: $op"
            return 2
            ;;
    esac

    if [[ "$col_type" == 'boolean' && "$op" != '=' && "$op" != '!=' ]]; then
        log_error "Ordering operator '$op' is not supported for boolean values"
        return 2
    fi

    if ! where_canonicalize_value "$cell" "$col_type" cell_canonical; then
        log_error "Invalid stored value for $col_type comparison: $cell"
        return 2
    fi
    if ! where_canonicalize_value "$target" "$col_type" target_canonical; then
        log_error "Invalid target value for $col_type comparison: $target"
        return 2
    fi
    if ! _where_compare_canonical_values "$col_type" "$cell_canonical" "$target_canonical" comparison; then
        log_error "Unsupported column type for comparison: $col_type"
        return 2
    fi

    case "$op" in
        '=') [[ "$comparison" -eq 0 ]] ;;
        '!=') [[ "$comparison" -ne 0 ]] ;;
        '<') [[ "$comparison" -lt 0 ]] ;;
        '>') [[ "$comparison" -gt 0 ]] ;;
        '<=') [[ "$comparison" -le 0 ]] ;;
        '>=') [[ "$comparison" -ge 0 ]] ;;
        *) return 2 ;;
    esac
}
