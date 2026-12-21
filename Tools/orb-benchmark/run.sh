#!/bin/sh
# Run from a checkout, no device or network required.
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [ "${ORB_REFERENCE:-0}" = 1 ]; then
    # The experimental transforms must never be applied twice.
    git archive f48a813d682934d8b5aaca5f0f00cba87a376454 Sources/OpticalLink | tar -x -C "$tmp"
    swiftc -O -whole-module-optimization -module-cache-path "$tmp/cache" -D ORB_REFERENCE \
        "$tmp"/Sources/OpticalLink/*.swift Tools/orb-benchmark/*.swift -o "$tmp/orb"
else
    swiftc -O -whole-module-optimization -module-cache-path "$tmp/cache" \
        Sources/OpticalLink/*.swift Tools/orb-benchmark/main.swift -o "$tmp/orb"
fi
"$tmp/orb" "$@"
