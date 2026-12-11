#!/usr/bin/env bash

ui_print_banner() {
    if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
        printf '\033[1;36m'
    fi

    printf '%s\n' \
        '  __  __ _       _ ____  ____' \
        ' |  \/  (_)_ __ (_)  _ \| __ )' \
        ' | |\/| | |  _ \| | | | |  _ \' \
        ' | |  | | | | | | | |_| | |_) |' \
        ' |_|  |_|_|_| |_|_|____/|____/'

    if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
        printf '\033[0m'
    fi

    printf '\n'
}

ui_print_menu() {
    if (($# < 2)); then
        printf 'Usage: ui_print_menu TITLE OPTION...\n' >&2
        return 2
    fi

    local title="$1"
    local option_index option_width
    local content_width="${#1}"
    local border_inner border
    local color_enabled=0
    local -a options=("${@:2}")

    for ((option_index = 0; option_index < ${#options[@]}; option_index++)); do
        option_width=$((${#options[option_index]} + 4))
        if ((option_width > content_width)); then
            content_width=$option_width
        fi
    done
    if ((content_width < 28)); then
        content_width=28
    fi

    printf -v border_inner '%*s' "$((content_width + 2))" ''
    border="+${border_inner// /-}+"

    if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
        color_enabled=1
    fi

    printf '\n'
    if ((color_enabled)); then
        printf '\033[1;34m%s\033[0m\n' "$border"
        printf '| \033[1;36m%-*s\033[0m |\n' "$content_width" "$title"
    else
        printf '%s\n' "$border"
        printf '| %-*s |\n' "$content_width" "$title"
    fi
    if ((color_enabled)); then
        printf '\033[1;34m%s\033[0m\n' "$border"
    else
        printf '%s\n' "$border"
    fi

    for ((option_index = 0; option_index < ${#options[@]}; option_index++)); do
        if ((color_enabled)); then
            printf '| \033[1;33m%2d\033[0m) %-*s |\n' \
                "$((option_index + 1))" "$((content_width - 4))" "${options[option_index]}"
        else
            printf '| %2d) %-*s |\n' \
                "$((option_index + 1))" "$((content_width - 4))" "${options[option_index]}"
        fi
    done

    if ((color_enabled)); then
        printf '\033[1;34m%s\033[0m\n' "$border"
    else
        printf '%s\n' "$border"
    fi
    printf '\n'
}
