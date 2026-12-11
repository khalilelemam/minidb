#!/usr/bin/env bash

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/logging.sh"

print_table() {
    if (($# != 2)); then
        log_error 'Usage: print_table HEADERS ROWS'
        return 2
    fi

    local -n __pt_headers_ref=$1
    local -n __pt_rows_ref=$2

    local -a headers=("${__pt_headers_ref[@]}")
    local -a rows=("${__pt_rows_ref[@]}")

    local header_count=${#headers[@]}
    local value_count=${#rows[@]}

    if ((header_count == 0)); then
        log_error 'print_table: no headers provided'
        return 2
    fi

    if ((value_count % header_count != 0)); then
        log_error 'print_table: incomplete row data'
        return 2
    fi

    local row_count=$((value_count / header_count))
    local -a widths=()
    local i j index width border segment

    # Initialize column widths from headers.
    for ((i = 0; i < header_count; i++)); do
        widths[i]=${#headers[i]}
    done

    # Expand column widths to fit cell values.
    for ((i = 0; i < value_count; i++)); do
        j=$((i % header_count))
        width=${#rows[i]}
        ((width > widths[j])) && widths[j]=$width
    done

    # Build horizontal border.
    border='+'
    for ((i = 0; i < header_count; i++)); do
        printf -v segment '%*s' "$((widths[i] + 2))" ''
        border+="${segment// /-}+"
    done

    # Print top border and headers.
    printf '%s\n' "$border"
    for ((i = 0; i < header_count; i++)); do
        if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
            printf '| \033[1;36m%-*s\033[0m ' "${widths[i]}" "${headers[i]}"
        else
            printf '| %-*s ' "${widths[i]}" "${headers[i]}"
        fi
    done
    printf '|\n%s\n' "$border"

    # Print data rows.
    for ((i = 0; i < value_count; i += header_count)); do
        for ((j = 0; j < header_count; j++)); do
            index=$((i + j))
            printf '| %-*s ' "${widths[j]}" "${rows[index]}"
        done
        printf '|\n'
    done

    # Print bottom border and row count summary.
    printf '%s\n' "$border"
    if ((row_count == 1)); then
        printf '(1 row)\n'
    else
        printf '(%d rows)\n' "$row_count"
    fi
}