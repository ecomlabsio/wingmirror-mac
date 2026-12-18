#!/bin/sh
# Verify the final image and the app inside it, without launching or installing it.
#   tools/verify-release.sh dist/Wingmirror-1.1.0.dmg 1.1.0 [--local-test]
set -eu
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || { [ "$#" -eq 3 ] && [ "$3" != "--local-test" ]; }; then
  echo 'usage: tools/verify-release.sh image.dmg version [--local-test]' >&2
  exit 2
fi
image="$1"
version="$2"
test -s "$image" || { echo "Missing disk image: $image" >&2; exit 1; }
mount="$(mktemp -d)"
attached=0
cleanup() {
  if [ "$attached" = 1 ]; then hdiutil detach -quiet "$mount" || echo "Eject $mount manually." >&2; fi
  rmdir "$mount" 2>/dev/null || :
}
trap cleanup EXIT
hdiutil verify -quiet "$image"
if [ "$#" = 2 ]; then
  codesign --verify --strict --verbose=2 "$image"
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
fi
hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mount" "$image" >/dev/null
attached=1
app="$mount/Wingmirror.app"
plist="$app/Contents/Info.plist"
test -d "$app" && test ! -L "$app" || { echo "Missing app bundle" >&2; exit 1; }
test "$(readlink "$mount/Applications")" = /Applications || { echo "Incorrect Applications link" >&2; exit 1; }
check_value() {
  actual="$(plutil -extract "$1" raw "$plist")"
  if [ "$actual" != "$2" ]; then echo "Unexpected $1: $actual (expected $2)" >&2; exit 1; fi
}
check_value CFBundleIdentifier app.wingmirror.Wingmirror
check_value CFBundleShortVersionString "$version"
if [ -n "${WINGMIRROR_BUILD:-}" ]; then check_value CFBundleVersion "$WINGMIRROR_BUILD"; fi
check_value LSMinimumSystemVersion 14.0
check_value CFBundleExecutable Wingmirror
test -s "$app/Contents/Resources/Wingmirror.icns"
test -s "$app/Contents/Resources/LICENSE"
check_resource() {
  bundle="$app/Contents/Resources/Wingmirror_Wingmirror$1.bundle"
  if [ ! -s "$bundle/Contents/Resources/Resources/$2" ] && [ ! -s "$bundle/Resources/$2" ]; then
    echo "Missing $1 resource $2" >&2
    exit 1
  fi
}
check_resource Hooks grok-build-hook.sh
check_resource Hooks wingmirror-progress/SKILL.md
check_resource Hooks wingmirror-progress/scripts/progress.sh
check_resource Panel web/index.html
check_resource Panel web/host.js
check_resource Panel web/layout-editor.js
check_resource Panel web/sdk/backdrop.js
check_resource Panel web/sdk/motion.js
check_resource Panel web/sdk/twgl.min.js
check_resource Panel widgets/ambient/index.html
check_resource Panel widgets/agents/index.html
for hook in claude-statusline codex-hook codex-notify copilot-hook cursor-hook; do
  check_resource Hooks "$hook.sh"
done
lipo "$app/Contents/MacOS/Wingmirror" -verify_arch arm64
codesign --verify --strict --deep --verbose=2 "$app"
if [ "$#" = 2 ]; then
  for item in "$image" "$app"; do
    codesign -dv --verbose=4 "$item" 2>&1 | grep -q '^Authority=Developer ID Application:' || {
      echo "Expected Developer ID Application signature on $item" >&2; exit 1; }
  done
  team() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
  owner="$(team "$app")"
  test -n "$owner" && test "$owner" = "$(team "$image")" || { echo "Signing team mismatch" >&2; exit 1; }
  codesign -dv --verbose=4 "$app" 2>&1 | grep -Eq 'flags=.*runtime' || { echo "Missing hardened runtime" >&2; exit 1; }
  spctl --assess --type execute --verbose=2 "$app"
  echo "Verified notarised Wingmirror $version, image, app, signature and Gatekeeper."
else
  echo "Local packaging check only. Distribution eligibility was not tested."
fi
shasum -a 256 "$image"
