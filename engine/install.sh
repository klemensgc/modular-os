#!/bin/sh
# modularOS bootstrap: finds Node 22+ (else fetches the pinned official build and checks its sha256), fetches
# the engine from the latest release (or --from <dir>), checks its sha256 and signature, runs src/install.mjs.
set -eu
RELEASE=https://github.com/klemensgc/modular-os/releases/latest/download/modularos-engine.json
KEY=O68m4PgoX/mcWVt/Nt7aGzXM0LfFy+er+hv5Ltxj658= # the same as in src/update.mjs
NODE_V=v24.24.0
SUM_arm64=a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14
SUM_x64=584e8ea7a28ae61bd74d550c23883026b6febf7c0def35588a0ff62128875272
die() { echo "modularos: $1" >&2; exit 1; }

FROM=""; n=$#; i=0
while [ "$i" -lt "$n" ]; do
  a=$1; shift; i=$((i + 1))
  if [ "$a" = --from ]; then FROM=${1:?--from needs a directory}; shift; i=$((i + 1)); else set -- "$@" "$a"; fi
done
if [ "$(uname -s)" = Linux ]; then
  OS=linux; SHA=sha256sum; SUM_arm64=b6f6681e3560e4d61ffbcd6686e25640624276f4b6b28015647bbeee0fb9a5a8; SUM_x64=dde10a3a9dc4b3a942ecd0aef322dd9ed3ad869eebe7988cfba8101efd6ea937
  [ -d /run/systemd/system ] && [ "$(id -u)" != 0 ] || die "modularOS on Linux needs systemd, and your own account: no sudo"
else OS=darwin; SHA="shasum -a 256"; [ "$(uname -s)" = Darwin ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || die "modularOS needs macOS 14 or newer"; fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
NODE=$(command -v node || true)
if [ -z "$NODE" ] || ! "$NODE" -e 'process.exit(+process.versions.node.split(".")[0] >= 22 ? 0 : 1)' 2>/dev/null; then
  case $(uname -m) in arm64|aarch64) ARCH=arm64; SUM=$SUM_arm64 ;; *) ARCH=x64; SUM=$SUM_x64 ;; esac
  F=node-$NODE_V-$OS-$ARCH
  echo "Node 22+ not found; downloading $F from nodejs.org"
  curl -fsSL "https://nodejs.org/dist/$NODE_V/$F.tar.gz" -o "$TMP/node.tgz" || die "could not download Node"
  [ "$($SHA "$TMP/node.tgz" | cut -d' ' -f1)" = "$SUM" ] || die "Node checksum mismatch"
  tar -xzf "$TMP/node.tgz" -C "$TMP"
  NODE=$TMP/$F/bin/node
  export MODULAROS_ENGINE_FETCHED_NODE="$TMP/$F"
fi
export MODULAROS_ENGINE_NODE="$NODE" # the plist and the shim keep this path, not the resolved one
if [ -z "$FROM" ]; then
  curl -fsSL "$RELEASE" -o "$TMP/engine.json" || die "could not download modularOS from github.com/klemensgc/modular-os"
  curl -fsSL "$("$NODE" -p 'JSON.parse(require("fs").readFileSync(process.argv[1])).url' "$TMP/engine.json")" -o "$TMP/engine.tgz" || die "could not download modularOS"
  "$NODE" -e 'const [json, tgz, key] = process.argv.slice(1), c = require("crypto"), fs = require("fs"), d = JSON.parse(fs.readFileSync(json)), b = fs.readFileSync(tgz);
    const k = c.createPublicKey({ key: Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), Buffer.from(key, "base64")]), format: "der", type: "spki" });
    process.exit(c.createHash("sha256").update(b).digest("hex") === d.sha256 && c.verify(null, b, k, Buffer.from(d.ed, "base64")) ? 0 : 1)' \
    "$TMP/engine.json" "$TMP/engine.tgz" "$KEY" || die "the download is damaged or not signed by modularOS; nothing was installed"
  FROM=$TMP/engine; mkdir "$FROM"; tar -xzf "$TMP/engine.tgz" -C "$FROM"
fi
# Piped from curl: the one question still reads the keyboard. The exit is on the same line, or sh on Ubuntu would read more commands from there.
if [ ! -t 0 ] && (: </dev/tty) 2>/dev/null; then exec </dev/tty; fi
"$NODE" "$FROM/src/install.mjs" "$@"; exit
