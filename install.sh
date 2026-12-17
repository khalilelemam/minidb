#!/usr/bin/env bash
# shellcheck disable=SC2016
# Single-quoted snippets below are written verbatim to the launcher or printed
# for the user to copy, so they must not expand while the installer runs.

set -Eeuo pipefail

REPO="${MINIDB_REPO:-khalilelemam/minidb}"
PREFIX="${PREFIX:-$HOME/.local}"
REQUESTED_REF="${MINIDB_REF:-}"
FORCE_REMOTE=0
SCRIPT_DIR=''
SOURCE_DIR=''
TMP_DIR=''

if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != 'dumb' ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_RED=$'\033[1;31m'
    C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'
    C_BLUE=$'\033[1;34m'
    C_MAGENTA=$'\033[1;35m'
    C_CYAN=$'\033[1;36m'
else
    C_RESET=''
    C_BOLD=''
    C_DIM=''
    C_RED=''
    C_GREEN=''
    C_YELLOW=''
    C_BLUE=''
    C_MAGENTA=''
    C_CYAN=''
fi

cleanup() {
    if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
        rm -rf -- "$TMP_DIR"
    fi
}
trap cleanup EXIT

info() {
    printf '  %s◆%s %s\n' "$C_CYAN" "$C_RESET" "$1"
}

success() {
    printf '  %s✔%s %s\n' "$C_GREEN" "$C_RESET" "$1"
}

warn() {
    printf '  %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$1"
}

error() {
    printf '  %s✖%s %s\n' "$C_RED" "$C_RESET" "$1" >&2
}

print_banner() {
    printf '\n'
    printf '%s  __  __ _       _ ____  ____%s\n' "$C_CYAN" "$C_RESET"
    printf '%s |  \/  (_)_ __ (_)  _ \| __ )%s\n' "$C_CYAN" "$C_RESET"
    printf '%s | |\/| | |  _ \| | | | |  _ \%s\n' "$C_BLUE" "$C_RESET"
    printf '%s | |  | | | | | | | |_| | |_) |%s\n' "$C_BLUE" "$C_RESET"
    printf '%s |_|  |_|_|_| |_|_|____/|____/%s\n' "$C_MAGENTA" "$C_RESET"
    printf '  %sfile-backed database • pure Bash • interactive menu + SQL Mode%s\n\n' "$C_DIM" "$C_RESET"
}

usage() {
    print_banner
    cat << EOF
  Install MiniDB for the current user or a custom prefix.

  Usage:
    curl -fsSL https://raw.githubusercontent.com/${REPO}/main/install.sh | bash
    curl -fsSL https://raw.githubusercontent.com/${REPO}/main/install.sh | bash -s -- [OPTIONS]
    ./install.sh [OPTIONS]

  Options:
    --prefix DIR   Install to DIR/bin/minidb and DIR/share/minidb
                   (default: ~/.local)
    --ref REF      Git tag or branch to install when run remotely
                   (default: latest GitHub release, or main)
    --remote       Force a remote download even from a local checkout
    -h, --help     Show this help

  Environment:
    PREFIX, MINIDB_REF, MINIDB_REPO, MINIDB_ARCHIVE_URL, NO_COLOR
EOF
}

pretty_path() {
    if [[ "$1" == "$HOME" ]]; then
        printf '~'
    elif [[ "$1" == "$HOME/"* ]]; then
        printf '%s/%s' '~' "${1#"$HOME/"}"
    else
        printf '%s' "$1"
    fi
}

fetch_url() {
    if command -v curl > /dev/null 2>&1; then
        curl -fsSL --retry 2 --connect-timeout 10 "$1"
    else
        wget -qO- "$1"
    fi
}

