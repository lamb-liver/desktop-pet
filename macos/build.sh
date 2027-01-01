#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Build in an empty staging directory. Publish just one signed artifact.
dest="../桌寵.app"
stage="$(mktemp -d ../.build-XXXXXX)"
trap 'if [[ -d "$stage/previous.app" && ! -e "$dest" ]]; then mv "$stage/previous.app" "$dest"; fi; if [[ ! -d "$stage/previous.app" ]]; then rm -rf "$stage"; fi' EXIT
app="$stage/桌寵.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
plist="$app/Contents/Info.plist"
cp src/Info-pet.plist "$plist"
# Keep the public version stable. Only record a revision when this source
# belongs to the checkout, never a parent repository, path or author.
if git ls-files --error-unmatch -- src/Info-pet.plist >/dev/null 2>&1 &&
   revision=$(git rev-parse --verify HEAD 2>/dev/null); then
  plutil -insert DereqinaSourceRevision -string "$revision" "$plist"
  inputs=(../windows/res/DereqinaPet.ico ../shared/pack_import.cpp ../shared/pack_import.h ../shared/pack_zip.h ../shared/pack_path.hpp ../shared/body_scale.h ../shared/version.hpp build.sh src NOTICE.txt dialogue.inc Extras pack fonts)
  if ! git diff --quiet HEAD -- "${inputs[@]}" ||
     [[ -n "$(git ls-files --others --exclude-standard -- "${inputs[@]}")" ]]; then
    plutil -insert DereqinaSourceModified -bool YES "$plist"
  fi
fi
sips -s format icns ../windows/res/DereqinaPet.ico --out "$app/Contents/Resources/AppIcon.icns" >/dev/null
test -s "$app/Contents/Resources/AppIcon.icns"
cp NOTICE.txt dialogue.inc "$app/Contents/Resources/"
ditto fonts "$app/Contents/Resources/fonts"
ditto Extras "$app/Contents/Resources/Extras"
ditto pack "$app/Contents/Resources/pack"
# Only remove Finder metadata in staging, before signing.
find "$app/Contents/Resources" -type f -name .DS_Store -delete
clang++ -std=c++17 -DPET_USE_ZLIB -O2 -target arm64-apple-macos13.0 -c ../shared/pack_import.cpp -o "$stage/pack_import.o"
swiftc -O -import-objc-header ../shared/pack_import.h "$stage/pack_import.o" -lc++ -lz -target arm64-apple-macos13.0 src/*.swift -o "$app/Contents/MacOS/DesktopPet"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e "$dest" ]]; then
  version="$(python3 ../.github/scripts/release_bundle.py version)"
  [[ ! -L "$dest" && "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$dest/Contents/Info.plist")" == "$version" && "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$dest/Contents/Info.plist")" == "local.dereqina.pet3d.companion" ]] || { echo "保留既有其他版本，建置停止" >&2; exit 1; }
  mv "$dest" "$stage/previous.app"
fi
mv "$app" "$dest"
if [[ -d "$stage/previous.app" ]]; then rm -rf "$stage/previous.app"; fi
