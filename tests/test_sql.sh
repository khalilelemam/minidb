#!/usr/bin/env bash
# shellcheck disable=SC2154
# Shared globals come from sourced modules.

set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/project"
cp -R "$PROJECT_ROOT/src" "$PROJECT_ROOT/lib" "$TEST_ROOT/project/"
cp "$PROJECT_ROOT/minidb" "$TEST_ROOT/project/minidb"

source "$TEST_ROOT/project/src/sql.sh"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

initialize_storage

# Lexer and statement splitter behavior
declare -a lex_tokens=() lex_kinds=()
sql_tokenize "SELECT id, s FROM t WHERE n >= -12.50 AND s = 'O''Reilly' -- note" lex_tokens lex_kinds
[[ ${#lex_tokens[@]} -eq 14 ]] || fail 'sql_tokenize returned the wrong token count'
[[ "${lex_tokens[9]}" == '-12.50' && "${lex_kinds[9]}" == 'NUMBER' ]] ||
    fail 'sql_tokenize did not emit a signed decimal token'
[[ "${lex_tokens[13]}" == "O'Reilly" && "${lex_kinds[13]}" == 'STRING' ]] ||
    fail 'sql_tokenize did not decode a doubled-quote string literal'

sql_tokenize 'SELECT * FROM t WHERE id <> 2;' lex_tokens lex_kinds
[[ "${lex_tokens[6]}" == '!=' && "${lex_kinds[6]}" == 'OP' ]] ||
    fail 'sql_tokenize did not normalize <> to !='

if sql_tokenize 'SELECT 1.2.3' lex_tokens lex_kinds > /dev/null 2>&1 ||
    sql_tokenize 'SELECT 12abc' lex_tokens lex_kinds > /dev/null 2>&1 ||
    sql_tokenize 'SELECT a.b' lex_tokens lex_kinds > /dev/null 2>&1; then
    fail 'sql_tokenize accepted malformed numeric or dotted tokens'
fi

declare -a split_statements=()
split_remainder=''
sql_split_statements "SELECT 'a;b'; INSERT INTO t VALUES (1, 'x'); SELECT 2" \
    split_statements split_remainder
[[ ${#split_statements[@]} -eq 2 &&
    "$(sql_trim "${split_statements[0]}")" == "SELECT 'a;b'" &&
    "$(sql_trim "${split_statements[1]}")" == "INSERT INTO t VALUES (1, 'x')" &&
    "$split_remainder" == ' SELECT 2' ]] ||
    fail 'sql_split_statements did not respect strings'

sql_split_statements $'SELECT 1; -- trailing ; comment\nSELECT 2;' split_statements split_remainder
[[ ${#split_statements[@]} -eq 2 && -z "$split_remainder" ]] ||
    fail 'sql_split_statements split on a semicolon inside a comment'

if ! sql_is_blank '   ' || ! sql_is_blank $'-- comment\n' ||
    sql_is_blank 'SELECT 1' || sql_is_blank "'unterminated"; then
    fail 'sql_is_blank misclassified SQL text'
fi

reserved_err=''
reserved_err="$(NO_COLOR=1 sql_execute 'SELECT id, FROM users;' 2>&1 || true)"
[[ "$reserved_err" == *'Reserved SQL keyword'* && "$reserved_err" == *'FROM'* ]] ||
    fail 'reserved SQL keywords were accepted as identifiers'

# Database DDL via SQL
sql_execute 'CREATE DATABASE shop;' > /dev/null
sql_execute 'USE shop;' > /dev/null
[[ "$connect_db_name" == 'shop' ]] || fail 'USE did not switch connected database'
[[ "$(sql_execute 'SHOW DATABASES;')" == *'shop'* ]] || fail 'SHOW DATABASES missing shop'

# Table DDL (table-level PRIMARY KEY + inline PRIMARY KEY + DESCRIBE)
sql_execute 'create table users (id int, name string, balance decimal, active boolean, primary key (id));' > /dev/null
sql_execute 'CREATE TABLE tags (id int PRIMARY KEY, label string);' > /dev/null
if sql_execute 'CREATE TABLE truncated (id int PRIMARY KEY,' > /dev/null 2>&1; then
    fail 'CREATE TABLE accepted a trailing comma without a closing parenthesis'
fi
[[ ! -e "$current_db/truncated" ]] || fail 'truncated CREATE TABLE left a table file behind'
[[ "$(sql_execute 'SHOW TABLES;')" == *'users'* && "$(sql_execute 'SHOW TABLES;')" == *'tags'* ]] ||
    fail 'SHOW TABLES missing created tables'

desc_out="$(sql_execute 'DESC users;')"
[[ "$desc_out" == *'balance'* && "$desc_out" == *'PRIMARY KEY'* ]] ||
    fail 'DESC did not print table schema'

# INSERT (positional and column-list, escaped quotes, pipes, newlines, negative numbers)
sql_execute "INSERT INTO users VALUES (1, 'O''Reilly', -12.50, true);" > /dev/null
sql_execute "INSERT INTO users (active, name, id, balance) VALUES (false, 'Ada|Lovelace\nNote', 2, 100.25);" > /dev/null
sql_execute "INSERT INTO users VALUES (3, 'Bob', 0.5, TRUE);" > /dev/null

# SELECT with * and projection + WHERE operators (=, !=, <>, <, >, <=, >=)
all_out="$(NO_COLOR=1 sql_execute 'SELECT * FROM users;')"
[[ "$all_out" == *"O'Reilly"* && "$all_out" == *'Ada|Lovelace\nNote'* && "$all_out" == *'(3 rows)'* ]] ||
    fail 'SELECT * output was incorrect'

proj_out="$(NO_COLOR=1 sql_execute 'SELECT name, balance FROM users WHERE balance > 0;')"
[[ "$proj_out" == *'Ada|Lovelace\nNote'* && "$proj_out" == *'Bob'* &&
    "$proj_out" != *"O'Reilly"* && "$proj_out" == *'(2 rows)'* ]] ||
    fail 'SELECT projection with WHERE > failed'

ne_out="$(NO_COLOR=1 sql_execute 'SELECT id FROM users WHERE active <> true;')"
[[ "$ne_out" == *'2'* && "$ne_out" == *'(1 row)'* ]] ||
    fail 'SELECT with <> operator failed'

# UPDATE with WHERE and bulk UPDATE without WHERE
sql_execute "UPDATE users SET balance = 50.0, active = false WHERE id = 1;" > /dev/null
updated_out="$(NO_COLOR=1 sql_execute 'SELECT balance, active FROM users WHERE id = 1;')"
[[ "$updated_out" == *'50.0'* && "$updated_out" == *'false'* ]] ||
    fail 'UPDATE with WHERE failed'

sql_execute "UPDATE tags SET label = 'all';" > /dev/null
sql_execute "INSERT INTO tags VALUES (1, 'a');" > /dev/null
sql_execute "INSERT INTO tags VALUES (2, 'b');" > /dev/null
sql_execute "UPDATE tags SET label = 'same';" > /dev/null
tags_out="$(NO_COLOR=1 sql_execute "SELECT id FROM tags WHERE label = 'same';")"
[[ "$tags_out" == *'(2 rows)'* ]] || fail 'bulk UPDATE without WHERE failed'

# DELETE with WHERE and bulk DELETE without WHERE
sql_execute 'DELETE FROM users WHERE balance < 60;' > /dev/null
after_del="$(NO_COLOR=1 sql_execute 'SELECT id FROM users;')"
[[ "$after_del" == *'2'* && "$after_del" == *'(1 row)'* ]] ||
    fail 'DELETE with WHERE failed'

sql_execute 'DELETE FROM tags;' > /dev/null
[[ "$(sql_execute 'SELECT * FROM tags;')" == *'No rows found'* ]] ||
    fail 'DELETE without WHERE did not clear table'

# Multi-statement script execution
sql_execute_script "
    -- inline comment
    CREATE TABLE notes (id int PRIMARY KEY, body string);
    INSERT INTO notes VALUES (1, 'hello; world');
" > /dev/null
[[ "$(NO_COLOR=1 sql_execute 'SELECT body FROM notes;')" == *'hello; world'* ]] ||
    fail 'sql_execute_script mishandled semicolon inside string literal'

# Error cases must return non-zero without corrupting state
if sql_execute "SELECT * FROM users WHERE name = 'unterminated;" > /dev/null 2>&1 ||
    sql_execute 'CREATE TABLE bad (id int);' > /dev/null 2>&1 ||
    sql_execute 'SELECT * FROM users extra_token;' > /dev/null 2>&1 ||
    sql_execute 'INSERT INTO users VALUES (99);' > /dev/null 2>&1; then
    fail 'invalid SQL statement succeeded unexpectedly'
fi

sql_execute 'DROP TABLE notes;' > /dev/null
sql_execute 'USE default;' > /dev/null
sql_execute 'DROP DATABASE shop;' > /dev/null

# End-to-end CLI: Menu -> option 5 (SQL Mode) -> multi-line SQL -> EXIT -> option 6 (Exit)
menu_sql_out="$(
    printf "5\nCREATE DATABASE cli_sql;\nUSE cli_sql;\nCREATE TABLE items (\nid int PRIMARY KEY,\nname string\n);\nINSERT INTO items VALUES (1, 'pen');\nSELECT * FROM items;\nEXIT;\n6\n" |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" 2>&1
)"
[[ "$menu_sql_out" == *'[SUCCESS] Database created: cli_sql'* &&
    "$menu_sql_out" == *'[SUCCESS] Table created: items'* &&
    "$menu_sql_out" == *'| 1  | pen  |'* &&
    "$menu_sql_out" == *'Exiting SQL Mode.'* &&
    "$menu_sql_out" == *'Exiting MiniDB.'* ]] ||
    fail 'interactive menu SQL mode flow failed'

# Direct --sql and -e CLI entrypoints
flag_sql_out="$(
    printf "USE cli_sql;\nSELECT name FROM items WHERE id = 1;\nQUIT\n" |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" --sql 2>&1
)"
[[ "$flag_sql_out" == *'pen'* && "$flag_sql_out" == *'Exiting SQL Mode.'* ]] ||
    fail '--sql flag flow failed'

# Piped input without a trailing newline still processes a complete final line.
eof_sql_out="$(
    printf 'SHOW DATABASES;' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" --sql 2>&1
)"
[[ "$eof_sql_out" == *'cli_sql'* && "$eof_sql_out" == *'Exiting SQL Mode.'* ]] ||
    fail '--sql dropped a complete final line without a trailing newline'
eof_incomplete_out="$(
    printf 'SELECT * FROM' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" --sql 2>&1
)"
[[ "$eof_incomplete_out" == *'Discarding incomplete SQL statement.'* ]] ||
    fail '--sql did not discard an incomplete final line at EOF'

exec_out="$(NO_COLOR=1 bash "$TEST_ROOT/project/minidb" -e "USE cli_sql; DROP TABLE items; USE default; DROP DATABASE cli_sql;" 2>&1)"
[[ "$exec_out" == *'[SUCCESS] Database dropped: cli_sql'* ]] ||
    fail '-e SQL execution flag failed'

# Strict literal kinds, string escaping edge cases, and DML validation
sql_execute 'CREATE DATABASE edge_db;' > /dev/null
sql_execute 'USE edge_db;' > /dev/null
sql_execute 'CREATE TABLE edge_cases (id int PRIMARY KEY, s string, n decimal, b boolean);' > /dev/null

sql_execute "INSERT INTO edge_cases VALUES (1, 'C:\\', -1.5, TrUe);" > /dev/null
sql_execute "INSERT INTO edge_cases VALUES (2, 'It''s', 2.5, false);" > /dev/null
sql_execute "INSERT INTO edge_cases VALUES (3, 'line1\\nline2', 0.0, TRUE);" > /dev/null
sql_execute "INSERT INTO edge_cases VALUES (4, 'a\\\\nb', 4.0, false);" > /dev/null

path_row="$(NO_COLOR=1 sql_execute 'SELECT * FROM edge_cases WHERE s = '"'"'C:\'"'"';')"
[[ "$path_row" == *'(1 row)'* && "$path_row" == *'C:\\'* && "$path_row" == *'true'* ]] ||
    fail 'trailing-backslash string or mixed-case boolean was mishandled'
[[ "$(NO_COLOR=1 sql_execute "SELECT id FROM edge_cases WHERE s = 'It''s';")" == *'(1 row)'* ]] ||
    fail 'doubled-quote string literal did not match'
[[ "$(NO_COLOR=1 sql_execute 'SELECT s FROM edge_cases WHERE id = 3;')" == *'line1\nline2'* ]] ||
    fail 'newline string escape was not decoded and displayed safely'
[[ "$(NO_COLOR=1 sql_execute "SELECT s FROM edge_cases WHERE id = 4;")" == *'a\\nb'* ]] ||
    fail 'literal backslash-n was not preserved distinctly'

sql_tokenize "SELECT 'a\\|b\\tc';" lex_tokens lex_kinds
[[ "${lex_tokens[1]}" == $'a|b\tc' && "${lex_kinds[1]}" == 'STRING' ]] ||
    fail 'sql_tokenize did not decode pipe or tab escapes'
[[ "$(NO_COLOR=1 sql_execute 'SELECT id FROM edge_cases WHERE b = true;')" == *'(2 rows)'* ]] ||
    fail 'boolean comparison with mixed-case literal failed'

if sql_execute "INSERT INTO edge_cases VALUES (9, Alice, 1.0, true);" > /dev/null 2>&1 ||
    sql_execute "INSERT INTO edge_cases VALUES (9, 'x', '1.0', true);" > /dev/null 2>&1 ||
    sql_execute "INSERT INTO edge_cases VALUES (9, 'x', 1.0, 'true');" > /dev/null 2>&1 ||
    sql_execute 'SELECT * FROM edge_cases WHERE s = Alice;' > /dev/null 2>&1 ||
    sql_execute 'SELECT * FROM edge_cases WHERE s = 1;' > /dev/null 2>&1 ||
    sql_execute "SELECT * FROM edge_cases WHERE n = '1.0';" > /dev/null 2>&1 ||
    sql_execute "SELECT * FROM edge_cases WHERE id = '1';" > /dev/null 2>&1 ||
    sql_execute "UPDATE edge_cases SET s = 5 WHERE id = 1;" > /dev/null 2>&1; then
    fail 'SQL literal kind validation accepted an invalid literal'
fi

if sql_execute "UPDATE edge_cases SET s = 'a', s = 'b' WHERE id = 1;" > /dev/null 2>&1; then
    fail 'duplicate column in UPDATE succeeded'
fi
[[ "$(NO_COLOR=1 sql_execute 'SELECT s FROM edge_cases WHERE id = 1;')" == *'C:\\'* ]] ||
    fail 'rejected duplicate UPDATE modified the table'

if sql_execute 'INSERT INTO edge_cases (id) VALUES (9);' > /dev/null 2>&1 ||
    sql_execute "INSERT INTO edge_cases (id, id) VALUES (9, 10);" > /dev/null 2>&1 ||
    sql_execute "INSERT INTO edge_cases (id, s, n) VALUES (9, 'x', 1.0);" > /dev/null 2>&1 ||
    sql_execute "INSERT INTO edge_cases VALUES (9, 'x', 1.0);" > /dev/null 2>&1; then
    fail 'invalid INSERT column list or value count succeeded'
fi
[[ "$(NO_COLOR=1 sql_execute 'SELECT id FROM edge_cases;')" == *'(4 rows)'* ]] ||
    fail 'rejected INSERT changed table row count'

# Script execution handles comments, escaped quotes, and trailing backslashes
sql_execute 'CREATE TABLE script_cases (id int PRIMARY KEY, s string);' > /dev/null
sql_execute_script "-- comment with a ; semicolon
INSERT INTO script_cases VALUES (1, 'C:\\');
INSERT INTO script_cases VALUES (2, 'a;b');
" > /dev/null
[[ "$(NO_COLOR=1 sql_execute 'SELECT id FROM script_cases;')" == *'(2 rows)'* ]] ||
    fail 'sql_execute_script mishandled comments or trailing backslashes'
[[ "$(NO_COLOR=1 sql_execute 'SELECT s FROM script_cases WHERE id = 2;')" == *'a;b'* ]] ||
    fail 'sql_execute_script mishandled a semicolon inside a string'

script_status=0
sql_execute_script "
    INSERT INTO script_cases VALUES (3, 'before');
    SELECT * FROM missing_table_xyz;
    INSERT INTO script_cases VALUES (4, 'after');
" > /dev/null 2>&1 || script_status=$?
((script_status == 1)) || fail 'sql_execute_script did not report a failing statement'
[[ "$(NO_COLOR=1 sql_execute 'SELECT id FROM script_cases;')" == *'(4 rows)'* ]] ||
    fail 'sql_execute_script stopped executing statements after a failure'

if sql_execute 'SHOW DATABASES; SHOW TABLES;' > /dev/null 2>&1; then
    fail 'sql_execute accepted multiple statements in one call'
fi
sql_execute 'SHOW DATABASES;;' > /dev/null

if NO_COLOR=1 bash "$TEST_ROOT/project/minidb" -e 'SELECT * FROM missing_table_xyz;' > /dev/null 2>&1; then
    fail '-e returned success for a failing statement'
fi

# Help, usage, and REPL meta commands
help_out="$(NO_COLOR=1 sql_print_help)"
[[ "$help_out" == *'MiniDB SQL Help'* && "$help_out" == *'Databases'* &&
    "$help_out" == *'INSERT column lists'* ]] ||
    fail 'sql_print_help output was missing expected sections'
usage_out="$(NO_COLOR=1 bash "$TEST_ROOT/project/minidb" --help 2>&1)"
[[ "$usage_out" == *'Usage: minidb [OPTION]'* && "$usage_out" == *'-s, --sql'* &&
    "$usage_out" == *'-e SQL_TEXT'* && "$usage_out" == *'--version'* &&
    "$usage_out" == *'update'* ]] ||
    fail 'minidb --help output was incomplete'
if bash "$TEST_ROOT/project/minidb" --help extra > /dev/null 2>&1; then
    fail 'minidb --help accepted an unexpected argument'
fi
version_out="$(bash "$TEST_ROOT/project/minidb" --version 2>&1)"
[[ "$version_out" == 'minidb 1.0.0' ]] || fail 'minidb --version output was incorrect'
if bash "$TEST_ROOT/project/minidb" --version extra > /dev/null 2>&1; then
    fail 'minidb --version accepted an unexpected argument'
fi

comment_sql_out="$(
    printf '%s\n' '-- just a comment' 'EXIT;' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" --sql 2>&1
)"
[[ "$comment_sql_out" == *'Exiting SQL Mode.'* &&
    "$comment_sql_out" != *'Discarding incomplete SQL statement.'* ]] ||
    fail 'comment-only REPL line triggered an incomplete-statement warning'

meta_sql_out="$(
    printf '%s\n' '\?' '\q' |
        NO_COLOR=1 bash "$TEST_ROOT/project/minidb" --sql 2>&1
)"
[[ "$meta_sql_out" == *'MiniDB SQL Help'* && "$meta_sql_out" == *'Exiting SQL Mode.'* ]] ||
    fail 'REPL backslash meta commands failed'

# A failed USE invalidates the target and blocks later writes in the same
# batch; an explicit successful USE restores table access.
sql_execute 'CREATE DATABASE guard_a;' > /dev/null
sql_execute 'USE guard_a;' > /dev/null
sql_execute 'CREATE TABLE guard (id int PRIMARY KEY, v string);' > /dev/null
sql_execute "INSERT INTO guard VALUES (1, 'before');" > /dev/null
if sql_execute_script "USE missing_guard_db; INSERT INTO guard VALUES (2, 'leak');" > /dev/null 2>&1; then
    fail 'script with a failed USE returned success'
fi
[[ "$(wc -l < "$current_db/guard")" -eq 1 ]] ||
    fail 'failed USE allowed a write to the stale database target'
# Parser-rejected USE attempts must invalidate the target too, not only
# connection failures. Restore a verified target before each case.
sql_execute 'USE guard_a;' > /dev/null
if sql_execute_script "USE select; INSERT INTO guard VALUES (2, 'leak');" > /dev/null 2>&1; then
    fail 'script with a reserved USE name returned success'
fi
[[ "$(wc -l < "$current_db/guard")" -eq 1 ]] ||
    fail 'reserved-name USE allowed a write to the stale database target'
sql_execute 'USE guard_a;' > /dev/null
if sql_execute_script "USE guard_a extra; INSERT INTO guard VALUES (2, 'leak');" > /dev/null 2>&1; then
    fail 'script with trailing tokens after USE returned success'
fi
[[ "$(wc -l < "$current_db/guard")" -eq 1 ]] ||
    fail 'USE with trailing tokens allowed a write to the stale database target'
sql_execute 'USE guard_a;' > /dev/null
[[ "$(NO_COLOR=1 sql_execute 'SELECT * FROM guard;')" == *'(1 row)'* ]] ||
    fail 'explicit USE did not restore the verified target'
sql_execute 'DROP TABLE guard;' > /dev/null
sql_execute 'USE default;' > /dev/null
sql_execute 'DROP DATABASE guard_a;' > /dev/null

# Dropping the active database implicitly switches storage to default; SQL
# must still block later table writes until an explicit USE.
sql_execute 'CREATE TABLE default_guard (id int PRIMARY KEY, v string);' > /dev/null
sql_execute "INSERT INTO default_guard VALUES (1, 'safe');" > /dev/null
sql_execute 'CREATE DATABASE drop_guard;' > /dev/null
sql_execute 'USE drop_guard;' > /dev/null
sql_execute 'CREATE TABLE temp_drop (id int PRIMARY KEY);' > /dev/null
if sql_execute_script "DROP DATABASE drop_guard; INSERT INTO default_guard VALUES (2, 'leak');" > /dev/null 2>&1; then
    fail 'script dropping the active database then writing returned success'
fi
[[ "$(wc -l < "$BASE_PATH/default/default_guard")" -eq 1 ]] ||
    fail 'dropping the active database allowed a write to implicit default'
[[ ! -e "$BASE_PATH/drop_guard" ]] || fail 'active database was not dropped'
sql_execute 'USE default;' > /dev/null
[[ "$(NO_COLOR=1 sql_execute 'SELECT * FROM default_guard;')" == *'(1 row)'* ]] ||
    fail 'explicit USE default did not restore the target after an active drop'
sql_execute 'DROP TABLE default_guard;' > /dev/null

# A menu-style drop calls drop_database directly. SQL must notice the implicit
# fallback when it is used again in the same process.
sql_execute 'CREATE DATABASE menu_drop;' > /dev/null
sql_execute 'USE menu_drop;' > /dev/null
sql_execute 'CREATE TABLE menu_guard (id int PRIMARY KEY);' > /dev/null
drop_database menu_drop > /dev/null
if sql_execute 'CREATE TABLE should_not_exist (id int PRIMARY KEY);' > /dev/null 2>&1; then
    fail 'menu-style active drop left the SQL target verified'
fi
[[ ! -e "$BASE_PATH/default/should_not_exist" ]] ||
    fail 'menu-style active drop allowed a write to implicit default'
sql_execute 'USE default;' > /dev/null

sql_execute 'USE default;' > /dev/null
sql_execute 'DROP DATABASE edge_db;' > /dev/null

printf 'SQL mode tests passed.\n'
