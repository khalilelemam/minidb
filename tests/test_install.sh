#!/usr/bin/env bash
# shellcheck disable=SC2034
# Test variables are passed by name to functions.

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEST_ROOT"' EXIT

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

PREFIX="$TEST_ROOT/prefix"
bash "$PROJECT_ROOT/install.sh" --prefix "$PREFIX" > /dev/null
[[ -x "$PREFIX/bin/minidb" ]] || fail 'install.sh did not create an executable launcher'
[[ -f "$PREFIX/share/minidb/minidb" && -d "$PREFIX/share/minidb/src" &&
    -d "$PREFIX/share/minidb/lib" ]] ||
    fail 'install.sh did not copy the application files'

version_out="$("$PREFIX/bin/minidb" --version 2>&1)"
[[ "$version_out" == 'minidb 1.0.0' ]] ||
    fail 'installed launcher returned the wrong version'

create_out="$(
    unset MINIDB_DATA_DIR
    NO_COLOR=1 XDG_DATA_HOME="$TEST_ROOT/xdg" "$PREFIX/bin/minidb" \
        -e "CREATE DATABASE demo; USE demo; CREATE TABLE items (id int PRIMARY KEY, name string); INSERT INTO items VALUES (1, 'pen'); SELECT * FROM items;"
)" 2>&1
[[ "$create_out" == *'pen'* && -d "$TEST_ROOT/xdg/minidb/databases/demo" ]] ||
    fail 'installed CLI failed to use the XDG data directory'

custom_out="$(
    NO_COLOR=1 MINIDB_DATA_DIR="$TEST_ROOT/custom-data" "$PREFIX/bin/minidb" \
        -e 'CREATE DATABASE custom; SHOW DATABASES;' 2>&1
)"
[[ "$custom_out" == *'custom'* && -d "$TEST_ROOT/custom-data/custom" ]] ||
    fail 'installed CLI did not respect MINIDB_DATA_DIR'

printf 'Install tests passed.\n'
