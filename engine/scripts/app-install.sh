#!/bin/sh
# `modularos app-install`: the modularOS app from the latest release into Applications, after its checksum,
# Developer ID and notarisation were checked. Connects Claude Code and Codex to it and opens it. An app that
# is already there is never replaced: it updates itself, one from before 2.0 after a click.
# For tests: --dmg <file> (with <file>.sha256 next to it) --to <folder>; then nothing is connected or opened.
set -eu
RELEASES=https://github.com/klemensgc/modular-os/releases
TEAM=THF3K3B48Q
die() { echo "app-install: $1" >&2; exit 1; }
DMG=""; TO=/Applications; TEST=""
while [ $# -gt 0 ]; do
  case $1 in
    --dmg) DMG=${2:?--dmg needs a file}; shift 2 ;;
    --to) TO=${2:?--to needs a folder}; TEST=1; shift 2 ;;
    *) die "usage: app-install" ;;
  esac
done
APP=$TO/moduleONE.app
if [ -e "$APP" ]; then
  HAS=$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist" 2>/dev/null) || HAS=""
  case $HAS in
    "") echo "The modularOS app is already here, but its version can't be read. If it doesn't open, move it to the Trash and run this again." ;;
    1.*) echo "The modularOS app is already here: $HAS. This old one needs a click to update: the modularOS icon in the menu bar, then \"Install Update\" or \"Check for Updates\"." ;;
    *) echo "The modularOS app is already here: $HAS. It updates itself." ;;
  esac
  exit 0
fi

[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || die "the app needs a Mac with Apple Silicon; everything else works without it"

TMP=$(mktemp -d); MNT=$TMP/mnt
trap 'hdiutil detach "$MNT" -quiet -force 2>/dev/null || true; rm -rf "$TMP" "$TO/.moduleONE.app.new"' EXIT
if [ -z "$DMG" ]; then
  VER=$(curl -fsSL "$RELEASES/latest/download/modularos-engine.json" | plutil -extract version raw -o - -) || die "could not reach the release page; try again later"
  case $VER in *[!0-9.]*|"") die "the release has no version" ;; esac
  DMG=$TMP/modularOS-$VER.dmg
  echo "Downloading modularOS $VER"
  for x in "" .sha256; do curl -fsSL "$RELEASES/download/v$VER/modularOS-$VER.dmg$x" -o "$DMG$x" || die "could not download the app"; done
fi
[ "$(shasum -a 256 "$DMG" | cut -d' ' -f1)" = "$(cut -d' ' -f1 "$DMG.sha256")" ] || die "the download is damaged (checksum); nothing was installed"
mkdir "$MNT"
hdiutil attach "$DMG" -nobrowse -readonly -quiet -mountpoint "$MNT" || die "the disk image does not open"
codesign --verify --strict --deep -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$MNT/moduleONE.app" 2>/dev/null || die "the app is not signed by modularOS; nothing was installed"
spctl -a -t exec "$MNT/moduleONE.app" 2>/dev/null || die "macOS does not accept the app; nothing was installed"
ditto "$MNT/moduleONE.app" "$TO/.moduleONE.app.new" 2>/dev/null || die "no permission to write to $TO: download the app from $RELEASES/latest and drag it to Applications"
mv "$TO/.moduleONE.app.new" "$APP"
echo "Installed the modularOS app."
[ -z "$TEST" ] || exit 0

app() { "$APP/Contents/Helpers/node" "$APP/Contents/Resources/daemon/dockd.cjs" "$@" >/dev/null 2>&1; }
CODEX=""; [ ! -d "${CODEX_HOME:-$HOME/.codex}" ] || CODEX=--codex
app hooks install --json $CODEX && app agent-link install --json --app "$APP" || echo "Claude Code and Codex are not connected yet: click Connect in the app, Settings, Agents."
[ -z "$CODEX" ] || echo "In Codex, allow the connection once: type /hooks."
open "$APP" && echo "It is open: the dots at the top of the screen are your agents."
