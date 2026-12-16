#!/usr/bin/env bash

[[ -n "${_MINIDB_LIB_TYPING_SH:-}" ]] && return 0
readonly _MINIDB_LIB_TYPING_SH=1

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/logging.sh"

validate_int() {
    local input="${1-}"

    if [[ ! "$input" =~ ^-?[0-9]+$ ]]; then
        log_error "Invalid input: $input. Expected an integer."
        return 1
    fi
}

validate_decimal() {
    local input="${1-}"

    if [[ ! "$input" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
        log_error "Invalid input: $input. Expected a decimal number."
        return 1
    fi
}

validate_boolean() {
    local input="${1-}"

    if [[ ! "$input" =~ ^(true|false|TRUE|FALSE)$ ]]; then
        log_error "Invalid input: $input. Expected a boolean (true/false)."
        return 1
    fi
}

validate_string() {
    # Strings of any content are accepted; row_codec handles escaping delimiters and control chars.
    return 0
}

validate_type() {
    local input="${1-}"
    local expected_type="${2-}"

    case "$expected_type" in
        int)
            validate_int "$input"
            ;;
        decimal)
            validate_decimal "$input"
            ;;
        boolean)
            validate_boolean "$input"
            ;;
        string)
            validate_string "$input"
            ;;
        *)
            log_error "Unknown type: $expected_type"
            return 1
            ;;
    esac
}
