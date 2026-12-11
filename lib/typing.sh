#!/usr/bin/env bash

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/logging.sh"

validate_int() {
    local input="${1-}"

    if [[ ! "$input" =~ ^[0-9]+$ ]]; then
        log_error "Invalid input: $input. Expected an integer."
        return 1
    fi

    return 0
}

validate_decimal() {
    local input="${1-}"

    if [[ ! "$input" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        log_error "Invalid input: $input. Expected a decimal number."
        return 1
    fi

    return 0
}

validate_boolean() {
    local input="${1-}"

    if [[ ! "$input" =~ ^(true|false)$ ]]; then
        log_error "Invalid input: $input. Expected a boolean (true/false)."
        return 1
    fi

    return 0
}