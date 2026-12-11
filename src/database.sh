#!/usr/bin/env bash

DATABASE_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$DATABASE_MODULE_DIR/.." && pwd)"
source "$PROJECT_ROOT/lib/utils.sh"

declare -r BASE_PATH="$PROJECT_ROOT/databases"
connect_db_name="default"
export current_db="$BASE_PATH/$connect_db_name"

initialize_storage() {
    if ! mkdir -p -- "$BASE_PATH/default" || ! touch -- "$BASE_PATH/default/.metadata"; then
        printf 'Failed to initialize database storage at %s\n' "$BASE_PATH" >&2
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

create_database() {
    local db_name="${1-}"

    if ! _validate_database_name "$db_name"; then
        return 1
    elif _database_exists "$db_name"; then
        printf 'Database already exists: %s\n' "$db_name" >&2
        return 1
    fi

    if ! mkdir -- "$BASE_PATH/$db_name" || ! touch -- "$BASE_PATH/$db_name/.metadata"; then
        printf 'Failed to create database: %s\n' "$db_name" >&2
        return 1
    fi

    printf 'Database created: %s\n' "$db_name"
}

drop_database() {
    local db_name="${1-}"

    if ! _validate_database_name "$db_name"; then
        return 1
    elif [[ "$db_name" == "default" ]]; then
        printf 'Cannot drop the default database\n' >&2
        return 1
    elif ! _database_exists "$db_name"; then
        printf 'Database does not exist: %s\n' "$db_name" >&2
        return 1
    fi

    if ! rm -r -- "$BASE_PATH/$db_name"; then
        printf 'Failed to drop database: %s\n' "$db_name" >&2
        return 1
    fi

    if [[ "$connect_db_name" == "$db_name" ]]; then
        connect_db_name="default"
        current_db="$BASE_PATH/default"
        printf 'Disconnected from dropped database; connected to default.\n'
    fi

    printf 'Database dropped: %s\n' "$db_name"
}


print_databases() {
    local -a rows=()
    mapfile -t rows < <(list_databases)

    if ((${#rows[@]} == 0)); then
        printf 'No databases found\n'
        return 0
    fi

    local -a headers=("Databases")
    print_table headers rows
}


connect_database() {
    local db_name="${1-}"

    if ! _validate_database_name "$db_name"; then
        return 1
    elif ! _database_exists "$db_name"; then
        printf 'Database does not exist: %s\n' "$db_name" >&2
        return 1
    else
        connect_db_name="$db_name"
        current_db="$BASE_PATH/$db_name"
        printf 'Connected to database: %s\n' "$db_name"
    fi
}

_database_exists() {
    local db_name="${1-}"

    if ! _validate_database_name "$db_name"; then
        return 1
    fi

    [[ -d "${BASE_PATH}/${db_name}" ]]
}

_validate_database_name() {
    local db_name="$1"

    if [[ -z "$db_name" ]]; then
        printf 'Database name is required\n' >&2
        return 1
    fi

    if [[ "$db_name" =~ ^[0-9] ]]; then
        printf 'Database name cannot start with a number\n' >&2
        return 1
    fi

    if [[ ! "$db_name" =~ ^[a-zA-Z0-9_]+$ ]]; then
        printf 'Invalid database name. Only alphanumeric characters and underscores are allowed.\n' >&2
        return 1
    fi

    return 0
}
