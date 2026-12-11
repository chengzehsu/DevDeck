#!/bin/bash
# 產生給別人下載的 dist/DevDeck-<版本>.dmg
set -euo pipefail
cd "$(dirname "$0")"
./build.sh --no-install
VERSION="$(cat VERSION)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/devdeck-dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cp -R build/DevDeck.app "$stage/"
ln -s /Applications "$stage/Applications"
mkdir -p dist
hdiutil create -volname DevDeck -srcfolder "$stage" -ov -format UDZO "dist/DevDeck-$VERSION.dmg" >/dev/null
shasum -a 256 "dist/DevDeck-$VERSION.dmg"
