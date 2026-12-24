#!/bin/bash
# For maintainers: brings versions/ and the table in README.md in line with the image.
#
# CI reads the version of everything from the running container and compares it with
# versions/. After the image in compose.yaml changes, that comparison fails on purpose:
# someone has to look at what changed before it is accepted. This script copies what CI
# recorded, so that you can read the difference with "git diff" and commit it.
#
# usage: scripts/update-versions.sh RUN_ID    copy from that CI run (needs gh, signed in)
#        scripts/update-versions.sh --check   fail if README.md and versions/ differ (CI)
# RUN_ID is the number in the run's address: github.com/OWNER/REPO/actions/runs/RUN_ID
set -euo pipefail
cd "$(dirname "$0")/.."

start='<!-- versions:start -->' end='<!-- versions:end -->'

case "${1:-}" in
    --check)
        if ! diff -u versions/components.md <(sed -n "/$start/,/$end/p" README.md | sed '1d;$d'); then
            echo "The table in README.md differs from versions/components.md." >&2
            echo "Copy the file's contents between the two versions markers in README.md." >&2
            exit 1
        fi
        ;;
    "" | -*)
        echo "usage: $0 RUN_ID | --check" >&2
        exit 2
        ;;
    *)
        tmp=$(mktemp -d)
        trap 'rm -rf "${tmp:?}"' EXIT
        gh run download "$1" --dir "$tmp" --pattern 'versions-*'
        cp "$tmp/versions-amd64/components.md" versions/components.md
        cp "$tmp"/versions-*/packages-*.txt versions/
        awk -v start="$start" -v end="$end" -v table=versions/components.md '
            $0 == end { skip = 0 }
            !skip { print }
            $0 == start { while ((getline line < table) > 0) print line; skip = 1 }
        ' README.md > "$tmp/README.md"
        cp "$tmp/README.md" README.md
        git --no-pager diff --stat -- versions README.md
        echo "Read the changes with: git diff -- versions README.md"
        ;;
esac
