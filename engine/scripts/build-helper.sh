#!/bin/sh
# Builds helper/build/Helper.app (or <out>/Helper.app): compile, bundle, sign. Never runs the helper.
# Usage: scripts/build-helper.sh [--sign "<identity>"] [out-dir]. Without an identity: ad-hoc, for this
# Mac only. With one (a release): arm64, hardened runtime and a timestamp, ready for notarisation.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
sign=-; arch=$(uname -m)
if [ "${1:-}" = --sign ]; then sign=${2:?--sign needs an identity}; arch=arm64; shift 2; fi
out=${1:-$root/helper/build}
app=$out/Helper.app
command -v swiftc >/dev/null 2>&1 || { echo "swiftc not found: install the Xcode command line tools" >&2; exit 1; }
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -target "$arch-apple-macos14.0" -o "$app/Contents/MacOS/Helper" "$root/helper/Helper.swift"
cp "$root/helper/Info.plist" "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
if [ "$sign" = - ]; then codesign -s - --force "$app"; else codesign -s "$sign" --force --options runtime --timestamp "$app"; fi
echo "$app"
