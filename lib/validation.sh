#!/usr/bin/env bash

[[ -n "${_MINIDB_LIB_VALIDATION_SH:-}" ]] && return 0
readonly _MINIDB_LIB_VALIDATION_SH=1

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/logging.sh"

# Validate SQL-style identifiers (databases, tables, columns) uniformly.
validate_identifier() {
    local value="${1-}"
    local label="${2:-Identifier}"

    if [[ -z "$value" ]]; then
        log_error "$label name cannot be empty"
        return 1
    elif [[ "$value" =~ ^[0-9] ]]; then
        log_error "$label name cannot start with a number"
        return 1
    elif [[ ! "$value" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        log_error "Invalid ${label,,} name. Only alphanumeric characters and underscores are allowed."
        return 1
    fi
}

# Return 0 when WORD is a keyword in MiniDB's SQL grammar. The list lives here
# so SQL parsing and menu creation reject the same names.
is_reserved_keyword() {
    local word="${1-}"

    case "${word^^}" in
        SELECT | FROM | WHERE | INSERT | INTO | VALUES | UPDATE | SET | DELETE | CREATE | DROP)
            return 0
            ;;
        TABLE | DATABASE | DATABASES | TABLES | SHOW | USE | DESCRIBE | DESC | PRIMARY | KEY)
            return 0
            ;;
        HELP | EXIT | QUIT)
            return 0
            ;;
    esac
    return 1
}

# Validate a name for a newly created object. Lookups keep using
# validate_identifier so objects created before reserved-word enforcement remain
# reachable from the menu.
validate_new_identifier() {
    local value="${1-}"
    local label="${2:-Identifier}"

    validate_identifier "$value" "$label" || return 1
    if is_reserved_keyword "$value"; then
        log_error "Reserved SQL keyword cannot be used as a $label name: $value"
        return 1
    fi
}

validate_var_name() {
    local var_name="${1-}"
    local label="${2:-Variable}"

    if [[ ! "$var_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
        log_error "$label must be a valid Bash variable name"
        return 2
    fi
}

_assert_var_declaration() {
    local var_name="${1-}"
    local expected_prefix="$2"
    local error_message="$3"
    local declaration

    validate_var_name "$var_name" "Variable name" || return 2

    if ! declaration=$(declare -p "$var_name" 2> /dev/null) ||
        [[ "$declaration" != "$expected_prefix"* ]]; then
        log_error "$error_message"
        return 2
    fi
}

assert_assoc_array() {
    local var_name="${1-}"
    local error_message="${2:-Expected an associative array variable name}"
    _assert_var_declaration "$var_name" 'declare -A ' "$error_message"
}

assert_indexed_array() {
    local var_name="${1-}"
    local error_message="${2:-Expected an indexed array variable name}"
    _assert_var_declaration "$var_name" 'declare -a ' "$error_message"
}

validate_supported_type() {
    local column_type="${1-}"
    local column_name="${2-}"

    if [[ -z "$column_type" ]]; then
        log_error 'Column type cannot be empty'
        return 1
    elif [[ ! "$column_type" =~ ^(int|decimal|string|boolean)$ ]]; then
        if [[ -n "$column_name" ]]; then
            log_error "Invalid column type: $column_type for column: $column_name. Expected one of: int, decimal, string, boolean."
        else
            log_error "Invalid column type: $column_type. Expected one of: int, decimal, string, boolean."
        fi
        return 1
    fi
}
