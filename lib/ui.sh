#!/usr/bin/env bash

[[ -n "${_MINIDB_LIB_UI_SH:-}" ]] && return 0
readonly _MINIDB_LIB_UI_SH=1

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/logging.sh"
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/validation.sh"

_ui_repeat_char() {
    local _urc_count="$1"
    local _urc_char="$2"
    local _urc_out_var="$3"
    local _urc_blank
    local -n _ui_rc_ref="$_urc_out_var"

    printf -v _urc_blank '%*s' "$_urc_count" ''
    _ui_rc_ref="${_urc_blank// /$_urc_char}"
}

ui_print_banner() {
    local use_color=0
    term_supports_color 1 && use_color=1

    ((use_color)) && printf '\033[1;36m'
    printf '%s\n' \
        '  __  __ _       _ ____  ____' \
        ' |  \/  (_)_ __ (_)  _ \| __ )' \
        ' | |\/| | |  _ \| | | | |  _ \' \
        ' | |  | | | | | | | |_| | |_) |' \
        ' |_|  |_|_|_| |_|_|____/|____/'
    ((use_color)) && printf '\033[0m'
    printf '\n'
}

ui_print_menu() {
    if (($# < 2)); then
        printf 'Usage: ui_print_menu TITLE OPTION...\n' >&2
        return 2
    fi

    local title="$1"
    local -a options=("${@:2}")
    local option_index option_width
    local content_width=${#title}
    local border_inner border
    local c_border='' c_title='' c_num='' c_reset=''

    for ((option_index = 0; option_index < ${#options[@]}; option_index++)); do
        option_width=$((${#options[option_index]} + 4))
        ((option_width > content_width)) && content_width=$option_width
    done
    ((content_width < 28)) && content_width=28

    _ui_repeat_char "$((content_width + 2))" '-' border_inner
    border="+${border_inner}+"

    if term_supports_color 1; then
        c_border=$'\033[1;34m'
        c_title=$'\033[1;36m'
        c_num=$'\033[1;33m'
        c_reset=$'\033[0m'
    fi

    printf '\n%s%s%s\n' "$c_border" "$border" "$c_reset"
    printf '| %s%-*s%s |\n' "$c_title" "$content_width" "$title" "$c_reset"
    printf '%s%s%s\n' "$c_border" "$border" "$c_reset"

    for ((option_index = 0; option_index < ${#options[@]}; option_index++)); do
        printf '| %s%2d%s) %-*s |\n' \
            "$c_num" "$((option_index + 1))" "$c_reset" \
            "$((content_width - 4))" "${options[option_index]}"
    done

    printf '%s%s%s\n\n' "$c_border" "$border" "$c_reset"
}

ui_print_form_header() {
    if (($# < 1 || $# > 2)); then
        printf 'Usage: ui_print_form_header TITLE [DESCRIPTION]\n' >&2
        return 2
    fi

    local title="$1"
    local description="${2-}"
    local width=${#title}
    local description_width=${#description}
    local border_inner border
    local c_border='' c_title='' c_dim='' c_reset=''

    ((description_width > width)) && width=$description_width
    ((width < 32)) && width=32
    _ui_repeat_char "$((width + 2))" '-' border_inner
    border="+${border_inner}+"

    if term_supports_color 1; then
        c_border=$'\033[1;34m'
        c_title=$'\033[1;36m'
        c_dim=$'\033[2m'
        c_reset=$'\033[0m'
    fi

    printf '\n%s%s%s\n' "$c_border" "$border" "$c_reset"
    printf '| %s%-*s%s |\n' "$c_title" "$width" "$title" "$c_reset"
    if [[ -n "$description" ]]; then
        printf '| %s%-*s%s |\n' "$c_dim" "$width" "$description" "$c_reset"
    fi
    printf '%s%s%s\n\n' "$c_border" "$border" "$c_reset"
}

ui_read_prompt() {
    if (($# != 2)); then
        printf 'Usage: ui_read_prompt PROMPT OUTPUT_VARIABLE\n' >&2
        return 2
    fi

    local _urp_prompt="$1"
    local _urp_output_name="$2"
    local _urp_formatted _urp_reply=''
    local _urp_editable=0 _urp_status=0

    validate_var_name "$_urp_output_name" "Prompt output" || return 2

    local -n _ui_output_ref="$_urp_output_name"
    if [[ -t 0 ]]; then
        _urp_editable=1
    fi

    if term_supports_color 2; then
        if ((_urp_editable)); then
            # Readline recognizes \001/\002 as zero-width prompt markers; wrap
            # ANSI escapes in them so cursor movement and redraws stay aligned.
            printf -v _urp_formatted $'\001\033[0m\033[1;36m\002%s\001\033[0m\002 ' "$_urp_prompt"
        else
            printf -v _urp_formatted $'\033[0m\033[1;36m%s\033[0m ' "$_urp_prompt"
        fi
    else
        _urp_formatted="$_urp_prompt "
    fi

    if ((_urp_editable)); then
        IFS= read -r -e -p "$_urp_formatted" _urp_reply || _urp_status=$?
    else
        IFS= read -r -p "$_urp_formatted" _urp_reply || _urp_status=$?
    fi
    if ((_urp_status != 0)); then
        printf '\n'
    fi

    # On EOF, read returns non-zero but may still retain a complete final line
    # in _urp_reply. Expose it so callers such as the SQL REPL can process it;
    # callers that treat any failed read as cancellation simply ignore it.
    _ui_output_ref="$_urp_reply"
    return "$_urp_status"
}

# Prompt until the user enters yes/no (defaults to no on empty input).
# Returns 0 for yes, 1 for no, 2 on EOF/cancelled input.
ui_confirm() {
    if (($# < 1 || $# > 2)); then
        printf 'Usage: ui_confirm PROMPT [STRICT_LOOP]\n' >&2
        return 2
    fi

    local prompt="$1"
    local strict_loop="${2:-0}"
    local answer

    while true; do
        if ! ui_read_prompt "$prompt" answer; then
            return 2
        fi
        case "$answer" in
            [Yy]|[Yy][Ee][Ss])
                return 0
                ;;
            ''|[Nn]|[Nn][Oo])
                return 1
                ;;
            *)
                if ((strict_loop)); then
                    log_warn 'Please answer yes or no.'
                else
                    return 1
                fi
                ;;
        esac
    done
}

# Render a value using the escape syntax shown in tables and accepted by prompts.
# Returns 0 on success and 2 for a usage error.
ui_escape_for_display() {
    if (($# != 2)); then
        log_error 'Usage: ui_escape_for_display VALUE OUTPUT_VARIABLE'
        return 2
    fi

    local _uefd_val="$1"
    local _uefd_out_name="$2"

    validate_var_name "$_uefd_out_name" 'Display value output' || return 2
    local -n _uefd_out_ref="$_uefd_out_name"

    # Escape backslashes first so display output is unambiguous: a real newline
    # renders as \n, while a literal backslash followed by n renders as \\n.
    _uefd_val="${_uefd_val//\\/\\\\}"
    _uefd_val="${_uefd_val//$'\n'/\\n}"
    _uefd_val="${_uefd_val//$'\r'/\\r}"
    _uefd_val="${_uefd_val//$'\t'/\\t}"
    _uefd_out_ref="$_uefd_val"
}

# Decode the escape syntax accepted by interactive value prompts. Unknown
# escapes are preserved literally, so ordinary paths such as C:\Users keep working.
ui_decode_escapes() {
    if (($# != 2)); then
        log_error 'Usage: ui_decode_escapes VALUE OUTPUT_VARIABLE'
        return 2
    fi

    local _ude_val="$1"
    local _ude_out_name="$2"
    local _ude_out='' _ude_rest _ude_chunk _ude_ch

    validate_var_name "$_ude_out_name" 'Decoded value output' || return 2
    local -n _ude_out_ref="$_ude_out_name"

    _ude_rest="$_ude_val"
    while [[ -n "$_ude_rest" ]]; do
        _ude_chunk="${_ude_rest%%\\*}"
        _ude_out+="$_ude_chunk"
        _ude_rest="${_ude_rest#"$_ude_chunk"}"
        [[ -z "$_ude_rest" ]] && break

        if ((${#_ude_rest} < 2)); then
            log_error 'Dangling backslash in input'
            return 1
        fi

        _ude_ch="${_ude_rest:1:1}"
        _ude_rest="${_ude_rest:2}"
        case "$_ude_ch" in
            '\') _ude_out+='\' ;;
            n)   _ude_out+=$'\n' ;;
            r)   _ude_out+=$'\r' ;;
            t)   _ude_out+=$'\t' ;;
            '|') _ude_out+='|' ;;
            *)   _ude_out+="\\$_ude_ch" ;;
        esac
    done

    _ude_out_ref="$_ude_out"
}

print_table() {
    if (($# != 2)); then
        log_error 'Usage: print_table HEADERS ROWS'
        return 2
    fi

    assert_indexed_array "$1" 'print_table: headers must be an indexed array' || return 2
    assert_indexed_array "$2" 'print_table: rows must be an indexed array' || return 2

    local -n __pt_headers_ref=$1
    local -n __pt_rows_ref=$2

    local -a _pt_headers=("${__pt_headers_ref[@]}")
    local -a _pt_rows=()
    local _pt_raw_cell _pt_clean_cell

    for _pt_raw_cell in "${__pt_rows_ref[@]}"; do
        ui_escape_for_display "$_pt_raw_cell" _pt_clean_cell
        _pt_rows+=("$_pt_clean_cell")
    done

    local header_count=${#_pt_headers[@]}
    local value_count=${#_pt_rows[@]}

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
    local c_hdr='' c_reset=''

    for ((i = 0; i < header_count; i++)); do
        widths[i]=${#_pt_headers[i]}
    done

    for ((i = 0; i < value_count; i++)); do
        j=$((i % header_count))
        width=${#_pt_rows[i]}
        ((width > widths[j])) && widths[j]=$width
    done

    border='+'
    for ((i = 0; i < header_count; i++)); do
        _ui_repeat_char "$((widths[i] + 2))" '-' segment
        border+="${segment}+"
    done

    if term_supports_color 1; then
        c_hdr=$'\033[1;36m'
        c_reset=$'\033[0m'
    fi

    printf '%s\n' "$border"
    for ((i = 0; i < header_count; i++)); do
        printf '| %s%-*s%s ' "$c_hdr" "${widths[i]}" "${_pt_headers[i]}" "$c_reset"
    done
    printf '|\n%s\n' "$border"

    for ((i = 0; i < value_count; i += header_count)); do
        for ((j = 0; j < header_count; j++)); do
            index=$((i + j))
            printf '| %-*s ' "${widths[j]}" "${_pt_rows[index]}"
        done
        printf '|\n'
    done

    printf '%s\n' "$border"
    if ((row_count == 1)); then
        printf '(1 row)\n'
    else
        printf '(%d rows)\n' "$row_count"
    fi
}
