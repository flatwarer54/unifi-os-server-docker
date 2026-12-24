# shellcheck shell=bash
# Shared by backup.sh and restore.sh, which run it from the folder with compose.yaml.
# The host needs only Docker: tar and jq come from the UniFi image itself.
service=unifi-os-server

die() {
    echo "$*" >&2
    exit 1
}

# The image named in compose.yaml.
image() { docker compose config --images | head -n 1; }

# The host folder that holds all UniFi data (DATA_DIR in .env), as Compose resolves it.
# Usage: data_dir IMAGE
data_dir() {
    local found
    found=$(docker compose config --format json |
        docker run --rm -i --network none --entrypoint jq "$1" -er --arg service "$service" '
            [.services[$service].volumes[]
                | select(.type == "bind" and .read_only != true and (.source | startswith("/sys/") | not))
                | .source | sub("/[^/]+$"; "")]
            | unique | if length == 1 then .[0] else error("the data folders are not in one place") end') || return 1
    case "$found" in /?*) echo "$found" ;; *) return 1 ;; esac
}
