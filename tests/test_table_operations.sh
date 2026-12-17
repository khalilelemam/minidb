#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2154
# Test arrays are passed by name to functions, and shared globals come from sourced modules.

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/project"
cp -R "$PROJECT_ROOT/src" "$PROJECT_ROOT/lib" "$TEST_ROOT/project/"
cp "$PROJECT_ROOT/minidb" "$TEST_ROOT/project/minidb"

source "$TEST_ROOT/project/src/database.sh"
source "$TEST_ROOT/project/src/table.sh"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

initialize_storage

declare -A column_types=([id]=int [name]=string [active]=boolean)
declare -a column_order=(id name active)
create_table people column_types column_order id

declare -A loaded_types=()
declare -a loaded_order=()
local_primary_key=''
get_table_schema people loaded_types loaded_order local_primary_key
[[ "${loaded_order[*]}" == 'id name active' ]] || fail 'schema order was not preserved'
[[ "${loaded_types[name]}" == string && "$local_primary_key" == id ]] ||
    fail 'schema types or primary key were not loaded'

# Menu/storage creation rejects SQL keywords as table or column names, while
# existing objects remain addressable through syntax-only lookups.
if create_table select column_types column_order id > /dev/null 2>&1; then
    fail 'create_table accepted a reserved table name'
fi
declare -A reserved_column_types=([select]=int)
declare -a reserved_column_order=(select)
if create_table bad_columns reserved_column_types reserved_column_order select > /dev/null 2>&1; then
    fail 'create_table accepted a reserved column name'
fi
[[ ! -e "$current_db/select" && ! -e "$current_db/bad_columns" ]] ||
    fail 'rejected reserved-name table left storage behind'

declare -A values=([id]=1 [name]='Alice Smith' [active]=TRUE)
insert_into_table people values
if insert_into_table people values > /dev/null 2>&1; then
    fail 'duplicate primary key was accepted'
fi

# Leading-zero integer key 01 matches existing int primary key 1
values[id]='01'
if insert_into_table people values > /dev/null 2>&1; then
    fail 'equivalent int primary key 01 was accepted alongside 1'
fi

# Escaped pipe, backslash, and empty string are stored losslessly
values[id]=2
values[name]='Ada|Lovelace\Note'
values[active]=false
insert_into_table people values

values[id]=3
values[name]=''
values[active]=false
insert_into_table people values

selected_rows="$(select_from_table people)"
[[ "$selected_rows" == *'Alice Smith'* && "$selected_rows" == *'Ada|Lovelace\\Note'* &&
    "$selected_rows" == *'(3 rows)'* ]] ||
    fail 'selected rows were not formatted correctly'
[[ "$(wc -l < "$current_db/people")" -eq 3 ]] ||
    fail 'unexpected row count in table file'

# Column projection & WHERE filtering on SELECT
declare -a proj_cols=(name id)
projected="$(select_from_table people proj_cols id '>' 1)"
[[ "$projected" == *'| name'* && "$projected" == *'Ada|Lovelace\\Note'* &&
    "$projected" != *'Alice Smith'* && "$projected" == *'(2 rows)'* ]] ||
    fail 'projected WHERE select output was incorrect'

no_match="$(select_from_table people id '=' 999)"
[[ "$no_match" == *'No matching rows found'* ]] ||
    fail 'select with no matches did not report empty result'

declare -A changes=([name]='Alice Updated' [active]=false)
update_table people 1 changes
[[ "$(select_from_table people)" == *'Alice Updated'* ]] ||
    fail 'update did not change requested fields'

declare -A duplicate_key_change=([id]=1)
if update_table people 2 duplicate_key_change > /dev/null 2>&1; then
    fail 'update accepted a duplicate primary key'
fi

declare -A primary_key_change=([id]=4)
update_table people 1 primary_key_change
[[ "$(select_from_table people)" == *'4'* ]] ||
    fail 'update did not apply a valid primary-key change'

declare -A invalid_type_change=([active]=maybe)
if update_table people 4 invalid_type_change > /dev/null 2>&1; then
    fail 'update accepted a value that does not match the column type'
fi
[[ "$(select_from_table people)" == *'Alice Updated'* ]] ||
    fail 'rejected update changed the stored row'

