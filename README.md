# MiniDB

A file-backed database management system implemented in Bash for an ITI Bash Course.

## Requirements

- Bash 4.3 or newer

## Run

```bash
bash minidb
```

Database directories are stored in `databases/` beside the application script.
After connecting to a database, the table menu supports creating, listing,
describing, and dropping tables, plus inserting one or more rows, selecting
stored rows, deleting a row by primary key, and updating columns by primary key.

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
