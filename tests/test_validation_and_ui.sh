#!/usr/bin/env bash
# shellcheck disable=SC2034
# Test arrays are passed by name to functions under test.

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_ROOT/lib/logging.sh"
source "$PROJECT_ROOT/lib/validation.sh"
source "$PROJECT_ROOT/lib/typing.sh"
source "$PROJECT_ROOT/lib/ui.sh"
source "$PROJECT_ROOT/src/row_codec.sh"
source "$PROJECT_ROOT/src/where.sh"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

# Identifier & variable validation
validate_identifier 'valid_name_1' 'Table'
validate_identifier '_leading_underscore' 'Column'
if validate_identifier '' 'Table' > /dev/null 2>&1 ||
    validate_identifier '9starts_digit' 'Table' > /dev/null 2>&1 ||
    validate_identifier 'has-dash' 'Table' > /dev/null 2>&1; then
    fail 'validate_identifier accepted invalid identifier'
fi

# New objects reject SQL keywords while syntax-only lookups stay compatible
# with objects created before reserved-word enforcement.
validate_new_identifier 'valid_new_name' 'Table'
if validate_new_identifier 'select' 'Table' > /dev/null 2>&1 ||
    validate_new_identifier 'From' 'Column' > /dev/null 2>&1 ||
    validate_new_identifier '' 'Table' > /dev/null 2>&1; then
    fail 'validate_new_identifier accepted a reserved or invalid identifier'
fi
reserved_err="$(NO_COLOR=1 validate_new_identifier 'SELECT' 'Table' 2>&1 || true)"
[[ "$reserved_err" == *'Reserved SQL keyword'* && "$reserved_err" == *'SELECT'* ]] ||
    fail 'validate_new_identifier did not explain reserved-keyword rejection'
validate_identifier 'select' 'Table'
if ! is_reserved_keyword 'select' || ! is_reserved_keyword 'PRIMARY' ||
    is_reserved_keyword 'users'; then
    fail 'is_reserved_keyword misclassified a word'
fi

declare -A assoc_sample=([k]=v)
declare -a indexed_sample=(a b)
scalar_sample='hello'
assert_assoc_array assoc_sample
assert_indexed_array indexed_sample
if assert_assoc_array indexed_sample > /dev/null 2>&1 ||
    assert_indexed_array assoc_sample > /dev/null 2>&1 ||
    assert_assoc_array scalar_sample > /dev/null 2>&1 ||
    assert_indexed_array missing_var > /dev/null 2>&1; then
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
validate_type 'a|b' string
validate_type $'line1\nline2' string
validate_type '' string

if validate_type '3.14' int > /dev/null 2>&1 ||
    validate_type 'abc' decimal > /dev/null 2>&1 ||
    validate_type 'yes' boolean > /dev/null 2>&1 ||
    validate_type 'val' unknown_type > /dev/null 2>&1; then
    fail 'validate_type accepted invalid values'
fi

# Row codec edge cases: empty fields, escaping pipes, backslashes, newlines, tabs, globs
declare -a parsed_cells=()
row_split '|Ada||' parsed_cells
[[ "${#parsed_cells[@]}" -eq 4 ]] || fail 'row_split did not preserve empty fields'
[[ "${parsed_cells[0]}" == '' && "${parsed_cells[1]}" == 'Ada' &&
    "${parsed_cells[2]}" == '' && "${parsed_cells[3]}" == '' ]] ||
    fail 'row_split field values were wrong'

joined=''
row_join parsed_cells joined
[[ "$joined" == '|Ada||' ]] || fail 'row_join did not reconstruct row'

multiline_cell=$'line1\nline2\r\tcol'
declare -a special_cells=()
special_cells=('a|b' 'C:\dir\file' 'foo\|bar' '*[?]' "$multiline_cell")
row_join special_cells joined
[[ "$joined" != *$'\n'* && "$joined" != *$'\r'* && "$joined" != *$'\t'* ]] ||
    fail 'row_join left raw line breaks or tabs in encoded line'
row_split "$joined" parsed_cells
[[ "${#parsed_cells[@]}" -eq 5 ]] || fail 'escaped row did not preserve column count'
[[ "${parsed_cells[0]}" == 'a|b' && "${parsed_cells[1]}" == 'C:\dir\file' &&
    "${parsed_cells[2]}" == 'foo\|bar' && "${parsed_cells[3]}" == '*[?]' &&
    "${parsed_cells[4]}" == "$multiline_cell" ]] ||
    fail 'escaped row did not round-trip losslessly'

if row_split 'dangling\' parsed_cells > /dev/null 2>&1 ||
    row_split 'bad\xescape' parsed_cells > /dev/null 2>&1; then
    fail 'row_split accepted malformed escape sequence'
fi

# WHERE validation and comparison
declare -A where_types=([id]=int [score]=decimal [name]=string [active]=boolean)
where_validate_clause users id '>=' 08 where_types
where_validate_clause users score '<' -1.5 where_types
where_validate_clause users active '=' TRUE where_types
if where_validate_clause users active '<' true where_types > /dev/null 2>&1 ||
    where_validate_clause users id '~' 1 where_types > /dev/null 2>&1 ||
    where_validate_clause users missing '=' 1 where_types > /dev/null 2>&1; then
    fail 'where_validate_clause accepted invalid filter'
