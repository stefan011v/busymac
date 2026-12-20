#!/bin/zsh
# Builds, signs and packages BusyMac.
#
#   ./build.sh            -> build/BusyMac.app (signed)
#   ./build.sh dmg        -> also build/BusyMac-<version>.dmg (notarized when possible)
#   ./build.sh install    -> builds, copies to /Applications and launches
#
# Signing: uses SIGN_IDENTITY if set, otherwise the first "Developer ID Application"
# certificate in the keychain, otherwise "Apple Development" (works on this Mac only),
# otherwise ad-hoc.
# Notarization: needs a Developer ID certificate and a notarytool keychain profile
# (default name "busymac", override with NOTARY_PROFILE). Create it once with:
#   xcrun notarytool store-credentials busymac --apple-id <you@example.com> --team-id <TEAMID>
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
APP="build/BusyMac.app"
DMG="build/BusyMac-$VERSION.dmg"
NOTARY_PROFILE="${NOTARY_PROFILE:-busymac}"

# ---- pick a signing identity -------------------------------------------------
identities=$(security find-identity -v -p codesigning 2>/dev/null || true)
pick() { print -r -- "$identities" | grep -m1 "\"$1" | awk '{print $2}' || true; }
pick_name() { print -r -- "$identities" | grep -m1 "\"$1" | sed -E 's/.*"(.*)"/\1/' || true; }

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  SIGN="$SIGN_IDENTITY"; SIGN_NAME="$SIGN_IDENTITY"
elif [[ -n "$(pick 'Developer ID Application')" ]]; then
  SIGN=$(pick 'Developer ID Application'); SIGN_NAME=$(pick_name 'Developer ID Application')
elif [[ -n "$(pick 'Apple Development')" ]]; then
  SIGN=$(pick 'Apple Development'); SIGN_NAME=$(pick_name 'Apple Development')
else
  SIGN="-"; SIGN_NAME="ad-hoc"
fi
IS_DEVELOPER_ID=false
[[ "$SIGN_NAME" == Developer\ ID\ Application* ]] && IS_DEVELOPER_ID=true

# ---- build -------------------------------------------------------------------
echo "==> Building BusyMac $VERSION"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"

# Universal binary (Apple Silicon + Intel), macOS 13+
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" Sources/*.swift \
    -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement \
    -o "build/BusyMac-$arch"
done
lipo -create build/BusyMac-arm64 build/BusyMac-x86_64 -output "$APP/Contents/MacOS/BusyMac"
rm build/BusyMac-arm64 build/BusyMac-x86_64

# ---- sign --------------------------------------------------------------------
echo "==> Signing with: $SIGN_NAME"
sign_flags=(--force --options runtime)
$IS_DEVELOPER_ID && sign_flags+=(--timestamp)
codesign "${sign_flags[@]}" --sign "$SIGN" "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "==> Built $APP"

# ---- dmg ---------------------------------------------------------------------
make_dmg() {
  echo "==> Creating $DMG"
  local stage="build/dmg"
  rm -rf "$stage" "$DMG"
  mkdir -p "$stage"
  cp -R "$APP" "$stage/"
  ln -s /Applications "$stage/Applications"
  hdiutil create -volname "BusyMac $VERSION" -srcfolder "$stage" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$stage"
  codesign --force $($IS_DEVELOPER_ID && echo --timestamp) --sign "$SIGN" "$DMG"

  if ! $IS_DEVELOPER_ID; then
    echo "!! Not notarized: no \"Developer ID Application\" certificate found."
    echo "   This DMG installs without warnings only on Macs where your development certificate is trusted."
  elif ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "!! Not notarized: keychain profile \"$NOTARY_PROFILE\" not found. Create it with:"
    echo "   xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <apple-id> --team-id <team-id>"
  else
    echo "==> Notarizing (this takes a few minutes)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose "$DMG"
  fi
  echo "==> Done: $DMG"
}

case "${1:-}" in
  dmg) make_dmg ;;
  install)
    pkill -x BusyMac 2>/dev/null || true
    rm -rf /Applications/BusyMac.app
    cp -R "$APP" /Applications/
    open /Applications/BusyMac.app
    echo "==> Installed to /Applications and launched"
    ;;
  "") ;;
  *) echo "Unknown option: $1 (use dmg or install)"; exit 1 ;;
esac
