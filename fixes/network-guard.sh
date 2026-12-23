#!/bin/bash
# Stops UniFi Network from starting on a version older than its database.
#
# The image bundles one Network version. If you have updated Network since, a
# recreated container can come back with the older bundled one, which cannot
# open the newer database.
#
#   record   remember the newest version that has started (each Network start)
#   check    fail if the installed version is older than the remembered one
#   restore  put the remembered version back, then start Network (each boot)
set -uo pipefail

STATE="${GUARD_STATE:-/persistent/uos-fixes/network-version}"
POLL="${GUARD_POLL:-10}"

installed() { dpkg-query -W -f='${Version}' unifi 2>/dev/null; }
remembered() { cat "$STATE" 2>/dev/null; }
# dpkg reports the new version before it has finished installing it.
settled() { [ "$(dpkg-query -W -f='${db:Status-Status}' unifi 2>/dev/null)" = installed ]; }

record() {
    local now
    now=$(installed)
    [ -n "$now" ] || return 0
    dpkg --compare-versions "$(remembered)" lt "$now" || return 0
    # Rename into place so a crash cannot leave a half-written version.
    mkdir -p "$(dirname "$STATE")" &&
        printf '%s\n' "$now" > "$STATE.tmp" &&
        mv "$STATE.tmp" "$STATE" &&
        echo "Remembered UniFi Network $now"
}

check() {
    local want now
    want=$(remembered)
    [ -n "$want" ] || return 0
    now=$(installed)
    if dpkg --compare-versions "$now" lt "$want"; then
        echo "UniFi Network ${now:-(missing)} is older than its database ($want), not starting it" >&2
        return 1
    fi
}

# Ubiquiti decides per console which versions to offer, so installing one by name
# can fail even though it is public. Fall back to its link in the official feed.
package_url() {
    local platform url
    platform="uos-deb$(. /etc/os-release && echo "$VERSION_ID")-$(dpkg --print-architecture)"
    url=$(curl -fsS --max-time 30 "https://fw-update.ubnt.com/api/firmware?filter=eq~~product~~unifi&filter=eq~~platform~~$platform&filter=eq~~version~~v$1&limit=1" |
        jq -r '._embedded.firmware[0]._links.data.href // empty')
    [[ "$url" == https://fw-download.ubnt.com/* ]] && echo "$url"
}

install_version() {
    local url
    uos runnable install unifi --version "$1" && return
    url=$(package_url "$1") || return
    echo "Not offered by name, installing from $url"
    uos runnable install unifi --direct-url "$url"
}

restore() {
    local want attempt
    check 2>/dev/null && return 0
    want=$(remembered)
    echo "Installed UniFi Network is $(installed), the database needs $want"

    # UniFi OS normally reinstalls cached app updates itself. Give it 2 minutes.
    for attempt in {1..12}; do
        sleep "$POLL"
        settled && check 2>/dev/null && break
    done

    for attempt in 1 2 3; do
        settled && check 2>/dev/null && break
        echo "Installing UniFi Network $want (attempt $attempt of 3)"
        install_version "$want" || sleep "$POLL"
    done

    if ! check; then
        echo "Could not restore UniFi Network $want. It stays stopped and its data is untouched." >&2
        return 1
    fi
    echo "UniFi Network is at $(installed), starting it"
    systemctl start unifi
}

case "${1:-}" in
    record | check | restore) "$1" ;;
    *) echo "usage: $0 record|check|restore" >&2; exit 2 ;;
esac
