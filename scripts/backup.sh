#!/bin/bash
# Backs up everything UniFi OS Server has stored, into one file.
# usage: scripts/backup.sh [FOLDER]     (default: backups/ next to compose.yaml)
#
# Stops the server, archives the whole data folder (DATA_DIR), starts the server again.
# The UniFi console is away for a minute or two; your network keeps working meanwhile.
# A copy taken while the server runs can hold half-written databases.
#
# The archive is the data folder as it is, plus backup-info.txt. Owners are stored as
# numbers, because PostgreSQL will not start if a restore changes who owns its files.
# scripts/restore.sh puts an archive back. Needs only Docker.
set -uo pipefail

[ $# -le 1 ] && [[ "${1:-}" != -* ]] || { echo "usage: $0 [FOLDER]" >&2; exit 2; }
if [ $# -eq 1 ]; then
    mkdir -p "$1" && folder=$(cd "$1" && pwd) || exit 1
fi
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=scripts/common.sh
. scripts/common.sh
folder=${folder:-$PWD/backups}

image=$(image) || die "Could not read compose.yaml. Is .env filled in?"
data=$(data_dir "$image") || die "Could not find the data folder from compose.yaml."
mkdir -p "$folder" || die "Could not create $folder"
archive="$folder/unifi-os-server-$(date -u +%Y%m%d-%H%M%S).tgz"

network="not recorded, the server was not running"
stopped="the server was not running"
start_again() { :; }
container=$(docker compose ps -aq "$service")
if [ -n "$container" ] && [ "$(docker inspect -f '{{.State.Running}}' "$container")" = true ]; then
    network=$(docker exec "$container" dpkg-query -W -f='${Version}' unifi 2> /dev/null) || network=unknown
    echo "Stopping UniFi OS Server. This takes about half a minute."
    start_again() {
        echo "Starting UniFi OS Server again. It needs a minute or two to come up."
        docker compose start > /dev/null || echo "Could not start it. Try: docker compose up -d" >&2
    }
    # Whatever goes wrong from here on, the server is started again.
    trap start_again EXIT
    docker compose stop > /dev/null || die "Could not stop the server."
    code=$(docker inspect -f '{{.State.ExitCode}}' "$container")
    if [ "$code" = 0 ]; then
        stopped=yes
    else
        stopped="NO, exit code $code. The databases may have to repair themselves after a restore."
        echo "Warning: the server did not shut down cleanly (exit code $code). Backing up anyway." >&2
    fi
fi

info="UniFi OS Server backup
Made (UTC):       $(date -u '+%Y-%m-%d %H:%M:%S')
Image:            $image
UniFi Network:    $network
Stopped cleanly:  $stopped
Data folder:      $data
Made by:          scripts/backup.sh, $(git describe --tags --always --dirty 2> /dev/null || echo "version unknown")
Restore with:     scripts/restore.sh ARCHIVE"

echo "Archiving $data"
umask 077 # the archive holds keys and password hashes
printf '%s\n' "$info" | docker run --rm -i --network none -v "$data:/backup-source:ro" --entrypoint sh "$image" -c \
    'cat > /tmp/backup-info.txt && tar --numeric-owner -czf - -C /tmp backup-info.txt -C /backup-source .' > "$archive.part"
written=$?
trap - EXIT
start_again
if [ "$written" != 0 ]; then
    rm -f -- "${archive:?}.part"
    die "The backup failed. No archive was kept."
fi

# Read the whole archive back: a backup that cannot be read is worse than none.
if ! list=$(docker run --rm -i --network none --entrypoint tar "$image" -tzf - < "$archive.part") ||
    [ "$(head -n 1 <<< "$list")" != backup-info.txt ]; then
    rm -f -- "${archive:?}.part"
    die "The archive could not be read back. No archive was kept."
fi
mv "$archive.part" "$archive" || exit 1

echo "Backup written: $archive ($(du -h "$archive" | cut -f1), $(wc -l <<< "$list") entries)"
echo "It holds your site's settings, keys and password hashes: keep it private, and not only on this host."
