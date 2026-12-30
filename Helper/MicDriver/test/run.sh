#!/bin/sh
# Tests the audio driver outside coreaudiod: nothing is installed and no administrator password is needed.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B="$T/ScreonMicrophone.driver/Contents"
mkdir -p "$B/MacOS"
cp Info.plist "$B/"
F="-framework CoreAudio -framework CoreFoundation"
clang -Wall -Wextra -O2 -fsanitize=undefined -bundle -o "$B/MacOS/ScreonMicrophone" ScreonMicDriver.c $F
clang -Wno-everything -fsanitize=undefined -o "$T/t" test/driver_test.c $F
"$T/t" "$T/ScreonMicrophone.driver"
