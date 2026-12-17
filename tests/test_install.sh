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
    -d "$PREFIX/share/minidb/lib" && -f "$PREFIX/share/minidb/install.sh" ]] ||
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

# Remote install path (curl | bash) using a local archive instead of the network.
REMOTE_SOURCE_PARENT="$TEST_ROOT/remote-source"
REMOTE_SOURCE="$REMOTE_SOURCE_PARENT/minidb-test"
mkdir -p "$REMOTE_SOURCE"
cp -- "$PROJECT_ROOT/minidb" "$REMOTE_SOURCE/minidb"
cp -R -- "$PROJECT_ROOT/lib" "$REMOTE_SOURCE/lib"
cp -R -- "$PROJECT_ROOT/src" "$REMOTE_SOURCE/src"
cp -- "$PROJECT_ROOT/install.sh" "$REMOTE_SOURCE/install.sh"
cp -- "$PROJECT_ROOT/README.md" "$REMOTE_SOURCE/README.md"
cp -- "$PROJECT_ROOT/LICENSE" "$REMOTE_SOURCE/LICENSE"
tar -czf "$TEST_ROOT/minidb-test.tar.gz" -C "$REMOTE_SOURCE_PARENT" minidb-test

REMOTE_INSTALLER_DIR="$TEST_ROOT/remote-installer"
REMOTE_PREFIX="$TEST_ROOT/remote-prefix"
mkdir -p "$REMOTE_INSTALLER_DIR"
cp -- "$PROJECT_ROOT/install.sh" "$REMOTE_INSTALLER_DIR/install.sh"
if command -v cygpath > /dev/null 2>&1; then
    archive_url="file://$(cygpath -m "$TEST_ROOT/minidb-test.tar.gz")"
else
    archive_url="file://$TEST_ROOT/minidb-test.tar.gz"
fi

if ! MINIDB_ARCHIVE_URL="$archive_url" NO_COLOR=1 \
    bash "$REMOTE_INSTALLER_DIR/install.sh" --prefix "$REMOTE_PREFIX" \
    > "$TEST_ROOT/remote-install.log" 2>&1; then
    cat "$TEST_ROOT/remote-install.log" >&2
    fail 'remote install.sh failed'
fi
[[ -x "$REMOTE_PREFIX/bin/minidb" ]] ||
    fail 'remote install.sh did not create an executable launcher'
[[ "$("$REMOTE_PREFIX/bin/minidb" --version 2>&1)" == 'minidb 1.0.0' ]] ||
    fail 'remote install.sh installed the wrong version'

# Simulate `curl ... | bash -s -- ...` where the script arrives on stdin.
REMOTE_PIPE_PREFIX="$TEST_ROOT/remote-pipe-prefix"
if ! MINIDB_ARCHIVE_URL="$archive_url" NO_COLOR=1 \
    bash -s -- --prefix "$REMOTE_PIPE_PREFIX" < "$PROJECT_ROOT/install.sh" \
    > "$TEST_ROOT/remote-pipe-install.log" 2>&1; then
    cat "$TEST_ROOT/remote-pipe-install.log" >&2
    fail 'piped install.sh failed'
fi
[[ -x "$REMOTE_PIPE_PREFIX/bin/minidb" ]] ||
    fail 'piped install.sh did not create an executable launcher'
[[ "$("$REMOTE_PIPE_PREFIX/bin/minidb" --version 2>&1)" == 'minidb 1.0.0' ]] ||
    fail 'piped install.sh installed the wrong version'

# `minidb update` refuses to guess when running from a source checkout.
checkout_update_out="$(
    NO_COLOR=1 bash "$PROJECT_ROOT/minidb" update 2>&1 || true
)"
[[ "$checkout_update_out" == *'source checkout'* ]] ||
    fail 'minidb update did not explain source-checkout behavior'

