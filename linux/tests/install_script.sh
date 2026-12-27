#!/bin/sh
# Independent installation test; never uses the real user's HOME.
set -eu
src="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT HUP INT TERM
pkg="$t/published package"
mkdir -p "$pkg/pack" "$pkg/Extras" "$pkg/fonts"
cp "$src/install.sh" "$src/dereqina-pet.desktop" "$pkg/"
for f in README.md NOTICE.txt dereqina-pet.png fonts/NaikaiFont-Regular.ttf fonts/OFL.txt pack/manifest.json Extras/manifest.json; do
  printf '%s\n' "$f" > "$pkg/$f"
done
cat > "$pkg/desktop-pet" <<'STUB'
#!/bin/sh
printf 'launched\n' > "$PET_INSTALL_TEST_MARKER"
STUB
chmod +x "$pkg/desktop-pet"
export HOME="$t/home with spaces & symbols"
mkdir -p "$HOME/.config/dereqina-pet" "$HOME/.local/share/dereqina-pet/packs/sample"
printf 'preferences\n' > "$HOME/.config/dereqina-pet/settings.json"
printf 'custom\n' > "$HOME/.local/share/dereqina-pet/packs/sample/custom.txt"
sh "$pkg/install.sh" --autostart
dest="$HOME/.local/opt/dereqina-pet"
entry="$HOME/.local/share/applications/dereqina-pet.desktop"
auto="$HOME/.config/autostart/dereqina-pet.desktop"
test -x "$dest/desktop-pet"
cmp "$dest/README.md" "$pkg/README.md"
cmp "$dest/NOTICE.txt" "$pkg/NOTICE.txt"
cmp "$entry" "$auto"
grep -Fqx "Exec=\"$dest/desktop-pet\"" "$entry"
if [ "${PET_TEST_SKIP_GIO:-0}" != 1 ]; then
  desktop-file-validate "$entry"
  export PET_INSTALL_TEST_MARKER="$t/marker"
  gio launch "$entry"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    test -f "$PET_INSTALL_TEST_MARKER" && break
    sleep .2
  done
  grep -Fx launched "$PET_INSTALL_TEST_MARKER"
fi
for oldexe in dereqina-pet desktop-pet; do
  printf '[Desktop Entry]\nType=Application\nName=桌寵\nExec=%s/%s\nHidden=true\n' "$dest" "$oldexe" > "$auto"
  sh "$pkg/install.sh"
  grep -Fqx "Exec=\"$dest/desktop-pet\"" "$auto"
  grep -Fxq 'Hidden=true' "$auto"
done
grep -Fxq preferences "$HOME/.config/dereqina-pet/settings.json"
grep -Fxq custom "$HOME/.local/share/dereqina-pet/packs/sample/custom.txt"
echo 'PASS install path with spaces, launch, documentation, legacy autostart and retained data'
