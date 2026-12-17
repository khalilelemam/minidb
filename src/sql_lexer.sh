#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_SQL_LEXER_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SQL_LEXER_SH=1

SQL_LEXER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SQL_LEXER_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/validation.sh"

# Trim leading and trailing whitespace and print the result.
sql_trim() {
    if (($# != 1)); then
        log_error 'Usage: sql_trim TEXT'
        return 2
    fi

    local _strim_value="$1"

    _strim_value="${_strim_value#"${_strim_value%%[![:space:]]*}"}"
    _strim_value="${_strim_value%"${_strim_value##*[![:space:]]}"}"
    printf '%s' "$_strim_value"
}

# Return 0 when TEXT contains only whitespace and SQL -- line comments.
sql_is_blank() {
    if (($# != 1)); then
        log_error 'Usage: sql_is_blank TEXT'
        return 2
    fi

    local _sib_text="$1"
    local _sib_len=${#_sib_text}
    local _sib_i=0 _sib_ch

    while ((_sib_i < _sib_len)); do
        _sib_ch="${_sib_text:_sib_i:1}"
        if [[ "$_sib_ch" == [[:space:]] ]]; then
            ((_sib_i += 1))
            continue
        fi
        if [[ "${_sib_text:_sib_i:2}" == '--' ]]; then
            while ((_sib_i < _sib_len)) && [[ "${_sib_text:_sib_i:1}" != $'\n' ]]; do
                ((_sib_i += 1))
            done
            continue
        fi
        return 1
    done
    return 0
}

# Parse a single-quoted SQL string literal starting at START.
# Doubled single quotes ('') encode a literal quote. Backslash escapes \\, \n,
# \r, \t, and \| decode to control characters/backslashes; any other backslash
# is kept literally so Windows paths and a trailing backslash work naturally.
_sql_parse_string_literal() {
    local _spsl_sql="$1"
    local _spsl_start="$2"
    local _spsl_out_val_name="$3"
    local _spsl_out_next_name="$4"
    local _spsl_len=${#_spsl_sql}
    local _spsl_i=$((_spsl_start + 1))
    local _spsl_out='' _spsl_ch _spsl_next

    validate_var_name "$_spsl_out_val_name" 'String literal output' || return 2
    validate_var_name "$_spsl_out_next_name" 'Next index output' || return 2
    local -n _spsl_val_ref="$_spsl_out_val_name"
    local -n _spsl_next_ref="$_spsl_out_next_name"

    while ((_spsl_i < _spsl_len)); do
        _spsl_ch="${_spsl_sql:_spsl_i:1}"

        if [[ "$_spsl_ch" == "'" ]]; then
            if ((_spsl_i + 1 < _spsl_len)) && [[ "${_spsl_sql:_spsl_i+1:1}" == "'" ]]; then
                _spsl_out+="'"
                ((_spsl_i += 2))
                continue
            fi
            _spsl_val_ref="$_spsl_out"
            _spsl_next_ref=$((_spsl_i + 1))
            return 0
        fi

        if [[ "$_spsl_ch" == '\' ]] && ((_spsl_i + 1 < _spsl_len)); then
            _spsl_next="${_spsl_sql:_spsl_i+1:1}"
            case "$_spsl_next" in
                '\') _spsl_out+='\' ;;
                n) _spsl_out+=$'\n' ;;
                r) _spsl_out+=$'\r' ;;
                t) _spsl_out+=$'\t' ;;
                '|') _spsl_out+='|' ;;
                *)
                    # Preserve an unknown escape literally and let the next
                    # character be processed normally (so '\' before a closing
                    # quote is a trailing backslash, not an escaped quote).
                    _spsl_out+='\'
                    ((_spsl_i += 1))
                    continue
                    ;;
            esac
            ((_spsl_i += 2))
            continue
        fi

        _spsl_out+="$_spsl_ch"
        ((_spsl_i += 1))
    done

    log_error 'Unterminated string literal'
    return 1
}

# Tokenize SQL_TEXT into parallel indexed arrays of token values and kinds.
# Kinds are WORD (keywords and identifiers), NUMBER, STRING, OP, and PUNCT.
sql_tokenize() {
    if (($# != 3)); then
        log_error 'Usage: sql_tokenize SQL_TEXT OUT_TOKENS OUT_KINDS'
        return 2
    fi

    local _stk_sql="$1"
    local _stk_tokens_name="$2"
    local _stk_kinds_name="$3"
    local _stk_len=${#_stk_sql}
    local _stk_i=0 _stk_ch _stk_two _stk_lit _stk_next _stk_word _stk_peek

    assert_indexed_array "$_stk_tokens_name" 'Tokens output must be an indexed array' || return 2
    assert_indexed_array "$_stk_kinds_name" 'Token kinds output must be an indexed array' || return 2

    local -n _stk_tokens_ref="$_stk_tokens_name"
    local -n _stk_kinds_ref="$_stk_kinds_name"
    _stk_tokens_ref=()
    _stk_kinds_ref=()

    while ((_stk_i < _stk_len)); do
        _stk_ch="${_stk_sql:_stk_i:1}"
        _stk_two="${_stk_sql:_stk_i:2}"

        if [[ "$_stk_ch" == [[:space:]] ]]; then
            ((_stk_i += 1))
            continue
        fi

        # Skip SQL -- line comments.
        if [[ "$_stk_two" == '--' ]]; then
            while ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" != $'\n' ]]; do
                ((_stk_i += 1))
            done
            continue
        fi

        if [[ "$_stk_ch" == "'" ]]; then
            _sql_parse_string_literal "$_stk_sql" "$_stk_i" _stk_lit _stk_next || return 1
            _stk_tokens_ref+=("$_stk_lit")
            _stk_kinds_ref+=('STRING')
            _stk_i="$_stk_next"
            continue
        fi

        if [[ "$_stk_two" == '!=' || "$_stk_two" == '<=' || "$_stk_two" == '>=' ]]; then
            _stk_tokens_ref+=("$_stk_two")
            _stk_kinds_ref+=('OP')
            ((_stk_i += 2))
            continue
        elif [[ "$_stk_two" == '<>' ]]; then
            _stk_tokens_ref+=('!=')
            _stk_kinds_ref+=('OP')
            ((_stk_i += 2))
            continue
        fi

        case "$_stk_ch" in
            '=' | '<' | '>')
                _stk_tokens_ref+=("$_stk_ch")
                _stk_kinds_ref+=('OP')
                ((_stk_i += 1))
                continue
                ;;
            '(' | ')' | ',' | ';' | '*')
                _stk_tokens_ref+=("$_stk_ch")
                _stk_kinds_ref+=('PUNCT')
                ((_stk_i += 1))
                continue
                ;;
        esac

        # Numeric literals: optional minus sign, digits, optional fraction.
        if [[ "$_stk_ch" == [0-9] ]] ||
            { [[ "$_stk_ch" == '-' ]] && ((_stk_i + 1 < _stk_len)) &&
                [[ "${_stk_sql:_stk_i+1:1}" == [0-9] ]]; }; then
            _stk_word=''
            if [[ "$_stk_ch" == '-' ]]; then
                _stk_word='-'
                ((_stk_i += 1))
            fi
            while ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" == [0-9] ]]; do
                _stk_word+="${_stk_sql:_stk_i:1}"
                ((_stk_i += 1))
            done
            if ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" == '.' ]]; then
                _stk_word+='.'
                ((_stk_i += 1))
                if ((_stk_i >= _stk_len)) || [[ "${_stk_sql:_stk_i:1}" != [0-9] ]]; then
                    log_error "Invalid numeric literal: $_stk_word"
                    return 1
                fi
                while ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" == [0-9] ]]; do
                    _stk_word+="${_stk_sql:_stk_i:1}"
                    ((_stk_i += 1))
                done
            fi
            if ((_stk_i < _stk_len)); then
                _stk_peek="${_stk_sql:_stk_i:1}"
                if [[ "$_stk_peek" == [a-zA-Z_.] ]]; then
                    log_error "Invalid numeric literal near '${_stk_word}${_stk_peek}'"
                    return 1
                fi
            fi
            _stk_tokens_ref+=("$_stk_word")
            _stk_kinds_ref+=('NUMBER')
            continue
        fi

        if [[ "$_stk_ch" == [a-zA-Z_] ]]; then
            _stk_word=''
            while ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" == [a-zA-Z0-9_] ]]; do
                _stk_word+="${_stk_sql:_stk_i:1}"
                ((_stk_i += 1))
            done
            _stk_tokens_ref+=("$_stk_word")
            _stk_kinds_ref+=('WORD')
            continue
        fi

        log_error "Unexpected character in SQL: $_stk_ch"
        return 1
    done
}

# Split INPUT into complete semicolon-terminated statements and a remainder.
# Semicolons inside single-quoted strings and -- comments are ignored.
sql_split_statements() {
    if (($# != 3)); then
        log_error 'Usage: sql_split_statements INPUT OUT_STATEMENTS OUT_REMAINDER'
        return 2
    fi

    local _sss_input="$1"
    local _sss_out_name="$2"
    local _sss_rem_name="$3"
    local _sss_len=${#_sss_input}
    local _sss_i=0 _sss_ch _sss_in_str=0 _sss_in_comment=0 _sss_buf=''

    assert_indexed_array "$_sss_out_name" 'Statements output must be an indexed array' || return 2
    validate_var_name "$_sss_rem_name" 'Remainder output' || return 2

    local -n _sss_out_ref="$_sss_out_name"
    local -n _sss_rem_ref="$_sss_rem_name"
    _sss_out_ref=()

    while ((_sss_i < _sss_len)); do
        _sss_ch="${_sss_input:_sss_i:1}"

        if ((_sss_in_comment)); then
            _sss_buf+="$_sss_ch"
            [[ "$_sss_ch" == $'\n' ]] && _sss_in_comment=0
            ((_sss_i += 1))
            continue
        fi

        if ((_sss_in_str)); then
            _sss_buf+="$_sss_ch"
            if [[ "$_sss_ch" == "'" ]]; then
                if ((_sss_i + 1 < _sss_len)) && [[ "${_sss_input:_sss_i+1:1}" == "'" ]]; then
                    _sss_buf+="'"
                    ((_sss_i += 2))
                    continue
                fi
                _sss_in_str=0
                ((_sss_i += 1))
                continue
            fi
            if [[ "$_sss_ch" == '\' ]] && ((_sss_i + 1 < _sss_len)); then
                case "${_sss_input:_sss_i+1:1}" in
                    '\' | n | r | t | '|')
                        _sss_buf+="${_sss_input:_sss_i+1:1}"
                        ((_sss_i += 2))
                        continue
                        ;;
                esac
            fi
            ((_sss_i += 1))
            continue
        fi

        if [[ "${_sss_input:_sss_i:2}" == '--' ]]; then
            _sss_in_comment=1
            _sss_buf+='--'
            ((_sss_i += 2))
            continue
        elif [[ "$_sss_ch" == "'" ]]; then
            _sss_in_str=1
            _sss_buf+="$_sss_ch"
            ((_sss_i += 1))
            continue
        elif [[ "$_sss_ch" == ';' ]]; then
            _sss_out_ref+=("$_sss_buf")
            _sss_buf=''
            ((_sss_i += 1))
            continue
        fi

        _sss_buf+="$_sss_ch"
        ((_sss_i += 1))
    done

    _sss_rem_ref="$_sss_buf"
}