# Multi-row WHERE update & PK-conflict guard
declare -A bulk_update=([active]=true)
update_table people bulk_update id '<=' 3
updated_active="$(select_from_table people active '=' true)"
[[ "$updated_active" == *'(2 rows)'* ]] ||
    fail 'WHERE update did not update all matching rows'

declare -A dup_pk_bulk=([id]=9)
if update_table people dup_pk_bulk id '<=' 3 > /dev/null 2>&1; then
    fail 'multi-row PK update should fail duplicate PK check'
fi

# Omitting a selector must never mean "all rows".
if update_table people bulk_update > /dev/null 2>&1; then
    fail 'implicit all-row update was accepted'
fi
if delete_from_table people > /dev/null 2>&1; then
    fail 'implicit all-row delete was accepted'
fi

# Delete by PK and by WHERE
delete_from_table people 2
if delete_from_table people 999 > /dev/null 2>&1; then
    fail 'delete succeeded for a missing primary key'
fi
[[ "$(select_from_table people)" == *'(2 rows)'* ]] ||
    fail 'delete did not remove exactly the requested row'

delete_from_table people id '>' 3
[[ "$(select_from_table people)" == *'(1 row)'* ]] ||
    fail 'WHERE delete did not remove matching rows'

description="$(describe_table people)"
[[ "$description" == *'Column'* && "$description" == *'Type'* &&
    "$description" == *'PRIMARY KEY'* && "$description" == *'boolean'* ]] ||
    fail 'table description is incomplete'

printf '3|unexpected|extra|fields\n' >> "$current_db/people"
if select_from_table people > /dev/null 2>&1; then
    fail 'malformed stored row was accepted'
fi
before_rejected_rewrite="$(cat "$current_db/people")"
if update_table people 3 changes > /dev/null 2>&1 ||
    delete_from_table people 3 > /dev/null 2>&1; then
    fail 'rewrite operation accepted malformed stored data'
fi
[[ "$(cat "$current_db/people")" == "$before_rejected_rewrite" ]] ||
    fail 'failed rewrite changed the original table file'
drop_table people
[[ ! -e "$current_db/people" && ! -s "$current_db/.metadata" ]] ||
    fail 'dropping a table did not remove both its file and schema'

# Explicit all-row APIs are the only way to mutate every row.
declare -A bulk_types=([id]=int [label]=string)
declare -a bulk_order=(id label)
create_table bulk_rows bulk_types bulk_order id
declare -A bulk_row=([id]=1 [label]=one)
insert_into_table bulk_rows bulk_row
bulk_row=([id]=2 [label]=two)
insert_into_table bulk_rows bulk_row
declare -A bulk_all_change=([label]=all-updated)
update_all_rows bulk_rows bulk_all_change
[[ "$(select_from_table bulk_rows)" == *'all-updated'* &&
    "$(select_from_table bulk_rows)" == *'(2 rows)'* ]] ||
    fail 'update_all_rows did not update every row'
delete_all_rows bulk_rows
[[ "$(select_from_table bulk_rows)" == *'No rows found'* ]] ||
    fail 'delete_all_rows did not remove every row'
drop_table bulk_rows

# String keys with control characters stay distinct and addressable.
declare -A text_types=([id]=string [label]=string)
declare -a text_order=(id label)
create_table text_keys text_types text_order id
declare -A text_row=([id]=$'a\nb' [label]=newline-key)
insert_into_table text_keys text_row
text_row=([id]='a\nb' [label]=literal-key)
insert_into_table text_keys text_row
declare -A text_change=([label]=updated)
update_all_rows text_keys text_change
[[ "$(select_from_table text_keys)" == *'(2 rows)'* ]] ||
    fail 'update_all_rows failed with control-character primary keys'
delete_from_table text_keys $'a\nb'
[[ "$(select_from_table text_keys)" == *'a\\nb'* &&
    "$(select_from_table text_keys)" == *'(1 row)'* ]] ||
    fail 'newline primary key could not be targeted'
delete_from_table text_keys 'a\nb'
[[ "$(select_from_table text_keys)" == *'No rows found'* ]] ||
    fail 'literal backslash-n primary key could not be targeted'
drop_table text_keys

