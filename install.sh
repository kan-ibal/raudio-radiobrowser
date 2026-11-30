#!/bin/bash
# ==============================================================================
# rAudio Radio Browser Addon Installer
# executed standalone via SSH on Raspberry Pi
# https://github.com/kan-ibal/raudio-radiobrowser
# ==============================================================================

set -e

DIR_APP="/srv/http/app"
DIR_BASH="/srv/http/bash"
DIR_DATA="/srv/http/data"
# Primary rAudio directory is /srv/http/data/webradio (singular)
DIR_WEBRADIO="$DIR_DATA/webradio"
DIR_RB_ROOT="$DIR_WEBRADIO/Radio Browser"
DIR_MPD_WEBRADIO="/mnt/MPD/Webradio/Radio Browser"
DIR_RADIOBROWSER_WEB="/srv/http/radiobrowser"
DIR_ADDONS="$DIR_DATA/addons"
DIR_SYSTEM="$DIR_DATA/system"
DIR_ASSETS_JS="/srv/http/assets/js"
DIR_ASSETS_CSS="/srv/http/assets/css"
UNINSTALL_BIN="/usr/local/bin/uninstall_radiobrowser.sh"

echo "==> [rAudio Addon] Starting Radio Browser Plugin Installation..."
echo "==> Target Architecture: Arch Linux ARM / Raspberry Pi"

echo "==> [1/7] Initializing /srv/http/data/webradio"
mkdir -p "$DIR_APP" "$DIR_BASH" "$DIR_WEBRADIO" "$DIR_RB_ROOT" \
         "$DIR_RADIOBROWSER_WEB" "$DIR_DATA/radiobrowser" "$DIR_ADDONS" "$DIR_SYSTEM" "$DIR_ASSETS_JS" "$DIR_ASSETS_CSS"
chmod 775 "$DIR_WEBRADIO" "$DIR_RB_ROOT" 2>/dev/null || true
chown http:http "$DIR_WEBRADIO" "$DIR_RB_ROOT" 2>/dev/null || true

# 2. Deploy native bash engine with Directory/data format
echo "==> [2/7] Installing native bash engine at $DIR_BASH/radiobrowser.sh..."
cat <<'ENGINE_EOF' > "$DIR_BASH/radiobrowser.sh"
#!/bin/bash
# ==============================================================================
# rAudio Radio Browser Bash Engine
# Target Path on rAudio: /srv/http/bash/radiobrowser.sh
# Provides native CLI and background utilities for rAudio (Arch Linux ARM / MPD / Redis)
# ==============================================================================

DIR_DATA="/srv/http/data"
# Primary rAudio directory is now /srv/http/data/webradio (singular)
DIR_WEBRADIO="$DIR_DATA/webradio"

# Dedicated Radio Browser folders inside rAudio Web Radio
DIR_RB_ROOT="$DIR_WEBRADIO/Radio Browser"
DIR_MPD_WEBRADIO="/mnt/MPD/Webradio/Radio Browser"
DIR_RADIOBROWSER_WEB="/srv/http/radiobrowser"

USER_AGENT="rAudio-RadioBrowser-Addon/1.0 (https://github.com/kan-ibal/raudio-radiobrowser)"
MIRRORS=(
    "https://de1.api.radio-browser.info"
    "https://nl1.api.radio-browser.info"
    "https://at1.api.radio-browser.info"
    "https://all.api.radio-browser.info"
)

# Helper: Pure bash URL-encoding to eliminate curl blank argument errors
urlencode() {
    local string="$1"
    local strlen=${#string}
    local encoded=""
    local pos c o
    for (( pos=0 ; pos<strlen ; pos++ )); do
        c=${string:$pos:1}
        case "$c" in
            [-_.~a-zA-Z0-9] ) o="${c}" ;;
            * )               printf -v o '%%%02X' "'$c" ;;
        esac
        encoded+="${o}"
    done
    echo "${encoded}"
}

# Helper: Query distributed Radio Browser mirrors with automated failover
query_rb() {
    local endpoint="$1"
    local params="$2"
    for mirror in "${MIRRORS[@]}"; do
        local url="${mirror}${endpoint}"
        [[ -n "$params" ]] && url="${url}?${params}"
        local resp
        resp=$(curl -s --max-time 6 -H "User-Agent: $USER_AGENT" -H "Accept: application/json" "$url" 2>/dev/null)
        if [[ $? -eq 0 && -n "$resp" && "$resp" != "[]" ]]; then
            echo "$resp"
            return 0
        fi
    done
    echo "[]"
    return 1
}

# 1. Search stations with name, tag/genre, and country code
cmd_search() {
    local name=""
    local tag=""
    local countrycode=""
    local codec=""
    local bitrate="0"
    local limit="25"

    # Support named flags (--name, --tag/--genre, --country/--countrycode, --codec, --bitrate, --limit)
    if [[ "$1" =~ ^-- ]]; then
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --name|-n)
                    name="$2"; shift 2 ;;
                --tag|--genre|-t|-g)
                    tag="$2"; shift 2 ;;
                --country|--countrycode|-c)
                    countrycode="$2"; shift 2 ;;
                --codec)
                    codec="$2"; shift 2 ;;
                --bitrate|-b)
                    bitrate="$2"; shift 2 ;;
                --limit|-l)
                    limit="$2"; shift 2 ;;
                *)
                    shift ;;
            esac
        done
    else
        # Support positional arguments:
        # $1: name
        # $2: tag / genre
        # $3: countrycode (or legacy codec if 3+ chars matching known audio codec)
        # $4: codec
        # $5: bitrate
        # $6: limit
        name="$1"
        tag="$2"
        local arg3="$3"
        local arg4="$4"
        local arg5="$5"
        local arg6="$6"

        local upper3="${arg3^^}"
        if [[ "$upper3" =~ ^(FLAC|MP3|AAC|OGG|OPUS|ALL)$ ]]; then
            # Legacy positional format: name tag codec bitrate limit
            codec="$arg3"
            bitrate="${arg4:-0}"
            limit="${arg5:-25}"
        else
            # New positional format: name tag/genre countrycode codec bitrate limit
            countrycode="$arg3"
            codec="$arg4"
            bitrate="${arg5:-0}"
            limit="${arg6:-25}"
        fi
    fi

    local query="hidebroken=true&order=votes&reverse=true&limit=${limit}"
    [[ -n "$name" ]] && query="${query}&name=$(urlencode "$name")"
    [[ -n "$tag" ]] && query="${query}&tag=$(urlencode "$tag")"
    [[ -n "$countrycode" ]] && query="${query}&countrycode=$(urlencode "$countrycode")"
    [[ -n "$codec" && "${codec^^}" != "ALL" ]] && query="${query}&codec=$(urlencode "$codec")"
    [[ "$bitrate" -gt 0 ]] && query="${query}&bitrateMin=${bitrate}"

    local empty_icon="data:image/svg+xml;utf8,%3Csvg xmlns=\x27http://www.w3.org/2000/svg\x27 width=\x2744\x27 height=\x2744\x27 viewBox=\x270 0 24 24\x27%3E%3C/svg%3E"
    local raw_res
    raw_res=$(query_rb "/json/stations/search" "$query")

    # In case of station with no icon and receiving "data:image/svg+xml,<svg xmlns=", an empty icon is displayed
    echo "$raw_res" | sed -E "s|\"favicon\":\"\"|\"favicon\":\"$empty_icon\"|g; s|\"favicon\":null|\"favicon\":\"$empty_icon\"|g; s|\"favicon\":\"data:image/svg\+xml,<svg[^\"]*\"|\"favicon\":\"$empty_icon\"|g"
}

# 2. Resolve stream URL and play via MPD
cmd_play() {
    local target="$1"
    local resolved_url="$target"

    # Check if target is a UUID
    if [[ "$target" =~ ^[0-9a-fA-F-]{36}$ ]]; then
        local res
        res=$(query_rb "/json/url/$target")
        resolved_url=$(echo "$res" | grep -o '"url":"[^"]*' | cut -d'"' -f4)
        [[ -z "$resolved_url" ]] && resolved_url="$target"
    fi

    # Add to MPD queue using mpc
    if command -v mpc &>/dev/null; then
        mpc add "$resolved_url"
        local pos
        pos=$(mpc playlist | wc -l)
        mpc play "$pos"
        # Notify rAudio MPD / Redis state
        command -v redis-cli &>/dev/null && redis-cli publish notify '{"title":"Radio Browser","text":"Streaming started"}' &>/dev/null
        echo "{\"success\":true,\"url\":\"$resolved_url\",\"position\":$pos}"
    else
        echo "{\"success\":false,\"error\":\"mpc not found on system\"}"
    fi
}

