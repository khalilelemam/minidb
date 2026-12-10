#!/usr/bin/env bash

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

output="$(printf '0\n' | bash "$PROJECT_ROOT/bin/minidb")"

for item in 'Create Database' 'List Databases' 'Connect to Database' 'Drop Database'; do
    if [[ "$output" != *"$item"* ]]; then
        printf 'Expected menu item missing: %s\n' "$item" >&2
        exit 1
    fi
done

output="$(printf 'invalid\n0\n' | bash "$PROJECT_ROOT/bin/minidb" 2>&1)"
if [[ "$output" != *'Invalid option: invalid'* ]]; then
    printf 'Invalid menu selection was not reported.\n' >&2
    exit 1
fi

printf 'Menu tests passed.\n'
