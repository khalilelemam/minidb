#!/usr/bin/env bash
# shellcheck disable=SC2154
# MINIDB_ROOT and MINIDB_VERSION are defined by the minidb entry point.

[[ -n "${_MINIDB_SRC_UPDATE_SH:-}" ]] && return 0
readonly _MINIDB_SRC_UPDATE_SH=1

UPDATE_MODULE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MINIDB_ROOT="${MINIDB_ROOT:-$(cd -- "$UPDATE_MODULE_DIR/.." && pwd)}"
source "$MINIDB_ROOT/lib/logging.sh"

_update_installed_prefix() {
    local root_name parent_dir parent_name prefix_dir

    root_name="$(basename -- "$MINIDB_ROOT")"
    if [[ "$root_name" != 'minidb' ]]; then
        return 1
    fi

    parent_dir="$(cd -- "$MINIDB_ROOT/.." && pwd)"
    parent_name="$(basename -- "$parent_dir")"
    if [[ "$parent_name" != 'share' ]]; then
        return 1
    fi

    prefix_dir="$(cd -- "$parent_dir/.." && pwd)"
    if [[ ! -f "$prefix_dir/bin/minidb" ]]; then
        return 1
    fi

    printf '%s\n' "$prefix_dir"
}

_update_fetch_latest_release() {
    local url="${MINIDB_LATEST_RELEASE_URL:-https://api.github.com/repos/${MINIDB_REPO:-khalilelemam/minidb}/releases/latest}"

    if command -v curl > /dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 "$url" 2> /dev/null
    elif command -v wget > /dev/null 2>&1; then
        wget -qO- "$url"
    else
        log_error 'curl or wget is required to check for updates.'
        return 1
    fi
}

_update_extract_tag_name() {
    printf '%s\n' "$1" |
        sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

_update_version_is_newer() {
    local candidate="${1#[vV]}"
    local current="${2#[vV]}"
    local -a candidate_parts=() current_parts=()
    local i candidate_part current_part candidate_num current_num

    IFS=. read -r -a candidate_parts <<< "$candidate"
    IFS=. read -r -a current_parts <<< "$current"

    for i in 0 1 2; do
        candidate_part="${candidate_parts[i]:-0}"
        current_part="${current_parts[i]:-0}"
        candidate_part="${candidate_part%%[!0-9]*}"
        current_part="${current_part%%[!0-9]*}"
        candidate_part="${candidate_part:-0}"
        current_part="${current_part:-0}"
        candidate_num=$((10#$candidate_part))
        current_num=$((10#$current_part))

        if ((candidate_num > current_num)); then
            return 0
        fi
        if ((candidate_num < current_num)); then
            return 1
        fi
    done

    return 1
}

update_minidb() {
    if (($# != 0)); then
        log_error 'Usage: minidb update'
        return 2
    fi

    local installed_prefix
    if ! installed_prefix="$(_update_installed_prefix)"; then
        log_error 'MiniDB is running from a source checkout. Run git pull or reinstall with install.sh to update.'
        return 1
    fi

    local installer="$MINIDB_ROOT/install.sh"
    if [[ ! -f "$installer" ]]; then
        log_error "The installer script is missing from $MINIDB_ROOT. Reinstall MiniDB with the install command."
        return 1
    fi

    log_info "Current version: v$MINIDB_VERSION"
    log_info 'Checking GitHub for the latest release...'

    local release_json latest_tag latest_version
    if ! release_json="$(_update_fetch_latest_release)"; then
        log_error 'Could not fetch the latest release from GitHub. Check your connection and try again.'
        return 1
    fi

    latest_tag="$(_update_extract_tag_name "$release_json")"
    if [[ -z "$latest_tag" ]]; then
        log_error 'No published GitHub release was found.'
        return 1
    fi
    latest_version="${latest_tag#[vV]}"

    if [[ "$latest_version" == "$MINIDB_VERSION" ]]; then
        log_success "MiniDB v$MINIDB_VERSION is already up to date."
        return 0
    fi

    if ! _update_version_is_newer "$latest_version" "$MINIDB_VERSION"; then
        log_info "Installed MiniDB v$MINIDB_VERSION is newer than the latest release (v$latest_version)."
        return 0
    fi

    log_info "Updating MiniDB v$MINIDB_VERSION -> v$latest_version..."
    exec bash "$installer" --remote --prefix "$installed_prefix" --ref "$latest_tag"
}