while (($# > 0)); do
    case "$1" in
        --prefix)
            if (($# < 2)) || [[ -z "$2" ]]; then
                error '--prefix requires a directory'
                exit 2
            fi
            PREFIX="$2"
            shift 2
            ;;
        --prefix=*)
            PREFIX="${1#--prefix=}"
            if [[ -z "$PREFIX" ]]; then
                error '--prefix requires a directory'
                exit 2
            fi
            shift
            ;;
        --ref)
            if (($# < 2)) || [[ -z "$2" ]]; then
                error '--ref requires a tag or branch name'
                exit 2
            fi
            REQUESTED_REF="$2"
            shift 2
            ;;
        --ref=*)
            REQUESTED_REF="${1#--ref=}"
            if [[ -z "$REQUESTED_REF" ]]; then
                error '--ref requires a tag or branch name'
                exit 2
            fi
            shift
            ;;
        --remote)
            FORCE_REMOTE=1
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            error "Unknown option: $1"
            printf '  Run with --help for usage.\n' >&2
            exit 2
            ;;
    esac
done

# When this file is executed from a checkout, install those local files.
# When it is piped from curl (BASH_SOURCE points at /dev/fd/...), download
# the requested release or branch instead.
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [[ "$FORCE_REMOTE" == '0' && -n "$SCRIPT_PATH" && "$SCRIPT_PATH" != /dev/fd/* &&
    "$SCRIPT_PATH" != /dev/stdin && -f "$SCRIPT_PATH" ]]; then
    CANDIDATE_DIR="$(cd -- "$(dirname -- "$SCRIPT_PATH")" && pwd)"
    if [[ -f "$CANDIDATE_DIR/minidb" && -d "$CANDIDATE_DIR/lib" && -d "$CANDIDATE_DIR/src" ]]; then
        SCRIPT_DIR="$CANDIDATE_DIR"
    fi
fi

if [[ -n "$SCRIPT_DIR" ]]; then
    SOURCE_DIR="$SCRIPT_DIR"
    info 'Using local MiniDB source'
else
    if ! command -v tar > /dev/null 2>&1; then
        error 'tar is required to install MiniDB.'
        exit 1
    fi
    if ! command -v curl > /dev/null 2>&1 && ! command -v wget > /dev/null 2>&1; then
        error 'curl or wget is required to install MiniDB.'
        exit 1
    fi

    TMP_DIR="$(mktemp -d)"
    archive_url="${MINIDB_ARCHIVE_URL:-}"
    label=''
    latest_tag=''

    if [[ -n "$archive_url" ]]; then
        label='custom archive'
    else
        if [[ -n "$REQUESTED_REF" ]]; then
            label="$REQUESTED_REF"
        else
            latest_json="$(fetch_url "https://api.github.com/repos/${REPO}/releases/latest" 2> /dev/null || true)"
            latest_tag="$(printf '%s\n' "$latest_json" |
                sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
            if [[ -n "$latest_tag" ]]; then
                label="latest release ($latest_tag)"
            else
                label='main branch'
                REQUESTED_REF='main'
            fi
        fi
        archive_url="https://github.com/${REPO}/archive/${REQUESTED_REF:-$latest_tag}.tar.gz"
    fi

    info "Downloading MiniDB ($label)"
    if ! fetch_url "$archive_url" | tar -xz -C "$TMP_DIR" 2> /dev/null; then
        error "Could not download MiniDB from $archive_url"
        exit 1
    fi

    SOURCE_DIR="$(find "$TMP_DIR" -mindepth 1 -maxdepth 1 -type d -print -quit)"
    if [[ -z "$SOURCE_DIR" || ! -f "$SOURCE_DIR/minidb" || ! -d "$SOURCE_DIR/lib" || ! -d "$SOURCE_DIR/src" ]]; then
        error 'The downloaded archive did not contain a MiniDB source tree.'
        exit 1
    fi
    success 'Downloaded source'
fi

version="$(awk -F'"' '/^readonly MINIDB_VERSION=/{print $2; exit}' "$SOURCE_DIR/minidb")"
if [[ -n "$version" ]]; then
    info "Installing MiniDB v$version into $(pretty_path "$PREFIX")"
else
    info "Installing MiniDB into $(pretty_path "$PREFIX")"
fi

mkdir -p -- "$PREFIX"
PREFIX="$(cd -- "$PREFIX" && pwd)"
APP_DIR="$PREFIX/share/minidb"
BIN_DIR="$PREFIX/bin"
LAUNCHER="$BIN_DIR/minidb"

mkdir -p -- "$APP_DIR" "$BIN_DIR"
rm -rf -- "${APP_DIR:?}/lib" "${APP_DIR:?}/src"
cp -- "$SOURCE_DIR/minidb" "$APP_DIR/minidb"
cp -R -- "$SOURCE_DIR/lib" "$APP_DIR/lib"
cp -R -- "$SOURCE_DIR/src" "$APP_DIR/src"
for doc in README.md LICENSE; do
    if [[ -f "$SOURCE_DIR/$doc" ]]; then
        cp -- "$SOURCE_DIR/$doc" "$APP_DIR/$doc"
    fi
done
if [[ -f "$SOURCE_DIR/install.sh" ]]; then
    cp -- "$SOURCE_DIR/install.sh" "$APP_DIR/install.sh"
    chmod 0755 -- "$APP_DIR/install.sh"
fi
chmod 0755 -- "$APP_DIR/minidb"
success 'Application files copied'

{
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'set -euo pipefail'
    printf '%s\n' 'if [[ -z "${MINIDB_DATA_DIR:-}" ]]; then'
    printf '%s\n' '    export MINIDB_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/minidb/databases"'
    printf '%s\n' 'fi'
    printf 'exec bash %q "$@"\n' "$APP_DIR/minidb"
} > "$LAUNCHER"
chmod 0755 -- "$LAUNCHER"
success "Launcher created at $(pretty_path "$LAUNCHER")"

DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/minidb/databases"
printf '\n%s────────────────────────────────────────────────────%s\n' "$C_GREEN" "$C_RESET"
if [[ -n "$version" ]]; then
    printf '  %s✔ MiniDB v%s is installed and ready!%s\n' "$C_GREEN" "$version" "$C_RESET"
else
    printf '  %s✔ MiniDB is installed and ready!%s\n' "$C_GREEN" "$C_RESET"
fi
printf '%s────────────────────────────────────────────────────%s\n' "$C_GREEN" "$C_RESET"
printf '  %sLauncher%s  %s\n' "$C_BOLD" "$C_RESET" "$(pretty_path "$LAUNCHER")"
printf '  %sData%s      %s\n' "$C_BOLD" "$C_RESET" "$(pretty_path "$DATA_DIR")"
if [[ -n "$version" ]]; then
    printf '  %sVersion%s   %s\n' "$C_BOLD" "$C_RESET" "$version"
fi
printf '\n'

if [[ ":$PATH:" == *":$BIN_DIR:"* ]]; then
    success "Run 'minidb --help' to get started."
else
    warn "$(pretty_path "$BIN_DIR") is not on your PATH yet."
    printf '    Add this line to your shell profile (~/.bashrc or ~/.zshrc):\n\n'
    printf '      %sexport PATH="%s:$PATH"%s\n\n' "$C_CYAN" "$BIN_DIR" "$C_RESET"
    printf '    Then restart your shell, or run MiniDB directly:\n\n'
    printf '      %s%s --help%s\n\n' "$C_CYAN" "$LAUNCHER" "$C_RESET"
fi
