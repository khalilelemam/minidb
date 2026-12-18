# MiniDB

[![CI](https://github.com/khalilelemam/minidb/actions/workflows/ci.yml/badge.svg)](https://github.com/khalilelemam/minidb/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

MiniDB is a lightweight, file-backed database management system written in pure Bash.
It gives you two ways to work with data stored on your machine:

- **Interactive menu** for managing databases, tables, and rows step by step.
- **SQL Mode** with a REPL and one-shot script execution.

There is no server, daemon, or external database dependency. Databases are plain
directories and tables are plain files, so everything works out of the box with Bash.

## Features

- Create, list, connect to, and drop databases.
- Create tables with typed columns (`int`, `decimal`, `string`, `boolean`), a required
  primary key, and strict type and duplicate-key validation.
- Insert, select, update, and delete rows, with optional column projection and `WHERE`
  filters.
- SQL Mode supporting database/table DDL, DML, multi-line REPL input, one-shot scripts,
  and `--` comments.
- Interactive line editing and command history in SQL Mode when running in a terminal.
- Safe value escaping shared by prompts and table output.
- Color output that automatically respects `NO_COLOR`.

## Requirements

Bash 4.3 or newer on Linux, macOS, or Windows (WSL or Git Bash).

## Installation

### Install the `minidb` command

```bash
git clone https://github.com/khalilelemam/minidb.git
cd minidb
./install.sh
```

The installer places the application in `~/.local/share/minidb`, creates the
launcher `~/.local/bin/minidb`, and stores databases in
`${XDG_DATA_HOME:-$HOME/.local/share}/minidb/databases`. If `~/.local/bin` is not
already on your `PATH`, add it:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

To install somewhere else, pass a prefix:

```bash
./install.sh --prefix "$HOME/tools"
# launcher: $HOME/tools/bin/minidb
```

### Run from the checkout

You can also run MiniDB directly without installing:

```bash
./minidb
```

In this mode, databases are stored in `databases/` inside the checkout.
Override the location with `MINIDB_DATA_DIR`, which also works for installed copies.

## Quick start

### Interactive menu

```bash
minidb
```

From the main menu you can list, create, connect to, and drop databases, or open SQL
Mode. After connecting to a database, the table menu lets you create, list, describe,
and drop tables, insert rows, select rows with optional columns and `WHERE` filters,
and update or delete rows. Destructive bulk actions ask for confirmation.

### SQL Mode REPL

```bash
minidb --sql
```

```text
minidb [default]> CREATE DATABASE shop;
minidb [default]> USE shop;
minidb [shop]> CREATE TABLE products (id int PRIMARY KEY, name string, price decimal, in_stock boolean);
minidb [shop]> INSERT INTO products VALUES (1, 'Notebook', 4.50, true);
minidb [shop]> INSERT INTO products VALUES (2, 'Pen', 1.25, true);
minidb [shop]> SELECT name, price FROM products WHERE price <= 5.00;
minidb [shop]> UPDATE products SET price = 4.00 WHERE id = 1;
minidb [shop]> DELETE FROM products WHERE in_stock <> true;
```

Use `HELP;` (or `\?`) inside the REPL for the built-in command reference. `EXIT;`,
`QUIT;`, or `\q` leaves SQL Mode.

### One-shot scripts

```bash
minidb -e "CREATE DATABASE inventory; USE inventory;
CREATE TABLE items (id int PRIMARY KEY, label string);
INSERT INTO items VALUES (1, 'bolt');
SELECT * FROM items;"
```

Semicolon-separated statements are supported, strings may contain semicolons, and
`--` starts a line comment. Every statement is attempted, and the exit status is
non-zero if any statement fails.

## SQL reference

Keywords are case-insensitive and statements end with `;`.

| Command | Syntax |
| --- | --- |
| List databases | `SHOW DATABASES;` |
| Create / drop database | `CREATE DATABASE <name>;` / `DROP DATABASE <name>;` |
| Select database | `USE <name>;` |
| List tables | `SHOW TABLES;` |
| Describe table | `DESCRIBE <table>;` (alias `DESC`) |
| Create table | `CREATE TABLE <table> (<column> <type> [PRIMARY KEY], ...);` |
| Table-level primary key | `CREATE TABLE <table> (<column> <type>, ..., PRIMARY KEY (<column>));` |
| Drop table | `DROP TABLE <table>;` |
| Insert row | `INSERT INTO <table> [(<columns>)] VALUES (<values>);` |
| Select rows | `SELECT * \| <columns> FROM <table> [WHERE <column> <op> <value>];` |
| Update rows | `UPDATE <table> SET <column> = <value>, ... [WHERE <column> <op> <value>];` |
| Delete rows | `DELETE FROM <table> [WHERE <column> <op> <value>];` |
| Help / exit | `HELP;` (`\?`) / `EXIT;`, `QUIT;` (`\q`) |

### Types and literals

| Type | Accepted values |
| --- | --- |
| `int` | Unquoted integer, e.g. `42`, `-7` |
| `decimal` | Unquoted decimal number, e.g. `3.14`, `-0.5` |
| `string` | Single-quoted text, e.g. `'hello'` |
| `boolean` | `true` or `false` (case-insensitive) |

- Use `''` for a single quote inside a string: `'It''s'`.
- SQL string literals decode `\n`, `\r`, `\t`, `\\`, and `\|`. Other backslashes
  stay literal, so `'C:\'` works as expected.
- Every table must define a primary key; primary-key values must be unique and match
  the column type.
- `WHERE` supports `=`, `!=`, `<>`, `<`, `>`, `<=`, and `>=`. Ordering operators are
  rejected for `boolean` columns.
- `INSERT` column lists may reorder columns but must include every column.
- `UPDATE` and `DELETE` without `WHERE` intentionally affect all rows.
- Database, table, and column names must be valid identifiers and cannot be SQL
  reserved keywords such as `select` or `table`.
- After a failed `USE`, or after the active database is dropped, SQL table commands
  are blocked until a successful `USE` selects a database again.

## Configuration

| Variable | Purpose |
| --- | --- |
| `MINIDB_DATA_DIR` | Override where databases are stored. |
| `NO_COLOR=1` | Disable ANSI colors in output. |
| `MINIDB_LOG_LEVEL=debug` | Enable debug logging. |

## Development

Run the full test suite (syntax checks plus unit, integration, and install tests):

```bash
bash tests/run_all.sh
```

CI also runs linting and formatting checks on every push and pull request. You can
run the same checks locally:

```bash
shellcheck minidb install.sh lib/*.sh src/*.sh tests/*.sh
shfmt -d minidb install.sh lib/*.sh src/*.sh tests/*.sh
```

Format shell files with `shfmt -w minidb install.sh lib/*.sh src/*.sh tests/*.sh`.

## License

MIT. See [LICENSE](LICENSE).
