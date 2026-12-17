#!/usr/bin/env bash
# shellcheck disable=SC2154
# Shared globals come from sourced modules.

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/project"
cp -R "$PROJECT_ROOT/src" "$PROJECT_ROOT/lib" "$TEST_ROOT/project/"
cp "$PROJECT_ROOT/minidb" "$TEST_ROOT/project/minidb"

source "$TEST_ROOT/project/src/database.sh"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

initialize_storage
[[ -d "$BASE_PATH/default" && -f "$BASE_PATH/default/.metadata" ]] ||
    fail 'initialize_storage did not create default database'

if create_database '' > /dev/null 2>&1 || create_database '1invalid' > /dev/null 2>&1 ||
    create_database 'bad-name' > /dev/null 2>&1 || create_database 'select' > /dev/null 2>&1; then
    fail 'create_database accepted an invalid database name'
fi
[[ ! -e "$BASE_PATH/select" ]] || fail 'create_database created a reserved-name database'

create_database app_db
[[ -d "$BASE_PATH/app_db" && -f "$BASE_PATH/app_db/.metadata" ]] ||
    fail 'create_database did not create directory and metadata'

if create_database app_db > /dev/null 2>&1; then
    fail 'create_database accepted duplicate database'
fi

db_list="$(list_databases)"
[[ "$db_list" == *'default'* && "$db_list" == *'app_db'* ]] ||
    fail 'list_databases did not list all databases'

db_table="$(print_databases)"
[[ "$db_table" == *'Databases'* && "$db_table" == *'app_db'* && "$db_table" == *'(2 rows)'* ]] ||
    fail 'print_databases did not render formatted table'

connect_database app_db
[[ "$connect_db_name" == 'app_db' && "$current_db" == "$BASE_PATH/app_db" ]] ||
    fail 'connect_database did not switch current database'

if connect_database missing_db > /dev/null 2>&1; then
    fail 'connect_database succeeded for missing database'
fi

if drop_database default > /dev/null 2>&1; then
    fail 'drop_database allowed dropping default database'
fi

drop_database app_db
[[ ! -e "$BASE_PATH/app_db" ]] ||
    fail 'drop_database did not remove database directory'
[[ "$connect_db_name" == 'default' && "$current_db" == "$BASE_PATH/default" ]] ||
    fail 'dropping connected database did not fall back to default'

cli_output="$(
    printf '2\ncli_db\n1\n3\ncli_db\n9\n4\ncli_db\nn\n4\ncli_db\ny\n6\n' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" 2>&1
)"
[[ "$cli_output" == *'[SUCCESS] Database created: cli_db'* ]] ||
    fail 'CLI did not create database'
[[ "$cli_output" == *'[SUCCESS] Connected to database: cli_db'* ]] ||
    fail 'CLI did not connect to database'
[[ "$cli_output" == *'Database drop cancelled; no databases changed.'* ]] ||
    fail 'CLI did not respect declined drop confirmation'
[[ "$cli_output" == *'[SUCCESS] Database dropped: cli_db'* ]] ||
    fail 'CLI did not drop database after confirmation'
[[ ! -e "$TEST_ROOT/project/databases/cli_db" ]] ||
    fail 'CLI drop left database directory behind'

reserved_cli_output="$(
    printf '2\nselect\n6\n' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" 2>&1
)"
[[ "$reserved_cli_output" == *'Reserved SQL keyword'* && ! -e "$TEST_ROOT/project/databases/select" ]] ||
    fail 'menu mode allowed a reserved database name'

printf 'Database operation tests passed.\n'
