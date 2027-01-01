#!/bin/sh
# Compatibility entry for the existing macOS CI job.
set -eu
cd "$(dirname "$0")"
tests="$(mktemp -d)"
trap 'rm -rf "$tests"' EXIT
bash build.sh
app="../桌寵.app"
plutil -lint "$app/Contents/Info.plist"
codesign --verify --strict "$app"
python3 verification/pack-check.py
swiftc -O -parse-as-library -target arm64-apple-macos13.0 src/Safety.swift tests/safety_tests.swift -o "$tests"/dereqina-safety-tests
"$tests"/dereqina-safety-tests
rules="src/Product.swift src/Polish.swift src/VisibilityRules.swift"
swiftc -O -parse-as-library -target arm64-apple-macos13.0 $rules src/AppInfo.swift src/StatusPresentation.swift src/HoverBar.swift src/SettingsText.swift tests/product_tests.swift -o "$tests"/dereqina-product-tests
"$tests"/dereqina-product-tests
swiftc -O -parse-as-library -target arm64-apple-macos13.0 $rules src/TimingRules.swift src/TransitionRules.swift src/InteractionRules.swift \
  src/LandingRules.swift src/ReminderRules.swift src/EnergyRules.swift src/PackPaths.swift src/MotionMath.swift src/Rules.swift src/Behavior.swift src/DayClock.swift \
  src/Dialogue.swift src/DialogueParser.swift src/DialogueStore.swift src/LinePicker.swift src/BubbleLayout.swift tests/polish_tests.swift -o "$tests"/dereqina-polish-tests
swiftc -O -parse-as-library -target arm64-apple-macos13.0 src/ReleasePose.swift tests/release_pose_tests.swift -o "$tests"/release-pose-tests
"$tests"/release-pose-tests
"$tests"/dereqina-polish-tests
swiftc -O -parse-as-library -target arm64-apple-macos13.0 src/Safety.swift src/HoYoLAB.swift tests/hoyolab_tests.swift -o "$tests"/dereqina-hoyolab-tests
"$tests"/dereqina-hoyolab-tests
swiftc -O -parse-as-library -target arm64-apple-macos13.0 src/Safety.swift src/HoYoLAB.swift src/Polish.swift src/EnergyRules.swift src/PetRuntime.swift src/EnergySession.swift tests/session_tests.swift -o "$tests"/dereqina-session-tests
"$tests"/dereqina-session-tests
swiftc -parse -target arm64-apple-macos13.0 src/*.swift
archive=$(python3 ../.github/scripts/release_bundle.py artifact macos "${1:-}" ${GITHUB_OUTPUT:+--outputs "$GITHUB_OUTPUT"})
mkdir -p build
ditto -c -k --sequesterRsrc --keepParent "$app" "build/$archive"
