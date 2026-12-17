#!/usr/bin/env bash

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

# Database DDL via SQL
sql_execute 'CREATE DATABASE shop;' >/dev/null
sql_execute 'USE shop;' >/dev/null
[[ "$connect_db_name" == 'shop' ]] || fail 'USE did not switch connected database'
[[ "$(sql_execute 'SHOW DATABASES;')" == *'shop'* ]] || fail 'SHOW DATABASES missing shop'

# Table DDL (table-level PRIMARY KEY + inline PRIMARY KEY + DESCRIBE)
sql_execute 'create table users (id int, name string, balance decimal, active boolean, primary key (id));' >/dev/null
sql_execute 'CREATE TABLE tags (id int PRIMARY KEY, label string);' >/dev/null
[[ "$(sql_execute 'SHOW TABLES;')" == *'users'* && "$(sql_execute 'SHOW TABLES;')" == *'tags'* ]] ||
    fail 'SHOW TABLES missing created tables'

desc_out="$(sql_execute 'DESC users;')"
[[ "$desc_out" == *'balance'* && "$desc_out" == *'PRIMARY KEY'* ]] ||
    fail 'DESC did not print table schema'

# INSERT (positional and column-list, escaped quotes, pipes, newlines, negative numbers)
sql_execute "INSERT INTO users VALUES (1, 'O''Reilly', -12.50, true);" >/dev/null
sql_execute "INSERT INTO users (active, name, id, balance) VALUES (false, 'Ada|Lovelace\nNote', 2, 100.25);" >/dev/null
sql_execute "INSERT INTO users VALUES (3, 'Bob', 0.5, TRUE);" >/dev/null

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
sql_execute "UPDATE users SET balance = 50.0, active = false WHERE id = 1;" >/dev/null
updated_out="$(NO_COLOR=1 sql_execute 'SELECT balance, active FROM users WHERE id = 1;')"
[[ "$updated_out" == *'50.0'* && "$updated_out" == *'false'* ]] ||
    fail 'UPDATE with WHERE failed'

sql_execute "UPDATE tags SET label = 'all';" >/dev/null
sql_execute "INSERT INTO tags VALUES (1, 'a');" >/dev/null
sql_execute "INSERT INTO tags VALUES (2, 'b');" >/dev/null
sql_execute "UPDATE tags SET label = 'same';" >/dev/null
tags_out="$(NO_COLOR=1 sql_execute "SELECT id FROM tags WHERE label = 'same';")"
[[ "$tags_out" == *'(2 rows)'* ]] || fail 'bulk UPDATE without WHERE failed'

# DELETE with WHERE and bulk DELETE without WHERE
sql_execute 'DELETE FROM users WHERE balance < 60;' >/dev/null
after_del="$(NO_COLOR=1 sql_execute 'SELECT id FROM users;')"
[[ "$after_del" == *'2'* && "$after_del" == *'(1 row)'* ]] ||
    fail 'DELETE with WHERE failed'

sql_execute 'DELETE FROM tags;' >/dev/null
[[ "$(sql_execute 'SELECT * FROM tags;')" == *'No rows found'* ]] ||
    fail 'DELETE without WHERE did not clear table'

# Multi-statement script execution
sql_execute_script "
    -- inline comment
    CREATE TABLE notes (id int PRIMARY KEY, body string);
    INSERT INTO notes VALUES (1, 'hello; world');
" >/dev/null
[[ "$(NO_COLOR=1 sql_execute 'SELECT body FROM notes;')" == *'hello; world'* ]] ||
    fail 'sql_execute_script mishandled semicolon inside string literal'

# Error cases must return non-zero without corrupting state
if sql_execute "SELECT * FROM users WHERE name = 'unterminated;" >/dev/null 2>&1 ||
   sql_execute 'CREATE TABLE bad (id int);' >/dev/null 2>&1 ||
   sql_execute 'SELECT * FROM users extra_token;' >/dev/null 2>&1 ||
   sql_execute 'INSERT INTO users VALUES (99);' >/dev/null 2>&1; then
    fail 'invalid SQL statement succeeded unexpectedly'
fi

sql_execute 'DROP TABLE notes;' >/dev/null
sql_execute 'USE default;' >/dev/null
sql_execute 'DROP DATABASE shop;' >/dev/null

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

exec_out="$(NO_COLOR=1 bash "$TEST_ROOT/project/minidb" -e "USE cli_sql; DROP TABLE items; USE default; DROP DATABASE cli_sql;" 2>&1)"
[[ "$exec_out" == *'[SUCCESS] Database dropped: cli_sql'* ]] ||
    fail '-e SQL execution flag failed'

printf 'SQL mode tests passed.\n'
