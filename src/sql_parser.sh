#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_SQL_PARSER_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SQL_PARSER_SH=1

SQL_PARSER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SQL_PARSER_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/validation.sh"

# Parser helpers operate on the token stream established by sql_execute:
#   _sql_tokens : indexed array of token values
#   _sql_kinds  : indexed array of token kinds (WORD|NUMBER|STRING|OP|PUNCT)
#   _sql_count  : number of active tokens
# Bash dynamic scoping exposes these caller-local variables to parser helpers.

_sql_parse_is_keyword() {
    local _spik_idx="$1"
    local _spik_keyword="$2"

    ((_spik_idx < _sql_count)) &&
        [[ "${_sql_kinds[_spik_idx]}" == 'WORD' && "${_sql_tokens[_spik_idx]^^}" == "$_spik_keyword" ]]
}

_sql_parse_expect_keyword() {
    local _spek_idx="$1"
    local _spek_keyword="$2"

    if ! _sql_parse_is_keyword "$_spek_idx" "$_spek_keyword"; then
        if ((_spek_idx < _sql_count)); then
            log_error "Expected SQL keyword '$_spek_keyword' near '${_sql_tokens[_spek_idx]}'"
        else
            log_error "Expected SQL keyword '$_spek_keyword' at end of statement"
        fi
        return 1
    fi
}

_sql_parse_expect_punct() {
    local _sepu_idx="$1"
    local _sepu_punct="$2"

    if ((_sepu_idx >= _sql_count)) ||
       [[ "${_sql_kinds[_sepu_idx]}" != 'PUNCT' || "${_sql_tokens[_sepu_idx]}" != "$_sepu_punct" ]]; then
        if ((_sepu_idx < _sql_count)); then
            log_error "Expected '$_sepu_punct' near '${_sql_tokens[_sepu_idx]}'"
        else
            log_error "Expected '$_sepu_punct' at end of statement"
        fi
        return 1
    fi
}

_sql_parse_is_reserved_keyword() {
    local _spirk_word="${1^^}"

    case "$_spirk_word" in
        SELECT|FROM|WHERE|INSERT|INTO|VALUES|UPDATE|SET|DELETE|CREATE|DROP)
            return 0
            ;;
        TABLE|DATABASE|DATABASES|TABLES|SHOW|USE|DESCRIBE|DESC|PRIMARY|KEY)
            return 0
            ;;
        HELP|EXIT|QUIT)
            return 0
            ;;
    esac
    return 1
}

_sql_parse_expect_identifier() {
    local _sepi_idx="$1"
    local _sepi_label="$2"
    local _sepi_out_name="$3"
    local _sepi_word

    validate_var_name "$_sepi_out_name" 'Identifier output' || return 2
    local -n _sepi_out_ref="$_sepi_out_name"

    if ((_sepi_idx >= _sql_count)); then
        log_error "Expected $_sepi_label name at end of statement"
        return 1
    elif [[ "${_sql_kinds[_sepi_idx]}" != 'WORD' ]]; then
        log_error "Expected $_sepi_label name near '${_sql_tokens[_sepi_idx]}'"
        return 1
    fi

    _sepi_word="${_sql_tokens[_sepi_idx]}"
    if _sql_parse_is_reserved_keyword "$_sepi_word"; then
        log_error "Reserved SQL keyword cannot be used as a $_sepi_label name: $_sepi_word"
        return 1
    fi

    validate_identifier "$_sepi_word" "$_sepi_label" || return 1
    _sepi_out_ref="$_sepi_word"
}

