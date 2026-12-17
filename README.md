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
