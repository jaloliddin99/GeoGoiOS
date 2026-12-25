#!/bin/bash
# Tests of the logic that needs neither a phone nor a server. Run on a Mac: bash Tests/run.sh
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

# $1: the folder of the tests; $2: the folder of the app that its files.txt starts from.
run() {
    local files=() file
    while IFS= read -r file; do files+=("Geo Go/$2/$file"); done < "Tests/$1/files.txt"
    swiftc -swift-version 5 -D DEBUG -o "$OUT/$1" "${files[@]}" Tests/"$1"/*.swift
    "$OUT/$1"
}

run ride Ride
run signup Signup
