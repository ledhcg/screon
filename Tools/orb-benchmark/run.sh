#!/bin/sh
# Measures the hidden signal through the software camera in Sources/OpticalLink/VeilCamera.swift. Run from a checkout; no device or network needed.
# Usage: run.sh [repetitions] [strength, - for the app's own] [scenes, comma separated]
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -O -whole-module-optimization -D DEBUG -module-cache-path "$tmp/cache" \
    Sources/OpticalLink/*.swift Tools/orb-benchmark/main.swift -o "$tmp/orb"
"$tmp/orb" "$@"
