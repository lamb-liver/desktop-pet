#!/bin/sh
set -e
cd "$(dirname "$0")"
DEST="$HOME/.local/opt/dereqina-pet"
# Desktop Entry values are not shell commands. Apply the Exec quoting layer
# and the desktop-entry string escaping layer without sed replacement injection.
if [ "$(printf '%s' "$DEST" | tr -d '\r\n')" != "$DEST" ]; then
  echo "安裝路徑不可含換行字元" >&2
  exit 1
fi
exec_value() {
  printf '"'
  printf '%s' "$1" | sed -e 's/\\/\\\\\\\\/g' -e 's/["`$]/\\\\&/g' -e 's/%/%%/g'
  printf '"'
}
exe="$(exec_value "$DEST/desktop-pet")"
rewrite_entry() {
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      Exec=*) printf 'Exec=%s\n' "$exe" ;;
      *) printf '%s\n' "$line" ;;
    esac
  done < "$1"
}
mkdir -p "$DEST" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/256x256/apps"
cp desktop-pet "$DEST/"
fontdir=fonts
if [ ! -d "$fontdir" ]; then fontdir=../macos/fonts; fi
mkdir -p "$DEST/fonts"
cp "$fontdir/NaikaiFont-Regular.ttf" "$fontdir/OFL.txt" "$DEST/fonts/"
rm -rf "$DEST/pack" "$DEST/Extras"
if [ -d pack ]; then cp -a pack "$DEST/pack"; else cp -a ../macos/pack "$DEST/pack"; fi
if [ -d Extras ]; then cp -a Extras "$DEST/Extras"; else cp -a ../macos/Extras "$DEST/Extras"; fi
cp README.md "$DEST/README.md"
notice=NOTICE.txt
if [ ! -f "$notice" ]; then notice=../macos/NOTICE.txt; fi
cp "$notice" "$DEST/NOTICE.txt"
cp dereqina-pet.png "$HOME/.local/share/icons/hicolor/256x256/apps/dereqina-pet.png"
entry="$HOME/.local/share/applications/dereqina-pet.desktop"
rewrite_entry dereqina-pet.desktop > "$entry"
autostart="$HOME/.config/autostart/dereqina-pet.desktop"
if [ "${1:-}" = "--autostart" ]; then
  mkdir -p "$HOME/.config/autostart"
  cp "$entry" "$autostart"
elif [ -f "$autostart" ] && [ ! -L "$autostart" ] &&
     { grep -Fqx "Exec=$DEST/dereqina-pet" "$autostart" ||
       grep -Fqx "Exec=$DEST/desktop-pet" "$autostart"; }; then
  # Repair our own legacy/unquoted command, preserve user options e.g. Hidden=true.
  tmp="$(mktemp "$autostart.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT HUP INT TERM
  rewrite_entry "$autostart" > "$tmp"
  mv "$tmp" "$autostart"
  trap - EXIT HUP INT TERM
fi
echo "installed to $DEST"