# Version precedence checks, including prerelease identifiers.
(
    unset MINIDB_ROOT
    source "$PROJECT_ROOT/src/update.sh"
    _update_version_is_newer '1.0.1' '1.0.1-rc.1' ||
        fail 'version comparison did not rank stable above prerelease'
    if _update_version_is_newer '1.0.1-rc.1' '1.0.1'; then
        fail 'version comparison treated a prerelease as newer than stable'
    fi
    _update_version_is_newer '1.0.1-rc.2' '1.0.1-rc.1' ||
        fail 'version comparison did not compare prerelease numbers'
    _update_version_is_newer '1.0.1-rc.10' '1.0.1-rc.2' ||
        fail 'version comparison compared prerelease numbers lexically'
    _update_version_is_newer '1.0.1-beta' '1.0.1-alpha' ||
        fail 'version comparison did not compare prerelease names'
    _update_version_is_newer '1.0.1-alpha.1' '1.0.1-alpha' ||
        fail 'version comparison did not rank a longer prerelease higher'
    if _update_version_is_newer '1.0.1-alpha' '1.0.1-alpha.1'; then
        fail 'version comparison treated a shorter prerelease as newer'
    fi
    if _update_version_is_newer '1.0.1-beta' '1.0.1-rc.1'; then
        fail 'version comparison misordered prerelease names'
    fi
    _update_version_is_newer '1.0.2' '1.0.1' ||
        fail 'version comparison did not rank a newer patch'
    if _update_version_is_newer '1.0.0' '1.0.1' ||
        _update_version_is_newer '1.0.1' '1.0.1' ||
        _update_version_is_newer 'v1.0.0' '1.0.0' ||
        _update_version_is_newer '1.0.1+build.5' '1.0.1'; then
        fail 'version comparison ranked equal or older versions as newer'
    fi
)

file_url() {
    if command -v cygpath > /dev/null 2>&1; then
        printf 'file://%s\n' "$(cygpath -m "$1")"
    else
        printf 'file://%s\n' "$1"
    fi
}

# `minidb update` reports when the latest release matches the installed version.
printf '{"tag_name": "v1.0.0"}\n' > "$TEST_ROOT/release-current.json"
current_release_url="$(file_url "$TEST_ROOT/release-current.json")"
up_to_date_out="$(
    NO_COLOR=1 MINIDB_LATEST_RELEASE_URL="$current_release_url" \
        "$PREFIX/bin/minidb" update 2>&1
)"
[[ "$up_to_date_out" == *'already up to date'* ]] ||
    fail 'minidb update did not detect an up-to-date installation'

# `minidb update` downloads and installs a newer release while keeping data.
UPDATE_SOURCE_PARENT="$TEST_ROOT/update-source"
UPDATE_SOURCE="$UPDATE_SOURCE_PARENT/minidb-1.0.1"
mkdir -p "$UPDATE_SOURCE"
sed 's/^readonly MINIDB_VERSION="1\.0\.0"$/readonly MINIDB_VERSION="1.0.1"/' \
    "$PROJECT_ROOT/minidb" > "$UPDATE_SOURCE/minidb"
[[ "$(awk -F'"' '/^readonly MINIDB_VERSION=/{print $2; exit}' "$UPDATE_SOURCE/minidb")" == '1.0.1' ]] ||
    fail 'test setup failed to bump the archive version'
cp -R -- "$PROJECT_ROOT/lib" "$UPDATE_SOURCE/lib"
cp -R -- "$PROJECT_ROOT/src" "$UPDATE_SOURCE/src"
cp -- "$PROJECT_ROOT/install.sh" "$UPDATE_SOURCE/install.sh"
cp -- "$PROJECT_ROOT/README.md" "$UPDATE_SOURCE/README.md"
cp -- "$PROJECT_ROOT/LICENSE" "$UPDATE_SOURCE/LICENSE"
tar -czf "$TEST_ROOT/minidb-1.0.1.tar.gz" -C "$UPDATE_SOURCE_PARENT" minidb-1.0.1

printf '{"tag_name": "v1.0.1"}\n' > "$TEST_ROOT/release-newer.json"
newer_release_url="$(file_url "$TEST_ROOT/release-newer.json")"
newer_archive_url="$(file_url "$TEST_ROOT/minidb-1.0.1.tar.gz")"
mkdir -p "$PREFIX/share/minidb/databases"
printf 'keep me\n' > "$PREFIX/share/minidb/databases/sentinel"

update_out="$(
    NO_COLOR=1 MINIDB_LATEST_RELEASE_URL="$newer_release_url" \
        MINIDB_ARCHIVE_URL="$newer_archive_url" \
        "$PREFIX/bin/minidb" update 2>&1
)"
[[ "$("$PREFIX/bin/minidb" --version 2>&1)" == 'minidb 1.0.1' ]] ||
    fail 'minidb update did not install the newer version'
[[ "$update_out" == *'v1.0.0'*'v1.0.1'* ]] ||
    fail 'minidb update did not report the version change'
[[ -f "$PREFIX/share/minidb/databases/sentinel" &&
    -d "$TEST_ROOT/xdg/minidb/databases/demo" ]] ||
    fail 'minidb update removed existing data'
[[ -f "$PREFIX/share/minidb/install.sh" ]] ||
    fail 'minidb update did not keep the installer helper'

printf 'Install tests passed.\n'
