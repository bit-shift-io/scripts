#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# run a script given as <folder>/<name>[.sh] or just <name>[.sh]
run_module() {
    local name="$1" mod
    for mod in "$ROOT_DIR/$name" "$ROOT_DIR/$name.sh" "$ROOT_DIR"/*/"$name" "$ROOT_DIR"/*/"$name.sh"; do
        if [[ -f "$mod" ]]; then
            bash "$mod"
            return
        fi
    done
    echo "module not found: $name" >&2
    return 1
}

# pass args: each arg is a script to run directly
if [[ $# -ne 0 ]]; then
    for var in "$@"; do
        run_module "$var"
    done
    exit 0
fi

# scripts live in <folder>/<type>_<name>.sh, sorted by folder then name
filtered=()
for m in "$ROOT_DIR"/*/*.sh; do
    [[ -f "$m" ]] && filtered+=("$m")
done

cols="$(tput cols 2>/dev/null || echo 120)"

while true; do
    echo
    n=1
    current_folder=""
    current_group=""
    items=()
    print_group() {
        printf '%s\n' "${items[@]}" | column -c "$cols"
        items=()
    }
    for m in "${filtered[@]}"; do
        name="$(basename "$m" .sh)"
        folder="$(basename "$(dirname "$m")")"
        group="${name%%_*}"
        [[ "$group" == "$name" ]] && group="other"
        if [[ "$folder" != "$current_folder" || "$group" != "$current_group" ]]; then
            [[ -n "$current_group" ]] && print_group
            if [[ "$folder" != "$current_folder" ]]; then
                echo
                echo "=== $folder ==="
                current_folder="$folder"
            fi
            echo
            echo "$group"
            echo "-------------------"
            current_group="$group"
        fi
        display="${name#*_}"
        [[ "$group" == "other" ]] && display="$name"
        display="${display//_/ }"
        items+=("$(printf "%2d) %s" "$n" "$display")")
        n=$((n+1))
    done
    print_group
    echo
    IFS= read -rn1 -p "Select a number, q/Esc to quit: " key || break
    if [[ "$key" == $'\e' ]]; then
        break
    fi
    if [[ -n "$key" ]]; then
        read -r rest
        choice="$key$rest"
    else
        choice=""
    fi
    case "$choice" in
        q|Q) break ;;
        ''|*[!0-9]*) echo "invalid selection" ;;
        *)
            idx=$((choice - 1))
            if (( idx >= 0 && idx < ${#filtered[@]} )); then
                mod="${filtered[$idx]}"
                if bash "$mod"; then
                    echo "done: ${mod#"$ROOT_DIR"/}"
                else
                    echo "failed: ${mod#"$ROOT_DIR"/}"
                fi
            else
                echo "invalid number"
            fi
            ;;
    esac
done