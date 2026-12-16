#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_WHERE_SH:-}" ]] && return 0
readonly _MINIDB_SRC_WHERE_SH=1

WHERE_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$WHERE_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/typing.sh"
source "$MINIDB_ROOT/lib/validation.sh"
source "$WHERE_MODULE_DIR/schema.sh"

_where_normalize_int() {
    local val="$1"
    local sign=''

    if [[ "$val" == -* ]]; then
        sign='-'
        val="${val#-}"
    fi
    val="${val#"${val%%[!0]*}"}"
    if [[ -z "$val" ]]; then
        printf '0\n'
    else
        printf '%s%s\n' "$sign" "$val"
    fi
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
        '='|'!='|'<'|'>'|'<='|'>=') ;;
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

where_matches_value() {
    if (($# != 4)); then
        log_error 'Usage: where_matches_value CELL_VALUE OP TARGET_VALUE COLUMN_TYPE'
        return 2
    fi

    local cell="$1"
    local op="$2"
    local target="$3"
    local col_type="$4"
    local norm_cell norm_target
    local LC_ALL=C

    case "$col_type" in
        int)
            norm_cell=$(_where_normalize_int "$cell")
            norm_target=$(_where_normalize_int "$target")
            case "$op" in
                '=')  ((norm_cell == norm_target)) ;;
                '!=') ((norm_cell != norm_target)) ;;
                '<')  ((norm_cell < norm_target)) ;;
                '>')  ((norm_cell > norm_target)) ;;
                '<=') ((norm_cell <= norm_target)) ;;
                '>=') ((norm_cell >= norm_target)) ;;
                *)    return 2 ;;
            esac
            ;;
        decimal)
            awk -v a="$cell" -v b="$target" -v op="$op" '
                BEGIN {
                    if (op == "=")  res = (a == b)
                    else if (op == "!=") res = (a != b)
                    else if (op == "<")  res = (a < b)
                    else if (op == ">")  res = (a > b)
                    else if (op == "<=") res = (a <= b)
                    else if (op == ">=") res = (a >= b)
                    else exit 2
                    exit !res
                }
            '
            ;;
        boolean)
            case "$op" in
                '=')  [[ "${cell,,}" == "${target,,}" ]] ;;
                '!=') [[ "${cell,,}" != "${target,,}" ]] ;;
                *)    return 2 ;;
            esac
            ;;
        string)
            case "$op" in
                '=')  [[ "$cell" == "$target" ]] ;;
                '!=') [[ "$cell" != "$target" ]] ;;
                '<')  [[ "$cell" < "$target" ]] ;;
                '>')  [[ "$cell" > "$target" ]] ;;
                '<=') [[ "$cell" == "$target" || "$cell" < "$target" ]] ;;
                '>=') [[ "$cell" == "$target" || "$cell" > "$target" ]] ;;
                *)    return 2 ;;
            esac
            ;;
        *)
            log_error "Unsupported column type for comparison: $col_type"
            return 2
            ;;
    esac
}
