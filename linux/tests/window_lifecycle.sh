#!/bin/bash
# Run with xvfb-run -a. This script intentionally leaves stale EWMH XIDs
# on the private server while the real desktop-pet process is running.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
PET=
cleanup() {
  if [[ -n "$PET" ]]; then kill "$PET" 2>/dev/null || true; wait "$PET" 2>/dev/null || true; fi
  rm -rf "$OUT"
}
trap cleanup EXIT
mkdir -p "$OUT/cfg" "$OUT/run" "$OUT/data"
chmod 700 "$OUT/run"
export XDG_CONFIG_HOME="$OUT/cfg" XDG_RUNTIME_DIR="$OUT/run" XDG_DATA_HOME="$OUT/data"
./tests/window_lifecycle
./desktop-pet --verify "$OUT/audit.log" --quit-after 16 >"$OUT/pet.out" 2>"$OUT/pet.err" &
PET=$!
for i in {1..40}; do
  if [[ -s "$OUT/audit.log" ]]; then break; fi
  kill -0 "$PET"
  sleep .1
done
test -s "$OUT/audit.log"
for i in {1..3}; do
  ./tests/window_lifecycle --inject
  sleep 1.2
  if ! kill -0 "$PET"; then cat "$OUT/pet.err" >&2; exit 1; fi
done
# Simulate the recovery socket disappearing, without changing the singleton
# lock. A duplicate launch should use the X11 selection and open the existing
# process's recovery dialog rather than silently succeed.
rm -f "$XDG_RUNTIME_DIR/dereqina-pet.recover"
./desktop-pet
recovery=""
for i in {1..30}; do
  recovery=$(xdotool search --onlyvisible --name '^桌寵 · 恢復控制$' | head -1 || true)
  [[ -n "$recovery" ]] && break
  sleep .1
done
if [[ -z "$recovery" ]]; then echo "Recovery dialog was not displayed" >&2; cat "$OUT/pet.err" >&2; exit 1; fi
xdotool windowfocus --sync "$recovery" key Escape
for i in {1..20}; do
  if ! xdotool search --onlyvisible --name '^桌寵 · 恢復控制$' >/dev/null; then break; fi
  sleep .1
done
if xdotool search --onlyvisible --name '^桌寵 · 恢復控制$' >/dev/null; then echo "Recovery dialog failed to close" >&2; exit 1; fi
echo "PASS second-launch recovery when socket is missing"
if ! wait "$PET"; then cat "$OUT/pet.err" >&2; exit 1; fi
PET=
if grep -q 'BadWindow\|BadDrawable' "$OUT/pet.err"; then cat "$OUT/pet.err" >&2; exit 1; fi
echo "PASS real pet survived repeated destroyed foreground-window IDs and exited 0"
