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
./desktop-pet --verify "$OUT/audit.log" --quit-after 9 >"$OUT/pet.out" 2>"$OUT/pet.err" &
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
if ! wait "$PET"; then cat "$OUT/pet.err" >&2; exit 1; fi
PET=
if grep -q 'BadWindow\|BadDrawable' "$OUT/pet.err"; then cat "$OUT/pet.err" >&2; exit 1; fi
echo "PASS real pet survived repeated destroyed foreground-window IDs and exited 0"
