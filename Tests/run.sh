#!/bin/bash
# Tests of the ride logic that needs neither a phone nor a server. Run on a Mac: bash Tests/run.sh
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
FILES=()
while IFS= read -r file; do FILES+=("Geo Go/Ride/$file"); done < Tests/ride/files.txt
swiftc -swift-version 5 -o "$OUT/ride" "${FILES[@]}" Tests/ride/*.swift
"$OUT/ride"
