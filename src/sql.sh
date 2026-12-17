#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_SQL_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SQL_SH=1

SQL_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SQL_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/ui.sh"
source "$MINIDB_ROOT/lib/validation.sh"
source "$SQL_MODULE_DIR/database.sh"
source "$SQL_MODULE_DIR/table.sh"

sql_print_help() {
    printf '%s\n' \
        'Supported SQL statements (keywords are case-insensitive; end statements with ;):' \
        '  SHOW DATABASES;' \
        '  CREATE DATABASE <db>;' \
        '  USE <db>;' \
        '  DROP DATABASE <db>;' \
        '  SHOW TABLES;' \
        '  DESCRIBE <table>;   (or DESC <table>;)' \
        '  CREATE TABLE <table> (<col> <type>, ..., PRIMARY KEY (<col>));' \
        '  CREATE TABLE <table> (<col> <type> PRIMARY KEY, ...);' \
        '  DROP TABLE <table>;' \
        '  INSERT INTO <table> [(col1, col2, ...)] VALUES (val1, val2, ...);' \
        '  SELECT * | col1, col2, ... FROM <table> [WHERE <col> <op> <val>];' \
        '  UPDATE <table> SET col1 = val1, col2 = val2 [WHERE <col> <op> <val>];' \
        '  DELETE FROM <table> [WHERE <col> <op> <val>];' \
        '  HELP;   EXIT;   QUIT;' \
        '' \
        'Types: int, decimal, string, boolean' \
        'Operators: =, !=, <>, <, >, <=, >=' \
        "Strings: single-quoted ('Alice Smith', '' for literal quote, \\n, \\r, \\t, \\\\)"
}

_sql_trim() {
    local _st_val="$1"
    _st_val="${_st_val#"${_st_val%%[![:space:]]*}"}"
    _st_val="${_st_val%"${_st_val##*[![:space:]]}"}"
    printf '%s' "$_st_val"
}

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
            # Standard SQL escapes a literal single quote by doubling it ('').
            if ((_spsl_i + 1 < _spsl_len)) && [[ "${_spsl_sql:_spsl_i+1:1}" == "'" ]]; then
                _spsl_out+="'"
                ((_spsl_i += 2))
                continue
            fi
            _spsl_val_ref="$_spsl_out"
            _spsl_next_ref=$((_spsl_i + 1))
            return 0
        elif [[ "$_spsl_ch" == '\' ]]; then
            if ((_spsl_i + 1 >= _spsl_len)); then
                log_error 'Unterminated escape in string literal'
                return 1
            fi
            _spsl_next="${_spsl_sql:_spsl_i+1:1}"
            case "$_spsl_next" in
                '\') _spsl_out+='\' ;;
                "'") _spsl_out+="'" ;;
                n)   _spsl_out+=$'\n' ;;
                r)   _spsl_out+=$'\r' ;;
                t)   _spsl_out+=$'\t' ;;
                '|') _spsl_out+='|' ;;
                *)   _spsl_out+="\\${_spsl_next}" ;;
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

