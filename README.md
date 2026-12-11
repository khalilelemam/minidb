# MiniDB

A file-backed database management system implemented in Bash for an ITI project.

## Requirements

- Bash 4.3 or newer

## Run

```bash
bash minidb
```

Database directories are stored in `databases/` beside the application script.

## Terminal output

Status messages and menus use color when connected to a capable terminal. Set
`NO_COLOR=1` to disable ANSI colors, or set `MINIDB_LOG_LEVEL=debug` to enable
debug messages.
