#!/usr/bin/env bash

[[ -n "${_MINIDB_LIB_LOGGING_SH:-}" ]] && return 0
readonly _MINIDB_LIB_LOGGING_SH=1

term_supports_color() {
    local fd="${1:-1}"
    [[ -t "$fd" && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]
}

_log_write() {
    local level="$1"
    local color="$2"
    local stream="$3"
    local message="$4"
    local fd=1

    [[ "$stream" == "stderr" ]] && fd=2

    if term_supports_color "$fd"; then
        printf '\033[1;%sm[%s] %s\033[0m\n' "$color" "$level" "$message" >&"$fd"
    else
        printf '[%s] %s\n' "$level" "$message" >&"$fd"
    fi
}

log_debug() {
    [[ "${MINIDB_LOG_LEVEL:-info}" == "debug" ]] || return 0
    _log_write "DEBUG" "35" "stdout" "$*"
}

log_info() {
    _log_write "INFO" "36" "stdout" "$*"
}

log_success() {
    _log_write "SUCCESS" "32" "stdout" "$*"
}

log_warn() {
    _log_write "WARN" "33" "stderr" "$*"
}

log_error() {
    _log_write "ERROR" "31" "stderr" "$*"
}
