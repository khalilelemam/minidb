<p align="center">
  <img src="assets/banner.svg" alt="MiniDB banner" width="100%">
</p>

<p align="center">
  <a href="https://github.com/khalilelemam/minidb/actions/workflows/ci.yml"><img src="https://github.com/khalilelemam/minidb/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/khalilelemam/minidb?color=blue" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/bash-4.3%2B-4EAA25?logo=gnubash&amp;logoColor=white" alt="Bash 4.3+">
  <img src="https://img.shields.io/badge/platform-Linux%20%7C%20macOS%20%7C%20WSL-38bdf8" alt="Platform: Linux, macOS, WSL">
  <img src="https://img.shields.io/badge/version-1.0.0-8b5cf6" alt="Version 1.0.0">
  <img src="https://img.shields.io/badge/PRs-welcome-brightgreen" alt="PRs welcome">
</p>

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
- One-command installer with a colorful setup summary.

## How it works

Two frontends share one file-backed storage engine. The menu and SQL Mode both go
through the same database, schema, table, filtering, and row-encoding logic, which
reads and writes plain files under your data directory.

```mermaid
flowchart LR
    User([You]) --> CLI["minidb CLI"]

    CLI --> Menu["Interactive Menu"]
    CLI --> SQL["SQL Mode<br/>REPL and -e scripts"]

    SQL --> Parser["SQL Lexer and Parser"]
    Parser --> Commands["SQL Command Handlers"]
    Menu --> Core["Database and Table Engine"]
    Commands --> Core

    Core --> Schema["Schema and Type Validation"]
    Core --> Where["WHERE Filters"]
    Core --> Codec["Row Codec"]

    Schema --> Storage[("databases/<br/>metadata + table files")]
    Where --> Storage
    Codec --> Storage
```

## Requirements

Bash 4.3 or newer on Linux, macOS, or Windows (WSL or Git Bash).

## Installation

### One-command install

```bash
curl -fsSL https://raw.githubusercontent.com/khalilelemam/minidb/main/install.sh | bash
```

or with `wget`:

```bash
wget -qO- https://raw.githubusercontent.com/khalilelemam/minidb/main/install.sh | bash
```

The installer downloads the latest GitHub release (or `main` if no release exists yet),
copies MiniDB to `~/.local/share/minidb`, creates the `~/.local/bin/minidb` launcher,
and stores databases in `${XDG_DATA_HOME:-$HOME/.local/share}/minidb/databases`.

If `~/.local/bin` is not already on your `PATH`, add it:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

### Updating MiniDB

Check for and install the latest release from inside the CLI:

```bash
minidb update
```

The command checks GitHub for the newest release, tells you if MiniDB is already up
to date, and replaces the program files while keeping your databases untouched. If
MiniDB is running from a source checkout, use `git pull` instead. You can also re-run
the one-command installer at any time to update.

Custom install location or pinned version:

```bash
# Install somewhere else
curl -fsSL https://raw.githubusercontent.com/khalilelemam/minidb/main/install.sh | bash -s -- --prefix "$HOME/tools"

# Install a specific tag or branch
curl -fsSL https://raw.githubusercontent.com/khalilelemam/minidb/main/install.sh | bash -s -- --ref v1.0.0
```

### Run from a clone

For development, or if you prefer not to use the installer:

```bash
git clone https://github.com/khalilelemam/minidb.git
cd minidb
./install.sh
```

You can also run `./minidb` directly from the checkout without installing. In that
mode, databases are stored in `databases/` inside the checkout. Override the location
with `MINIDB_DATA_DIR`, which also works for installed copies.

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

![MiniDB SQL Mode session](assets/sql-demo.svg)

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
| `NO_COLOR=1` | Disable ANSI colors in MiniDB and the installer. |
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

Pushing a version tag such as `v1.1.0` triggers the release workflow, which verifies
the tag matches `MINIDB_VERSION`, runs the test suite, and creates a GitHub Release
with generated notes.

## License

MIT. See [LICENSE](LICENSE).

---

<div align="center">

Made with ❤️ and ☕ by [Khalil Elemam](https://github.com/khalilelemam)

Built as a project for the **ITI Bash Scripting** course.

</div>