# Equality on the primary key must not bulk-delete rows whose stored keys collide.
declare -A dup_types=([id]=int [label]=string)
declare -a dup_order=(id label)
create_table dup_keys dup_types dup_order id
printf '1|first\n01|second\n' > "$current_db/dup_keys"
if delete_from_table dup_keys id '=' 1 > /dev/null 2>&1; then
    fail 'equality delete removed multiple rows with colliding primary keys'
fi
[[ "$(wc -l < "$current_db/dup_keys")" -eq 2 ]] ||
    fail 'equality delete modified a table with colliding primary keys'
drop_table dup_keys

# A table that cannot be opened must fail instead of reporting an empty result.
create_table ghost_table dup_types dup_order id
printf '1|row\n' > "$current_db/ghost_table"
real_row_require_table_file="$(declare -f row_require_table_file)"
rm -f -- "$current_db/ghost_table"
# Simulate a file that disappears between the existence check and the loop open.
row_require_table_file() { return 0; }
if select_from_table ghost_table > /dev/null 2>&1; then
    fail 'select_from_table reported success when the table could not be opened'
fi
if delete_all_rows ghost_table > /dev/null 2>&1; then
    fail 'delete_all_rows reported success when the table could not be opened'
fi
declare -A ghost_changes=([label]=changed)
if update_all_rows ghost_table ghost_changes > /dev/null 2>&1; then
    fail 'update_all_rows reported success when the table could not be opened'
fi
if compgen -G "$current_db/.delete.*" > /dev/null ||
    compgen -G "$current_db/.update.*" > /dev/null; then
    fail 'failed mutations left temporary files behind after an open error'
fi
eval "$real_row_require_table_file"
printf '1|row\n' > "$current_db/ghost_table"
drop_table ghost_table

cli_output="$(
    printf '3\ndefault\n3\ncli_records\nid\nint\nvalue\nstring\n\nid\n4\ncli_records\n8\nfrom-cli\ny\n9\nsecond-row\nn\n5\ncli_records\n\n\n7\ncli_records\nid\n=\n8\nvalue\nupdated\n\ny\n5\ncli_records\nvalue\nid\n=\n8\n6\ncli_records\nid\n=\n9\ny\n5\ncli_records\n\n\n2\ncli_records\n7\ncli_records\n\nvalue\nblocked\n\nn\n5\ncli_records\n\n\n8\ncli_records\nn\n8\ncli_records\ny\n9\n6\n' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" 2>&1
)"
[[ "$cli_output" == *'[SUCCESS] Table created: cli_records'* ]] ||
    fail 'CLI did not create a table'
[[ "$cli_output" == *'[SUCCESS] Row inserted into table: cli_records'* ]] ||
    fail 'CLI did not insert a row'
[[ "$cli_output" == *'Insert Rows'* && "$cli_output" == *'Row 1'* &&
    "$cli_output" == *'Row 2'* ]] ||
    fail 'CLI insert form did not guide multiple row entry'
[[ "$cli_output" == *'from-cli'* && "$cli_output" == *'second-row'* &&
    "$cli_output" == *'updated'* && "$cli_output" == *'(2 rows)'* &&
    "$cli_output" == *'(1 row)'* ]] ||
    fail 'CLI did not insert, update, delete, and select rows'
[[ "$cli_output" == *'Update cancelled; no rows changed.'* &&
    "$cli_output" != *'blocked'* ]] ||
    fail 'CLI did not respect declined all-row update confirmation'
[[ "$cli_output" == *'Drop cancelled; table was not removed.'* ]] ||
    fail 'CLI did not respect declined drop table confirmation'
[[ "$cli_output" == *'Create Table'* && "$cli_output" == *'Select From Table'* &&
    "$cli_output" == *'Drop Table'* && "$cli_output" == *'Update Row'* &&
    "$cli_output" == *'Delete Row'* && "$cli_output" == *'Describe Table'* ]] ||
    fail 'CLI forms are missing formatted section headers'
[[ "$cli_output" == *'[SUCCESS] Table dropped: cli_records'* ]] ||
    fail 'CLI did not drop the table'
[[ ! -e "$TEST_ROOT/project/databases/default/cli_records" ]] ||
    fail 'CLI drop left the table file behind'

printf 'Table operation tests passed.\n'