# Parse a literal in value position: quoted string, numeric literal, or
# case-insensitive boolean. Output kind is string, number, or boolean.
_sql_parse_expect_value() {
    local _spev_idx="$1"
    local _spev_out_value_name="$2"
    local _spev_out_kind_name="$3"
    local _spev_word

    validate_var_name "$_spev_out_value_name" 'Value output' || return 2
    validate_var_name "$_spev_out_kind_name" 'Value kind output' || return 2
    local -n _spev_value_ref="$_spev_out_value_name"
    local -n _spev_kind_ref="$_spev_out_kind_name"

    _spev_value_ref=''
    _spev_kind_ref=''

    if ((_spev_idx >= _sql_count)); then
        log_error 'Expected value at end of statement'
        return 1
    fi

    case "${_sql_kinds[_spev_idx]}" in
        STRING)
            _spev_value_ref="${_sql_tokens[_spev_idx]}"
            _spev_kind_ref='string'
            ;;
        NUMBER)
            _spev_value_ref="${_sql_tokens[_spev_idx]}"
            _spev_kind_ref='number'
            ;;
        WORD)
            _spev_word="${_sql_tokens[_spev_idx]^^}"
            case "$_spev_word" in
                TRUE|FALSE)
                    _spev_value_ref="${_spev_word,,}"
                    _spev_kind_ref='boolean'
                    ;;
                *)
                    log_error "Expected a quoted string, number, or boolean literal near '${_sql_tokens[_spev_idx]}'"
                    return 1
                    ;;
            esac
            ;;
        *)
            log_error "Expected a literal value near '${_sql_tokens[_spev_idx]}'"
            return 1
            ;;
    esac
}

_sql_parse_expect_end() {
    local _spee_idx="$1"

    if ((_spee_idx < _sql_count)); then
        log_error "Unexpected token near '${_sql_tokens[_spee_idx]}'"
        return 1
    fi
}

_sql_parse_where_clause() {
    if (($# != 7)); then
        log_error 'Usage: _sql_parse_where_clause INDEX OUT_HAS WHERE_COL WHERE_OP WHERE_VAL WHERE_KIND OUT_NEXT'
        return 2
    fi

    local _spw_idx="$1"
    local _spw_out_has="$2"
    local _spw_out_col="$3"
    local _spw_out_op="$4"
    local _spw_out_val="$5"
    local _spw_out_kind="$6"
    local _spw_out_next="$7"
    local _spw_col _spw_op _spw_val _spw_kind

    validate_var_name "$_spw_out_has" 'WHERE presence output' || return 2
    validate_var_name "$_spw_out_col" 'WHERE column output' || return 2
    validate_var_name "$_spw_out_op" 'WHERE operator output' || return 2
    validate_var_name "$_spw_out_val" 'WHERE value output' || return 2
    validate_var_name "$_spw_out_kind" 'WHERE value kind output' || return 2
    validate_var_name "$_spw_out_next" 'Next index output' || return 2

    local -n _spw_has_ref="$_spw_out_has"
    local -n _spw_col_ref="$_spw_out_col"
    local -n _spw_op_ref="$_spw_out_op"
    local -n _spw_val_ref="$_spw_out_val"
    local -n _spw_kind_ref="$_spw_out_kind"
    local -n _spw_next_ref="$_spw_out_next"

    _spw_has_ref=0
    _spw_col_ref=''
    _spw_op_ref=''
    _spw_val_ref=''
    _spw_kind_ref=''

    if ((_spw_idx >= _sql_count)); then
        _spw_next_ref="$_spw_idx"
        return 0
    fi

    _sql_parse_expect_keyword "$_spw_idx" 'WHERE' || return 1
    ((_spw_idx += 1))

    _sql_parse_expect_identifier "$_spw_idx" 'Column' _spw_col || return 1
    ((_spw_idx += 1))

    if ((_spw_idx >= _sql_count)) || [[ "${_sql_kinds[_spw_idx]}" != 'OP' ]]; then
        log_error 'Expected comparison operator (=, !=, <>, <, >, <=, >=) in WHERE clause'
        return 1
    fi
    _spw_op="${_sql_tokens[_spw_idx]}"
    ((_spw_idx += 1))

    _sql_parse_expect_value "$_spw_idx" _spw_val _spw_kind || return 1
    ((_spw_idx += 1))

    _spw_has_ref=1
    _spw_col_ref="$_spw_col"
    _spw_op_ref="$_spw_op"
    _spw_val_ref="$_spw_val"
    _spw_kind_ref="$_spw_kind"
    _spw_next_ref="$_spw_idx"
}
