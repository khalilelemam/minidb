#!/usr/bin/env bash
# shellcheck disable=SC2016
# Single-quoted lines below are literal launcher or shell snippets written to disk.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"

usage() {
    cat << 'EOF'
Install MiniDB for the current user or a custom prefix.

Usage:
  ./install.sh [--prefix DIR]

Options:
  --prefix DIR   Install the launcher to DIR/bin and app files to DIR/share/minidb
  -h, --help     Show this help

Environment:
  PREFIX         Same as --prefix (default: $HOME/.local)
EOF
}

while (($# > 0)); do
    case "$1" in
        --prefix)
            if (($# < 2)) || [[ -z "$2" ]]; then
                printf 'Error: --prefix requires a directory\n' >&2
                exit 2
            fi
            PREFIX="$2"
            shift 2
            ;;
        --prefix=*)
            PREFIX="${1#--prefix=}"
            if [[ -z "$PREFIX" ]]; then
                printf 'Error: --prefix requires a directory\n' >&2
                exit 2
            fi
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            printf 'Error: unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

for required in minidb lib src; do
    if [[ ! -e "$SCRIPT_DIR/$required" ]]; then
        printf 'Error: %s is missing from %s\n' "$required" "$SCRIPT_DIR" >&2
        exit 1
    fi
done

mkdir -p -- "$PREFIX"
PREFIX="$(cd -- "$PREFIX" && pwd)"
APP_DIR="$PREFIX/share/minidb"
BIN_DIR="$PREFIX/bin"
LAUNCHER="$BIN_DIR/minidb"

mkdir -p -- "$APP_DIR" "$BIN_DIR"
rm -rf -- "${APP_DIR:?}/lib" "${APP_DIR:?}/src"
cp -- "$SCRIPT_DIR/minidb" "$APP_DIR/minidb"
cp -R -- "$SCRIPT_DIR/lib" "$APP_DIR/lib"
cp -R -- "$SCRIPT_DIR/src" "$APP_DIR/src"
for doc in README.md LICENSE; do
    if [[ -f "$SCRIPT_DIR/$doc" ]]; then
        cp -- "$SCRIPT_DIR/$doc" "$APP_DIR/$doc"
    fi
done
chmod 0755 -- "$APP_DIR/minidb"

{
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'set -euo pipefail'
    printf '%s\n' 'if [[ -z "${MINIDB_DATA_DIR:-}" ]]; then'
    printf '%s\n' '    export MINIDB_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/minidb/databases"'
    printf '%s\n' 'fi'
    printf 'exec bash %q "$@"\n' "$APP_DIR/minidb"
} > "$LAUNCHER"
chmod 0755 -- "$LAUNCHER"

printf 'MiniDB installed successfully.\n'
printf '  Launcher: %s\n' "$LAUNCHER"
printf '  App dir:  %s\n' "$APP_DIR"
printf '  Data dir: %s (default; override with MINIDB_DATA_DIR)\n' \
    "${XDG_DATA_HOME:-$HOME/.local/share}/minidb/databases"
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    printf '\nAdd MiniDB to your PATH:\n'
    printf '  export PATH="%s:$PATH"\n' "$BIN_DIR"
fi
