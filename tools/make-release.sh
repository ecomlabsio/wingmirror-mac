#!/bin/sh
# make-release: builds dist/Wingmirror-<version>.dmg, a disk image to hand to another Mac.
#
#   tools/make-release.sh <version>                          e.g. tools/make-release.sh 1.1.0
#
# Environment:
#   WINGMIRROR_SIGN_IDENTITY   a "Developer ID Application: ..." name or its hash. The app and
#                              the image are signed with it.
#   WINGMIRROR_NOTARY_PROFILE  the name of a keychain profile saved with
#                              `xcrun notarytool store-credentials`. The image is sent to Apple
#                              for notarisation and the ticket stapled to it. Needs the identity.
#   WINGMIRROR_BUILD           the build number, as for tools/make-app.sh.
#
# Without a Developer ID the image is unsigned. That is enough to try the packaging on this
# Mac, but Gatekeeper warns about it anywhere else, so it is not something to hand out.
#
# The app is built by tools/make-app.sh into a temporary folder, never into ~/Applications, so a
# copy that is installed and running is left alone. The image holds Wingmirror.app and a link
# to /Applications: installing is dragging one onto the other.

set -eu
cd "$(dirname "$0")/.."

if [ "$#" -ne 1 ]; then
  echo "usage: tools/make-release.sh <version>" >&2
  exit 2
fi
VERSION="$1"
case "$VERSION" in
  ""|*[!0-9.]*|.*|*.|*..*)
    echo "the version must be digits and dots, such as 1.1.0, not \"$VERSION\"" >&2; exit 2 ;;
esac

IDENTITY="${WINGMIRROR_SIGN_IDENTITY:-}"
# Leave the environment variable intact for make-app, which skips identity lookup for "-".
if [ "$IDENTITY" = "-" ]; then IDENTITY=""; fi
PROFILE="${WINGMIRROR_NOTARY_PROFILE:-}"
if [ -n "$PROFILE" ] && [ -z "$IDENTITY" ]; then
  echo "WINGMIRROR_NOTARY_PROFILE is set but WINGMIRROR_SIGN_IDENTITY is not." >&2
  echo "Apple only notarises software signed with a Developer ID, so nothing was built." >&2
  exit 2
fi

if [ -n "$IDENTITY" ]; then
  if ! security find-identity -v -p codesigning | awk -v wanted="$IDENTITY" '
    /"Developer ID Application: / {
      name = $0
      sub(/^[^"]*"/, "", name)
      sub(/"$/, "", name)
      if (name == wanted || toupper($2) == toupper(wanted)) found=1
    }
    END { exit !found }'; then
    echo "No matching valid Developer ID Application certificate with its private key." >&2
    exit 2
  fi
fi
mkdir -p dist
STAGE="$(mktemp -d "$(pwd -P)/dist/.release.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

# Everything in this folder ends up in the image, so it holds the app and the link only.
WINGMIRROR_VERSION="$VERSION" tools/make-app.sh "$STAGE/image"
ln -s /Applications "$STAGE/image/Applications"

DMG="$STAGE/Wingmirror-$VERSION.dmg"
# Build on the destination volume so a failed notarisation cannot replace a good image.
hdiutil create -quiet -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  -volname "Wingmirror $VERSION" -srcfolder "$STAGE/image" "$DMG"

if [ -n "$IDENTITY" ]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
fi

if [ -n "$PROFILE" ]; then
  echo "sending $DMG to Apple for notarisation; this usually takes a few minutes"
  if ! xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait > "$STAGE/notary.log" 2>&1; then
    cat "$STAGE/notary.log" >&2
    echo "the image could not be submitted; $DMG is signed but not notarised" >&2
    exit 1
  fi
  cat "$STAGE/notary.log"
  # A rejected submission still exits 0, so the answer has to be read.
  if ! grep -q "status: Accepted" "$STAGE/notary.log"; then
    echo "Apple did not accept the image; $DMG is signed but not notarised." >&2
    echo "The reasons are in: xcrun notarytool log <the id above> --keychain-profile \"$PROFILE\"" >&2
    exit 1
  fi
  xcrun stapler staple "$DMG"
  tools/verify-release.sh "$DMG" "$VERSION"
else
  tools/verify-release.sh "$DMG" "$VERSION" --local-test
fi

FINAL="dist/Wingmirror-$VERSION.dmg"
if [ -z "$PROFILE" ] && [ -e "$FINAL" ]; then
  echo "A disk image already exists. Move it aside before creating another test build." >&2
  exit 1
fi
mv -f "$DMG" "$FINAL"
DMG="$FINAL"

echo
if [ -n "$PROFILE" ]; then
  echo "Signed as $IDENTITY, notarised and stapled."
elif [ -n "$IDENTITY" ]; then
  echo "Signed as $IDENTITY but NOT notarised: Gatekeeper will still warn on other Macs."
  echo "Set WINGMIRROR_NOTARY_PROFILE to notarise it."
else
  echo "For testing only. This image is unsigned and has no notarisation."
  echo "Gatekeeper will warn about it, or refuse to open it, on any other Mac."
  echo "Set WINGMIRROR_SIGN_IDENTITY and WINGMIRROR_NOTARY_PROFILE for one that can be handed out."
fi
echo
echo "image:   $(pwd -P)/$DMG"
echo "size:    $(stat -f %z "$DMG" | awk '{ printf "%.1f MB (%d bytes)", $1 / 1000000, $1 }')"
echo "sha-256: $(shasum -a 256 "$DMG" | awk '{ print $1 }')"
