#!/usr/bin/env bash

validate_int() {
    local input="${1-}"

    if [[ ! "$input" =~ ^[0-9]+$ ]]; then
        printf 'Invalid input: %s. Expected an integer.\n' "$input" >&2
        return 1
    fi

    return 0
}

validate_decimal() {
    local input="${1-}"

    if [[ ! "$input" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        printf 'Invalid input: %s. Expected a decimal number.\n' "$input" >&2
        return 1
    fi

    return 0
}

validate_boolean() {
    local input="${1-}"

    if [[ ! "$input" =~ ^(true|false)$ ]]; then
        printf 'Invalid input: %s. Expected a boolean (true/false).\n' "$input" >&2
        return 1
    fi

    return 0
}