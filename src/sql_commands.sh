#!/usr/bin/env bash
# shellcheck disable=SC2154
# SQL globals come from database.sh and the token arrays declared in sql_execute.

[[ -n "${_MINIDB_SRC_SQL_COMMANDS_SH:-}" ]] && return 0
readonly _MINIDB_SRC_SQL_COMMANDS_SH=1

SQL_COMMANDS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$SQL_COMMANDS_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/typing.sh"
source "$MINIDB_ROOT/lib/validation.sh"
source "$SQL_COMMANDS_DIR/database.sh"
source "$SQL_COMMANDS_DIR/table.sh"
source "$SQL_COMMANDS_DIR/sql_parser.sh"

# A failed USE leaves the previous database selected, and dropping the active
# database implicitly switches storage to default. SQL tracks whether the
# target is still verified so later statements cannot write to a stale or
# implicit database without an explicit successful USE. The storage layer also
# exposes db_selection_fallback for a drop performed outside SQL (for example,
# from the main menu).
_sql_target_verified=1

_sql_invalidate_target() {
    _sql_target_verified=0
    log_warn 'Database target is unverified; run USE <database> before table commands.'
}

_sql_require_target() {
    if [[ "${_sql_target_verified:-1}" != '1' || "${db_selection_fallback:-0}" == '1' ]]; then
        log_error 'No verified database selected; run USE <database> before table commands.'
        return 1
    fi
}

# Validate that a parsed literal kind is compatible with a column type and
# write the normalized value to OUTPUT_VAR. This keeps SQL syntax strict without
# duplicating the storage layer's numeric/boolean validation.
_sql_validate_literal_for_column() {
    if (($# != 5)); then
        log_error 'Usage: _sql_validate_literal_for_column COLUMN TYPE VALUE KIND OUTPUT_VAR'
        return 2
    fi

    local _svl_col="$1"
    local _svl_type="$2"
    local _svl_value="$3"
    local _svl_kind="$4"
    local _svl_out_name="$5"

    validate_var_name "$_svl_out_name" 'Validated value output' || return 2
    local -n _svl_out_ref="$_svl_out_name"

    case "$_svl_type" in
        string)
            if [[ "$_svl_kind" != 'string' ]]; then
                log_error "Column '$_svl_col' has type string; string values must be single-quoted"
                return 1
            fi
            ;;
        int | decimal)
            if [[ "$_svl_kind" != 'number' ]]; then
                log_error "Column '$_svl_col' has type $_svl_type; expected an unquoted numeric literal"
                return 1
            fi
            validate_type "$_svl_value" "$_svl_type" || return 1
            ;;
        boolean)
            if [[ "$_svl_kind" != 'boolean' ]]; then
                log_error "Column '$_svl_col' has type boolean; expected true or false"
                return 1
            fi
            ;;
        *)
            log_error "Unsupported column type: $_svl_type"
            return 1
            ;;
    esac

    _svl_out_ref="$_svl_value"
}

sql_exec_show() {
    local idx=1

    if sql_parse_is_keyword "$idx" 'DATABASES'; then
        sql_parse_expect_end $((idx + 1)) || return 1
        print_databases
    elif sql_parse_is_keyword "$idx" 'TABLES'; then
        sql_parse_expect_end $((idx + 1)) || return 1
        _sql_require_target || return 1
        print_tables
    else
        log_error 'Expected DATABASES or TABLES after SHOW'
        return 1
    fi
}

sql_exec_use() {
    local db_name

    # Revoke the previous target before parsing, so even a USE rejected by the
    # parser (missing name, reserved keyword, or trailing tokens) cannot leave
    # later statements writing to the old database.
    _sql_target_verified=0
    if ! sql_parse_expect_identifier 1 'Database' db_name ||
        ! sql_parse_expect_end 2; then
        _sql_invalidate_target
        return 1
    fi

    if connect_database "$db_name"; then
        _sql_target_verified=1
    else
        _sql_invalidate_target
        return 1
    fi
}

sql_exec_describe() {
    local table_name

    sql_parse_expect_identifier 1 'Table' table_name || return 1
    sql_parse_expect_end 2 || return 1
    _sql_require_target || return 1
    describe_table "$table_name"
}

