#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
archive=$(python3 .github/scripts/release_bundle.py artifact linux "$1" ${GITHUB_OUTPUT:+--outputs "$GITHUB_OUTPUT"})
stage=${archive%.tar.gz}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/$stage"
cp linux/desktop-pet linux/install.sh linux/dereqina-pet.desktop linux/dereqina-pet.png linux/README.md macos/NOTICE.txt "$tmp/$stage/"
cp -a macos/fonts macos/pack macos/Extras "$tmp/$stage/"
COPYFILE_DISABLE=1 tar -czf "$archive" -C "$tmp" "$stage"
