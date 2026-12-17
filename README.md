# MiniDB

A file-backed database management system implemented in Bash for an ITI Bash Course.

## Requirements

- Bash 4.3 or newer

## Run

```bash
bash minidb          # Interactive menu CLI (includes SQL Mode option)
bash minidb --sql    # Start directly in SQL Mode REPL
bash minidb -e "SHOW DATABASES;"
```

Database directories are stored in `databases/` beside the application script.
After connecting to a database, the table menu supports creating, listing,
describing, and dropping tables, plus inserting rows, selecting stored rows with
optional column projection and WHERE filtering, deleting rows by primary key,
WHERE filter, or explicitly all rows, and updating columns by primary key,
WHERE filter, or explicitly all rows.

## SQL Mode

SQL Mode is a lightweight SQL frontend over the same storage layer. Open it from
the main menu (`SQL Mode`), start it directly with `minidb --sql`, or run a
semicolon-separated script with `minidb -e "..."` (the exit status is non-zero
if any statement fails).

Keywords are case-insensitive, statements end with `;`, and `--` starts a line
comment. Multi-line statements are supported in the REPL, where `HELP;` (or
`\?`) shows the full command reference and `EXIT;`, `QUIT;`, or `\q` returns to
the main menu. In an interactive terminal, Readline line editing and history are
available: the arrow keys move the cursor and recall previous lines.

Literal types are enforced: strings must be single-quoted (`'...'`, with `''`
for an embedded quote), numbers are unquoted, and booleans are `true`/`false`
(case-insensitive). SQL string literals also decode `\n`, `\r`, `\t`, `\\`, and
`\|`; other backslashes are kept literally, so paths such as `'C:\'` work.
`INSERT` column lists may reorder values but must provide every column, and
`UPDATE` or `DELETE` without `WHERE` intentionally affects all rows.

New database, table, and column names must be valid identifiers and cannot be
SQL reserved keywords such as `select` or `table`; this rule applies to both
menu and SQL creation paths. After a failed `USE` or dropping the active
database, SQL table commands are blocked until a successful `USE` selects a
database again.

Destructive bulk operations require explicit confirmation in the interactive
forms. The `delete_from_table` and `update_table` functions require a selector;
use `delete_all_rows` or `update_all_rows` when every row is intended.

Interactive value prompts and table output share one escape syntax: `\n`, `\r`,
`\t`, and `\\`. Table output shows a real newline as `\n` and a literal
backslash as `\\`, so a displayed value can be typed back into a prompt to
target the same row.

## Tests

```bash
bash tests/run_all.sh
```

Individual test files (`test_validation_and_ui.sh`, `test_database_operations.sh`,
and `test_table_operations.sh`) can also be run directly with `bash`.

## Terminal output

Status messages and menus use color when connected to a capable terminal. Set
`NO_COLOR=1` to disable ANSI colors, or set `MINIDB_LOG_LEVEL=debug` to enable
debug messages.