_sql_tokenize() {
    if (($# != 3)); then
        log_error 'Usage: _sql_tokenize SQL_TEXT OUT_TOKENS OUT_KINDS'
        return 2
    fi

    local _stk_sql="$1"
    local _stk_tokens_name="$2"
    local _stk_kinds_name="$3"
    local _stk_len=${#_stk_sql}
    local _stk_i=0 _stk_ch _stk_two _stk_lit _stk_next _stk_word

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
            '='|'<'|'>')
                _stk_tokens_ref+=("$_stk_ch")
                _stk_kinds_ref+=('OP')
                ((_stk_i += 1))
                continue
                ;;
            '('|')'|','|';'|'*')
                _stk_tokens_ref+=("$_stk_ch")
                _stk_kinds_ref+=('PUNCT')
                ((_stk_i += 1))
                continue
                ;;
        esac

        if [[ "$_stk_ch" == '-' ]] && ((_stk_i + 1 < _stk_len)) &&
           [[ "${_stk_sql:_stk_i+1:1}" == [0-9] ]]; then
            _stk_word='-'
            ((_stk_i += 1))
            while ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" == [0-9.] ]]; do
                _stk_word+="${_stk_sql:_stk_i:1}"
                ((_stk_i += 1))
            done
            _stk_tokens_ref+=("$_stk_word")
            _stk_kinds_ref+=('WORD')
            continue
        fi

        if [[ "$_stk_ch" == [a-zA-Z0-9_] ]]; then
            _stk_word=''
            while ((_stk_i < _stk_len)) && [[ "${_stk_sql:_stk_i:1}" == [a-zA-Z0-9_.] ]]; do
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

_sql_split_statements() {
    if (($# != 3)); then
        log_error 'Usage: _sql_split_statements INPUT OUT_STATEMENTS OUT_REMAINDER'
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
            if [[ "$_sss_ch" == '\' ]] && ((_sss_i + 1 < _sss_len)); then
                _sss_buf+="${_sss_input:_sss_i+1:1}"
                ((_sss_i += 2))
                continue
            elif [[ "$_sss_ch" == "'" ]]; then
                if ((_sss_i + 1 < _sss_len)) && [[ "${_sss_input:_sss_i+1:1}" == "'" ]]; then
                    _sss_buf+="'"
                    ((_sss_i += 2))
                    continue
                fi
                _sss_in_str=0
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

_sql_is_kw() {
    local idx="$1"
    local kw="$2"
    ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'WORD' && "${_sql_tokens[idx]^^}" == "$kw" ]]
}

_sql_expect_kw() {
    local idx="$1"
    local kw="$2"
    if ! _sql_is_kw "$idx" "$kw"; then
        if ((idx < _sql_count)); then
            log_error "Expected SQL keyword '$kw' near '${_sql_tokens[idx]}'"
        else
            log_error "Expected SQL keyword '$kw' at end of statement"
        fi
        return 1
    fi
}

_sql_expect_punct() {
    local idx="$1"
    local p="$2"
    if ((idx >= _sql_count)) || [[ "${_sql_kinds[idx]}" != 'PUNCT' || "${_sql_tokens[idx]}" != "$p" ]]; then
        if ((idx < _sql_count)); then
            log_error "Expected '$p' near '${_sql_tokens[idx]}'"
        else
            log_error "Expected '$p' at end of statement"
        fi
        return 1
    fi
}

_sql_expect_ident() {
    local _sei_idx="$1"
    local _sei_label="$2"
    local _sei_out_name="$3"

    validate_var_name "$_sei_out_name" 'Identifier output' || return 2
    local -n _sei_out_ref="$_sei_out_name"

    if ((_sei_idx >= _sql_count)) || [[ "${_sql_kinds[_sei_idx]}" != 'WORD' ]]; then
        log_error "Expected $_sei_label name"
        return 1
    fi

    validate_identifier "${_sql_tokens[_sei_idx]}" "$_sei_label" || return 1
    _sei_out_ref="${_sql_tokens[_sei_idx]}"
}

_sql_expect_value() {
    local _sev_idx="$1"
    local _sev_out_name="$2"

    validate_var_name "$_sev_out_name" 'Value output' || return 2
    local -n _sev_out_ref="$_sev_out_name"

    if ((_sev_idx >= _sql_count)); then
        log_error 'Expected value at end of statement'
        return 1
    fi
    if [[ "${_sql_kinds[_sev_idx]}" != 'STRING' && "${_sql_kinds[_sev_idx]}" != 'WORD' ]]; then
        log_error "Expected literal value near '${_sql_tokens[_sev_idx]}'"
        return 1
    fi

    _sev_out_ref="${_sql_tokens[_sev_idx]}"
}

_sql_expect_end() {
    local idx="$1"
    if ((idx < _sql_count)); then
        log_error "Unexpected token near '${_sql_tokens[idx]}'"
        return 1
    fi
}

_sql_parse_where() {
    local _spw_idx="$1"
    local _spw_out_has="$2"
    local _spw_out_col="$3"
    local _spw_out_op="$4"
    local _spw_out_val="$5"
    local _spw_out_next="$6"
    local _spw_col _spw_op _spw_val

    local -n _spw_has_ref="$_spw_out_has"
    local -n _spw_col_ref="$_spw_out_col"
    local -n _spw_op_ref="$_spw_out_op"
    local -n _spw_val_ref="$_spw_out_val"
    local -n _spw_next_ref="$_spw_out_next"

    _spw_has_ref=0
    _spw_col_ref=''
    _spw_op_ref=''
    _spw_val_ref=''

    if ((_spw_idx >= _sql_count)); then
        _spw_next_ref="$_spw_idx"
        return 0
    fi

    _sql_expect_kw "$_spw_idx" 'WHERE' || return 1
    ((_spw_idx += 1))

    _sql_expect_ident "$_spw_idx" 'Column' _spw_col || return 1
    ((_spw_idx += 1))

    if ((_spw_idx >= _sql_count)) || [[ "${_sql_kinds[_spw_idx]}" != 'OP' ]]; then
        log_error 'Expected comparison operator (=, !=, <>, <, >, <=, >=) in WHERE clause'
        return 1
    fi
    _spw_op="${_sql_tokens[_spw_idx]}"
    ((_spw_idx += 1))

    _sql_expect_value "$_spw_idx" _spw_val || return 1
    ((_spw_idx += 1))

    _spw_has_ref=1
    _spw_col_ref="$_spw_col"
    _spw_op_ref="$_spw_op"
    _spw_val_ref="$_spw_val"
    _spw_next_ref="$_spw_idx"
}

_sql_exec_show() {
    local idx=1
    if _sql_is_kw "$idx" 'DATABASES'; then
        _sql_expect_end $((idx + 1)) || return 1
        print_databases
    elif _sql_is_kw "$idx" 'TABLES'; then
        _sql_expect_end $((idx + 1)) || return 1
        print_tables
    else
        log_error 'Expected DATABASES or TABLES after SHOW'
        return 1
    fi
}

_sql_exec_use() {
    local db_name
    _sql_expect_ident 1 'Database' db_name || return 1
    _sql_expect_end 2 || return 1
    connect_database "$db_name"
}

_sql_exec_describe() {
    local table_name
    _sql_expect_ident 1 'Table' table_name || return 1
    _sql_expect_end 2 || return 1
    describe_table "$table_name"
}

_sql_exec_create() {
    local idx=1 target_name col_name col_type primary_key=''
    local -A column_types=()
    local -a column_order=()

    if _sql_is_kw "$idx" 'DATABASE'; then
        _sql_expect_ident $((idx + 1)) 'Database' target_name || return 1
        _sql_expect_end $((idx + 2)) || return 1
        create_database "$target_name"
        return $?
    fi

    _sql_expect_kw "$idx" 'TABLE' || return 1
    ((idx += 1))
    _sql_expect_ident "$idx" 'Table' target_name || return 1
    ((idx += 1))
    _sql_expect_punct "$idx" '(' || return 1
    ((idx += 1))

    while ((idx < _sql_count)); do
        if _sql_is_kw "$idx" 'PRIMARY'; then
            ((idx += 1))
            _sql_expect_kw "$idx" 'KEY' || return 1
            ((idx += 1))
            _sql_expect_punct "$idx" '(' || return 1
            ((idx += 1))
            _sql_expect_ident "$idx" 'Column' col_name || return 1
            ((idx += 1))
            _sql_expect_punct "$idx" ')' || return 1
            ((idx += 1))

            if [[ -n "$primary_key" ]]; then
                log_error 'Multiple PRIMARY KEY definitions are not allowed'
                return 1
            fi
            primary_key="$col_name"
        else
            _sql_expect_ident "$idx" 'Column' col_name || return 1
            ((idx += 1))
            if ((idx >= _sql_count)) || [[ "${_sql_kinds[idx]}" != 'WORD' ]]; then
                log_error "Expected column type for column: $col_name"
                return 1
            fi
            col_type="${_sql_tokens[idx],,}"
            ((idx += 1))
            schema_validate_column "$col_name" "$col_type" || return 1

            if [[ -v "column_types[$col_name]" ]]; then
                log_error "Column appears more than once: $col_name"
                return 1
            fi
            column_types["$col_name"]="$col_type"
            column_order+=("$col_name")

            if _sql_is_kw "$idx" 'PRIMARY'; then
                ((idx += 1))
                _sql_expect_kw "$idx" 'KEY' || return 1
                ((idx += 1))
                if [[ -n "$primary_key" ]]; then
                    log_error 'Multiple PRIMARY KEY definitions are not allowed'
                    return 1
                fi
                primary_key="$col_name"
            fi
        fi

        if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
            ((idx += 1))
            continue
        elif ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ')' ]]; then
            ((idx += 1))
            break
        else
            log_error "Expected ',' or ')' in CREATE TABLE definition"
            return 1
        fi
    done

    _sql_expect_end "$idx" || return 1
    if [[ -z "$primary_key" ]]; then
        log_error 'CREATE TABLE requires a PRIMARY KEY'
        return 1
    fi

    create_table "$target_name" column_types column_order "$primary_key"
}

_sql_exec_drop() {
    local idx=1 target_name
    if _sql_is_kw "$idx" 'DATABASE'; then
        _sql_expect_ident $((idx + 1)) 'Database' target_name || return 1
        _sql_expect_end $((idx + 2)) || return 1
        drop_database "$target_name"
    elif _sql_is_kw "$idx" 'TABLE'; then
        _sql_expect_ident $((idx + 1)) 'Table' target_name || return 1
        _sql_expect_end $((idx + 2)) || return 1
        drop_table "$target_name"
    else
        log_error 'Expected DATABASE or TABLE after DROP'
        return 1
    fi
}

_sql_exec_insert() {
    local idx=1 table_name col_name val primary_key i
    local -a insert_cols=() insert_vals=() column_order=()
    local -A column_types=() row_values=()

    _sql_expect_kw "$idx" 'INTO' || return 1
    ((idx += 1))
    _sql_expect_ident "$idx" 'Table' table_name || return 1
    ((idx += 1))

    if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == '(' ]]; then
        ((idx += 1))
        while true; do
            _sql_expect_ident "$idx" 'Column' col_name || return 1
            insert_cols+=("$col_name")
            ((idx += 1))
            if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
                ((idx += 1))
                continue
            fi
            _sql_expect_punct "$idx" ')' || return 1
            ((idx += 1))
            break
        done
    fi

    _sql_expect_kw "$idx" 'VALUES' || return 1
    ((idx += 1))
    _sql_expect_punct "$idx" '(' || return 1
    ((idx += 1))

    while true; do
        _sql_expect_value "$idx" val || return 1
        insert_vals+=("$val")
        ((idx += 1))
        if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
            ((idx += 1))
            continue
        fi
        _sql_expect_punct "$idx" ')' || return 1
        ((idx += 1))
        break
    done

    _sql_expect_end "$idx" || return 1
    get_table_schema "$table_name" column_types column_order primary_key || return 1

    if ((${#insert_cols[@]} == 0)); then
        if ((${#insert_vals[@]} != ${#column_order[@]})); then
            log_error "Expected ${#column_order[@]} value(s) for table $table_name, got ${#insert_vals[@]}"
            return 1
        fi
        insert_cols=("${column_order[@]}")
    elif ((${#insert_cols[@]} != ${#insert_vals[@]})); then
        log_error 'Column count does not match VALUES count'
        return 1
    fi

    for ((i = 0; i < ${#insert_cols[@]}; i++)); do
        col_name="${insert_cols[i]}"
        if [[ ! -v "column_types[$col_name]" ]]; then
            log_error "Column '$col_name' not found in table: $table_name"
            return 1
        elif [[ -v "row_values[$col_name]" ]]; then
            log_error "Duplicate column in INSERT: $col_name"
            return 1
        fi
        row_values["$col_name"]="${insert_vals[i]}"
    done

    insert_into_table "$table_name" row_values
}

_sql_exec_select() {
    local idx=1 table_name col_name
    local has_where=0 where_col='' where_op='' where_val=''
    local -a selected_cols=()

    if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == '*' ]]; then
        ((idx += 1))
    else
        while true; do
            _sql_expect_ident "$idx" 'Column' col_name || return 1
            selected_cols+=("$col_name")
            ((idx += 1))
            if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
                ((idx += 1))
                continue
            fi
            break
        done
    fi

    _sql_expect_kw "$idx" 'FROM' || return 1
    ((idx += 1))
    _sql_expect_ident "$idx" 'Table' table_name || return 1
    ((idx += 1))

    _sql_parse_where "$idx" has_where where_col where_op where_val idx || return 1
    _sql_expect_end "$idx" || return 1

    if ((has_where)); then
        select_from_table "$table_name" selected_cols "$where_col" "$where_op" "$where_val"
    else
        select_from_table "$table_name" selected_cols
    fi
}

_sql_exec_update() {
    local idx=1 table_name col_name val
    local has_where=0 where_col='' where_op='' where_val=''
    local -A changes=()

    _sql_expect_ident "$idx" 'Table' table_name || return 1
    ((idx += 1))
    _sql_expect_kw "$idx" 'SET' || return 1
    ((idx += 1))

    while true; do
        _sql_expect_ident "$idx" 'Column' col_name || return 1
        ((idx += 1))
        if ((idx >= _sql_count)) || [[ "${_sql_kinds[idx]}" != 'OP' || "${_sql_tokens[idx]}" != '=' ]]; then
            log_error "Expected '=' after column '$col_name' in UPDATE"
            return 1
        fi
        ((idx += 1))
        _sql_expect_value "$idx" val || return 1
        changes["$col_name"]="$val"
        ((idx += 1))

        if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
            ((idx += 1))
            continue
        fi
        break
    done

    _sql_parse_where "$idx" has_where where_col where_op where_val idx || return 1
    _sql_expect_end "$idx" || return 1

    if ((has_where)); then
        update_table "$table_name" changes "$where_col" "$where_op" "$where_val"
    else
        update_all_rows "$table_name" changes
    fi
}

_sql_exec_delete() {
    local idx=1 table_name
    local has_where=0 where_col='' where_op='' where_val=''

    _sql_expect_kw "$idx" 'FROM' || return 1
    ((idx += 1))
    _sql_expect_ident "$idx" 'Table' table_name || return 1
    ((idx += 1))

    _sql_parse_where "$idx" has_where where_col where_op where_val idx || return 1
    _sql_expect_end "$idx" || return 1

    if ((has_where)); then
        delete_from_table "$table_name" "$where_col" "$where_op" "$where_val"
    else
        delete_all_rows "$table_name"
    fi
}

sql_execute() {
    if (($# != 1)); then
        log_error 'Usage: sql_execute SQL_STATEMENT'
        return 2
    fi

    local raw_sql="$1"
    local -a _sql_tokens=() _sql_kinds=()
    local _sql_count=0 first_kw

    _sql_tokenize "$raw_sql" _sql_tokens _sql_kinds || return 1
    _sql_count=${#_sql_tokens[@]}
    ((_sql_count == 0)) && return 0

    # Strip a single optional trailing semicolon so sql_execute works with or without ';'.
    if [[ "${_sql_kinds[_sql_count - 1]}" == 'PUNCT' && "${_sql_tokens[_sql_count - 1]}" == ';' ]]; then
        unset '_sql_tokens[_sql_count - 1]'
        unset '_sql_kinds[_sql_count - 1]'
        _sql_count=$((_sql_count - 1))
    fi
    ((_sql_count == 0)) && return 0

    if [[ "${_sql_kinds[0]}" != 'WORD' ]]; then
        log_error "Unexpected token at start of SQL: ${_sql_tokens[0]}"
        return 1
    fi

    first_kw="${_sql_tokens[0]^^}"
    case "$first_kw" in
        HELP)
            _sql_expect_end 1 || return 1
            sql_print_help
            ;;
        SHOW)     _sql_exec_show ;;
        USE)      _sql_exec_use ;;
        DESCRIBE|DESC) _sql_exec_describe ;;
        CREATE)   _sql_exec_create ;;
        DROP)     _sql_exec_drop ;;
        INSERT)   _sql_exec_insert ;;
        SELECT)   _sql_exec_select ;;
        UPDATE)   _sql_exec_update ;;
        DELETE)   _sql_exec_delete ;;
        *)
            log_error "Unsupported SQL command: ${_sql_tokens[0]}"
            return 1
            ;;
    esac
}

sql_execute_script() {
    if (($# != 1)); then
        log_error 'Usage: sql_execute_script SQL_TEXT'
        return 2
    fi

    local sql_text="$1"
    local remainder='' stmt trimmed status=0
    local -a statements=()

    _sql_split_statements "$sql_text" statements remainder || return 1
    for stmt in "${statements[@]}"; do
        trimmed=$(_sql_trim "$stmt")
        [[ -z "$trimmed" ]] && continue
        sql_execute "$trimmed" || status=$?
    done

    trimmed=$(_sql_trim "$remainder")
    if [[ -n "$trimmed" ]]; then
        sql_execute "$trimmed" || status=$?
    fi
    return "$status"
}

sql_repl() {
    local line buffer='' prompt trimmed stmt upper_trimmed
    local -a statements=()

    ui_print_form_header 'SQL Mode' "End SQL statements with ';' (type HELP; or EXIT;)."

    while true; do
        if [[ -z "$buffer" ]]; then
            prompt="minidb [${connect_db_name}]>"
        else
            prompt='   ->'
        fi

        if ! ui_read_prompt "$prompt" line; then
            if [[ -n "$(_sql_trim "$buffer")" ]]; then
                log_warn 'Discarding incomplete SQL statement.'
            fi
            log_info 'Exiting SQL Mode.'
            return 0
        fi

        if [[ -z "$buffer" ]]; then
            trimmed=$(_sql_trim "$line")
            [[ -z "$trimmed" ]] && continue
            upper_trimmed="${trimmed^^}"
            case "$upper_trimmed" in
                EXIT|EXIT\;|QUIT|QUIT\;|\\Q)
                    log_info 'Exiting SQL Mode.'
                    return 0
                    ;;
                HELP|HELP\;|\\?)
                    sql_print_help
                    continue
                    ;;
            esac
        fi

        if [[ -n "$buffer" ]]; then
            buffer+=$'\n'"$line"
        else
            buffer="$line"
        fi

        _sql_split_statements "$buffer" statements buffer
        for stmt in "${statements[@]}"; do
            trimmed=$(_sql_trim "$stmt")
            [[ -z "$trimmed" ]] && continue
            upper_trimmed="${trimmed^^}"
            if [[ "$upper_trimmed" == 'EXIT' || "$upper_trimmed" == 'QUIT' ]]; then
                log_info 'Exiting SQL Mode.'
                return 0
            fi
            sql_execute "$trimmed" || true
        done
    done
}
