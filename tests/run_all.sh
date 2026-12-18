#!/usr/bin/env bash

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

printf 'Running syntax checks...\n'
bash -n "$PROJECT_ROOT/minidb" \
    "$PROJECT_ROOT/install.sh" \
    "$PROJECT_ROOT"/lib/*.sh \
    "$PROJECT_ROOT"/src/*.sh \
    "$PROJECT_ROOT"/tests/*.sh

printf 'Running unit and integration tests...\n'
bash "$PROJECT_ROOT/tests/test_validation_and_ui.sh"
bash "$PROJECT_ROOT/tests/test_database_operations.sh"
bash "$PROJECT_ROOT/tests/test_table_operations.sh"
bash "$PROJECT_ROOT/tests/test_sql.sh"
bash "$PROJECT_ROOT/tests/test_install.sh"

printf 'All MiniDB tests passed.\n'
