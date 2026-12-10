print_main_menu() {
    printf '\nMiniDB\n'
    printf '1) Create Database\n'
    printf '2) List Databases\n'
    printf '3) Connect to Database\n'
    printf '4) Drop Database\n'
    printf '0) Exit\n'
}

main() {
    local choice

    while true; do
        print_main_menu

        if ! read -r -p 'Select an option: ' choice; then
            printf '\n'
            return 0
        fi

        case "$choice" in
            0)
                return 0
                ;;
            1|2|3|4)
                printf 'This operation is not implemented yet.\n'
                ;;
            *)
                printf 'Invalid option: %s\n' "$choice" >&2
                ;;
        esac
    done
}