sql_exec_create() {
    local idx=1 target_name col_name col_type primary_key='' closed=0
    local -A column_types=()
    local -a column_order=()

    if sql_parse_is_keyword "$idx" 'DATABASE'; then
        sql_parse_expect_identifier $((idx + 1)) 'Database' target_name || return 1
        sql_parse_expect_end $((idx + 2)) || return 1
        create_database "$target_name"
        return $?
    fi

    sql_parse_expect_keyword "$idx" 'TABLE' || return 1
    _sql_require_target || return 1
    ((idx += 1))
    sql_parse_expect_identifier "$idx" 'Table' target_name || return 1
    ((idx += 1))
    sql_parse_expect_punct "$idx" '(' || return 1
    ((idx += 1))

    while ((idx < _sql_count)); do
        if sql_parse_is_keyword "$idx" 'PRIMARY'; then
            ((idx += 1))
            sql_parse_expect_keyword "$idx" 'KEY' || return 1
            ((idx += 1))
            sql_parse_expect_punct "$idx" '(' || return 1
            ((idx += 1))
            sql_parse_expect_identifier "$idx" 'Column' col_name || return 1
            ((idx += 1))
            sql_parse_expect_punct "$idx" ')' || return 1
            ((idx += 1))

            if [[ -n "$primary_key" ]]; then
                log_error 'Multiple PRIMARY KEY definitions are not allowed'
                return 1
            fi
            primary_key="$col_name"
        else
            sql_parse_expect_identifier "$idx" 'Column' col_name || return 1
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

            if sql_parse_is_keyword "$idx" 'PRIMARY'; then
                ((idx += 1))
                sql_parse_expect_keyword "$idx" 'KEY' || return 1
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
            closed=1
            break
        else
            log_error "Expected ',' or ')' in CREATE TABLE definition"
            return 1
        fi
    done

    if ((closed == 0)); then
        log_error "Expected ')' at end of CREATE TABLE definition"
        return 1
    fi
    sql_parse_expect_end "$idx" || return 1
    if ((${#column_order[@]} == 0)); then
        log_error 'CREATE TABLE requires at least one column'
        return 1
    fi
    if [[ -z "$primary_key" ]]; then
        log_error 'CREATE TABLE requires a PRIMARY KEY'
        return 1
    fi

    create_table "$target_name" column_types column_order "$primary_key"
}

sql_exec_drop() {
    local idx=1 target_name was_active=0

    if sql_parse_is_keyword "$idx" 'DATABASE'; then
        sql_parse_expect_identifier $((idx + 1)) 'Database' target_name || return 1
        sql_parse_expect_end $((idx + 2)) || return 1
        if [[ "$connect_db_name" == "$target_name" ]]; then
            was_active=1
        fi
        drop_database "$target_name" || return $?
        if ((was_active)); then
            _sql_invalidate_target
        fi
    elif sql_parse_is_keyword "$idx" 'TABLE'; then
        sql_parse_expect_identifier $((idx + 1)) 'Table' target_name || return 1
        sql_parse_expect_end $((idx + 2)) || return 1
        _sql_require_target || return 1
        drop_table "$target_name"
    else
        log_error 'Expected DATABASE or TABLE after DROP'
        return 1
    fi
}

sql_exec_insert() {
    _sql_require_target || return 1
    local idx=1 table_name col_name primary_key val val_kind normalized i
    local -a insert_cols=() insert_vals=() insert_kinds=() column_order=() missing_cols=()
    local -A column_types=() row_values=()

    sql_parse_expect_keyword "$idx" 'INTO' || return 1
    ((idx += 1))
    sql_parse_expect_identifier "$idx" 'Table' table_name || return 1
    ((idx += 1))

    if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == '(' ]]; then
        ((idx += 1))
        while true; do
            sql_parse_expect_identifier "$idx" 'Column' col_name || return 1
            insert_cols+=("$col_name")
            ((idx += 1))
            if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
                ((idx += 1))
                continue
            fi
            sql_parse_expect_punct "$idx" ')' || return 1
            ((idx += 1))
            break
        done
    fi

    sql_parse_expect_keyword "$idx" 'VALUES' || return 1
    ((idx += 1))
    sql_parse_expect_punct "$idx" '(' || return 1
    ((idx += 1))

    while true; do
        sql_parse_expect_value "$idx" val val_kind || return 1
        insert_vals+=("$val")
        insert_kinds+=("$val_kind")
        ((idx += 1))
        if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
            ((idx += 1))
            continue
        fi
        sql_parse_expect_punct "$idx" ')' || return 1
        ((idx += 1))
        break
    done

    sql_parse_expect_end "$idx" || return 1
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
        _sql_validate_literal_for_column "$col_name" "${column_types[$col_name]}" \
            "${insert_vals[i]}" "${insert_kinds[i]}" normalized || return 1
        row_values["$col_name"]="$normalized"
    done

    for col_name in "${column_order[@]}"; do
        if [[ ! -v "row_values[$col_name]" ]]; then
            missing_cols+=("$col_name")
        fi
    done
    if ((${#missing_cols[@]} > 0)); then
        log_error "INSERT must provide a value for every column; missing: ${missing_cols[*]}"
        return 1
    fi

    insert_into_table "$table_name" row_values
}

sql_exec_select() {
    _sql_require_target || return 1
    local idx=1 table_name col_name
    local has_where=0 where_col='' where_op='' where_val='' where_kind=''
    local primary_key
    local -a selected_cols=() column_order=()
    local -A column_types=()

    if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == '*' ]]; then
        ((idx += 1))
    else
        while true; do
            sql_parse_expect_identifier "$idx" 'Column' col_name || return 1
            selected_cols+=("$col_name")
            ((idx += 1))
            if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
                ((idx += 1))
                continue
            fi
            break
        done
    fi

    sql_parse_expect_keyword "$idx" 'FROM' || return 1
    ((idx += 1))
    sql_parse_expect_identifier "$idx" 'Table' table_name || return 1
    ((idx += 1))

    sql_parse_where_clause "$idx" has_where where_col where_op where_val where_kind idx || return 1
    sql_parse_expect_end "$idx" || return 1

    if ((has_where)); then
        get_table_schema "$table_name" column_types column_order primary_key || return 1
        if [[ -v "column_types[$where_col]" ]]; then
            _sql_validate_literal_for_column "$where_col" "${column_types[$where_col]}" \
                "$where_val" "$where_kind" where_val || return 1
        fi
        select_from_table "$table_name" selected_cols "$where_col" "$where_op" "$where_val"
    else
        select_from_table "$table_name" selected_cols
    fi
}

sql_exec_update() {
    _sql_require_target || return 1
    local idx=1 table_name col_name primary_key val val_kind normalized
    local has_where=0 where_col='' where_op='' where_val='' where_kind=''
    local -A changes=() change_kinds=() column_types=()
    local -a column_order=()

    sql_parse_expect_identifier "$idx" 'Table' table_name || return 1
    ((idx += 1))
    sql_parse_expect_keyword "$idx" 'SET' || return 1
    ((idx += 1))

    while true; do
        sql_parse_expect_identifier "$idx" 'Column' col_name || return 1
        ((idx += 1))
        if ((idx >= _sql_count)) || [[ "${_sql_kinds[idx]}" != 'OP' || "${_sql_tokens[idx]}" != '=' ]]; then
            log_error "Expected '=' after column '$col_name' in UPDATE"
            return 1
        fi
        ((idx += 1))
        sql_parse_expect_value "$idx" val val_kind || return 1
        if [[ -v "changes[$col_name]" ]]; then
            log_error "Duplicate column in UPDATE: $col_name"
            return 1
        fi
        changes["$col_name"]="$val"
        change_kinds["$col_name"]="$val_kind"
        ((idx += 1))

        if ((idx < _sql_count)) && [[ "${_sql_kinds[idx]}" == 'PUNCT' && "${_sql_tokens[idx]}" == ',' ]]; then
            ((idx += 1))
            continue
        fi
        break
    done

    sql_parse_where_clause "$idx" has_where where_col where_op where_val where_kind idx || return 1
    sql_parse_expect_end "$idx" || return 1

    get_table_schema "$table_name" column_types column_order primary_key || return 1

    for col_name in "${!changes[@]}"; do
        if [[ -v "column_types[$col_name]" ]]; then
            _sql_validate_literal_for_column "$col_name" "${column_types[$col_name]}" \
                "${changes[$col_name]}" "${change_kinds[$col_name]}" normalized || return 1
            changes["$col_name"]="$normalized"
        fi
    done
    if ((has_where)) && [[ -v "column_types[$where_col]" ]]; then
        _sql_validate_literal_for_column "$where_col" "${column_types[$where_col]}" \
            "$where_val" "$where_kind" normalized || return 1
        where_val="$normalized"
    fi

    if ((has_where)); then
        update_table "$table_name" changes "$where_col" "$where_op" "$where_val"
    else
        update_all_rows "$table_name" changes
    fi
}

sql_exec_delete() {
    _sql_require_target || return 1
    local idx=1 table_name
    local has_where=0 where_col='' where_op='' where_val='' where_kind=''
    local primary_key
    local -A column_types=()
    local -a column_order=()

    sql_parse_expect_keyword "$idx" 'FROM' || return 1
    ((idx += 1))
    sql_parse_expect_identifier "$idx" 'Table' table_name || return 1
    ((idx += 1))

    sql_parse_where_clause "$idx" has_where where_col where_op where_val where_kind idx || return 1
    sql_parse_expect_end "$idx" || return 1

    if ((has_where)); then
        get_table_schema "$table_name" column_types column_order primary_key || return 1
        if [[ -v "column_types[$where_col]" ]]; then
            _sql_validate_literal_for_column "$where_col" "${column_types[$where_col]}" \
                "$where_val" "$where_kind" where_val || return 1
        fi
        delete_from_table "$table_name" "$where_col" "$where_op" "$where_val"
    else
        delete_all_rows "$table_name"
    fi
}
