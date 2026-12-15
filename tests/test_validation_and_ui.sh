#!/usr/bin/env bash

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_ROOT/lib/logging.sh"
source "$PROJECT_ROOT/lib/validation.sh"
source "$PROJECT_ROOT/lib/typing.sh"
source "$PROJECT_ROOT/lib/ui.sh"
source "$PROJECT_ROOT/src/row_codec.sh"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

# Identifier & variable validation
validate_identifier 'valid_name_1' 'Table'
validate_identifier '_leading_underscore' 'Column'
if validate_identifier '' 'Table' >/dev/null 2>&1 ||
   validate_identifier '9starts_digit' 'Table' >/dev/null 2>&1 ||
   validate_identifier 'has-dash' 'Table' >/dev/null 2>&1; then
    fail 'validate_identifier accepted invalid identifier'
fi

declare -A assoc_sample=([k]=v)
declare -a indexed_sample=(a b)
scalar_sample='hello'
assert_assoc_array assoc_sample
assert_indexed_array indexed_sample
if assert_assoc_array indexed_sample >/dev/null 2>&1 ||
   assert_indexed_array assoc_sample >/dev/null 2>&1 ||
   assert_assoc_array scalar_sample >/dev/null 2>&1 ||
   assert_indexed_array missing_var >/dev/null 2>&1; then
    fail 'array assertions did not reject mismatched or missing variables'
fi

# Typing validation
validate_type '42' int
validate_type '-7' int
validate_type '3.14' decimal
validate_type '-10' decimal
validate_type 'true' boolean
validate_type 'FALSE' boolean
validate_type 'hello world' string
validate_type '' string

if validate_type '3.14' int >/dev/null 2>&1 ||
   validate_type 'abc' decimal >/dev/null 2>&1 ||
   validate_type 'yes' boolean >/dev/null 2>&1 ||
   validate_type 'a|b' string >/dev/null 2>&1 ||
   validate_type $'a\tb' string >/dev/null 2>&1 ||
   validate_type 'val' unknown_type >/dev/null 2>&1; then
    fail 'validate_type accepted invalid values'
fi

# Row codec edge cases (leading, adjacent, and trailing empty fields)
declare -a parsed_cells=()
_split_row '|Ada||' parsed_cells
[[ "${#parsed_cells[@]}" -eq 4 ]] || fail '_split_row did not preserve empty fields'
[[ "${parsed_cells[0]}" == '' && "${parsed_cells[1]}" == 'Ada' &&
   "${parsed_cells[2]}" == '' && "${parsed_cells[3]}" == '' ]] ||
    fail '_split_row field values were wrong'

joined=''
_join_row parsed_cells joined
[[ "$joined" == '|Ada||' ]] || fail '_join_row did not reconstruct row'

# Table rendering & validation
declare -a tbl_headers=(id name)
declare -a tbl_rows=(1 Ada 2 Lin)
rendered="$(NO_COLOR=1 print_table tbl_headers tbl_rows)"
[[ "$rendered" == *'| id | name |'* && "$rendered" == *'| 1  | Ada  |'* && "$rendered" == *'(2 rows)'* ]] ||
    fail 'print_table output formatting was incorrect'

declare -a bad_rows=(1 Ada 2)
if print_table tbl_headers bad_rows >/dev/null 2>&1; then
    fail 'print_table accepted incomplete row data'
fi

printf 'Validation, typing, UI, and row-codec tests passed.\n'
