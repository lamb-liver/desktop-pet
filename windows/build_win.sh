#!/bin/sh
# 桌寵 1.1.0 Windows x64：主機端測試 → 交叉編譯 → PE 相依檢查。
set -eu
cd "$(dirname "$0")"
PACK="${PACK:-../macos/pack}"
EXTRAS="${EXTRAS:-../macos/Extras}"
OUT="${OUT_DIR:-dist}"
CXX="${CXX_WIN:-x86_64-w64-mingw32-g++-posix}"
command -v "$CXX" >/dev/null 2>&1 || CXX=x86_64-w64-mingw32-g++
command -v "$CXX" >/dev/null 2>&1 || CXX=g++
WINDRES="${WINDRES:-x86_64-w64-mingw32-windres}"
command -v "$WINDRES" >/dev/null 2>&1 || WINDRES=windres
OBJDUMP="${OBJDUMP:-x86_64-w64-mingw32-objdump}"
command -v "$OBJDUMP" >/dev/null 2>&1 || OBJDUMP=objdump
mkdir -p "$OUT" tests
SRC="../shared/pack_import.cpp ../shared/pack.cpp ../shared/energy.cpp ../shared/draw.cpp ../shared/companion_rng.cpp ../shared/companion.cpp ../shared/companion_pack.cpp ../shared/companion_pack_loader.cpp ../shared/companion_prefs.cpp ../shared/companion_motion.cpp ../shared/companion_activity.cpp ../shared/companion_render.cpp ../shared/companion_hoyolab.cpp ../shared/companion_tick.cpp ../shared/companion_recovery.cpp ../shared/companion_input.cpp ../shared/companion_life.cpp ../shared/companion_shell.cpp"

echo "== 主機端測試"
g++ -std=c++17 -O2 -Wall -Wextra tests/note_requests.cpp -pthread -o tests/note_requests
./tests/note_requests
g++ -std=c++17 -O2 -Wall -Wextra tests/gait_profiles.cpp ../shared/pack.cpp -pthread -o tests/gait_profiles
./tests/gait_profiles ../macos/pack ../macos/Extras ../packs/phoenix-fantasy
g++ -std=c++17 -O2 -Wall -Wextra ../tests/desktop_layout.cpp ../shared/pack.cpp -pthread -o tests/desktop_layout
./tests/desktop_layout
g++ -std=c++17 -O2 -Wall -Wextra ../tests/pose_cache.cpp ../shared/pack.cpp ../shared/draw.cpp -pthread -o tests/pose_cache
./tests/pose_cache ../macos/pack ../macos/Extras ../packs/phoenix-fantasy
g++ -std=c++17 -O2 -Wall -Wextra ../tests/release_pose.cpp ../shared/pack.cpp ../shared/draw.cpp -pthread -o tests/release_pose
./tests/release_pose ../macos/pack ../macos/Extras ../packs/phoenix-fantasy
g++ -std=c++17 -O2 -fno-access-control -I../shared ../tests/release_phase.cpp $SRC -pthread -o tests/release_phase
./tests/release_phase ../macos/pack ../macos/Extras --all
for pack in ../packs/*; do
  [ -f "$pack/manifest.json" ] || continue
  ./tests/release_phase "$pack" "$pack/Extras"
done
g++ -std=c++17 -O2 -Wall -Wextra -I../shared -o tests/host_tests tests/host_tests.cpp $SRC -lm -lpthread
./tests/host_tests "$PACK" "$EXTRAS"

echo "== 資源檔"
"$WINDRES" -c 65001 -i res/DereqinaPet.rc -o "$OUT/DereqinaPet.res.o" -I res

echo "== 交叉編譯 DesktopPet.exe"
"$CXX" -std=c++17 -O2 -Wall -Wextra -municode -mwindows -DNDEBUG -I../shared \
  -o "$OUT/DesktopPet.exe" src/main_win.cpp src/win_app.cpp src/win_sensing.cpp src/win_render.cpp \
  src/win_chrome.cpp src/win_secrets.cpp src/win_note.cpp src/win_http.cpp src/win_dialogs_common.cpp \
  src/win_settings.cpp src/win_hoyolab_ui.cpp src/win_menu.cpp src/win_input.cpp src/win_hotkeys.cpp $SRC "$OUT/DereqinaPet.res.o" \
  -static -static-libgcc -static-libstdc++ -s \
  -ldwmapi -lshell32 -lcomdlg32 -lcomctl32 -lgdi32 -luser32 -lkernel32 -ladvapi32 -lole32 -lshcore -lwinhttp -lwinpthread
rm -f "$OUT/DereqinaPet.res.o"
rm -rf "$OUT/pack" "$OUT/Extras" "$OUT/Resources"
cp -a "$PACK" "$OUT/pack"
cp -a "$EXTRAS" "$OUT/Extras"
cp README.md "$OUT/README.md"
cp README_Windows.txt "$OUT/先讀我.txt"
cp ../LICENSE "$OUT/LICENSE"
mkdir -p "$OUT/fonts"
cp ../macos/fonts/NaikaiFont-Regular.ttf ../macos/fonts/OFL.txt "$OUT/fonts/"
cp ../macos/NOTICE.txt "$OUT/NOTICE.txt"

echo "== PE 檢查"
file "$OUT/DesktopPet.exe" || true
"$OBJDUMP" -p "$OUT/DesktopPet.exe" | grep -i "DLL Name" | sort -u
if "$OBJDUMP" -p "$OUT/DesktopPet.exe" | grep -i "DLL Name" | grep -Eiv "KERNEL32|USER32|GDI32|SHELL32|DWMAPI|ADVAPI32|COMDLG32|COMCTL32|OLE32|SHCORE|WINHTTP|msvcrt|api-ms-win-crt" ; then
  echo "有非系統 DLL 相依！"; exit 1
fi
ls -l "$OUT/DesktopPet.exe"
