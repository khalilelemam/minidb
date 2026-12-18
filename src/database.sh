#!/usr/bin/env bash
# shellcheck disable=SC2034
# Some variables are passed by name to UI helpers or read by other modules.

[[ -n "${_MINIDB_SRC_DATABASE_SH:-}" ]] && return 0
readonly _MINIDB_SRC_DATABASE_SH=1

DATABASE_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$DATABASE_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"
source "$MINIDB_ROOT/lib/ui.sh"
source "$MINIDB_ROOT/lib/validation.sh"

declare -r BASE_PATH="${MINIDB_DATA_DIR:-$MINIDB_ROOT/databases}"
connect_db_name="default"
# Set when storage silently falls back to default because the active database
# was dropped. SQL Mode checks this so the fallback is not treated as a target
# the user explicitly selected.
db_selection_fallback=0
export current_db="$BASE_PATH/$connect_db_name"

initialize_storage() {
    if ! mkdir -p -- "$BASE_PATH/default" || ! touch -- "$BASE_PATH/default/.metadata"; then
        log_error "Failed to initialize database storage at $BASE_PATH"
        return 1
    fi
}

list_databases() {
    local database_path

    for database_path in "$BASE_PATH"/*; do
        [[ -d "$database_path" ]] || continue
        printf '%s\n' "${database_path##*/}"
    done
}

print_databases() {
    local -a rows=()
    mapfile -t rows < <(list_databases)

    if ((${#rows[@]} == 0)); then
        log_info 'No databases found.'
        return 0
    fi

    local -a headers=("Databases")
    print_table headers rows
}

create_database() {
    local db_name="${1-}"

    if ! validate_new_identifier "$db_name" "Database"; then
        return 1
    elif _database_exists "$db_name"; then
        log_warn "Database already exists: $db_name"
        return 1
    fi

    if ! mkdir -- "$BASE_PATH/$db_name" || ! touch -- "$BASE_PATH/$db_name/.metadata"; then
        log_error "Failed to create database: $db_name"
        return 1
    fi

    log_success "Database created: $db_name"
}

drop_database() {
    local db_name="${1-}"

    if ! _validate_database_name "$db_name"; then
        return 1
    elif [[ "$db_name" == "default" ]]; then
        log_warn 'Cannot drop the default database'
        return 1
    elif ! _database_exists "$db_name"; then
        log_warn "Database does not exist: $db_name"
        return 1
    fi

    if ! rm -r -- "${BASE_PATH:?}/${db_name:?}"; then
        log_error "Failed to drop database: $db_name"
        return 1
    fi

    if [[ "$connect_db_name" == "$db_name" ]]; then
        connect_db_name="default"
        current_db="$BASE_PATH/default"
        db_selection_fallback=1
        log_info 'Disconnected from dropped database; connected to default.'
    fi

    log_success "Database dropped: $db_name"
}

connect_database() {
    local db_name="${1-}"

    if ! _validate_database_name "$db_name"; then
        return 1
    elif ! _database_exists "$db_name"; then
        log_warn "Database does not exist: $db_name"
        return 1
    fi

    connect_db_name="$db_name"
    current_db="$BASE_PATH/$db_name"
    db_selection_fallback=0
    log_success "Connected to database: $db_name"
}

_database_exists() {
    local db_name="${1-}"

    _validate_database_name "$db_name" || return 1
    [[ -d "${BASE_PATH}/${db_name}" ]]
}

_validate_database_name() {
    local db_name="${1-}"

    if [[ -z "$db_name" ]]; then
        log_error 'Database name is required'
        return 1
    fi

    validate_identifier "$db_name" "Database"
}
