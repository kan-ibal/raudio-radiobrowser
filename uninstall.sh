#!/bin/bash
# ==============================================================================
# rAudio Radio Browser Addon Uninstaller
# Invoked via rAudio Addons Manager: /srv/http/settings/addonsprogress.php
# Or executed standalone via SSH on Raspberry Pi
# ==============================================================================

set -e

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

echo "==> Notifying rAudio Redis & WebRadio database..."
command -v redis-cli &>/dev/null && redis-cli publish webradio reload &>/dev/null || true
command -v redis-cli &>/dev/null && redis-cli publish notify '{"title":"Radio Browser","text":"Radio Browser plugin uninstalled"}' &>/dev/null || true
if [[ -f "/srv/http/bash/common.sh" && -f "/srv/http/bash/cmd-function.sh" ]]; then
    (
        . /srv/http/bash/common.sh
        . /srv/http/bash/cmd-function.sh
        webradioCount
    ) &>/dev/null || true
fi
command -v mpc &>/dev/null && mpc update Webradio &>/dev/null || true

echo "==> [rAudio Addon] Radio Browser Plugin successfully uninstalled."
exit 0