# 3. Save to rAudio native WebRadio library using new format: <Directory>/data
cmd_save() {
    local name="$1"
    local url="$2"
    local icon="$3"
    local subfolder="$4"
    local target_dir="$5"

    [[ -z "$name" || -z "$url" ]] && { echo '{"success":false,"error":"Missing name or url"}'; return 1; }

    local target_parent="$DIR_RB_ROOT"
    if [[ -n "$target_dir" && "$target_dir" == /srv/http/data/webradio* && "$target_dir" != *".."* ]]; then
        target_parent="${target_dir%/}"
    elif [[ -n "$subfolder" && "$subfolder" != "." ]]; then
        local clean_sub
        clean_sub=$(echo "$subfolder" | tr -d '\\:*?"<>|\r\n' | sed 's|\.\.||g; s|^/*||; s|/*$||')
        [[ -n "$clean_sub" ]] && target_parent="$DIR_RB_ROOT/$clean_sub"
    fi

    if ! mkdir -p "$DIR_WEBRADIO" "$DIR_RB_ROOT" "$target_parent" 2>/dev/null; then
        echo "{\"success\":false,\"error\":\"Cannot create directory $target_parent (permission denied)\"}"
        return 1
    fi
    chmod 775 "$DIR_WEBRADIO" "$DIR_RB_ROOT" "$target_parent" 2>/dev/null || true

    # Clean station folder name
    local clean_name
    clean_name=$(echo "$name" | tr -d '/\\:*?"<>|\r\n' | sed 's/[[:space:]]\+/ /g' | sed 's/^ //;s/ $//')
    [[ -z "$clean_name" ]] && clean_name="Station_$(date +%s)"

    # NEW FORMAT: Station is a Directory, with a 'data' file containing the stream hyperlink
    local station_dir="$target_parent/$clean_name"
    if ! mkdir -p "$station_dir" 2>/dev/null; then
        echo "{\"success\":false,\"error\":\"Cannot create station directory $station_dir\"}"
        return 1
    fi

    # Write stream hyperlink into data file and verify write
    if ! printf "%s\n" "$url" > "$station_dir/data" 2>/dev/null || [[ ! -s "$station_dir/data" ]]; then
        echo "{\"success\":false,\"error\":\"Cannot write $station_dir/data\"}"
        return 1
    fi
    chmod 664 "$station_dir/data" 2>/dev/null || true

    local regex_b64='^data:image/svg\+xml;base64,(.+)'
    if [[ -n "$icon" && "$icon" =~ ^https?:// ]]; then
        if ! curl -fsSL --max-time 6 "$icon" -o "$station_dir/coverart.jpg" 2>/dev/null; then
            rm -f "$station_dir/coverart.jpg" 2>/dev/null || true
        fi
        if [[ -s "$station_dir/coverart.jpg" ]]; then
            chmod 664 "$station_dir/coverart.jpg" 2>/dev/null || true
            cp -f "$station_dir/coverart.jpg" "$station_dir/cover.jpg" 2>/dev/null || true
            cp -f "$station_dir/coverart.jpg" "$station_dir/thumb.jpg" 2>/dev/null || true
        fi
    elif [[ -n "$icon" && "$icon" =~ $regex_b64 ]]; then
        local b64_data="${BASH_REMATCH[1]}"
        echo "$b64_data" | base64 -d > "$station_dir/coverart.svg" 2>/dev/null || true
        if [[ -s "$station_dir/coverart.svg" ]]; then
            chmod 664 "$station_dir/coverart.svg" 2>/dev/null || true
            cp -f "$station_dir/coverart.svg" "$station_dir/cover.svg" 2>/dev/null || true
            cp -f "$station_dir/coverart.svg" "$station_dir/thumb.svg" 2>/dev/null || true
        fi
    fi

    # In case of station with no icon and receiving "data:image/svg+xml,<svg xmlns=", create empty icon
    if [[ ! -s "$station_dir/coverart.jpg" && ! -s "$station_dir/coverart.svg" ]]; then
        printf '<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" viewBox="0 0 24 24"></svg>\n' > "$station_dir/coverart.svg"
        chmod 664 "$station_dir/coverart.svg" 2>/dev/null || true
        cp -f "$station_dir/coverart.svg" "$station_dir/cover.svg" 2>/dev/null || true
        cp -f "$station_dir/coverart.svg" "$station_dir/thumb.svg" 2>/dev/null || true
        if [[ -f "/srv/http/assets/img/coverart.svg" ]]; then
            cp -f "/srv/http/assets/img/coverart.svg" "$station_dir/coverart.svg" 2>/dev/null || true
            cp -f "/srv/http/assets/img/coverart.svg" "$station_dir/thumb.svg" 2>/dev/null || true
        fi
    fi

    # MPD M3U playlist file if /mnt/MPD/Webradio exists
    if [[ -d "/mnt/MPD/Webradio" ]]; then
        local mpd_target="$DIR_MPD_WEBRADIO"
        [[ -n "$subfolder" && "$subfolder" != "." ]] && mpd_target="$DIR_MPD_WEBRADIO/$subfolder"
        mkdir -p "$mpd_target" 2>/dev/null || true
        cat <<M3U_EOF > "$mpd_target/$clean_name.m3u" 2>/dev/null || true
#EXTM3U
#EXTINF:-1,$clean_name
$url
M3U_EOF
        chmod 664 "$mpd_target/$clean_name.m3u" 2>/dev/null || true
        chown http:http "$mpd_target/$clean_name.m3u" 2>/dev/null || true
    fi

    chmod 775 "$station_dir" 2>/dev/null || true
    chown -R http:http "$target_parent" 2>/dev/null || chown -R http:http "$station_dir" 2>/dev/null || true

    # Trigger native rAudio webradioCount() + radiolist WebSocket push (with Redis/MPC fallbacks)
    if [[ -f "/srv/http/bash/common.sh" && -f "/srv/http/bash/cmd-function.sh" ]]; then
        (
            . /srv/http/bash/common.sh
            . /srv/http/bash/cmd-function.sh
            webradioCount
        ) &>/dev/null || true
    fi
    command -v redis-cli &>/dev/null && redis-cli publish webradio reload &>/dev/null || true
    command -v mpc &>/dev/null && mpc update Webradio &>/dev/null || true

    local esc_name esc_path esc_dir
    esc_name=${clean_name//\"/\\\"}
    esc_path="${station_dir//\"/\\\"}/data"
    esc_dir=${station_dir//\"/\\\"}
    echo "{\"success\":true,\"saved\":\"$esc_name\",\"path\":\"$esc_path\",\"dir\":\"$esc_dir\"}"
}

# 4. Probe ICY headers for high-fidelity specs
cmd_metadata() {
    local url="$1"
    [[ -z "$url" ]] && { echo '{"error":"Missing URL"}'; return 1; }

    local headers
    headers=$(curl -sI -m 5 -H "Icy-MetaData: 1" -H "User-Agent: rAudio-ICY-Prober/1.0" "$url" 2>/dev/null)
    local icy_name icy_br icy_genre content_type
    icy_name=$(echo "$headers" | grep -i '^icy-name:' | cut -d: -f2- | tr -d '\r\n' | xargs)
    icy_br=$(echo "$headers" | grep -i '^icy-br:' | cut -d: -f2- | tr -d '\r\n' | xargs)
    icy_genre=$(echo "$headers" | grep -i '^icy-genre:' | cut -d: -f2- | tr -d '\r\n' | xargs)
    content_type=$(echo "$headers" | grep -i '^content-type:' | cut -d: -f2- | tr -d '\r\n' | xargs)

    cat <<EOF
{
  "url": "$url",
  "icyName": "$icy_name",
  "bitrate": "${icy_br:-320}",
  "genre": "$icy_genre",
  "contentType": "${content_type:-audio/mpeg}"
}
EOF
}

# 5. Move all webradio images to the station directory with data file
cmd_move_images() {
    echo "==> Moving all webradio images to their station folder containing 'data'..."
    local count=0
    local dirs_checked=0

    # 1. Iterate over every station directory containing a 'data' file
    while IFS= read -r -d '' data_file; do
        [[ ! -f "$data_file" ]] && continue
        local station_dir
        station_dir=$(dirname "$data_file")
        local station_name
        station_name=$(basename "$station_dir")
        dirs_checked=$((dirs_checked + 1))

        # Check if station already has coverart.jpg
        if [[ ! -s "$station_dir/coverart.jpg" ]]; then
            # Search candidate locations in /srv/http/data/webradio/img/ or /srv/http/data/webradios/img/
            local found_img=""
            local candidates=(
                "$DIR_WEBRADIO/img/$station_name.jpg"
                "$DIR_WEBRADIO/img/$station_name.png"
                "$DIR_WEBRADIO/img/$station_name.jpeg"
                "$DIR_DATA/webradios/img/$station_name.jpg"
                "$DIR_DATA/webradios/img/$station_name.png"
                "$DIR_DATA/webradios/img/$station_name.jpeg"
            )
            for cand in "${candidates[@]}"; do
                if [[ -s "$cand" ]]; then
                    found_img="$cand"
                    break
                fi
            done

            # If not found by exact name, try case-insensitive or pipe-encoded match from data content
            if [[ -z "$found_img" && -d "$DIR_WEBRADIO/img" ]]; then
                local stream_url
                stream_url=$(head -n 1 "$data_file" 2>/dev/null | tr -d '\r\n')
                if [[ -n "$stream_url" ]]; then
                    local pipe_encoded="${stream_url//\//|}"
                    if [[ -s "$DIR_WEBRADIO/img/$pipe_encoded.jpg" ]]; then
                        found_img="$DIR_WEBRADIO/img/$pipe_encoded.jpg"
                    fi
                fi
            fi

            # Move image into station folder
            if [[ -n "$found_img" && -f "$found_img" ]]; then
                mv -f "$found_img" "$station_dir/coverart.jpg" 2>/dev/null || true
                cp -f "$station_dir/coverart.jpg" "$station_dir/cover.jpg" 2>/dev/null || true
                chmod 664 "$station_dir/coverart.jpg" "$station_dir/cover.jpg" 2>/dev/null || true
                chown http:http "$station_dir/coverart.jpg" "$station_dir/cover.jpg" 2>/dev/null || true
                echo "    [Moved] '$found_img' -> $station_dir/coverart.jpg"
                count=$((count + 1))
            fi
        else
            # Ensure proper permissions and cover.jpg copy
            chmod 664 "$station_dir/coverart.jpg" 2>/dev/null || true
            [[ ! -f "$station_dir/cover.jpg" ]] && cp -f "$station_dir/coverart.jpg" "$station_dir/cover.jpg" 2>/dev/null || true
            chmod 664 "$station_dir/cover.jpg" 2>/dev/null || true
            chown http:http "$station_dir/coverart.jpg" "$station_dir/cover.jpg" 2>/dev/null || true
        fi
    done < <(find "$DIR_WEBRADIO" -maxdepth 5 -type f -name "data" -print0 2>/dev/null)

    # 2. Check remaining orphaned files in $DIR_WEBRADIO/img
    if [[ -d "$DIR_WEBRADIO/img" ]]; then
        while IFS= read -r -d '' orphan_img; do
            [[ ! -f "$orphan_img" ]] && continue
            local base_file
            base_file=$(basename "$orphan_img")
            local st_name="${base_file%.*}"
            local plain_name="${st_name//|/_}"

            local match_dir
            match_dir=$(find "$DIR_WEBRADIO" -maxdepth 4 -type d -iname "$st_name" | head -n 1)
            [[ -z "$match_dir" ]] && match_dir=$(find "$DIR_WEBRADIO" -maxdepth 4 -type d -iname "$plain_name" | head -n 1)

            if [[ -n "$match_dir" && -d "$match_dir" ]]; then
                mv -f "$orphan_img" "$match_dir/coverart.jpg" 2>/dev/null || true
                cp -f "$match_dir/coverart.jpg" "$match_dir/cover.jpg" 2>/dev/null || true
                chmod 664 "$match_dir/coverart.jpg" "$match_dir/cover.jpg" 2>/dev/null || true
                chown http:http "$match_dir/coverart.jpg" "$match_dir/cover.jpg" 2>/dev/null || true
                echo "    [Orphan Moved] '$base_file' -> $match_dir/coverart.jpg"
                count=$((count + 1))
            fi
        done < <(find "$DIR_WEBRADIO/img" -maxdepth 1 -type f \( -name "*.jpg" -o -name "*.png" -o -name "*.jpeg" \) -print0 2>/dev/null)

        # Remove img directory if empty
        rmdir "$DIR_WEBRADIO/img" 2>/dev/null || true
    fi

    # Trigger rAudio database refresh
    if [[ -f "/srv/http/bash/common.sh" && -f "/srv/http/bash/cmd-function.sh" ]]; then
        (
            . /srv/http/bash/common.sh
            . /srv/http/bash/cmd-function.sh
            webradioCount
        ) &>/dev/null || true
    fi
    command -v redis-cli &>/dev/null && redis-cli publish webradio reload &>/dev/null || true
    command -v mpc &>/dev/null && mpc update Webradio &>/dev/null || true

    echo "==> Successfully moved $count images to station folders with data file."
    echo "{\"success\":true,\"moved\":$count,\"checkedDirs\":$dirs_checked}"
}

# 6. Fix rAudio upstream PHP 8 Warning: Undefined variable $MODE in /srv/http/library.php on line 484
# IMPORTANT: Radio folder <li class="dir"> MUST have data-mode="" (empty), NOT "webradio".
# rAudio assets/js/main.js checks: `l_moderadio = l_mode.endsWith('radio') // radio .dir has no mode`.
# If data-mode="webradio" is set on .dir, clicking the folder opens #menu-wrdir instead of entering it!
cmd_fix_library_php() {
    local target="/srv/http/library.php"
    if [[ ! -f "$target" ]]; then
        echo "==> Note: $target not present on host (simulation or remote container environment)."
        return 0
    fi

    echo "==> Inspecting $target for undefined variable \$MODE and folder data-mode..."
    [[ ! -f "${target}.bak" ]] && cp -f "$target" "${target}.bak" 2>/dev/null || true

    local patched=0

    # 1. Revert any previous addon patch inside htmlList() back to upstream data-mode="'.$MODE.'"
    if grep -q 'data-mode="\x27\.( \$MODE ?? \$GMODE' "$target" || grep -q 'data-mode=".*\$GMODE' "$target"; then
        sed -i '/function htmlList()/,/function htmlRadio()/ s/data-mode="\x27\.( \$MODE ?? \$GMODE ?? "[^"]*" )\.\x27"/data-mode="\x27.\$MODE.\x27"/g' "$target"
        patched=1
    fi

    # 2. Inside htmlRadio(), remove any injected $MODE = "webradio" and ensure <li class="dir"> has data-mode=""
    if grep -q "function htmlRadio()" "$target"; then
        if grep -A 25 "function htmlRadio()" "$target" | grep -qE 'MODE|<li class="dir" data-mode="[^"]'; then
            sed -i '/function htmlRadio()/,/function htmlTrack()/ {
                s/, \$MODE, \$GMODE;/;/
                /\$MODE = \$MODE ?? \$GMODE/d
                /<li class="dir"/ s/data-mode=".*" \x27\.\$dataindex/data-mode="" \x27.\$dataindex/
            }' "$target"
            echo "    [Fixed] Set <li class=\"dir\" data-mode=\"\"> in htmlRadio() in $target"
            patched=1
        fi
    fi

    if [[ $patched -eq 1 ]]; then
        chmod 644 "$target" 2>/dev/null || true
        chown http:http "$target" 2>/dev/null || true
        echo "==> Successfully patched $target (fixed \$MODE warning & preserved folder navigation)."
    else
        echo "==> $target already patched or no match needed."
    fi

    # Also ensure the standalone web portal directory index and shortcut.js search guard are configured
    cmd_fix_web_portal
    cmd_fix_shortcut_js
}

# 6b. Disable Backspace / global library shortcuts in /srv/http/assets/js/shortcut.js when focus is in Radio Browser search fields
cmd_fix_shortcut_js() {
    local target="/srv/http/assets/js/shortcut.js"
    if [[ ! -f "$target" ]]; then
        echo "==> Note: $target not present on host (simulation or remote container environment)."
        return 0
    fi

    [[ ! -f "${target}.rb.bak" ]] && cp -f "$target" "${target}.rb.bak" 2>/dev/null || true

    local has_guard
    has_guard=$(grep -c "#radiobrowser-search-bar" "$target" 2>/dev/null || true)

    awk -v has_guard="$has_guard" '
    {
        if ($0 ~ /if[[:space:]]*\([[:space:]]*V\.playback[[:space:]]*\|\|[[:space:]]*\$search\.length[[:space:]]*\)[[:space:]]*return/) {
            print "\t\tif ( V.playback || $search.length || $( e.target ).closest( \x27#radiobrowser-search-bar, #rb-quick-results-modal, input, textarea\x27 ).length ) return"
            changed = 1
            next
        }
        print $0
        if (has_guard == 0 && !guard_added && $0 ~ /if[[:space:]]*\([[:space:]]*V\.local[[:space:]]*\|\|[[:space:]]*I\.active[[:space:]]*\|\|[[:space:]]*V\.color[[:space:]]*\)[[:space:]]*return/) {
            print "\tif ( $( e.target ).closest( \x27#radiobrowser-search-bar, #rb-quick-results-modal\x27 ).length ) return"
            guard_added = 1
            changed = 1
        }
    }' "$target" > "${target}.rb.tmp" && cat "${target}.rb.tmp" > "$target" && rm -f "${target}.rb.tmp"

    chmod 644 "$target" 2>/dev/null || true
    chown http:http "$target" 2>/dev/null || true
    echo "==> Ensured $target preserves Backspace & typing inside Radio Browser search fields."
}

# 7. Ensure standalone portal directory index exists (solves Nginx 403 directory index forbidden)
cmd_fix_web_portal() {
    local web_dir="$DIR_RADIOBROWSER_WEB"
    mkdir -p "$web_dir"

    # Deploy index.html if missing
    if [[ ! -s "$web_dir/index.html" ]]; then
        if [[ -f "/addon/index.html" ]]; then
            cp -f "/addon/index.html" "$web_dir/index.html" 2>/dev/null || true
        elif [[ -f "$(dirname "$0")/../addon/index.html" ]]; then
            cp -f "$(dirname "$0")/../addon/index.html" "$web_dir/index.html" 2>/dev/null || true
        fi
    fi

    # Always deploy index.php so Nginx 'index index.php index.html' never throws 403 Forbidden
    if [[ ! -s "$web_dir/index.php" ]]; then
        cat <<'PORTAL_PHP' > "$web_dir/index.php"
<?php
/**
 * rAudio Radio Browser Standalone Portal Entry Point
 * Solves Nginx "directory index of /srv/http/radiobrowser/ is forbidden"
 * Handles /radiobrowser/ and /radiobrowser/?q=...
 */
header('Content-Type: text/html; charset=utf-8');
$htmlFile = __DIR__ . '/index.html';
if (file_exists($htmlFile)) {
    readfile($htmlFile);
    exit;
}
$q = isset($_GET['q']) ? htmlspecialchars($_GET['q'], ENT_QUOTES, 'UTF-8') : '';
?>
<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8"><title>Radio Browser</title></head>
<body style="background:#0c0a09;color:#fff;font-family:sans-serif;padding:30px;text-align:center;">
    <h2>📻 rAudio Radio Browser</h2>
    <p>Portal is active. <a href="/app/radiobrowser.php?action=search<?= $q ? '&name=' . urlencode($q) : '' ?>" style="color:#f59e0b;">Search API</a></p>
    <p><a href="/" style="color:#a8a29e;">← Return to rAudio</a></p>
</body>
</html>
PORTAL_PHP
    fi

    chmod 755 "$web_dir" 2>/dev/null || true
    chmod 644 "$web_dir"/* 2>/dev/null || true
    chown -R http:http "$web_dir" 2>/dev/null || true

    mkdir -p /srv/http/assets/css
    if [[ ! -s "/srv/http/assets/css/radiobrowser.css" ]]; then
        if [[ -f "/addon/radiobrowser.css" ]]; then
            cp -f "/addon/radiobrowser.css" "/srv/http/assets/css/radiobrowser.css" 2>/dev/null || true
        elif [[ -f "$(dirname "$0")/../addon/radiobrowser.css" ]]; then
            cp -f "$(dirname "$0")/../addon/radiobrowser.css" "/srv/http/assets/css/radiobrowser.css" 2>/dev/null || true
        fi
        chmod 644 /srv/http/assets/css/radiobrowser.css 2>/dev/null || true
        chown http:http /srv/http/assets/css/radiobrowser.css 2>/dev/null || true
    fi
    echo "==> Ensured $web_dir has index.php & index.html with http:http permissions."
}

# 8. Pre-seed Hi-Fi reference stations in the new Directory/data format
cmd_presets() {
    cmd_fix_library_php
    cmd_fix_web_portal

    echo "==> Creating rAudio Radio Browser library hierarchy in $DIR_RB_ROOT..."
    mkdir -p "$DIR_RB_ROOT/Lounge & Ambient"

    if [[ -d "/mnt/MPD/Webradio" ]]; then
        mkdir -p "$DIR_MPD_WEBRADIO/Lounge & Ambient" 2>/dev/null || true
    fi

    echo "==> Seeding curated Hi-Fi stations in <Directory>/data format with coverart.jpg..."
    cmd_save "SomaFM Groove Salad" "https://ice2.somafm.com/groovesalad-256-mp3" "https://somafm.com/img3/groovesalad-120.png" "Lounge & Ambient"
    cmd_save "SomaFM Drone Zone" "https://ice2.somafm.com/dronezone-256-mp3" "https://somafm.com/img3/dronezone-120.png" "Lounge & Ambient"

    chmod -R 775 "$DIR_RB_ROOT" 2>/dev/null || true
    chown -R http:http "$DIR_RB_ROOT" 2>/dev/null || true

    # Trigger native rAudio webradioCount + Redis/MPC notify
    if [[ -f "/srv/http/bash/common.sh" && -f "/srv/http/bash/cmd-function.sh" ]]; then
        (
            . /srv/http/bash/common.sh
            . /srv/http/bash/cmd-function.sh
            webradioCount
        ) &>/dev/null || true
    fi
    command -v redis-cli &>/dev/null && redis-cli publish webradio reload &>/dev/null || true
    command -v redis-cli &>/dev/null && redis-cli publish notify '{"title":"Radio Browser","text":"Web Radio stations updated in <Directory>/data format"}' &>/dev/null || true
    command -v mpc &>/dev/null && mpc update Webradio &>/dev/null || true

    echo "==> Curated stations seeded into $DIR_RB_ROOT in Directory/data format"
}

case "$1" in
    search)       shift; cmd_search "$@" ;;
    play)         cmd_play "$2" ;;
    save)         cmd_save "$2" "$3" "$4" "$5" "$6" ;;
    move-images)  cmd_move_images ;;
    convert)      cmd_move_images ;;
    fix-php)      cmd_fix_library_php ;;
    fix-web)      cmd_fix_web_portal ;;
    fix-shortcut) cmd_fix_shortcut_js ;;
    metadata)     cmd_metadata "$2" ;;
    presets)      cmd_presets ;;
    *)
        echo "rAudio Radio Browser Bash Engine"
        echo "Usage: $0 search [name] [tag/genre] [countrycode] [codec] [bitrate] [limit]"
        echo "       $0 search --name '...' --genre '...' --country '...'"
        echo "       $0 {play|save|move-images|convert|fix-php|fix-web|fix-shortcut|metadata|presets} [args...]"
        exit 1
        ;;
esac
ENGINE_EOF

chmod 755 "$DIR_BASH/radiobrowser.sh"
chown http:http "$DIR_BASH/radiobrowser.sh" 2>/dev/null || true

# patch undefined $MODE in library.php and guard shortcut.js Backspace in addon inputs
bash "$DIR_BASH/radiobrowser.sh" fix-php 2>/dev/null || true
bash "$DIR_BASH/radiobrowser.sh" fix-shortcut 2>/dev/null || true

# 3. Deploy Web API and Standalone Portal
echo "==> [3/7] Installing Web API & standalone UI at $DIR_APP/radiobrowser.php..."
cat <<'PHP_EOF' > "$DIR_APP/radiobrowser.php"
<?php
/**
 * rAudio Radio Browser PHP Web API & UI Bridge
 * Target Path on rAudio: /srv/http/app/radiobrowser.php
 * Handles search queries, MPD playback, and saving stations in <Directory>/data format
 */

@setlocale(LC_CTYPE, 'C.UTF-8', 'en_US.UTF-8', 'en_US.utf8', '');

$jsonBody = [];
if (isset($_SERVER['CONTENT_TYPE']) && stripos($_SERVER['CONTENT_TYPE'], 'application/json') !== false) {
    $rawInput = file_get_contents('php://input');
    if ($rawInput) {
        $decoded = json_decode($rawInput, true);
        if (is_array($decoded)) {
            $jsonBody = $decoded;
        }
    }
}

$action = $_GET['action'] ?? $_POST['action'] ?? $jsonBody['action'] ?? '';
$USER_AGENT = 'rAudio-RadioBrowser/1.0 ( https://github.com/kan-ibal/raudio-radiobrowser)';

// If accessed with no action or ?ui=1, serve standalone UI
if (empty($action) || $action === 'ui' || isset($_GET['ui'])) {
    if (file_exists('/srv/http/radiobrowser/index.html')) {
        header('Content-Type: text/html; charset=utf-8');
        include '/srv/http/radiobrowser/index.html';
        exit;
    }
}

header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Accept');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit;
}

function run_rb_bash($args) {
    $script = '/srv/http/bash/radiobrowser.sh';
    if (!file_exists($script)) {
        return ['status' => 127, 'output' => 'Missing ' . $script, 'json' => null];
    }

    $prefix = '';
    $sudoBin = file_exists('/bin/sudo') ? '/bin/sudo' : (file_exists('/usr/bin/sudo') ? '/usr/bin/sudo' : '');
    if ($sudoBin !== '' && is_executable($sudoBin)) {
        $sudoOut = [];
        $sudoStatus = 1;
        exec($sudoBin . ' -n true 2>/dev/null', $sudoOut, $sudoStatus);
        if ($sudoStatus === 0) {
            $prefix = $sudoBin . ' -n ';
        }
    }

    $escapedArgs = array_map('escapeshellarg', $args);
    $cmd = $prefix . escapeshellarg($script) . ' ' . implode(' ', $escapedArgs) . ' 2>&1';
    $out = [];
    $st = 1;
    exec($cmd, $out, $st);

    $rawOutput = trim(implode("\n", $out));
    $parsed = null;
    for ($i = count($out) - 1; $i >= 0; $i--) {
        $line = trim($out[$i]);
        if ($line !== '' && ($line[0] === '{' || $line[0] === '[')) {
            $candidate = json_decode($line, true);
            if (is_array($candidate)) {
                $parsed = $candidate;
                break;
            }
        }
    }

    return ['status' => $st, 'output' => $rawOutput, 'json' => $parsed];
}

function fetch_rb($endpoint, $params = []) {
    global $USER_AGENT;
    $mirrors = [
        'https://de1.api.radio-browser.info',
        'https://nl1.api.radio-browser.info',
        'https://at1.api.radio-browser.info',
        'https://all.api.radio-browser.info'
    ];
    $query = !empty($params) ? '?' . http_build_query($params) : '';
    foreach ($mirrors as $mirror) {
        $ch = curl_init($mirror . $endpoint . $query);
        curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
        curl_setopt($ch, CURLOPT_TIMEOUT, 6);
        curl_setopt($ch, CURLOPT_USERAGENT, $USER_AGENT);
        curl_setopt($ch, CURLOPT_SSL_VERIFYPEER, false);
        $res = curl_exec($ch);
        $code = curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        if ($code === 200 && $res) {
            return json_decode($res, true);
        }
    }
    return null;
}

function normalize_station_icon($icon) {
    static $empty_icon = "data:image/svg+xml;utf8,%3Csvg xmlns='http://www.w3.org/2000/svg' width='44' height='44' viewBox='0 0 24 24'%3E%3C/svg%3E";
    if (empty($icon) || !is_string($icon)) {
        return $empty_icon;
    }
    $trimmed = trim($icon);
    // In case of station with no icon and receiving "data:image/svg+xml,<svg xmlns=" or invalid/truncated SVG
    if ($trimmed === '' || 
        strpos($trimmed, 'data:image/svg+xml,<svg xmlns=') === 0 || 
        strpos($trimmed, 'data:image/svg+xml,<svg') === 0 ||
        $trimmed === 'data:image/svg+xml,<svg xmlns=') {
        return $empty_icon;
    }
    return $trimmed;
}

switch ($action) {
    case 'search':
        $req = array_merge($_GET, $_POST, $jsonBody);
        $params = [];

        // 1. Station Name
        if (!empty($req['name'])) {
            $params['name'] = trim($req['name']);
        }

        // 2. Tag / Genre search field (supports 'tag', 'genre', 'tags')
        $tag = trim($req['tag'] ?? $req['genre'] ?? $req['tags'] ?? '');
        if (!empty($tag)) {
            $params['tag'] = $tag;
        }

        // 3. Country Code search field (supports 'countrycode', 'country_code', 'country')
        $cc = trim($req['countrycode'] ?? $req['country_code'] ?? '');
        if (empty($cc) && !empty($req['country'])) {
            $c = trim($req['country']);
            if (strlen($c) === 2) {
                $cc = strtoupper($c);
            } else {
                $params['country'] = $c;
            }
        }
        if (!empty($cc)) {
            $params['countrycode'] = strtoupper($cc);
        }

        // 4. Codec filter
        if (!empty($req['codec']) && strtoupper($req['codec']) !== 'ALL') {
            $params['codec'] = trim($req['codec']);
        }

        // 5. Bitrate filter
        $bitrate = (int)($req['bitrate'] ?? $req['bitrateMin'] ?? 0);
        if ($bitrate > 0) {
            $params['bitrateMin'] = $bitrate;
        }

        // 6. Ordering & Pagination
        $params['order'] = !empty($req['order']) ? trim($req['order']) : 'votes';
        $params['reverse'] = isset($req['reverse']) ? trim($req['reverse']) : 'true';
        $params['hidebroken'] = isset($req['hidebroken']) ? trim($req['hidebroken']) : 'true';
        $params['limit'] = !empty($req['limit']) ? (int)$req['limit'] : 30;

        $res = fetch_rb('/json/stations/search', $params);
        if (is_array($res)) {
            foreach ($res as &$st) {
                $st['favicon'] = normalize_station_icon($st['favicon'] ?? '');
            }
            unset($st);
        }
        echo json_encode($res ?: []);
        break;

    case 'play':
        $uuid = $_POST['uuid'] ?? $_GET['uuid'] ?? $jsonBody['uuid'] ?? '';
        $url = $_POST['url'] ?? $_GET['url'] ?? $jsonBody['url'] ?? '';
        if ($uuid && !$url) {
            $resolved = fetch_rb('/json/url/' . urlencode($uuid));
            if (!empty($resolved['url'])) {
                $url = $resolved['url'];
            }
        }
        if (!$url) {
            echo json_encode(['success' => false, 'error' => 'Could not resolve stream URL']);
            exit;
        }
        $run = run_rb_bash(['play', $url]);
        $ok = ($run['status'] === 0) && (!is_array($run['json']) || !isset($run['json']['success']) || $run['json']['success'] === true);
        echo json_encode([
            'success' => $ok,
            'url' => $url,
            'error' => $ok ? null : ($run['json']['error'] ?? $run['output']),
            'output' => $run['output']
        ]);
        break;

    case 'save_webradio':
        $name = trim($_POST['name'] ?? $_GET['name'] ?? $jsonBody['name'] ?? 'Radio Station');
        $url = trim($_POST['url'] ?? $_GET['url'] ?? $jsonBody['url'] ?? '');
        $icon = normalize_station_icon($_POST['icon'] ?? $_GET['icon'] ?? $jsonBody['icon'] ?? '');
        $subfolder = trim($_POST['subfolder'] ?? $_GET['subfolder'] ?? $jsonBody['subfolder'] ?? '');
        $targetDir = trim($_POST['target_dir'] ?? $_GET['target_dir'] ?? $jsonBody['target_dir'] ?? '');

        if (!$name || !$url) {
            echo json_encode(['success' => false, 'error' => 'Missing station name or URL']);
            exit;
        }

        $run = run_rb_bash(['save', $name, $url, $icon, $subfolder, $targetDir]);
        $json = $run['json'];
        $ok = ($run['status'] === 0) && is_array($json) && !empty($json['success']);

        echo json_encode([
            'success' => $ok,
            'saved' => is_array($json) ? ($json['saved'] ?? $name) : $name,
            'path' => is_array($json) ? ($json['path'] ?? null) : null,
            'dir' => is_array($json) ? ($json['dir'] ?? null) : null,
            'error' => $ok ? null : (is_array($json) && !empty($json['error']) ? $json['error'] : ($run['output'] ?: 'Failed to save station')),
            'output' => $run['output']
        ]);
        break;

    case 'convert':
        $run = run_rb_bash(['convert']);
        echo json_encode(['success' => $run['status'] === 0, 'output' => $run['output']]);
        break;

    case 'presets':
        $run = run_rb_bash(['presets']);
        echo json_encode(['success' => $run['status'] === 0, 'output' => $run['output']]);
        break;

    default:
        echo json_encode(['error' => 'Unknown action', 'available' => ['search', 'play', 'save_webradio', 'convert', 'presets', 'ui']]);
        break;
}
PHP_EOF

chmod 755 "$DIR_APP/radiobrowser.php"
chown http:http "$DIR_APP/radiobrowser.php" 2>/dev/null || true

# Deploy Standalone WebUI Portal at /srv/http/radiobrowser/ (index.html & index.php)
# Prevents Nginx 403: directory index of /srv/http/radiobrowser/ is forbidden
echo "==> [3/7] Deploying Standalone Portal at $DIR_RADIOBROWSER_WEB (index.html & index.php)..."
mkdir -p "$DIR_RADIOBROWSER_WEB"

cat <<'WEBUI_EOF' > "$DIR_RADIOBROWSER_WEB/index.html"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>rAudio Radio Browser · Hi-Fi Station Manager</title>
    <script>
        (function () {
            var prefix = window.location.pathname.indexOf('/raudio/') === 0 ? '/raudio' : '';
            var link = document.createElement('link');
            link.id = 'rb-stylesheet';
            link.rel = 'stylesheet';
            link.href = prefix + '/assets/css/radiobrowser.css?v=1.0.2';
            document.head.appendChild(link);
            try {
                var saved = localStorage.getItem('rb_ui_theme');
                if (saved === 'raudio' || saved === 'amber') {
                    document.documentElement.setAttribute('data-rb-theme', saved);
                }
            } catch (e) {}
        })();
    </script>
</head>
<body class="rb-portal">
    <div class="container">
        <header>
            <div class="header-title">
                <h1>Radio-Browser.info · rAudio</h1>
                <p>Search over 50,000 community stations and add directly to rAudio Web Radio</p>
            </div>
            <div class="rb-header-actions">
                <div class="rb-style-picker" id="rbStylePicker">
                    <button type="button" id="rbStyleBtn" class="nav-btn" aria-haspopup="true" aria-expanded="false" title="Select Portal & Search Bar Style">
                        <span id="rbStyleLabel">🎨 Style: Classic Amber</span>
                        <span>▾</span>
                    </button>
                    <div id="rbStyleMenu" class="rb-style-menu" role="menu">
                        <button type="button" class="rb-style-option" data-theme="amber" role="menuitem">
                            <span><span class="rb-style-swatch rb-style-swatch-amber"></span>Classic Amber</span>
                            <span class="rb-style-check" data-check="amber">✓</span>
                        </button>
                        <button type="button" class="rb-style-option" data-theme="raudio" role="menuitem">
                            <span><span class="rb-style-swatch rb-style-swatch-raudio"></span>rAudio Native</span>
                            <span class="rb-style-check" data-check="raudio"></span>
                        </button>
                    </div>
                </div>
                <a id="rbBackBtn" href="/" class="nav-btn">
                    ← Back to rAudio Player
                </a>
            </div>
        </header>

        <div class="hero-banner">
            <div><strong>rAudio Web Radio Integration Active (Format: /srv/http/data/webradio/&lt;Directory&gt;/data)</strong></div>
            <div class="hero-banner-sub">
                In rAudio WebUI, open: <strong>Library &rarr; Web Radio &rarr; Radio Browser</strong>.
                Use the new search field right inside Web Radio, or click "Add to Web Radio" below.
                Each station is saved as <code>&lt;Station Directory&gt;/data</code> containing the direct stream hyperlink and cover art!
            </div>
        </div>

        <div class="search-panel">
            <div class="search-row">
                <input type="text" id="searchInput" class="search-input" placeholder="Station name..." value="Paradise">
                <input type="text" id="tagInput" class="search-input search-input-tag" placeholder="Tag / Genre (e.g. jazz, ambient)...">
                <input type="text" id="countryInput" class="search-input search-input-country" placeholder="Country (US, PL, DE)..." maxlength="2">
                <select id="codecSelect" class="search-select">
                    <option value="">All Codecs</option>
                    <option value="FLAC">FLAC (Lossless)</option>
                    <option value="MP3">MP3</option>
                    <option value="AAC">AAC / AAC+</option>
                </select>
                <select id="bitrateSelect" class="search-select">
                    <option value="0">Any Bitrate</option>
                    <option value="320">320 kbps (Audiophile)</option>
                    <option value="256">256 kbps</option>
                    <option value="192">192 kbps</option>
                    <option value="128">128 kbps</option>
                </select>
                <button type="button" class="btn-primary" onclick="doSearch()">
                    🔍 Search
                </button>
            </div>
            <div class="curated-tags">
                <span class="curated-label">Quick filters:</span>
                <button type="button" class="curated-btn" onclick="quickFilter('', 'flac', '', 'FLAC', 0)">FLAC Lossless</button>
                <button type="button" class="curated-btn" onclick="quickFilter('Linn', 'classical', 'GB', 'MP3', 320)">Linn Classical (GB)</button>
                <button type="button" class="curated-btn" onclick="quickFilter('SomaFM', 'ambient', 'US', '', 256)">SomaFM Ambient (US)</button>
                <button type="button" class="curated-btn" onclick="quickFilter('', 'jazz', 'PL', '', 192)">Polish Jazz (PL)</button>
                <button type="button" class="curated-btn" onclick="quickFilter('', 'jazz', 'US', '', 192)">US Jazz (US)</button>
                <button type="button" class="curated-btn" onclick="quickFilter('', 'classical', 'DE', '', 192)">German Classical (DE)</button>
                <button type="button" class="curated-btn" onclick="seedPresets()">Reload Curated Presets</button>
            </div>
        </div>

        <div id="resultsGrid" class="station-grid">
            <div class="grid-message">
                Loading stations...
            </div>
        </div>
    </div>

    <div id="toast" class="toast"></div>

    <script>
        const BASE_PREFIX = window.location.pathname.startsWith('/raudio/') ? '/raudio' : '';
        const API_PATH = BASE_PREFIX + '/app/radiobrowser.php';
        const THEME_KEY = 'rb_ui_theme';
        const THEME_NAMES = {
            amber: 'Classic Amber',
            raudio: 'rAudio Native'
        };
        let currentStations = [];

        function getActiveTheme() {
            try {
                const stored = localStorage.getItem(THEME_KEY);
                if (stored === 'raudio' || stored === 'amber') return stored;
            } catch (e) {}
            return 'amber';
        }

        function applyPortalTheme(theme) {
            const normalized = theme === 'raudio' ? 'raudio' : 'amber';
            document.documentElement.setAttribute('data-rb-theme', normalized);
            document.body.setAttribute('data-rb-theme', normalized);
            try {
                localStorage.setItem(THEME_KEY, normalized);
            } catch (e) {}

            const labelEl = document.getElementById('rbStyleLabel');
            if (labelEl) {
                labelEl.textContent = '🎨 Style: ' + THEME_NAMES[normalized];
            }
            document.querySelectorAll('.rb-style-option').forEach((opt) => {
                const isCurrent = opt.getAttribute('data-theme') === normalized;
                opt.classList.toggle('active', isCurrent);
                const check = opt.querySelector('.rb-style-check');
                if (check) check.textContent = isCurrent ? '✓' : '';
            });
        }

        function setupStyleSelector() {
            const btn = document.getElementById('rbStyleBtn');
            const menu = document.getElementById('rbStyleMenu');
            const picker = document.getElementById('rbStylePicker');
            const backBtn = document.getElementById('rbBackBtn');

            if (backBtn && BASE_PREFIX) {
                backBtn.setAttribute('href', BASE_PREFIX + '/');
            }

            applyPortalTheme(getActiveTheme());

            if (!btn || !menu || !picker) return;
            btn.addEventListener('click', (e) => {
                e.stopPropagation();
                const isOpen = menu.classList.toggle('open');
                btn.setAttribute('aria-expanded', isOpen ? 'true' : 'false');
            });

            menu.querySelectorAll('.rb-style-option').forEach((opt) => {
                opt.addEventListener('click', (e) => {
                    e.stopPropagation();
                    const theme = opt.getAttribute('data-theme') || 'amber';
                    applyPortalTheme(theme);
                    menu.classList.remove('open');
                    btn.setAttribute('aria-expanded', 'false');
                    showToast('Style switched to ' + THEME_NAMES[theme]);
                });
            });

            document.addEventListener('click', (e) => {
                if (!picker.contains(e.target)) {
                    menu.classList.remove('open');
                    btn.setAttribute('aria-expanded', 'false');
                }
            });

            document.addEventListener('keydown', (e) => {
                if (e.key === 'Escape' && menu.classList.contains('open')) {
                    menu.classList.remove('open');
                    btn.setAttribute('aria-expanded', 'false');
                }
            });
        }

        function escapeHtml(str) {
            return String(str || '')
                .replace(/&/g, '&amp;')
                .replace(/</g, '&lt;')
                .replace(/>/g, '&gt;')
                .replace(/"/g, '&quot;')
                .replace(/'/g, '&#39;');
        }

        function showToast(msg) {
            const t = document.getElementById('toast');
            t.innerText = msg;
            t.style.display = 'block';
            setTimeout(() => { t.style.display = 'none'; }, 3500);
        }

        async function doSearch() {
            const name = document.getElementById('searchInput').value.trim();
            const tag = document.getElementById('tagInput') ? document.getElementById('tagInput').value.trim() : '';
            const country = document.getElementById('countryInput') ? document.getElementById('countryInput').value.trim().toUpperCase() : '';
            const codec = document.getElementById('codecSelect').value;
            const bitrate = document.getElementById('bitrateSelect').value;
            const grid = document.getElementById('resultsGrid');
            grid.innerHTML = '<div class="grid-message">Searching radio-browser mirrors...</div>';

            try {
                const params = new URLSearchParams({
                    action: 'search',
                    order: 'votes',
                    reverse: 'true',
                    limit: '30',
                    hidebroken: 'true'
                });
                if (name) params.append('name', name);
                if (tag) params.append('tag', tag);
                if (country) params.append('countrycode', country);
                if (codec && codec !== 'ALL') params.append('codec', codec);
                if (bitrate && bitrate !== '0') params.append('bitrateMin', bitrate);

                const res = await fetch(API_PATH + '?' + params.toString());
                const stations = await res.json();
                renderStations(stations);
            } catch (e) {
                grid.innerHTML = '<div class="grid-message grid-message-error">Failed to query stations. Check network connection.</div>';
            }
        }

        const EMPTY_ICON = "data:image/svg+xml;utf8,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2744%27 height=%2744%27 viewBox=%270 0 24 24%27%3E%3C/svg%3E";

        function getStationIcon(fav) {
            if (!fav || typeof fav !== 'string') return EMPTY_ICON;
            const trimmed = fav.trim();
            if (!trimmed || 
                trimmed === 'data:image/svg+xml,<svg xmlns=' || 
                trimmed.startsWith('data:image/svg+xml,<svg xmlns=') || 
                trimmed.startsWith('data:image/svg+xml,<svg')) {
                return EMPTY_ICON;
            }
            return trimmed;
        }

        function renderStations(stations) {
            const grid = document.getElementById('resultsGrid');
            if (!stations || stations.length === 0) {
                currentStations = [];
                grid.innerHTML = '<div class="grid-message">No stations found. Try broadening your query.</div>';
                return;
            }

            currentStations = stations;

            grid.innerHTML = stations.map((s, idx) => {
                const isLossless = (s.codec || '').toUpperCase() === 'FLAC' || (s.bitrate || 0) >= 900;
                const icon = getStationIcon(s.favicon);
                const safeName = escapeHtml(s.name || 'Radio Station');
                const safeTags = escapeHtml(s.tags || s.country || 'Global Stream');
                const safeCodec = escapeHtml(s.codec || 'MP3');
                return `
                    <div class="station-card">
                        <div class="station-header">
                            <img src="${escapeHtml(icon)}" class="station-icon" onerror="this.src='${EMPTY_ICON}'; this.onerror=null;">
                            <div class="station-card-meta">
                                <div class="station-title" title="${safeName}">${safeName}</div>
                                <div class="station-tags">${safeTags}</div>
                                <div class="badges">
                                    <span class="badge ${isLossless ? 'badge-lossless' : ''}">${safeCodec}</span>
                                    <span class="badge">${s.bitrate ? Number(s.bitrate) + ' kbps' : 'VBR'}</span>
                                    ${s.countrycode ? `<span class="badge">${escapeHtml(s.countrycode)}</span>` : ''}
                                </div>
                            </div>
                        </div>
                        <div class="actions">
                            <button type="button" class="btn-action btn-play" data-action="play" data-index="${idx}">▶ Play</button>
                            <button type="button" class="btn-action" data-action="save" data-index="${idx}">➕ Add to Web Radio</button>
                        </div>
                    </div>
                `;
            }).join('');

            if (!grid._rbDelegated) {
                grid._rbDelegated = true;
                grid.addEventListener('click', (evt) => {
                    const btn = evt.target && evt.target.closest ? evt.target.closest('button[data-action]') : null;
                    if (!btn) return;
                    const idx = Number(btn.getAttribute('data-index'));
                    const st = currentStations[idx];
                    if (!st) return;

                    const action = btn.getAttribute('data-action');
                    const streamUrl = st.url_resolved || st.url || '';
                    if (action === 'play') {
                        playStation(st.stationuuid || '', encodeURIComponent(streamUrl), btn);
                    } else if (action === 'save') {
                        const isLossless = (st.codec || '').toUpperCase() === 'FLAC' || (st.bitrate || 0) >= 900;
                        const subfolder = isLossless ? 'FLAC Lossless' : ((Number(st.bitrate) || 0) >= 256 ? 'Audiophile 320k' : 'Web Radio');
                        const icon = getStationIcon(st.favicon);
                        saveToRaudio(
                            encodeURIComponent(st.name || 'Radio Station'),
                            encodeURIComponent(streamUrl),
                            encodeURIComponent(icon),
                            subfolder,
                            btn
                        );
                    }
                });
            }
        }

        async function playStation(uuid, encUrl, btn) {
            showToast('Starting stream on rAudio MPD...');
            try {
                const fd = new FormData();
                fd.append('action', 'play');
                fd.append('uuid', uuid);
                fd.append('url', decodeURIComponent(encUrl));
                const res = await fetch(API_PATH, { method: 'POST', body: fd });
                const json = await res.json();
                if (json.success) {
                    showToast('Playing on rAudio!');
                } else {
                    showToast(json.error || 'Stream dispatched to MPD');
                }
            } catch (e) {
                showToast('Error sending playback command');
            }
        }

        async function saveToRaudio(encName, encUrl, encIcon, subfolder, btn) {
            const name = decodeURIComponent(encName || '');
            const url = decodeURIComponent(encUrl || '');
            const icon = decodeURIComponent(encIcon || '');
            if (btn) {
                btn.disabled = true;
                btn.textContent = '⏳ Saving...';
            }
            showToast('Saving "' + name + '" to rAudio Web Radio (' + subfolder + ')...');
            try {
                const fd = new FormData();
                fd.append('action', 'save_webradio');
                fd.append('name', name);
                fd.append('url', url);
                fd.append('icon', icon);
                fd.append('subfolder', subfolder);
                const res = await fetch(API_PATH, { method: 'POST', body: fd });
                if (!res.ok) {
                    throw new Error('HTTP ' + res.status + ' calling ' + API_PATH);
                }
                const json = await res.json();
                if (json && json.success) {
                    if (btn) {
                        btn.textContent = '✓ Added to Web Radio';
                        btn.classList.add('is-saved');
                    }
                    showToast('Saved to rAudio: Radio Browser/' + subfolder + '/' + (json.saved || name));
                } else {
                    const errMsg = (json && (json.error || json.output)) || 'Unknown error';
                    if (btn) {
                        btn.disabled = false;
                        btn.textContent = '✕ Retry Add';
                    }
                    showToast('Failed to save: ' + errMsg);
                }
            } catch (e) {
                if (btn) {
                    btn.disabled = false;
                    btn.textContent = '✕ Retry Add';
                }
                showToast('Error saving station: ' + e.message);
            }
        }

        async function seedPresets() {
            showToast('Seeding curated audiophile presets in Directory/data format...');
            try {
                const res = await fetch(API_PATH + '?action=presets');
                await res.json();
                showToast('Curated presets reloaded into rAudio Web Radio!');
            } catch (e) {
                showToast('Error running presets command');
            }
        }

        function quickFilter(name, tag, country, codec, bitrate) {
            document.getElementById('searchInput').value = name || '';
            if (document.getElementById('tagInput')) document.getElementById('tagInput').value = tag || '';
            if (document.getElementById('countryInput')) document.getElementById('countryInput').value = country || '';
            document.getElementById('codecSelect').value = codec || '';
            document.getElementById('bitrateSelect').value = bitrate || '0';
            doSearch();
        }

        // Initial search on load, respecting query params "?q=...", "?tag=...", "?genre=...", "?country=..."
        window.addEventListener('DOMContentLoaded', () => {
            setupStyleSelector();

            const params = new URLSearchParams(window.location.search);
            const query = params.get('q') || params.get('name');
            const tag = params.get('tag') || params.get('genre');
            const country = params.get('countrycode') || params.get('country_code') || params.get('country');

            if (query) document.getElementById('searchInput').value = query;
            if (tag && document.getElementById('tagInput')) document.getElementById('tagInput').value = tag;
            if (country && document.getElementById('countryInput')) document.getElementById('countryInput').value = country.toUpperCase();

            doSearch();
        });
    </script>
</body>
</html>
WEBUI_EOF

cat <<'PORTAL_PHP_EOF' > "$DIR_RADIOBROWSER_WEB/index.php"
<?php
/**
 * rAudio Radio Browser - Standalone WebUI Portal Index
 * Resolves directory requests to /radiobrowser/ and /radiobrowser/?q=...
 * Target: /srv/http/radiobrowser/index.php
 * Repository: https://github.com/kan-ibal/raudio-radiobrowser
 * Version: 1.0.2
 */

header('Content-Type: text/html; charset=utf-8');

$htmlFile = __DIR__ . '/index.html';
if (file_exists($htmlFile)) {
    readfile($htmlFile);
    exit;
}

// Fallback if index.html is temporarily unreadable
$q = isset($_GET['q']) ? htmlspecialchars($_GET['q'], ENT_QUOTES, 'UTF-8') : '';
?>
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>rAudio Radio Browser</title>
    <style>
        body { background: #0c0a09; color: #f5f5f4; font-family: -apple-system, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
        .card { background: #1c1917; border: 1px solid #44403c; padding: 24px; border-radius: 12px; max-width: 480px; text-align: center; }
        a { color: #f59e0b; }
    </style>
</head>
<body>
    <div class="card">
        <h2>📻 rAudio Radio Browser</h2>
        <p>Portal is active. <a href="/app/radiobrowser.php?action=search<?= $q ? '&name=' . urlencode($q) : '' ?>">Direct API Search</a></p>
        <p><a href="/">Return to rAudio Playback</a></p>
    </div>
</body>
</html>
PORTAL_PHP_EOF

chmod 755 "$DIR_RADIOBROWSER_WEB"
chmod 644 "$DIR_RADIOBROWSER_WEB/index.html" "$DIR_RADIOBROWSER_WEB/index.php" 2>/dev/null || true
chown -R http:http "$DIR_RADIOBROWSER_WEB" 2>/dev/null || true

echo "==> Installing shared Radio Browser stylesheet at $DIR_ASSETS_CSS/radiobrowser.css..."
cat <<'CSS_EOF' > "$DIR_ASSETS_CSS/radiobrowser.css"
/* ============================================================================
 * rAudio Radio Browser - Shared Stylesheet (Search Bar, Modal & Portal)
 * Target Path on rAudio: /srv/http/assets/css/radiobrowser.css
 * Themes:
 *   - default / [data-rb-theme="amber"]  : Classic Amber & Warm Stone
 *   - [data-rb-theme="raudio"]           : Current rAudio Native (Cyan-Blue / Carbon)
 * ============================================================================ */

/* ============================================================================
 * 1. WEBRADIO SEARCH BAR HOOK (#radiobrowser-search-bar)
 * ============================================================================ */
#radiobrowser-search-bar {
    --rb-bar-bg: linear-gradient(135deg, rgba(245, 158, 11, 0.14) 0%, rgba(28, 25, 23, 0.95) 100%);
    --rb-bar-border: rgba(245, 158, 11, 0.4);
    --rb-bar-radius: 14px;
    --rb-bar-shadow: 0 8px 24px rgba(0, 0, 0, 0.45);
    --rb-badge-bg: #f59e0b;
    --rb-badge-fg: #000;
    --rb-input-bg: #171513;
    --rb-input-border: #44403c;
    --rb-input-fg: #f5f5f4;
    --rb-input-placeholder: #78716c;
    --rb-accent: #f59e0b;
    --rb-accent-hover: #d97706;
    --rb-accent-fg: #0c0a09;
    --rb-btn-bg: #292524;
    --rb-btn-fg: #f5f5f4;
    --rb-btn-border: #44403c;
    --rb-btn-hover-bg: #44403c;
    --rb-pill-bg: #262320;
    --rb-pill-border: #3c3732;
    --rb-pill-fg: #d6d3d1;
    --rb-muted: #a8a29e;
    --rb-btn-radius: 8px;
    --rb-pill-radius: 12px;
    --rb-font: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;

    display: flex;
    flex-direction: column;
    gap: 10px;
    padding: 12px 16px;
    margin: 10px 14px 14px 14px;
    background: var(--rb-bar-bg);
    border: 1px solid var(--rb-bar-border);
    border-radius: var(--rb-bar-radius);
    box-shadow: var(--rb-bar-shadow);
    z-index: 99;
    position: relative;
    clear: both;
    font-family: var(--rb-font);
    color: var(--rb-input-fg);
}

#radiobrowser-search-bar.fixed-bar-dock {
    position: fixed;
    bottom: 46px;
    left: 12px;
    right: 12px;
    max-width: 960px;
    margin: 0 auto;
    z-index: 1000;
}

.rb-top-row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
}

.rb-search-left {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
    flex: 1;
    min-width: 260px;
}

.rb-badge {
    background: var(--rb-badge-bg);
    color: var(--rb-badge-fg);
    font-size: 10px;
    font-weight: 800;
    padding: 3px 7px;
    border-radius: 4px;
    text-transform: uppercase;
    letter-spacing: 0.5px;
    white-space: nowrap;
}

.rb-input-wrap {
    display: flex;
    align-items: center;
    flex: 1;
    background: var(--rb-input-bg);
    border: 1px solid var(--rb-input-border);
    border-radius: var(--rb-btn-radius);
    padding: 0 10px;
    transition: border-color 0.2s, box-shadow 0.2s;
}

.rb-input-wrap:focus-within {
    border-color: var(--rb-accent);
    box-shadow: 0 0 0 2px rgba(245, 158, 11, 0.2);
}

.rb-input-wrap-name { flex: 2; min-width: 180px; }
.rb-input-wrap-tag { flex: 1.2; min-width: 120px; }
.rb-input-wrap-country { flex: 0 0 75px; width: 75px; min-width: 65px; }

.rb-search-icon {
    color: var(--rb-accent);
    font-size: 14px;
    margin-right: 4px;
}

.rb-input-field {
    flex: 1;
    width: 100%;
    background: transparent;
    border: none;
    padding: 9px 6px;
    color: var(--rb-input-fg);
    font-size: 13px;
    outline: none;
    font-family: inherit;
}

.rb-input-field-upper {
    text-transform: uppercase;
}

.rb-input-field::placeholder {
    color: var(--rb-input-placeholder);
}

.rb-btn {
    padding: 8px 14px;
    border-radius: var(--rb-btn-radius);
    font-size: 12px;
    font-weight: 600;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    text-decoration: none;
    border: none;
    transition: all 0.2s;
    white-space: nowrap;
    font-family: inherit;
}

.rb-btn-search {
    background: var(--rb-accent);
    color: var(--rb-accent-fg);
}

.rb-btn-search:hover {
    background: var(--rb-accent-hover);
    color: var(--rb-accent-fg);
}

.rb-btn-portal {
    background: var(--rb-btn-bg);
    color: var(--rb-btn-fg);
    border: 1px solid var(--rb-btn-border);
}

.rb-btn-portal:hover {
    background: var(--rb-btn-hover-bg);
    color: #fff;
    border-color: var(--rb-accent);
}

.rb-tags-row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 6px;
    padding-top: 6px;
    border-top: 1px dashed rgba(245, 158, 11, 0.22);
}

.rb-tag-label {
    font-size: 11px;
    color: var(--rb-muted);
    font-weight: 500;
    margin-right: 2px;
}

.rb-tag-pill {
    background: var(--rb-pill-bg);
    border: 1px solid var(--rb-pill-border);
    color: var(--rb-pill-fg);
    padding: 3px 8px;
    border-radius: var(--rb-pill-radius);
    font-size: 11px;
    cursor: pointer;
    transition: all 0.15s;
}

.rb-tag-pill:hover {
    background: rgba(245, 158, 11, 0.2);
    border-color: var(--rb-accent);
    color: var(--rb-accent);
}

/* ============================================================================
 * 2. QUICK RESULTS MODAL (#rb-quick-results-modal)
 * ============================================================================ */
#rb-quick-results-modal {
    --rb-modal-bg: #171513;
    --rb-modal-header-bg: #1f1b18;
    --rb-modal-border: #44403c;
    --rb-modal-sep: #292524;
    --rb-modal-row-bg: #23201d;
    --rb-modal-row-border: #38332e;
    --rb-modal-radius: 16px;
    --rb-row-radius: 10px;
    --rb-accent: #f59e0b;
    --rb-muted: #a8a29e;
    --rb-play-bg: #059669;
    --rb-play-hover: #10b981;
    --rb-save-bg: #d97706;
    --rb-save-hover: #f59e0b;

    display: none;
    position: fixed;
    top: 0;
    left: 0;
    right: 0;
    bottom: 0;
    background: rgba(0, 0, 0, 0.82);
    backdrop-filter: blur(6px);
    z-index: 99999;
    align-items: center;
    justify-content: center;
    padding: 16px;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
}

.rb-modal-content {
    background: var(--rb-modal-bg);
    border: 1px solid var(--rb-modal-border);
    border-radius: var(--rb-modal-radius);
    width: 100%;
    max-width: 760px;
    max-height: 85vh;
    display: flex;
    flex-direction: column;
    overflow: hidden;
    box-shadow: 0 24px 48px rgba(0, 0, 0, 0.75);
}

.rb-modal-header {
    padding: 14px 18px;
    border-bottom: 1px solid var(--rb-modal-sep);
    display: flex;
    justify-content: space-between;
    align-items: center;
    background: var(--rb-modal-header-bg);
}

.rb-modal-title {
    font-weight: 700;
    color: #fff;
    font-size: 15px;
    display: flex;
    align-items: center;
    gap: 8px;
}

.rb-modal-title-icon {
    color: var(--rb-accent);
}

.rb-modal-close {
    background: none;
    border: none;
    color: var(--rb-muted);
    font-size: 20px;
    cursor: pointer;
    padding: 4px 8px;
    line-height: 1;
}

.rb-modal-close:hover {
    color: #fff;
}

.rb-modal-status {
    display: none;
    padding: 8px 18px;
    font-size: 12px;
    font-weight: 500;
    border-bottom: 1px solid var(--rb-modal-sep);
}

.rb-modal-status.is-success {
    background: rgba(16, 185, 129, 0.14);
    color: #6ee7b7;
}

.rb-modal-status.is-error {
    background: rgba(239, 68, 68, 0.14);
    color: #fca5a5;
}

.rb-modal-body {
    padding: 16px;
    overflow-y: auto;
    display: flex;
    flex-direction: column;
    gap: 10px;
}

.rb-modal-message {
    text-align: center;
    color: var(--rb-muted);
    padding: 30px;
    font-size: 13px;
}

.rb-modal-message-error {
    color: #ef4444;
}

.rb-station-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    background: var(--rb-modal-row-bg);
    border: 1px solid var(--rb-modal-row-border);
    padding: 10px 14px;
    border-radius: var(--rb-row-radius);
    gap: 12px;
    transition: border-color 0.15s, background 0.15s;
}

.rb-station-row:hover {
    border-color: var(--rb-accent);
}

.rb-station-info {
    display: flex;
    align-items: center;
    gap: 12px;
    flex: 1;
    min-width: 0;
}

.rb-station-thumb {
    width: 36px;
    height: 36px;
    border-radius: 6px;
    object-fit: cover;
    background: #1c1917;
    flex-shrink: 0;
}

.rb-station-meta {
    min-width: 0;
    flex: 1;
}

.rb-station-name {
    font-weight: 600;
    color: #fff;
    font-size: 13px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}

.rb-station-sub {
    font-size: 11px;
    color: var(--rb-muted);
    margin-top: 2px;
}

.rb-codec-tag {
    color: var(--rb-accent);
    font-weight: 600;
}

.rb-codec-tag.is-flac {
    color: #10b981;
}

.rb-actions-group {
    display: flex;
    gap: 6px;
}

.rb-btn-mini {
    padding: 6px 12px;
    font-size: 11px;
    border-radius: 6px;
    cursor: pointer;
    border: none;
    font-weight: 600;
    transition: opacity 0.2s, background 0.15s;
}

.rb-btn-mini-play { background: var(--rb-play-bg); color: #fff; }
.rb-btn-mini-play:hover { background: var(--rb-play-hover); }
.rb-btn-mini-save { background: var(--rb-save-bg); color: #fff; }
.rb-btn-mini-save:hover { background: var(--rb-save-hover); }
.rb-btn-mini-save.is-added {
    background: #059669;
    color: #fff;
}

/* ============================================================================
 * 3. RADIO BROWSER PORTAL (body.rb-portal)
 * ============================================================================ */
body.rb-portal {
    --bg: #0c0a09;
    --surface: #1c1917;
    --surface-hover: #292524;
    --border: #44403c;
    --primary: #f59e0b;
    --primary-hover: #d97706;
    --primary-fg: #000000;
    --text: #f5f5f4;
    --text-muted: #a8a29e;
    --success: #10b981;
    --accent: #06b6d4;
    --hero-bg: linear-gradient(135deg, rgba(245, 158, 11, 0.12), rgba(6, 182, 212, 0.06));
    --radius-card: 12px;
    --radius-ctrl: 8px;
    --btn-shadow: none;
    --btn-gloss: none;
    --portal-font: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;

    font-family: var(--portal-font);
    background: var(--bg);
    color: var(--text);
    line-height: 1.5;
    padding: 16px;
    margin: 0;
    min-height: 100vh;
}

body.rb-portal * {
    box-sizing: border-box;
    margin: 0;
    padding: 0;
}

.rb-portal .container {
    max-width: 1000px;
    margin: 0 auto;
}

.rb-portal header {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: center;
    gap: 12px;
    padding-bottom: 16px;
    border-bottom: 1px solid var(--border);
    margin-bottom: 20px;
}

.rb-portal .header-title h1 {
    font-size: 1.4rem;
    font-weight: 700;
    color: #fff;
}

.rb-portal .header-title p {
    font-size: 0.85rem;
    color: var(--text-muted);
}

.rb-portal .rb-header-actions {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
}

.rb-portal .rb-style-picker {
    position: relative;
}

.rb-portal .nav-btn {
    background: var(--surface);
    color: var(--text);
    border: 1px solid var(--border);
    padding: 8px 14px;
    border-radius: var(--radius-ctrl);
    font-size: 0.85rem;
    font-family: inherit;
    font-weight: 500;
    cursor: pointer;
    text-decoration: none;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    box-shadow: var(--btn-shadow);
    transition: background 0.15s, border-color 0.15s;
}

.rb-portal .nav-btn:hover {
    background: var(--surface-hover);
    border-color: var(--primary);
}

.rb-portal .rb-style-menu {
    display: none;
    position: absolute;
    right: 0;
    top: calc(100% + 6px);
    min-width: 220px;
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: var(--radius-ctrl);
    box-shadow: 0 12px 28px rgba(0, 0, 0, 0.7);
    padding: 6px;
    z-index: 200;
}

.rb-portal .rb-style-menu.open {
    display: flex;
    flex-direction: column;
    gap: 4px;
}

.rb-portal .rb-style-option {
    width: 100%;
    text-align: left;
    background: transparent;
    border: 1px solid transparent;
    color: var(--text);
    padding: 8px 10px;
    border-radius: calc(var(--radius-ctrl) - 2px);
    cursor: pointer;
    font-family: inherit;
    font-size: 0.82rem;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
}

.rb-portal .rb-style-option:hover {
    background: var(--surface-hover);
}

.rb-portal .rb-style-option.active {
    background: rgba(255, 255, 255, 0.08);
    border-color: var(--primary);
    color: #fff;
    font-weight: 600;
}

.rb-portal .rb-style-swatch {
    display: inline-block;
    width: 11px;
    height: 11px;
    border-radius: 50%;
    margin-right: 6px;
    vertical-align: -1px;
}

.rb-portal .rb-style-swatch-amber {
    background: #f59e0b;
    box-shadow: 0 0 0 1px rgba(245, 158, 11, 0.45);
}

.rb-portal .rb-style-swatch-raudio {
    background: #0077b3;
    box-shadow: 0 0 0 1px rgba(51, 187, 255, 0.5);
}

.rb-portal .hero-banner {
    background: var(--hero-bg);
    border: 1px solid var(--border);
    border-radius: var(--radius-card);
    padding: 16px;
    margin-bottom: 20px;
    font-size: 0.85rem;
}

.rb-portal .hero-banner strong {
    color: var(--primary);
}

.rb-portal .hero-banner-sub {
    margin-top: 4px;
    color: var(--text-muted);
}

.rb-portal .search-panel {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: var(--radius-card);
    padding: 16px;
    margin-bottom: 24px;
}

.rb-portal .search-row {
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
    margin-bottom: 12px;
}

.rb-portal .search-input {
    flex: 2;
    min-width: 200px;
    background: var(--bg);
    border: 1px solid var(--border);
    border-radius: var(--radius-ctrl);
    padding: 10px 14px;
    color: #fff;
    font-size: 0.9rem;
    font-family: inherit;
    outline: none;
}

.rb-portal .search-input:focus,
.rb-portal .search-select:focus {
    border-color: var(--primary);
}

.rb-portal .search-input-tag { flex: 1.5; }
.rb-portal .search-input-country { flex: 1; max-width: 140px; text-transform: uppercase; }

.rb-portal .search-select {
    flex: 1;
    min-width: 140px;
    background: var(--bg);
    border: 1px solid var(--border);
    border-radius: var(--radius-ctrl);
    padding: 10px 14px;
    color: #fff;
    font-size: 0.9rem;
    font-family: inherit;
    outline: none;
}

.rb-portal .btn-primary {
    background-color: var(--primary);
    background-image: var(--btn-gloss);
    color: var(--primary-fg);
    border: none;
    padding: 10px 18px;
    border-radius: var(--radius-ctrl);
    font-weight: 600;
    font-size: 0.9rem;
    font-family: inherit;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    box-shadow: var(--btn-shadow);
}

.rb-portal .btn-primary:hover {
    background-color: var(--primary-hover);
}

.rb-portal .curated-tags {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin-top: 10px;
}

.rb-portal .curated-label {
    font-size: 0.75rem;
    color: var(--text-muted);
    align-self: center;
}

.rb-portal .curated-btn {
    background: rgba(255, 255, 255, 0.05);
    border: 1px solid var(--border);
    border-radius: 20px;
    padding: 4px 12px;
    font-size: 0.75rem;
    font-family: inherit;
    color: var(--text-muted);
    cursor: pointer;
    transition: background 0.15s, color 0.15s, border-color 0.15s;
}

.rb-portal .curated-btn:hover {
    background: rgba(255, 255, 255, 0.1);
    border-color: var(--primary);
    color: #fff;
}

.rb-portal .station-grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
    gap: 16px;
}

.rb-portal .grid-message {
    grid-column: 1 / -1;
    text-align: center;
    color: var(--text-muted);
    padding: 40px;
}

.rb-portal .grid-message-error {
    color: #ef4444;
}

.rb-portal .station-card {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: var(--radius-card);
    padding: 14px;
    display: flex;
    flex-direction: column;
    gap: 10px;
    transition: transform 0.15s, border-color 0.15s;
}

.rb-portal .station-card:hover {
    border-color: var(--primary);
    transform: translateY(-2px);
}

.rb-portal .station-header {
    display: flex;
    gap: 12px;
    align-items: center;
}

.rb-portal .station-icon {
    width: 44px;
    height: 44px;
    border-radius: 8px;
    background: #262626;
    object-fit: cover;
    flex-shrink: 0;
}

.rb-portal .station-card-meta {
    flex: 1;
    min-width: 0;
}

.rb-portal .station-title {
    font-weight: 600;
    font-size: 0.95rem;
    color: #fff;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}

.rb-portal .station-tags {
    font-size: 0.75rem;
    color: var(--text-muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}

.rb-portal .badges {
    display: flex;
    gap: 6px;
    flex-wrap: wrap;
    margin-top: 2px;
}

.rb-portal .badge {
    background: rgba(255, 255, 255, 0.06);
    padding: 2px 6px;
    border-radius: 4px;
    font-size: 0.7rem;
    font-family: Inconsolata, ui-monospace, SFMono-Regular, Menlo, monospace;
}

.rb-portal .badge-lossless {
    background: rgba(16, 185, 129, 0.2);
    color: #34d399;
    font-weight: 600;
}

.rb-portal .actions {
    display: flex;
    gap: 8px;
    margin-top: auto;
    padding-top: 8px;
    border-top: 1px solid rgba(255, 255, 255, 0.05);
}

.rb-portal .btn-action {
    flex: 1;
    background: var(--surface-hover);
    border: 1px solid var(--border);
    color: #fff;
    padding: 8px 10px;
    border-radius: 6px;
    font-size: 0.75rem;
    font-family: inherit;
    font-weight: 500;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 4px;
    box-shadow: var(--btn-shadow);
    transition: background 0.15s, border-color 0.15s;
}

.rb-portal .btn-action:hover {
    background: rgba(255, 255, 255, 0.15);
    border-color: var(--primary);
}

.rb-portal .btn-play {
    background: #059669;
    border-color: #059669;
}

.rb-portal .btn-play:hover {
    background: #10b981;
    border-color: #10b981;
}

.rb-portal .btn-action.is-saved {
    background: #059669;
    border-color: #10b981;
}

.rb-portal .toast {
    position: fixed;
    bottom: 20px;
    right: 20px;
    background: #18181b;
    border: 1px solid var(--primary);
    padding: 12px 18px;
    border-radius: var(--radius-ctrl);
    color: #fff;
    font-size: 0.85rem;
    display: none;
    z-index: 1000;
    box-shadow: 0 4px 12px rgba(0, 0, 0, 0.5);
}

/* ============================================================================
 * 4. ALTERNATIVE THEME: CURRENT rAUDIO STYLE & COLORS ([data-rb-theme="raudio"])
 *    Matches rern/rAudio colors.css / common.css / main.css:
 *    - --cm: hsl(200, 100%, 35%) (#0077b3), --cml: #0088cc, --cm60: #33bbff
 *    - --cgd: hsl(200, 3%, 10%) (#191a1b), --cga: #313335, --cg: #4a4c4f
 *    - Flat dark #000 canvas, crisp 4px radius (--radius-btn), Lato typography
 * ============================================================================ */
[data-rb-theme="raudio"] #radiobrowser-search-bar,
#radiobrowser-search-bar[data-rb-theme="raudio"] {
    --rb-bar-bg: var(--cgd, #191a1b);
    --rb-bar-border: var(--cga, #313335);
    --rb-bar-radius: var(--radius-btn, 4px);
    --rb-bar-shadow: var(--shadow-bar, 0 0 10px 4px #000);
    --rb-badge-bg: var(--cm, #0077b3);
    --rb-badge-fg: var(--cw, #e6e6e6);
    --rb-input-bg: #000;
    --rb-input-border: var(--cga, #313335);
    --rb-input-fg: var(--cw, #e6e6e6);
    --rb-input-placeholder: var(--cg60, #96999c);
    --rb-accent: var(--cm, #0077b3);
    --rb-accent-hover: var(--cml, #0088cc);
    --rb-accent-fg: #fff;
    --rb-btn-bg: var(--cg, #4a4c4f);
    --rb-btn-fg: var(--cw, #e6e6e6);
    --rb-btn-border: var(--cgl, #636669);
    --rb-btn-hover-bg: var(--cgl, #636669);
    --rb-pill-bg: var(--cga, #313335);
    --rb-pill-border: var(--cg, #4a4c4f);
    --rb-pill-fg: var(--cg70, #b0b3b5);
    --rb-muted: var(--cg60, #96999c);
    --rb-btn-radius: var(--radius-btn, 4px);
    --rb-pill-radius: var(--radius-btn, 4px);
    --rb-font: Lato, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;

    margin: 6px 0 10px 0;
    border-left: 3px solid var(--cm, #0077b3);
}

#radiobrowser-search-bar[data-rb-theme="raudio"] .rb-input-wrap:focus-within {
    border-color: var(--cm60, #33bbff);
    box-shadow: 0 0 0 1px var(--cm, #0077b3);
}

#radiobrowser-search-bar[data-rb-theme="raudio"] .rb-search-icon {
    color: var(--cm60, #33bbff);
}

#radiobrowser-search-bar[data-rb-theme="raudio"] .rb-btn-search {
    background-image: var(--glossy-btn, linear-gradient(to bottom, rgba(255,255,255,0.18) 0%, rgba(255,255,255,0.06) 45%, rgba(0,0,0,0) 50%));
    box-shadow: var(--shadow-btn, -2px 2px 4px #000);
}

#radiobrowser-search-bar[data-rb-theme="raudio"] .rb-btn-portal {
    box-shadow: var(--shadow-btn, -2px 2px 4px #000);
}

#radiobrowser-search-bar[data-rb-theme="raudio"] .rb-tags-row {
    border-top: 1px solid var(--cga, #313335);
}

#radiobrowser-search-bar[data-rb-theme="raudio"] .rb-tag-pill:hover {
    background: var(--cm, #0077b3);
    border-color: var(--cm60, #33bbff);
    color: #fff;
}

#rb-quick-results-modal[data-rb-theme="raudio"] {
    --rb-modal-bg: #000;
    --rb-modal-header-bg: var(--cgd, #191a1b);
    --rb-modal-border: var(--cg, #4a4c4f);
    --rb-modal-sep: var(--cga, #313335);
    --rb-modal-row-bg: var(--cgd, #191a1b);
    --rb-modal-row-border: var(--cga, #313335);
    --rb-modal-radius: var(--radius-btn, 4px);
    --rb-row-radius: var(--radius-btn, 4px);
    --rb-accent: var(--cm60, #33bbff);
    --rb-muted: var(--cg60, #96999c);
    --rb-play-bg: var(--cm, #0077b3);
    --rb-play-hover: var(--cml, #0088cc);
    --rb-save-bg: var(--cg, #4a4c4f);
    --rb-save-hover: var(--cgl, #636669);
    font-family: Lato, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
}

#rb-quick-results-modal[data-rb-theme="raudio"] .rb-modal-body {
    padding: 0;
    gap: 0;
}

#rb-quick-results-modal[data-rb-theme="raudio"] .rb-station-row {
    border: none;
    border-bottom: 1px solid var(--cga, #313335);
    border-radius: 0;
    background: #000;
    padding: 10px 16px;
}

#rb-quick-results-modal[data-rb-theme="raudio"] .rb-station-row:hover {
    background: var(--cgd, #191a1b);
}

#rb-quick-results-modal[data-rb-theme="raudio"] .rb-station-thumb {
    border-radius: 2px;
    background: var(--cga, #313335);
}

#rb-quick-results-modal[data-rb-theme="raudio"] .rb-btn-mini {
    border-radius: var(--radius-btn, 4px);
    box-shadow: var(--shadow-btn, -2px 2px 4px #000);
}

/* Portal in rAudio Native Style */
html[data-rb-theme="raudio"] body.rb-portal,
body.rb-portal[data-rb-theme="raudio"] {
    --bg: #000000;
    --surface: #191a1b;
    --surface-hover: #313335;
    --border: #313335;
    --primary: #0077b3;
    --primary-hover: #0088cc;
    --primary-fg: #ffffff;
    --text: #e6e6e6;
    --text-muted: #96999c;
    --success: #009973;
    --accent: #33bbff;
    --hero-bg: linear-gradient(135deg, rgba(0, 119, 179, 0.2) 0%, #191a1b 100%);
    --radius-card: 4px;
    --radius-ctrl: 4px;
    --btn-shadow: -2px 2px 4px #000;
    --btn-gloss: radial-gradient(225% 90% at 100% 0%, hsla(0, 0%, 100%, 0.28) 50%, hsla(0, 0%, 100%, 0) 55%);
    --portal-font: Lato, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
}

body.rb-portal[data-rb-theme="raudio"] header {
    background: #191a1b;
    border: 1px solid #313335;
    border-bottom: 2px solid #0077b3;
    border-radius: 4px;
    padding: 12px 16px;
    box-shadow: 0 0 10px 4px #000;
}

body.rb-portal[data-rb-theme="raudio"] .nav-btn {
    background: #4a4c4f;
    border-color: #636669;
    color: #e6e6e6;
}

body.rb-portal[data-rb-theme="raudio"] .nav-btn:hover {
    background: #0077b3;
    border-color: #33bbff;
    color: #fff;
}

body.rb-portal[data-rb-theme="raudio"] .hero-banner strong {
    color: #33bbff;
}

body.rb-portal[data-rb-theme="raudio"] .curated-btn {
    border-radius: 4px;
    background: #313335;
    border-color: #4a4c4f;
    color: #b0b3b5;
}

body.rb-portal[data-rb-theme="raudio"] .curated-btn:hover {
    background: #0077b3;
    border-color: #33bbff;
    color: #fff;
}

body.rb-portal[data-rb-theme="raudio"] .station-icon {
    border-radius: 2px;
    background: #313335;
}

body.rb-portal[data-rb-theme="raudio"] .btn-play {
    background: #0077b3;
    border-color: #0077b3;
}

body.rb-portal[data-rb-theme="raudio"] .btn-play:hover {
    background: #0088cc;
    border-color: #33bbff;
}

body.rb-portal[data-rb-theme="raudio"] .badge-lossless {
    background: rgba(51, 187, 255, 0.16);
    color: #33bbff;
}

body.rb-portal[data-rb-theme="raudio"] .toast {
    background: #191a1b;
    border-color: #0077b3;
    box-shadow: 0 5px 5px 0 #000;
}
CSS_EOF
chmod 644 "$DIR_ASSETS_CSS/radiobrowser.css"
chown http:http "$DIR_ASSETS_CSS/radiobrowser.css" 2>/dev/null || true

# 4. Deploy JavaScript Hook for [Library] -> [Web Radio]
echo "==> [4/7] Injecting Search Field and Link into [Library] -> [Web Radio]..."
cat <<'HOOK_EOF' > "$DIR_ASSETS_JS/radiobrowser-webradio-hook.js"
/**
 * rAudio Radio Browser - Web Radio Library Hook
 * Injects a Search Field and direct Link to Radio Browser into [Library] -> [Web Radio]
 * Target Path: /srv/http/assets/js/radiobrowser-webradio-hook.js
 * Repository: https://github.com/kan-ibal/raudio-radiobrowser
 */
(function () {
    'use strict';

    const BASE_PREFIX = window.location.pathname.startsWith('/raudio/') ? '/raudio' : '';
    const RB_PORTAL_URL = BASE_PREFIX + '/radiobrowser/';
    const RB_API_URL = BASE_PREFIX + '/app/radiobrowser.php';
    const RB_CSS_URL = BASE_PREFIX + '/assets/css/radiobrowser.css?v=1.0.2';
    const THEME_KEY = 'rb_ui_theme';

    function getActiveTheme() {
        try {
            const saved = localStorage.getItem(THEME_KEY);
            if (saved === 'raudio' || saved === 'amber') return saved;
        } catch (e) {}
        return 'amber';
    }

    function applyHookTheme() {
        const theme = getActiveTheme();
        const bar = document.getElementById('radiobrowser-search-bar');
        const modal = document.getElementById('rb-quick-results-modal');
        if (bar) bar.setAttribute('data-rb-theme', theme);
        if (modal) modal.setAttribute('data-rb-theme', theme);
    }

    function ensureStylesheet() {
        if (document.getElementById('rb-addon-css')) return;
        const link = document.createElement('link');
        link.id = 'rb-addon-css';
        link.rel = 'stylesheet';
        link.href = RB_CSS_URL;
        (document.head || document.documentElement).appendChild(link);
    }

    function escapeHtml(str) {
        return String(str || '')
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    // Comprehensive detector for rAudio [Library] -> [Web Radio] view
    function isWebRadioView() {
        // 1. Check if #page-library is currently active and visible
        const pageLibrary = document.getElementById('page-library') || document.querySelector('.page-library');
        if (pageLibrary) {
            const style = window.getComputedStyle(pageLibrary);
            if (pageLibrary.classList.contains('hide') || style.display === 'none' || style.visibility === 'hidden') {
                return false;
            }
        }

        // 2. Check rAudio global state object (G, C, or UI)
        if (window.G) {
            if (window.G.mode === 'webradio' || window.G.mode === 'webradios') return true;
            if (window.G.status && (window.G.status.mode === 'webradio' || window.G.status.mode === 'webradios')) return true;
            if (typeof window.G.path === 'string' && /webradio/i.test(window.G.path)) return true;
            if (typeof window.G.librarypath === 'string' && /webradio/i.test(window.G.librarypath)) return true;
        }
        if (window.C && (window.C.mode === 'webradio' || window.C.mode === 'webradios')) return true;

        // 3. Check URL hash or query params (e.g. #webradio or ?mode=webradio)
        const hash = (window.location.hash || '').toLowerCase();
        const search = (window.location.search || '').toLowerCase();
        if (hash.includes('webradio') || search.includes('webradio')) return true;

        // 4. Check Breadcrumbs / Path bar in rAudio WebUI (#lib-path, #lib-breadcrumbs, .lipath)
        const pathEl = document.getElementById('lib-path') || 
                       document.getElementById('lib-breadcrumbs') || 
                       document.querySelector('.lipath') ||
                       document.getElementById('lib-title');
        if (pathEl) {
            const text = (pathEl.innerText || pathEl.textContent || '').toUpperCase();
            if (text.includes('WEBRADIO') || text.includes('WEB RADIO') || text.includes('RADIO BROWSER')) {
                return true;
            }
            // Check data attributes in breadcrumb links
            const hasWebRadioData = pathEl.querySelector('[data-path*="webradio" i], [data-dir*="webradio" i], [data-mode="webradio"]');
            if (hasWebRadioData) return true;
        }

        // 5. Check if mode list has WebRadio active or if current listing contains WebRadio stations
        const activeMode = document.querySelector('#mode-webradio.active, [data-mode="webradio"].active, .tab-webradio.active, .lib-mode.active[data-mode="webradio"]');
        if (activeMode) return true;

        // 6. Check items inside #lib-list
        const libList = document.getElementById('lib-list');
        if (libList) {
            const webradioItem = libList.querySelector('li[data-path*="webradio" i], li[data-mode="webradio"], [data-path*="Radio Browser" i]');
            if (webradioItem) return true;
        }

        // 7. Check simulation / testbench container
        if (document.getElementById('webradio-library-host') || document.querySelector('.webradio-page-container')) {
            return true;
        }

        return false;
    }

    // Finds the optimal injection mount point
    // Priority: below the $htmlbar = buttonSet( [ 'library', 'playback', 'playlist' ] ); htmlEnd( $htmlbar ); bar (#bar-bottom)
    function getMountPoint() {
        const barBottom = document.getElementById('bar-bottom') || document.querySelector('.bar-bottom');
        const libList = document.getElementById('lib-list');
        const libContent = document.getElementById('lib-content');
        const libPath = document.getElementById('lib-path') || document.getElementById('lib-breadcrumbs');
        const pageLibrary = document.getElementById('page-library') || document.getElementById('webradio-library-host');

        // Optimal 1: Right below the $htmlbar = buttonSet( [ 'library', 'playback', 'playlist' ] ); htmlEnd( $htmlbar ); bar (#bar-bottom)
        if (barBottom && barBottom.parentNode) {
            return { parent: barBottom.parentNode, before: barBottom.nextSibling, isBarBottom: true, anchor: barBottom };
        }

        // Optimal 2: As preceding sibling right before #lib-list
        if (libList && libList.parentNode) {
            return { parent: libList.parentNode, before: libList, isBarBottom: false, anchor: libList };
        }

        // Optimal 3: Inside #lib-content as first child
        if (libContent) {
            return { parent: libContent, before: libContent.firstChild, isBarBottom: false, anchor: libContent };
        }

        // Optimal 4: Right after #lib-path (as following sibling, NEVER as child)
        if (libPath && libPath.parentNode) {
            return { parent: libPath.parentNode, before: libPath.nextSibling, isBarBottom: false, anchor: libPath };
        }

        // Fallback: inside page-library or body
        if (pageLibrary) {
            return { parent: pageLibrary, before: null, isBarBottom: false, anchor: pageLibrary };
        }

        return { parent: document.body, before: null, isBarBottom: false, anchor: document.body };
    }

    // Injects the search bar and link into Web Radio header
    function injectSearchBar() {
        const shouldShow = isWebRadioView();
        let container = document.getElementById('radiobrowser-search-bar');

        if (!shouldShow) {
            if (container) container.style.display = 'none';
            return;
        }

        ensureStylesheet();

        // If container already exists and is attached to DOM, ensure it is visible
        if (container && document.body.contains(container)) {
            container.style.display = 'flex';
            applyHookTheme();
            return;
        }

        // If it was detached or doesn't exist, create and mount
        const mount = getMountPoint();
        if (!mount || !mount.parent) return;

        if (!container) {
            container = document.createElement('div');
            container.id = 'radiobrowser-search-bar';
            container.innerHTML = `
                <div class="rb-top-row">
                    <div class="rb-search-left">
                        <span class="rb-badge">Radio Browser</span>
                        <div class="rb-input-wrap rb-input-wrap-name">
                            <span class="rb-search-icon">🔍</span>
                            <input type="text" id="rb-inline-input" class="rb-input-field" placeholder="Station name..." />
                        </div>
                        <div class="rb-input-wrap rb-input-wrap-tag">
                            <input type="text" id="rb-inline-tag" class="rb-input-field" placeholder="Tag / Genre..." />
                        </div>
                        <div class="rb-input-wrap rb-input-wrap-country">
                            <input type="text" id="rb-inline-country" class="rb-input-field rb-input-field-upper" placeholder="Country" maxlength="2" />
                        </div>
                        <button type="button" id="rb-inline-search-btn" class="rb-btn rb-btn-search">Search</button>
                    </div>
                    <div>
                        <a href="${RB_PORTAL_URL}" class="rb-btn rb-btn-portal" title="Open full Radio Browser Station Manager">
                            <span>🌐 Radio Browser Portal ↗</span>
                        </a>
                    </div>
                </div>

                <div class="rb-tags-row">
                    <span class="rb-tag-label">Quick:</span>
                    <span class="rb-tag-pill" data-tag="flac">Lossless FLAC</span>
                    <span class="rb-tag-pill" data-tag="jazz">Jazz</span>
                    <span class="rb-tag-pill" data-tag="classical">Classical</span>
                    <span class="rb-tag-pill" data-tag="ambient">Lounge & Ambient</span>
                    <span class="rb-tag-pill" data-tag="320k">320k High-Fi</span>
                    <span class="rb-tag-pill" data-tag="electronic">Electronic</span>
                    <span class="rb-tag-pill" data-country="PL">🇵🇱 Poland</span>
                    <span class="rb-tag-pill" data-country="US">🇺🇸 USA</span>
                    <span class="rb-tag-pill" data-country="GB">🇬🇧 UK</span>
                    <span class="rb-tag-pill" data-country="DE">🇩🇪 Germany</span>
                </div>
            `;
        }

        // Mount at determined point (below the buttonSet htmlEnd bar)
        if (mount.before) {
            mount.parent.insertBefore(container, mount.before);
        } else {
            mount.parent.appendChild(container);
        }

        if (mount.isBarBottom && mount.anchor) {
            const barStyle = window.getComputedStyle(mount.anchor);
            if (barStyle && barStyle.position === 'fixed') {
                container.classList.add('fixed-bar-dock');
            } else {
                container.classList.remove('fixed-bar-dock');
            }
        }
        container.style.display = 'flex';
        applyHookTheme();

        // Bind search actions
        const input = document.getElementById('rb-inline-input');
        const tagInput = document.getElementById('rb-inline-tag');
        const countryInput = document.getElementById('rb-inline-country');
        const btn = document.getElementById('rb-inline-search-btn');

        const triggerSearch = () => {
            const term = input ? input.value.trim() : '';
            const tag = tagInput ? tagInput.value.trim() : '';
            const country = countryInput ? countryInput.value.trim().toUpperCase() : '';
            doQuickSearch(term, tag, country);
        };

        if (btn) btn.onclick = triggerSearch;
        if (!container._rbKeyBound) {
            container._rbKeyBound = true;
            const stopShortcutLeak = (e) => {
                if (e.key !== 'Tab') {
                    e.stopPropagation();
                }
            };
            container.addEventListener('keydown', stopShortcutLeak);
            container.addEventListener('keyup', stopShortcutLeak);
            container.addEventListener('keypress', stopShortcutLeak);
        }
        [input, tagInput, countryInput].forEach(el => {
            if (el) {
                el.onkeydown = (e) => {
                    if (e.key !== 'Tab') e.stopPropagation();
                    if (e.key === 'Enter') {
                        e.preventDefault();
                        triggerSearch();
                    } else if (e.key === 'Escape') {
                        el.blur();
                    }
                };
            }
        });

        // Bind quick tag pills
        const pills = container.querySelectorAll('.rb-tag-pill');
        pills.forEach(pill => {
            pill.onclick = () => {
                const tag = pill.getAttribute('data-tag');
                const country = pill.getAttribute('data-country');
                if (tag) {
                    if (tagInput) tagInput.value = tag;
                    doQuickSearch('', tag, countryInput ? countryInput.value : '');
                } else if (country) {
                    if (countryInput) countryInput.value = country;
                    doQuickSearch(input ? input.value : '', tagInput ? tagInput.value : '', country);
                }
            };
        });
    }

    // Modal Results Renderer
    function ensureModal() {
        ensureStylesheet();
        let modal = document.getElementById('rb-quick-results-modal');
        if (!modal) {
            modal = document.createElement('div');
            modal.id = 'rb-quick-results-modal';
            modal.innerHTML = `
                <div class="rb-modal-content">
                    <div class="rb-modal-header">
                        <div class="rb-modal-title">
                            <span class="rb-modal-title-icon">📻</span> Radio-Browser Station Finder
                        </div>
                        <button type="button" id="rb-modal-close" class="rb-modal-close">✕</button>
                    </div>
                    <div id="rb-modal-status" class="rb-modal-status"></div>
                    <div id="rb-modal-body" class="rb-modal-body">
                        Loading stations...
                    </div>
                </div>
            `;
            document.body.appendChild(modal);
            document.getElementById('rb-modal-close').onclick = () => {
                modal.style.display = 'none';
            };
            modal.onclick = (e) => {
                if (e.target === modal) modal.style.display = 'none';
            };
            modal.addEventListener('keydown', (e) => {
                if (e.key === 'Escape') {
                    modal.style.display = 'none';
                }
                if (e.key !== 'Tab') {
                    e.stopPropagation();
                }
            });
            modal.addEventListener('keyup', (e) => {
                if (e.key !== 'Tab') e.stopPropagation();
            });
        }
        applyHookTheme();
        return modal;
    }

    async function doQuickSearch(term, tag, country) {
        if (!term && !tag && !country) return;
        const modal = ensureModal();
        modal.style.display = 'flex';
        const body = document.getElementById('rb-modal-body');
        const label = escapeHtml([term, tag, country].filter(Boolean).join(' · '));
        body.innerHTML = '<div class="rb-modal-message"><div style="font-size:24px;margin-bottom:8px;">⏳</div>Querying Radio Browser mirrors for "' + label + '"...</div>';

        try {
            let query = 'limit=25&hidebroken=true&order=votes&reverse=true';
            if (term) query += '&name=' + encodeURIComponent(term);
            if (tag) query += '&tag=' + encodeURIComponent(tag);
            if (country) query += '&countrycode=' + encodeURIComponent(country);

            const resp = await fetch(RB_API_URL + '?action=search&' + query);
            const stations = await resp.json();

            if (!stations || stations.length === 0) {
                body.innerHTML = '<div class="rb-modal-message">No stations found for "' + label + '". <a href="' + RB_PORTAL_URL + '" style="color: var(--rb-accent); text-decoration: underline;">Open full search portal</a></div>';
                return;
            }

            const EMPTY_ICON = "data:image/svg+xml;utf8,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2736%27 height=%2736%27 viewBox=%270 0 24 24%27%3E%3C/svg%3E";
            function getStationIcon(fav) {
                if (!fav || typeof fav !== 'string') return EMPTY_ICON;
                const trimmed = fav.trim();
                if (!trimmed || 
                    trimmed === 'data:image/svg+xml,<svg xmlns=' || 
                    trimmed.startsWith('data:image/svg+xml,<svg xmlns=') || 
                    trimmed.startsWith('data:image/svg+xml,<svg')) {
                    return EMPTY_ICON;
                }
                return trimmed;
            }

            window._rbQuickStations = stations;

            body.innerHTML = stations.map((s, idx) => {
                const icon = getStationIcon(s.favicon);
                const isFlac = (s.codec || '').toUpperCase() === 'FLAC';
                const safeName = escapeHtml(s.name || 'Radio Station');
                const safeCodec = escapeHtml(s.codec || 'MP3');
                const safeCountry = escapeHtml(s.country || 'Global');
                return `
                    <div class="rb-station-row">
                        <div class="rb-station-info">
                            <img src="${escapeHtml(icon)}" class="rb-station-thumb" onerror="this.src='${EMPTY_ICON}'; this.onerror=null;">
                            <div class="rb-station-meta">
                                <div class="rb-station-name" title="${safeName}">${safeName}</div>
                                <div class="rb-station-sub">
                                    <span class="rb-codec-tag ${isFlac ? 'is-flac' : ''}">${safeCodec}</span>
                                    · ${Number(s.bitrate) || 128} kbps · ${safeCountry}
                                </div>
                            </div>
                        </div>
                        <div class="rb-actions-group">
                            <button type="button" class="rb-btn-mini rb-btn-mini-play" data-rb-action="play" data-rb-idx="${idx}">▶ Play</button>
                            <button type="button" class="rb-btn-mini rb-btn-mini-save" data-rb-action="save" data-rb-idx="${idx}">➕ Add</button>
                        </div>
                    </div>
                `;
            }).join('');

            if (!body._rbDelegated) {
                body._rbDelegated = true;
                body.addEventListener('click', function (evt) {
                    const btn = evt.target && evt.target.closest ? evt.target.closest('button[data-rb-action]') : null;
                    if (!btn) return;
                    const idx = Number(btn.getAttribute('data-rb-idx'));
                    const list = window._rbQuickStations || [];
                    const st = list[idx];
                    if (!st) return;

                    const actionType = btn.getAttribute('data-rb-action');
                    const streamUrl = st.url_resolved || st.url || '';
                    if (actionType === 'play') {
                        window.rbPlayStation(st.stationuuid || '', encodeURIComponent(streamUrl), btn);
                    } else if (actionType === 'save') {
                        const isFlac = (st.codec || '').toUpperCase() === 'FLAC';
                        const subfolder = isFlac ? 'FLAC Lossless' : ((Number(st.bitrate) || 0) >= 256 ? 'Audiophile 320k' : 'Web Radio');
                        const icon = getStationIcon(st.favicon);
                        window.rbSaveStation(
                            encodeURIComponent(st.name || 'Radio Station'),
                            encodeURIComponent(streamUrl),
                            encodeURIComponent(icon),
                            subfolder,
                            btn
                        );
                    }
                });
            }
        } catch (e) {
            body.innerHTML = '<div style="text-align: center; color: #ef4444; padding: 30px;">Error connecting to Radio Browser API. Please verify network connectivity.</div>';
        }
    }

    window.rbPlayStation = async function (uuid, encUrl, btn) {
        const origText = btn ? btn.textContent : '';
        if (btn) btn.textContent = '⏳...';
        try {
            const fd = new FormData();
            fd.append('action', 'play');
            fd.append('uuid', uuid);
            fd.append('url', decodeURIComponent(encUrl));
            const res = await fetch(RB_API_URL, { method: 'POST', body: fd });
            const json = await res.json();
            if (btn) btn.textContent = json.success ? '▶ Playing' : '✕ Error';
            if (typeof window.BANNER === 'function') window.BANNER('webradio', 'Radio Browser', json.success ? 'Streaming started' : (json.error || 'Play error'));
            else if (window.notify) window.notify('Radio Browser', 'Streaming started on rAudio');
        } catch (e) {
            if (btn) btn.textContent = '✕ Error';
            console.error('[RadioBrowser Hook] Play error:', e);
        } finally {
            if (btn) setTimeout(() => { btn.textContent = origText || '▶ Play'; }, 2200);
        }
    };

    function getCurrentWebRadioDir() {
        const libPathEl = document.getElementById('lib-path');
        const p = libPathEl ? (libPathEl.textContent || '').trim() : '';
        if (p.startsWith('/srv/http/data/webradio') && !p.includes('..')) {
            return p.replace(/\/+$/, '');
        }
        const lidirs = document.querySelectorAll('#lib-title a .lidir');
        if (lidirs && lidirs.length) {
            const last = (lidirs[lidirs.length - 1].textContent || '').trim();
            if (last.startsWith('/srv/http/data/webradio') && !last.includes('..')) {
                return last.replace(/\/+$/, '');
            }
        }
        return '/srv/http/data/webradio';
    }

    function setModalStatus(msg, isError) {
        const statusEl = document.getElementById('rb-modal-status');
        if (!statusEl) return;
        statusEl.textContent = msg;
        statusEl.style.display = 'block';
        statusEl.classList.toggle('is-error', !!isError);
        statusEl.classList.toggle('is-success', !isError);
    }

    function refreshRaudioWebRadio(savedDir) {
        let targetPath = getCurrentWebRadioDir();
        if (savedDir && typeof savedDir === 'string' && savedDir.startsWith('/srv/http/data/webradio') && !savedDir.includes('..')) {
            // savedDir is the new station folder itself; its parent is the active library folder
            const parentDir = savedDir.replace(/\/+$/, '').replace(/\/[^/]+$/, '');
            if (parentDir.startsWith('/srv/http/data/webradio')) {
                targetPath = parentDir;
            }
        }
        if (!targetPath || !targetPath.startsWith('/srv/http/data/webradio')) {
            targetPath = '/srv/http/data/webradio';
        }
        try {
            if (typeof window.LIST === 'function' && window.LIBRARY && typeof window.LIBRARY.list === 'function') {
                const gmode = (window.V && window.V.mode && window.V.mode.endsWith('radio')) ? window.V.mode : 'webradio';
                if (window.V) window.V.mode = gmode;
                window.LIST({ library: 'radio', string: targetPath, gmode: gmode }, function (html) {
                    window.LIBRARY.list({
                        html: html,
                        modetitle: targetPath === '/srv/http/data/' + gmode ? gmode.toUpperCase() : targetPath,
                        path: targetPath
                    });
                });
                return;
            }
            if (window.jQuery) {
                const $lidir = window.jQuery('#lib-title a').filter(function () {
                    const txt = window.jQuery(this).find('.lidir').text().trim();
                    return txt.startsWith('/srv/http/data/webradio') && txt.replace(/\/+$/, '') === targetPath;
                });
                if ($lidir.length) {
                    $lidir.last().trigger('click');
                    return;
                }
                const $webradioMode = window.jQuery('.mode.webradio, #mode-webradio');
                if ($webradioMode.length) {
                    $webradioMode.first().trigger('click');
                    return;
                }
            }
            if (typeof window.list === 'function') {
                window.list();
            } else if (typeof window.renderLibrary === 'function') {
                window.renderLibrary();
            }
        } catch (e) {
            console.warn('[RadioBrowser Hook] Refresh warning:', e);
        }
    }

    window.rbSaveStation = async function (encName, encUrl, encIcon, subfolder, btn) {
        const stationName = decodeURIComponent(encName || '');
        const stationUrl = decodeURIComponent(encUrl || '');
        const stationIcon = decodeURIComponent(encIcon || '');
        const targetDir = getCurrentWebRadioDir();
        if (btn) {
            btn.disabled = true;
            btn.textContent = '⏳ Saving...';
        }
        try {
            const fd = new FormData();
            fd.append('action', 'save_webradio');
            fd.append('name', stationName);
            fd.append('url', stationUrl);
            fd.append('icon', stationIcon);
            fd.append('subfolder', subfolder || 'Web Radio');
            fd.append('target_dir', targetDir);
            const res = await fetch(RB_API_URL, { method: 'POST', body: fd });
            if (!res.ok) {
                throw new Error('HTTP ' + res.status + ' from ' + RB_API_URL);
            }
            const json = await res.json();
            if (json && json.success) {
                if (btn) {
                    btn.textContent = '✓ Added';
                    btn.classList.add('is-added');
                }
                setModalStatus('✓ Added "' + (json.saved || stationName) + '" to ' + (json.dir || targetDir), false);
                if (typeof window.BANNER === 'function') {
                    window.BANNER('webradio', 'Radio Browser', 'Added: ' + stationName);
                } else if (window.notify) {
                    window.notify('Radio Browser', 'Saved "' + stationName + '" to Web Radio');
                }
                refreshRaudioWebRadio(json.dir);
            } else {
                const errMsg = (json && (json.error || json.output)) || 'Save failed';
                if (btn) {
                    btn.disabled = false;
                    btn.textContent = '✕ Retry';
                }
                setModalStatus('✕ ' + errMsg, true);
                if (typeof window.BANNER === 'function') {
                    window.BANNER('webradio', 'Radio Browser Error', errMsg);
                } else {
                    console.error('[RadioBrowser Hook] Save error:', errMsg);
                }
            }
        } catch (e) {
            if (btn) {
                btn.disabled = false;
                btn.textContent = '✕ Retry';
            }
            setModalStatus('✕ Error saving station: ' + e.message, true);
            if (typeof window.BANNER === 'function') {
                window.BANNER('webradio', 'Radio Browser Error', e.message);
            }
            console.error('[RadioBrowser Hook] Failed to save station:', e);
        }
    };

    // Diagnostics helper for testing/debugging
    window.rbDebug = function () {
        const isView = isWebRadioView();
        const mount = getMountPoint();
        const bar = document.getElementById('radiobrowser-search-bar');
        return {
            isWebRadioView: isView,
            mountTarget: mount ? (mount.before ? 'before #' + (mount.before.id || mount.before.tagName) : 'append to #' + (mount.parent.id || mount.parent.tagName)) : null,
            searchBarMounted: !!bar,
            searchBarVisible: bar ? bar.style.display !== 'none' : false,
            gMode: window.G ? window.G.mode : undefined
        };
    };

    // Ensure Web Radio folder elements (<li class="dir">) NEVER keep data-mode="webradio" / "dabradio"
    // Upstream rAudio main.js: `l_moderadio = l_mode.endsWith('radio') // radio .dir has no mode`.
    // When data-mode ends with 'radio' on a .dir item, clicking the folder opens #menu-wrdir instead of entering the folder!
    function fixRadioDirDataMode() {
        const dirs = document.querySelectorAll('#lib-list li.dir[data-mode], #search-list li.dir[data-mode]');
        if (!dirs || !dirs.length) return;
        dirs.forEach(function (el) {
            const attrMode = (el.getAttribute('data-mode') || '').trim();
            if (attrMode && attrMode.endsWith('radio')) {
                el.setAttribute('data-mode', '');
            }
            if (window.jQuery) {
                const $el = window.jQuery(el);
                const jqMode = $el.data('mode');
                if (typeof jqMode === 'string' && jqMode.endsWith('radio')) {
                    $el.data('mode', '');
                }
            }
        });
    }

    function onDomOrViewUpdate() {
        fixRadioDirDataMode();
        injectSearchBar();
    }

    if (window.jQuery && !window._rbAjaxCompleteBound) {
        window._rbAjaxCompleteBound = true;
        window.jQuery(document).ajaxComplete(function () {
            fixRadioDirDataMode();
        });
    }

    // Auto-mount on DOM readiness and observe view mutations
    if (document.readyState === 'loading') {
        window.addEventListener('DOMContentLoaded', onDomOrViewUpdate);
    } else {
        onDomOrViewUpdate();
    }

    const observer = new MutationObserver(function () {
        onDomOrViewUpdate();
    });

    observer.observe(document.body || document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['class', 'style', 'data-mode']
    });

    // Handle history/hash/storage theme changes
    window.addEventListener('hashchange', onDomOrViewUpdate);
    window.addEventListener('popstate', onDomOrViewUpdate);
    window.addEventListener('storage', function (e) {
        if (!e || e.key === THEME_KEY) applyHookTheme();
    });

    // Periodic check for rAudio SPA navigation
    setInterval(onDomOrViewUpdate, 800);
})();
HOOK_EOF

chmod 644 "$DIR_ASSETS_JS/radiobrowser-webradio-hook.js"
chown http:http "$DIR_ASSETS_JS/radiobrowser-webradio-hook.js" 2>/dev/null || true

# Inject script tag into rAudio WebUI entry points below $htmlbar / htmlEnd bar if present
# Always emit `?>` on a row before `<script ...>` when inserting inside open PHP (e.g. /srv/http/index.php)
HOOK_VER="1.0.2.$(date +%s)"
for file in "/srv/http/index.php" "/srv/http/app/index.php" "/srv/http/index.html" "/srv/http/app/templates/footer.html" "/srv/http/app/templates/head.html" "/srv/http/app/templates/library.html"; do
    if [[ -f "$file" ]]; then
        if grep -q "radiobrowser-webradio-hook.js" "$file"; then
            awk '
            { lines[NR] = $0 }
            END {
                for (i = 1; i <= NR; i++) {
                    if (lines[i] ~ /radiobrowser-webradio-hook\.js/) continue;
                    if (i < NR && lines[i] ~ /^[[:space:]]*\?>[[:space:]]*$/ && lines[i+1] ~ /radiobrowser-webradio-hook\.js/) continue;
                    print lines[i];
                }
            }' "$file" > "${file}.rb.tmp" && cat "${file}.rb.tmp" > "$file" && rm -f "${file}.rb.tmp"
        fi

        [[ ! -f "${file}.rb.bak" ]] && cp -f "$file" "${file}.rb.bak" 2>/dev/null || true

        awk -v ver="$HOOK_VER" '
        function update_php_state(line,    tmp, open_pos, close_pos) {
            tmp = line
            while (1) {
                open_pos = match(tmp, /<\?(php|=|[[:space:]]|$)/)
                close_pos = match(tmp, /\?>/)
                if (!open_pos && !close_pos) break
                if (open_pos && (!close_pos || open_pos < close_pos)) {
                    in_php = 1
                    tmp = substr(tmp, open_pos + 2)
                } else {
                    in_php = 0
                    tmp = substr(tmp, close_pos + 2)
                }
            }
        }
        {
            lines[NR] = $0
        }
        END {
            inserted = 0
            in_php = 0
            target_idx = 0
            target_in_php = 0
            mode = ""
            for (i = 1; i <= NR; i++) {
                update_php_state(lines[i])
                if (!target_idx && lines[i] ~ /htmlEnd/) {
                    target_idx = i
                    target_in_php = in_php
                    mode = "after"
                }
            }
            if (!target_idx) {
                in_php = 0
                for (i = 1; i <= NR; i++) {
                    update_php_state(lines[i])
                    if (!target_idx && lines[i] ~ /buttonSet/) {
                        target_idx = i
                        target_in_php = in_php
                        mode = "after"
                    }
                }
            }
            if (!target_idx) {
                in_php = 0
                for (i = 1; i <= NR; i++) {
                    update_php_state(lines[i])
                    if (!target_idx && lines[i] ~ /<\/body>/) {
                        target_idx = i
                        target_in_php = in_php
                        mode = "before"
                    }
                }
            }
            if (!target_idx) {
                in_php = 0
                for (i = 1; i <= NR; i++) {
                    update_php_state(lines[i])
                    if (!target_idx && lines[i] ~ /<\/head>/) {
                        target_idx = i
                        target_in_php = in_php
                        mode = "before"
                    }
                }
            }
            tag = "<script src=\"/assets/js/radiobrowser-webradio-hook.js?v=" ver "\" defer></script>"
            for (i = 1; i <= NR; i++) {
                if (mode == "before" && i == target_idx && !inserted) {
                    if (target_in_php) print "?>"
                    print tag
                    inserted = 1
                }
                print lines[i]
                if (mode == "after" && i == target_idx && !inserted) {
                    if (target_in_php) print "?>"
                    print tag
                    inserted = 1
                }
            }
            if (!inserted) {
                if (in_php) print "?>"
                print tag
            }
        }' "$file" > "${file}.rb.tmp" && cat "${file}.rb.tmp" > "$file" && rm -f "${file}.rb.tmp"

        chmod 644 "$file" 2>/dev/null || true
        chown http:http "$file" 2>/dev/null || true

        if [[ "$file" == *.php ]] && command -v php &>/dev/null; then
            if ! php -l "$file" &>/dev/null; then
                echo "    [Warning] PHP syntax check failed for $file, restoring backup"
                [[ -f "${file}.rb.bak" ]] && cp -f "${file}.rb.bak" "$file" 2>/dev/null || true
            fi
        fi
        echo "    Hooked into $file (v=$HOOK_VER)"
    fi
done

# 5. Deploy rAudio Plugin Configuration (raudio.conf)
echo "==> [5/7] Installing plugin configuration at $DIR_SYSTEM/raudio-radiobrowser.conf..."
cat <<'CONF_EOF' > "$DIR_SYSTEM/raudio-radiobrowser.conf"
[general]
enabled = 1
version = 1.0.2
user_agent = rAudio-RadioBrowser/1.0 (ArchLinuxARM; RaspberryPi)
log_level = info
autostart = 1

[radiobrowser]
default_endpoint = https://de1.api.radio-browser.info
backup_mirrors = https://nl1.api.radio-browser.info,https://at1.api.radio-browser.info,https://all.api.radio-browser.info
api_timeout_sec = 6
cache_ttl = 86400

[audio]
min_bitrate = 192
prefer_lossless = 1
default_codec = AAC

[webradio]
webradio_dir = /srv/http/data/webradio
webradio_img_dir = /srv/http/data/webradio/img
webradio_format = directory_data
data_file_name = data
auto_download_favicons = 1
file_encoding = UTF-8

[mpd]
host = 127.0.0.1
port = 6600

[redis]
notify_channel = notify
webradio_channel = webradio
CONF_EOF

cp -f "$DIR_SYSTEM/raudio-radiobrowser.conf" "$DIR_DATA/radiobrowser/raudio.conf" 2>/dev/null || true
chmod 664 "$DIR_SYSTEM/raudio-radiobrowser.conf" "$DIR_DATA/radiobrowser/raudio.conf" 2>/dev/null || true
chown http:http "$DIR_SYSTEM/raudio-radiobrowser.conf" "$DIR_DATA/radiobrowser/raudio.conf" 2>/dev/null || true

# 6. Seed curated presets in new Directory/data format
echo "==> [6/7] Pre-seeding curated audiophile stations into $DIR_RB_ROOT in Directory/data format..."
bash "$DIR_BASH/radiobrowser.sh" presets

# 7. Register uninstaller
echo "==> [7/7] Registering addon uninstaller at $UNINSTALL_BIN..."
cat <<'UNINST_EOF' > "$UNINSTALL_BIN"
#!/bin/bash
echo "==> [rAudio Addon] Removing Radio Browser Plugin..."
rm -f /srv/http/bash/radiobrowser.sh
rm -f /srv/http/app/radiobrowser.php
rm -f /srv/http/assets/js/radiobrowser-webradio-hook.js
rm -f /srv/http/assets/css/radiobrowser.css
rm -rf /srv/http/radiobrowser
rm -rf /srv/http/data/radiobrowser
rm -f /srv/http/data/system/raudio-radiobrowser.conf
rm -f /usr/local/bin/uninstall_radiobrowser.sh

# Remove script injection from entry points
for file in "/srv/http/index.php" "/srv/http/app/index.php" "/srv/http/index.html" "/srv/http/app/templates/footer.html" "/srv/http/app/templates/head.html" "/srv/http/app/templates/library.html"; do
    if [[ -f "$file" ]]; then
        awk '
        { lines[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                if (lines[i] ~ /radiobrowser-webradio-hook\.js/) continue;
                if (i < NR && lines[i] ~ /^[[:space:]]*\?>[[:space:]]*$/ && lines[i+1] ~ /radiobrowser-webradio-hook\.js/) continue;
                print lines[i];
            }
        }' "$file" > "${file}.rb.tmp" && cat "${file}.rb.tmp" > "$file" && rm -f "${file}.rb.tmp"
    fi
done

if [[ -f "/srv/http/assets/js/shortcut.js" ]]; then
    if [[ -f "/srv/http/assets/js/shortcut.js.rb.bak" ]]; then
        cp -f /srv/http/assets/js/shortcut.js.rb.bak /srv/http/assets/js/shortcut.js 2>/dev/null || true
        rm -f /srv/http/assets/js/shortcut.js.rb.bak 2>/dev/null || true
    else
        sed -i -e '/^[[:space:]]*if ( \$( e\.target )\.closest( '\''#radiobrowser-search-bar, #rb-quick-results-modal'\'' )\.length ) return$/d' \
               -e "s|if ( V\.playback || \$search\.length || \$( e\.target )\.closest( '#radiobrowser-search-bar, #rb-quick-results-modal, input, textarea' )\.length ) return|if ( V.playback || \$search.length ) return|g" \
               /srv/http/assets/js/shortcut.js 2>/dev/null || true
    fi
fi

command -v redis-cli &>/dev/null && redis-cli publish webradio reload &>/dev/null || true
echo "==> [rAudio Addon] Radio Browser Plugin successfully uninstalled."
exit 0
UNINST_EOF

chmod 755 "$UNINSTALL_BIN"

# Sync with rAudio Redis & MPD
command -v redis-cli &>/dev/null && redis-cli publish webradio reload &>/dev/null || true
command -v redis-cli &>/dev/null && redis-cli publish notify '{"title":"Radio Browser","text":"Web Radio updated with Search bar & Directory/data format"}' &>/dev/null || true
if [[ -f "/srv/http/bash/common.sh" && -f "/srv/http/bash/cmd-function.sh" ]]; then
    (
        . /srv/http/bash/common.sh
        . /srv/http/bash/cmd-function.sh
        webradioCount
    ) &>/dev/null || true
fi
command -v mpc &>/dev/null && mpc update Webradio &>/dev/null || true

echo "========================================================================"
echo "==> [rAudio Addon] Radio-Browser.info Installed Successfully!"
echo "========================================================================"
echo " ==> NEW WEBRADIO DIRECTORY FORMAT:"
echo "     Base Path: /srv/http/data/webradio/"
echo "     Structure: <Station Directory>/data (contains stream hyperlink)"
echo "     Cover Art: <Station Directory>/coverart.jpg"
echo ""
echo " ==> ACCESS IN RAUDIO WEBUI:"
echo "     1. Tap [Library] -> [Web Radio]"
echo "     2. Notice the new [ 🔍 Search Radio-Browser ] field & [ 🌐 Portal ] link"
echo "        injected directly into the Web Radio header!"
echo "     3. Open the folder: [Radio Browser] to view curated lossless categories:"
echo "        * FLAC Lossless"
echo "        * Audiophile 320k"
echo "        * Jazz & Classical"
echo "        * Lounge & Ambient"
echo ""
echo " ==> STANDALONE SEARCH PORTAL:"
echo "     Open: http://<raudio-ip>/radiobrowser/ or /app/radiobrowser.php"
echo ""
echo " ==> CLI SEARCH:"
echo "     /srv/http/bash/radiobrowser.sh search 'FLAC'"
echo "========================================================================"
exit 0
