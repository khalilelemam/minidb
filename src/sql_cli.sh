#!/usr/bin/env bash
# shellcheck disable=SC2154
# connect_db_name is defined by src/database.sh.

[[ -n "${_MINIDB_SRC_SQL_CLI_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SQL_CLI_SH=1

SQL_CLI_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SQL_CLI_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/ui.sh"
source "$SQL_CLI_DIR/sql_lexer.sh"

_sql_help_heading() {
    local _shh_title="$1"
    local _shh_color='' _shh_reset=''

    if term_supports_color 1; then
        _shh_color=$'\033[1;36m'
        _shh_reset=$'\033[0m'
    fi
    printf '%s%s%s\n' "$_shh_color" "$_shh_title" "$_shh_reset"
}

sql_print_help() {
    ui_print_form_header 'MiniDB SQL Help' 'Keywords are case-insensitive; end each statement with a semicolon (;).'

    _sql_help_heading 'Databases'
    printf '%s\n' \
        '  SHOW DATABASES;' \
        '  CREATE DATABASE <database>;' \
        '  USE <database>;' \
        '  DROP DATABASE <database>;'

    printf '\n'
    _sql_help_heading 'Tables'
    printf '%s\n' \
        '  SHOW TABLES;' \
        '  DESCRIBE <table>;   (alias: DESC <table>;)' \
        '  CREATE TABLE <table> (<column> <type>, ..., PRIMARY KEY (<column>));' \
        '  CREATE TABLE <table> (<column> <type> PRIMARY KEY, ...);' \
        '  DROP TABLE <table>;'

    printf '\n'
    _sql_help_heading 'Rows'
    printf '%s\n' \
        '  INSERT INTO <table> [(<columns>)] VALUES (<values>);' \
        '  SELECT * | <columns> FROM <table> [WHERE <column> <op> <value>];' \
        '  UPDATE <table> SET <column> = <value>, ... [WHERE <column> <op> <value>];' \
        '  DELETE FROM <table> [WHERE <column> <op> <value>];'

    printf '\n'
    _sql_help_heading 'Shell'
    printf '%s\n' \
        '  HELP;  (\?)                     Show this help' \
        '  EXIT;  QUIT;  (\q)              Leave SQL Mode' \
        '  -- comment                      Ignore the rest of the line'

    printf '\n'
    _sql_help_heading 'Notes'
    printf '%s\n' \
        '  Types:     int, decimal, string, boolean' \
        '  Operators: =, !=, <>, <, >, <=, >=' \
        '  Literals:  numbers, true/false, and single-quoted strings' \
        "  Strings:   use '' for a quote; escapes \\n \\r \\t \\\\ and \\|" \
        '             other backslashes are kept literally' \
        '  INSERT column lists may reorder columns but must include every column.' \
        '  UPDATE and DELETE without WHERE affect all rows.' \
        '  A failed USE or dropping the active database blocks table commands' \
        '  until a successful USE selects a database again.'
}

# Normalize one REPL input line into an upper-case meta command name, stripping
# surrounding whitespace and one optional trailing semicolon.
_sql_repl_meta_command() {
    local _srmc_line="$1"
    local _srmc_out_name="$2"

    validate_var_name "$_srmc_out_name" 'Meta command output' || return 2
    local -n _srmc_out_ref="$_srmc_out_name"

    local _srmc_trimmed
    _srmc_trimmed=$(sql_trim "$_srmc_line")
    _srmc_trimmed="${_srmc_trimmed%;}"
    _srmc_trimmed=$(sql_trim "$_srmc_trimmed")
    _srmc_out_ref="${_srmc_trimmed^^}"
}

_sql_repl_finish() {
    local _srf_buffer="${1-}"

    if [[ -n "$_srf_buffer" ]] && ! sql_is_blank "$_srf_buffer"; then
        log_warn 'Discarding incomplete SQL statement.'
    fi
    log_info 'Exiting SQL Mode.'
}

sql_repl() {
    local line buffer='' prompt base_prompt continuation_prompt
    local trimmed meta_cmd stmt eof=0
    local -a statements=()

    ui_print_form_header 'SQL Mode' \
        "Database: '${connect_db_name}' | End statements with ';' | HELP; for commands"

    while true; do
        eof=0
        base_prompt="minidb [${connect_db_name}]>"
        printf -v continuation_prompt '%*s' "$((${#base_prompt} - 2))" ''
        continuation_prompt+='->'

        if [[ -z "$buffer" ]]; then
            prompt="$base_prompt"
        else
            prompt="$continuation_prompt"
        fi

        if ! ui_read_prompt "$prompt" line; then
            if [[ -z "$line" ]]; then
                _sql_repl_finish "$buffer"
                return 0
            fi
            # EOF with a retained final line: process it once before exiting.
            eof=1
        fi

        if [[ -n "$(sql_trim "$line")" ]]; then
            history -s -- "$line"
        fi

        if [[ -z "$buffer" ]]; then
            trimmed=$(sql_trim "$line")
            if [[ -z "$trimmed" ]]; then
                if ((eof)); then
                    _sql_repl_finish "$buffer"
                    return 0
                fi
                continue
            fi

            _sql_repl_meta_command "$trimmed" meta_cmd
            if [[ "$meta_cmd" == 'EXIT' || "$meta_cmd" == 'QUIT' || "$meta_cmd" == '\Q' ]]; then
                log_info 'Exiting SQL Mode.'
                return 0
            elif [[ "$meta_cmd" == 'HELP' || "$meta_cmd" == '\?' ]]; then
                sql_print_help
                if ((eof)); then
                    _sql_repl_finish "$buffer"
                    return 0
                fi
                continue
            fi
        fi

        if [[ -n "$buffer" ]]; then
            buffer+=$'\n'"$line"
        else
            buffer="$line"
        fi

        sql_split_statements "$buffer" statements buffer
        for stmt in "${statements[@]}"; do
            trimmed=$(sql_trim "$stmt")
            if [[ -z "$trimmed" ]]; then
                continue
            fi

            _sql_repl_meta_command "$trimmed" meta_cmd
            if [[ "$meta_cmd" == 'EXIT' || "$meta_cmd" == 'QUIT' || "$meta_cmd" == '\Q' ]]; then
                log_info 'Exiting SQL Mode.'
                return 0
            elif [[ "$meta_cmd" == 'HELP' || "$meta_cmd" == '\?' ]]; then
                sql_print_help
                continue
            fi

            sql_execute "$trimmed" || true
        done

        if [[ -n "$buffer" ]] && sql_is_blank "$buffer"; then
            buffer=''
        fi

        if ((eof)); then
            _sql_repl_finish "$buffer"
            return 0
        fi
    done
}
