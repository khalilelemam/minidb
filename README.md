# MiniDB

A file-backed database management system implemented in Bash for an ITI project.

## Requirements

- Bash 4 or newer

## Run

```bash
bash bin/minidb
```

The main menu is scaffolded; database operations will be implemented incrementally.
Runtime database files belong in `data/` and are intentionally excluded from Git.

## Test

```bash
bash tests/test_menu.sh
```

## Layout

- `bin/minidb` — application entry point
- `lib/` — application modules
- `tests/` — shell tests
- `data/` — local runtime database files (not tracked)
