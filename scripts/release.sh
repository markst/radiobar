#!/bin/sh
# Builds, signs with Developer ID, notarizes and staples RadioBar, then writes build/dist/RadioBar-<version>.zip.
# Needs a "Developer ID Application" identity and a notarytool profile (see README).
set -eu

IDENTITY="${IDENTITY:-Developer ID Application: Mark Turner (R4JGMPEV35)}"
TEAM="${TEAM:-R4JGMPEV35}"
PROFILE="${NOTARY_PROFILE:-radiobar}"

cd "$(dirname "$0")/.."
xcodegen generate
rm -rf build/rel
xcodebuild -project RadioBar.xcodeproj -scheme RadioBar -configuration Release -derivedDataPath build/rel \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS="--timestamp" build

APP=build/rel/Build/Products/Release/RadioBar.app
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
codesign --verify --deep --strict --verbose=2 "$APP"

mkdir -p build/dist
ditto -c -k --sequesterRsrc --keepParent "$APP" build/dist/notarize.zip
xcrun notarytool submit build/dist/notarize.zip --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose=2 "$APP"

rm -f build/dist/notarize.zip "build/dist/RadioBar-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "build/dist/RadioBar-$VERSION.zip"
echo "build/dist/RadioBar-$VERSION.zip"
