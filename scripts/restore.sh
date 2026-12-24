#!/bin/bash
# Puts a backup made by scripts/backup.sh back and starts the server.
# usage: scripts/restore.sh ARCHIVE [--replace]
#
# On a new host: clone this repository, write .env (UOS_SYSTEM_IP, DATA_DIR), run this.
#
# If this folder already has a server or data, nothing is changed unless you add
# --replace. With --replace the current server is stopped and its data is DELETED before
# the backup is put in its place. That cannot be undone. If in doubt, run
# scripts/backup.sh first.
set -uo pipefail

usage() {
    echo "usage: $0 ARCHIVE [--replace]" >&2
    exit 2
}
archive='' replace=no
for arg in "$@"; do
    case "$arg" in
        --replace) replace=yes ;;
        -*) usage ;;
        *) [ -z "$archive" ] || usage; archive=$arg ;;
    esac
done
[ -n "$archive" ] || usage
[ -r "$archive" ] || { echo "Cannot read $archive" >&2; exit 1; }
archive=$(cd "$(dirname "$archive")" && pwd)/$(basename "$archive")
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=scripts/common.sh
. scripts/common.sh

image=$(image) || die "Could not read compose.yaml. Is .env filled in?"
data=$(data_dir "$image") || die "Could not find the data folder from compose.yaml."

info=$(docker run --rm -i --network none --entrypoint tar "$image" -xzOf - --occurrence=1 backup-info.txt < "$archive" 2> /dev/null) ||
    die "$archive is not a backup made by scripts/backup.sh."
echo "$info" | sed 's/^/    /'
made_with=$(sed -n 's/^Image: *//p' <<< "$info")
if [ "$made_with" != "$image" ]; then
    echo "Warning: the backup was made with a different image than compose.yaml names now:" >&2
    echo "    $image" >&2
    echo "A backup from a newer image may not work with an older one." >&2
fi

container=$(docker compose ps -aq "$service")
contents=$(docker run --rm --network none -v "$data:/restore-target:ro" --entrypoint ls "$image" -A /restore-target) ||
    die "Could not look into $data"
if [ -n "$container" ] || [ -n "$contents" ]; then
    if [ "$replace" = no ]; then
        echo "There is already a server or data here (data folder: $data)." >&2
        echo "Nothing was changed. To delete it and put the backup in its place, add --replace." >&2
        exit 1
    fi
    echo "Stopping and removing the current server"
    docker compose down || die "Could not stop the current server. Its data was not touched."
fi

echo "Restoring into $data"
docker run --rm -i --network none -v "$data:/restore-target" --entrypoint sh "$image" -c \
    'find /restore-target -mindepth 1 -delete &&
     tar --numeric-owner -xzf - -C /restore-target --anchored --exclude=backup-info.txt' < "$archive" ||
    die "The restore stopped part-way. The data in $data is incomplete: run the restore again."

docker compose up -d || die "The data is restored, but the server did not start. Try: docker compose up -d"
echo "Restored. The server needs about a minute to come up. Check with: docker compose ps"