fi

where_matches_value '08' '=' '8' int
where_matches_value '-10' '<' '-2' int
where_matches_value '3.50' '=' '3.5' decimal
where_matches_value '-1.5' '<' '0.25' decimal
where_matches_value 'TRUE' '=' 'true' boolean
where_matches_value 'Alice' '<' 'Bob' string
if where_matches_value '10' '<' '2' int; then
    fail 'where_matches_value compared ints lexicographically instead of numerically'
fi

# Exact integer comparison must not overflow Bash arithmetic.
where_matches_value '9223372036854775808' '>' '0' int
where_matches_value '-9223372036854775809' '<' '0' int
if where_matches_value '18446744073709551616' '=' '0' int; then
    fail 'where_matches_value wrapped a large integer to zero'
fi

# Exact decimal comparison must not round through floating point.
where_matches_value '0.1' '<' '0.10000000000000001' decimal
where_matches_value '9007199254740992.0' '<' '9007199254740993.0' decimal
if where_matches_value '0.1' '=' '0.10000000000000001' decimal ||
    where_matches_value '9007199254740992.0' '=' '9007199254740993.0' decimal; then
    fail 'where_matches_value compared distinct decimals as equal'
fi

# Comparator failures are reported as errors (status 2), not non-matches (status 1).
where_status=0
where_matches_value 'not-an-int' '=' '1' int > /dev/null 2>&1 || where_status=$?
((where_status == 2)) || fail 'invalid int comparison did not return an error status'
where_status=0
where_matches_value '1' '~' '1' int > /dev/null 2>&1 || where_status=$?
((where_status == 2)) || fail 'invalid operator did not return an error status'

# Interactive filter escape decoding.
decoded_value=''
ui_decode_escapes 'line1\nline2' decoded_value
[[ "$decoded_value" == $'line1\nline2' ]] || fail 'ui_decode_escapes did not decode newline'
ui_decode_escapes 'C:\Users' decoded_value
[[ "$decoded_value" == 'C:\Users' ]] || fail 'ui_decode_escapes changed an ordinary path'
ui_decode_escapes '\\n' decoded_value
[[ "$decoded_value" == '\n' ]] || fail 'ui_decode_escapes did not preserve a literal backslash-n'
if ui_decode_escapes 'dangling\' decoded_value > /dev/null 2>&1; then
    fail 'ui_decode_escapes accepted a dangling backslash'
fi

# Public display escaping matches the rendering used by print_table.
escaped_display=''
ui_escape_for_display $'a\nb' escaped_display
[[ "$escaped_display" == 'a\nb' ]] || fail 'ui_escape_for_display did not escape a newline'
ui_escape_for_display 'a\nb' escaped_display
[[ "$escaped_display" == 'a\\nb' ]] || fail 'ui_escape_for_display did not escape a literal backslash'
if ui_escape_for_display 'value' > /dev/null 2>&1; then
    fail 'ui_escape_for_display accepted a missing output variable'
fi

# Interactive value prompts accept the same escapes that display output shows.
source "$PROJECT_ROOT/src/table_cli.sh"
prompt_value=''
_prompt_column_value 'Value:' string 0 'cancelled' prompt_value \
    < <(printf '%s\n' 'a\tb') > /dev/null
[[ "$prompt_value" == $'a\tb' ]] || fail 'interactive value prompt did not decode a tab escape'
prompt_value=''
_prompt_column_value 'Value:' string 0 'cancelled' prompt_value \
    < <(printf '%s\n' 'C:\\Users') > /dev/null
[[ "$prompt_value" == 'C:\Users' ]] || fail 'interactive value prompt did not decode an escaped backslash'
prompt_value=''
_prompt_column_value 'Value:' string 0 'cancelled' prompt_value \
    < <(printf '%s\n' 'C:\Users') > /dev/null
[[ "$prompt_value" == 'C:\Users' ]] || fail 'interactive value prompt changed an ordinary path'

# Table rendering & control-char sanitization
declare -a tbl_headers=(id name)
declare -a tbl_rows=(1 $'Ada\nLovelace' 2 Lin)
rendered="$(NO_COLOR=1 print_table tbl_headers tbl_rows)"
[[ "$rendered" == *'| id | name          |'* && "$rendered" == *'| 1  | Ada\nLovelace |'* &&
    "$rendered" == *'(2 rows)'* ]] ||
    fail 'print_table output formatting or sanitization was incorrect'

# Display escaping is injective: newline and literal backslash-n differ.
declare -a ambiguous_headers=(value)
declare -a ambiguous_rows=($'a\nb' 'a\nb' 'C:\Users')
ambiguous_rendered="$(NO_COLOR=1 print_table ambiguous_headers ambiguous_rows)"
[[ "$ambiguous_rendered" == *'a\nb'* && "$ambiguous_rendered" == *'a\\nb'* &&
    "$ambiguous_rendered" == *'C:\\Users'* ]] ||
    fail 'print_table display escaping was ambiguous'

declare -a bad_rows=(1 Ada 2)
if print_table tbl_headers bad_rows > /dev/null 2>&1; then
    fail 'print_table accepted incomplete row data'
fi

printf 'Validation, typing, UI, WHERE, and row-codec tests passed.\n'
