# Shared by the Linux/Proton installer and launcher.
GAME_NAME="Pillars of Eternity"
STEAM_APP_ID=291650

is_game_dir() {
    [ -f "$1/PillarsOfEternity_Data/Managed/Assembly-CSharp.dll" ] || return 1
    [ -f "$1/PillarsOfEternity.exe" ] || [ -f "$1/PillarsOfEternity" ]
}

plugin_files() {
    if [ -d "$1/BepInEx/plugins" ]; then
        find "$1/BepInEx/plugins" -iname PoECoop.dll \( -type f -o -type l \) -print
    fi
}

steam_libraries() {
    for steam in \
        "$HOME/.local/share/Steam" "$HOME/.steam/steam" "$HOME/.steam/root" \
        "$HOME/snap/steam/common/.local/share/Steam" \
        "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"
    do
        [ -d "$steam" ] || continue
        printf '%s\n' "$steam"
        for vdf in "$steam/steamapps/libraryfolders.vdf" "$steam/config/libraryfolders.vdf"; do
            [ -r "$vdf" ] || continue
            # Current library entries use "path". Older Steam used numbered keys.
            sed -nE 's/^[[:space:]]*"(path|[0-9]+)"[[:space:]]+"(\/[^"]*)".*/\2/p' "$vdf"
        done
    done
}

game_candidates() {
    printf '%s\n' "$PWD" "$script_dir" "$script_dir/.."
    steam_libraries | sort -u | while IFS= read -r library; do
        common="$library/steamapps/common"
        printf '%s\n' "$common/$GAME_NAME"
        manifest="$library/steamapps/appmanifest_$STEAM_APP_ID.acf"
        if [ -r "$manifest" ]; then
            # Accept a single directory name, never a path outside steamapps/common.
            folder=$(sed -nE 's/^[[:space:]]*"installdir"[[:space:]]+"([^/"]+)".*/\1/p' "$manifest" | head -n 1)
            case "$folder" in ''|.|..) continue ;; esac
            printf '%s\n' "$common/$folder"
        fi
    done
}

find_game_dir() {
    # Steam often has several symlinks to the same library.
    candidates=$(game_candidates | while IFS= read -r candidate; do
        is_game_dir "$candidate" || continue
        case "$platform" in
            windows) [ -f "$candidate/PillarsOfEternity.exe" ] || continue ;;
            linux) [ -f "$candidate/PillarsOfEternity" ] || continue ;;
        esac
        (CDPATH= cd "$candidate" && pwd -P)
    done | sort -u)

    # Prefer upgrading an existing copy over installing into another game folder.
    set --
    upgrading=0
    while IFS= read -r candidate; do
        [ -n "$candidate" ] || continue
        plugins=$(plugin_files "$candidate") || fail "could not inspect plugins in $candidate"
        if [ -n "$plugins" ]; then
            if [ "$upgrading" = 0 ]; then
                set --
                upgrading=1
            fi
        elif [ "$upgrading" = 1 ]; then
            continue
        fi
        set -- "$@" "$candidate"
    done <<EOF_PATHS
$candidates
EOF_PATHS
    case $# in
        0) fail "could not find $GAME_NAME; pass its directory as the first argument" ;;
        1) printf '%s\n' "$1" ;;
        *)
            printf 'Matching game folders:\n' >&2
            index=0
            for path do
                index=$((index + 1))
                printf '  %s. %s\n' "$index" "$path" >&2
            done
            [ -t 0 ] || fail "more than one copy found; pass the desired directory as the first argument"
            printf 'Select a folder number: ' >&2
            IFS= read -r choice || fail "no folder selected"
            index=0
            for path do
                index=$((index + 1))
                if [ "$choice" = "$index" ]; then
                    printf '%s\n' "$path"
                    return
                fi
            done
            fail "invalid folder number"
            ;;
    esac
}
