#!/usr/bin/env bash

[[ -n "${_MINIDB_SRC_DATABASE_CLI_SH:-}" ]] && return 0
readonly _MINIDB_SRC_DATABASE_CLI_SH=1

DATABASE_CLI_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$DATABASE_CLI_DIR/../lib/ui.sh"
source "$DATABASE_CLI_DIR/database.sh"

create_database_form() {
    local db_name

    ui_print_form_header 'Create Database' 'Database names may use letters, numbers, and underscores.'
    if ! ui_read_prompt 'Database name:' db_name; then
        log_warn 'Database creation cancelled.'
        return 0
    fi

    create_database "$db_name"
}

connect_database_form() {
    local db_name

    ui_print_form_header 'Connect to Database' 'Choose an existing database to manage its tables.'
    if ! ui_read_prompt 'Database name:' db_name; then
        log_warn 'Connect cancelled.'
        return 1
    fi

    connect_database "$db_name"
}

drop_database_form() {
    local db_name confirm_status

    ui_print_form_header 'Drop Database' 'The database directory and all its tables will be removed.'
    if ! ui_read_prompt 'Database name:' db_name; then
        log_warn 'Database drop cancelled.'
        return 0
    fi

    if ! ui_confirm "Confirm drop database '$db_name'? [y/N]:" 0; then
        confirm_status=$?
        if ((confirm_status == 2)); then
            log_warn 'Database drop cancelled.'
        else
            log_info 'Database drop cancelled; no databases changed.'
        fi
        return 0
    fi

    drop_database "$db_name"
}
