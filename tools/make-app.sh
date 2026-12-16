#!/bin/sh
# make-app: builds Wingmirror.app from a release build.
#
#   tools/make-app.sh [--restart] [destination folder]      default: ~/Applications
#
# Environment:
#   WINGMIRROR_VERSION        the version shown in Finder and About        default: Wingmirror --version
#   WINGMIRROR_BUILD          the build number                             default: the commit count
#   WINGMIRROR_SIGN_IDENTITY  a Developer ID name or hash, or - for an ad hoc test build
#
# Without WINGMIRROR_SIGN_IDENTITY the app is signed for use on this Mac. macOS ties the Input
# Monitoring permission to the signature. If tools/make-dev-identity.sh has been run, the build is
# signed with the "Wingmirror Development" identity it made, the same every time, and the
# permission survives rebuilds. Otherwise it is signed ad hoc, which is different for every
# build, and the permission has to be allowed again after each one. Signed with a Developer ID
# the app also gets the hardened runtime and a secure timestamp, which notarisation needs (see
# tools/make-release.sh).
#
# The icon is drawn by tools/make-icon.swift. If that fails the build carries on without one.
#
# A copy that is already running keeps running the old program, but would serve the new web
# files from the replaced bundle. By default it is left alone and the script says so; with
# --restart the menu app is asked to quit and the new build opened. Existing MCP helpers
# stay alive. Clients pick up the new helper on their next connection.

set -eu
cd "$(dirname "$0")/.."
RESTART=0
DEST=""
for argument in "$@"; do
  case "$argument" in
    --restart) RESTART=1 ;;
    -*) echo "usage: tools/make-app.sh [--restart] [destination folder]" >&2; exit 2 ;;
    *) DEST="$argument" ;;
  esac
done
DEST="${DEST:-$HOME/Applications}"

swift build -c release
BUILD="$(swift build -c release --show-bin-path)"
VERSION="${WINGMIRROR_VERSION:-$("$BUILD/Wingmirror" --version)}"
BUILD_NUMBER="${WINGMIRROR_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
IDENTITY="${WINGMIRROR_SIGN_IDENTITY:-}"
# The identity made by tools/make-dev-identity.sh, if it is in the keychain.
DEV_IDENTITY=""
if [ "$IDENTITY" = "-" ]; then
  # A packaging test can use temporary ad hoc signatures without touching the keychain.
  IDENTITY=""
elif [ -z "$IDENTITY" ] && security find-identity -p codesigning 2>/dev/null | grep -q '"Wingmirror Development"'; then
  DEV_IDENTITY="Wingmirror Development"
fi
# Both go into Info.plist as they are, and macOS wants numbers separated by dots.
for number in "$VERSION" "$BUILD_NUMBER"; do
  case "$number" in
    ""|*[!0-9.]*|.*|*.|*..*)
      echo "version and build number must be digits and dots, not \"$number\"" >&2; exit 2 ;;
  esac
done

mkdir -p "$DEST"
# Absolute, for comparison to the registered app's bundle URL.
DEST="$(cd "$DEST" && pwd -P)"
APP="$DEST/Wingmirror.app"

# The replacement and the old bundle must be on the same volume for an atomic exchange.
STAGE="$(mktemp -d "$DEST/.Wingmirror-build.XXXXXXXX")"
trap 'rm -r "$STAGE"' EXIT
swiftc tools/install/BundleInstaller.swift tools/install/main.swift -o "$STAGE/install"
mkdir -p "$STAGE/Wingmirror.app/Contents/MacOS" "$STAGE/Wingmirror.app/Contents/Resources"
cp "$BUILD/Wingmirror" "$STAGE/Wingmirror.app/Contents/MacOS/Wingmirror"
cp LICENSE "$STAGE/Wingmirror.app/Contents/Resources/LICENSE"
# The web app, fonts, built-in widgets and hook scripts travel as resource bundles.
for bundle in "$BUILD"/Wingmirror_*.bundle; do
  cp -R "$bundle" "$STAGE/Wingmirror.app/Contents/Resources/"
done

