#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_SQL_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SQL_SH=1

SQL_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SQL_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/validation.sh"
source "$SQL_MODULE_DIR/sql_lexer.sh"
source "$SQL_MODULE_DIR/sql_parser.sh"
source "$SQL_MODULE_DIR/sql_commands.sh"
source "$SQL_MODULE_DIR/sql_cli.sh"

# Execute a single SQL statement. A trailing semicolon (or several) is optional.
sql_execute() {
    if (($# != 1)); then
        log_error 'Usage: sql_execute SQL_STATEMENT'
        return 2
    fi

    local raw_sql="$1"
    local -a _sql_tokens=() _sql_kinds=()
    local _sql_count=0 first_keyword

    sql_tokenize "$raw_sql" _sql_tokens _sql_kinds || return 1
    _sql_count=${#_sql_tokens[@]}

    while ((_sql_count > 0)) &&
          [[ "${_sql_kinds[_sql_count - 1]}" == 'PUNCT' && "${_sql_tokens[_sql_count - 1]}" == ';' ]]; do
        ((_sql_count -= 1))
    done
    ((_sql_count == 0)) && return 0

    if [[ "${_sql_kinds[0]}" != 'WORD' ]]; then
        log_error "Unexpected token at start of SQL: ${_sql_tokens[0]}"
        return 1
    fi

    first_keyword="${_sql_tokens[0]^^}"
    case "$first_keyword" in
        HELP)
            _sql_parse_expect_end 1 || return 1
            sql_print_help
            ;;
        SHOW)         _sql_exec_show ;;
        USE)          _sql_exec_use ;;
        DESCRIBE|DESC) _sql_exec_describe ;;
        CREATE)       _sql_exec_create ;;
        DROP)         _sql_exec_drop ;;
        INSERT)       _sql_exec_insert ;;
        SELECT)       _sql_exec_select ;;
        UPDATE)       _sql_exec_update ;;
        DELETE)       _sql_exec_delete ;;
        *)
            log_error "Unsupported SQL command: ${_sql_tokens[0]}"
            return 1
            ;;
    esac
}

# Split SQL_TEXT into statements and execute each one. Every statement runs even
# if an earlier one fails; the final status is non-zero if any statement failed.
sql_execute_script() {
    if (($# != 1)); then
        log_error 'Usage: sql_execute_script SQL_TEXT'
        return 2
    fi

    local sql_text="$1"
    local remainder='' stmt trimmed status=0
    local -a statements=()

    sql_split_statements "$sql_text" statements remainder || return 1
    for stmt in "${statements[@]}"; do
        trimmed=$(sql_trim "$stmt")
        [[ -z "$trimmed" ]] && continue
        sql_execute "$trimmed" || status=$?
    done

    trimmed=$(sql_trim "$remainder")
    if [[ -n "$trimmed" ]]; then
        sql_execute "$trimmed" || status=$?
    fi
    return "$status"
}
