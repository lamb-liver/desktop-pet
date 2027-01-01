#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
archive=$(python3 .github/scripts/release_bundle.py artifact windows "$1" ${GITHUB_OUTPUT:+--outputs "$GITHUB_OUTPUT"})
cd windows/dist
zip -r "../../$archive" .