ICON_KEY=""
if swift tools/make-icon.swift "$STAGE/Wingmirror.app/Contents/Resources/Wingmirror.icns"; then
  ICON_KEY="<key>CFBundleIconFile</key><string>Wingmirror</string>"
else
  echo "the icon could not be drawn, so this build has none" >&2
  rm -f "$STAGE/Wingmirror.app/Contents/Resources/Wingmirror.icns"
fi

# Unquoted, so the shell fills in the values; nothing else in it may contain \$ or a backquote.
cat > "$STAGE/Wingmirror.app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.wingmirror.Wingmirror</string>
  <key>CFBundleName</key><string>Wingmirror</string>
  <key>CFBundleDisplayName</key><string>Wingmirror</string>
  <key>CFBundleExecutable</key><string>Wingmirror</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  $ICON_KEY
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Wingmirror brings the terminal window of the agent session you tapped to the front.</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 Ecomlabs</string>
</dict>
</plist>
PLIST

if [ -n "$IDENTITY" ]; then
  # Inside out: each resource bundle first, then the app, whose seal covers them. --deep would
  # do it in one go, but it applies the app's options to everything and Apple advises against it.
  for bundle in "$STAGE/Wingmirror.app/Contents/Resources"/Wingmirror_*.bundle; do
    codesign --force --timestamp --sign "$IDENTITY" "$bundle" >/dev/null
  done
  # Under the hardened runtime an app may only send Apple events it is entitled to, and the
  # Terminal button sends them to bring a session's own window forward.
  cat > "$STAGE/entitlements.plist" <<'ENTITLEMENTS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.automation.apple-events</key><true/>
</dict>
</plist>
ENTITLEMENTS
  codesign --force --options runtime --timestamp --entitlements "$STAGE/entitlements.plist" --sign "$IDENTITY" "$STAGE/Wingmirror.app" >/dev/null
elif [ -n "$DEV_IDENTITY" ]; then
  # The same identity every build, so macOS sees the same app. No hardened runtime and no
  # timestamp: those are for a build that leaves this Mac.
  for bundle in "$STAGE/Wingmirror.app/Contents/Resources"/Wingmirror_*.bundle; do
    codesign --force --sign "$DEV_IDENTITY" "$bundle" >/dev/null
  done
  codesign --force --sign "$DEV_IDENTITY" "$STAGE/Wingmirror.app" >/dev/null
else
  codesign --force --deep --sign - "$STAGE/Wingmirror.app" >/dev/null
fi

# During the exchange, the stage may hold the only remaining copy of the old build.
# Keep it for recovery if interrupted or the install helper fails.
trap - EXIT
if ! WAS_RUNNING="$("$STAGE/install" "$STAGE/Wingmirror.app" "$APP" "$RESTART")"; then
  echo "Install failed. Build files were kept at $STAGE" >&2
  exit 1
fi
trap 'rm -r "$STAGE"' EXIT
if [ -n "$IDENTITY" ]; then
  echo "built $APP ($VERSION, build $BUILD_NUMBER, signed as $IDENTITY)"
elif [ -n "$DEV_IDENTITY" ]; then
  echo "built $APP ($VERSION, build $BUILD_NUMBER, signed with the development identity)"
else
  echo "built $APP ($VERSION, build $BUILD_NUMBER, signed ad hoc)"
fi

if [ -n "$WAS_RUNNING" ]; then
  if [ "$RESTART" = 1 ]; then
    open "$APP"
    echo "Wingmirror was quit and the new build opened."
    # A build signed with a real identity keeps the permission it was given.
    if [ -z "$IDENTITY" ] && [ -z "$DEV_IDENTITY" ]; then
      echo "macOS will ask for Input Monitoring again: touch stays off until it is allowed."
      echo "(tools/make-dev-identity.sh, run once, stops this happening after every build.)"
    fi
  else
    echo
    echo "NOTE: Wingmirror is still running from the build that was just replaced."
    echo "Quit it from its menu and open it again to use this build (or run this with --restart)."
    if [ -z "$IDENTITY" ] && [ -z "$DEV_IDENTITY" ]; then
      echo "macOS will ask for Input Monitoring again when it reopens: touch stays off until it is allowed."
    fi
  fi
fi
