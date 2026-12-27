#!/bin/sh
# Runs the app's self test, and says how it went:  Tests/scripts/selftest.sh FOLDER
# (The folder's for its pictures and results.txt. It's made if it isn't there.)
cd "$(dirname "$0")/../.."
mkdir -p "$1"
# What the last time left would only confuse it.
[ -f "$1/results.txt" ] && rm -rf "$1/Support" "$1/results.txt"
MACSWAN_SELFTEST="$1" build/MacSwan.app/Contents/MacOS/MacSwan > "$1/log.txt" 2>&1
grep FAIL "$1/results.txt"
tail -1 "$1/results.txt" | grep -q finished && ! grep -q FAIL "$1/results.txt" && echo "$(grep -c "^pass" "$1/results.txt") passed" || exit 1
