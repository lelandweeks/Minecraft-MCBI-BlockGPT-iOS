#!/bin/sh
# Downloads a file, tries again if that fails, and checks its SHA-256: download.sh <url> <sha256> <file>
set -eu
# Chosen: a slow or broken connection gets five tries in about a minute.
curl --fail --silent --show-error --location --retry 5 --retry-all-errors --max-time 300 --output "$3" "$1"
echo "$2  $3" | shasum --algorithm 256 --check
