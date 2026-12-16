#!/usr/bin/env bash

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

declare -A values=([id]=1 [name]='Alice Smith' [active]=TRUE)
insert_into_table people values
if insert_into_table people values >/dev/null 2>&1; then
    fail 'duplicate primary key was accepted'
fi

# Leading-zero integer key 01 matches existing int primary key 1
values[id]='01'
if insert_into_table people values >/dev/null 2>&1; then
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
[[ "$selected_rows" == *'Alice Smith'* && "$selected_rows" == *'Ada|Lovelace\Note'* &&
   "$selected_rows" == *'(3 rows)'* ]] ||
    fail 'selected rows were not formatted correctly'
[[ "$(wc -l < "$current_db/people")" -eq 3 ]] ||
    fail 'unexpected row count in table file'

# Column projection & WHERE filtering on SELECT
declare -a proj_cols=(name id)
projected="$(select_from_table people proj_cols id '>' 1)"
[[ "$projected" == *'| name'* && "$projected" == *'Ada|Lovelace\Note'* &&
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
if update_table people 2 duplicate_key_change >/dev/null 2>&1; then
    fail 'update accepted a duplicate primary key'
fi

declare -A primary_key_change=([id]=4)
update_table people 1 primary_key_change
[[ "$(select_from_table people)" == *'4'* ]] ||
    fail 'update did not apply a valid primary-key change'

declare -A invalid_type_change=([active]=maybe)
if update_table people 4 invalid_type_change >/dev/null 2>&1; then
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
if update_table people dup_pk_bulk id '<=' 3 >/dev/null 2>&1; then
    fail 'multi-row PK update should fail duplicate PK check'
fi

# Delete by PK and by WHERE
delete_from_table people 2
if delete_from_table people 999 >/dev/null 2>&1; then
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
if select_from_table people >/dev/null 2>&1; then
    fail 'malformed stored row was accepted'
fi
before_rejected_rewrite="$(cat "$current_db/people")"
if update_table people 3 changes >/dev/null 2>&1 ||
   delete_from_table people 3 >/dev/null 2>&1; then
    fail 'rewrite operation accepted malformed stored data'
fi
[[ "$(cat "$current_db/people")" == "$before_rejected_rewrite" ]] ||
    fail 'failed rewrite changed the original table file'
drop_table people
[[ ! -e "$current_db/people" && ! -s "$current_db/.metadata" ]] ||
    fail 'dropping a table did not remove both its file and schema'

cli_output="$(
    printf '3\ndefault\n3\ncli_records\nid\nint\nvalue\nstring\n\nid\n4\ncli_records\n8\nfrom-cli\ny\n9\nsecond-row\nn\n5\ncli_records\n\n\n7\ncli_records\nid\n=\n8\nvalue\nupdated\n\n5\ncli_records\nvalue\nid\n=\n8\n6\ncli_records\nid\n=\n9\ny\n5\ncli_records\n\n\n2\ncli_records\n8\ncli_records\nn\n8\ncli_records\ny\n9\n5\n' |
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
