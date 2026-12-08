#!/bin/bash
# Generate the Xcode project, build a universal app, ad-hoc sign it, and make a disk image.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

if [[ ! -x "Vendor/ffmpeg" ]]; then
  echo "Build ffmpeg first (scripts/build-ffmpeg.sh)."
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi

echo "---- Xcode ----"
xcodebuild -version
xcodegen generate

echo "---- compile ----"
xcodebuild \
  -project MP4toMP3.xcodeproj \
  -scheme MP4toMP3 \
  -configuration Release \
  -destination "platform=macOS" \
  -derivedDataPath "$ROOT/build" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  MACOSX_DEPLOYMENT_TARGET=12.0 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP="$ROOT/build/Build/Products/Release/MP4 to MP3.app"
if [[ ! -d "$APP" ]]; then
  echo "Built app not found at $APP"
  find "$ROOT/build/Build/Products" -name "*.app" -maxdepth 3 || true
  exit 1
fi

echo "---- bundle ffmpeg and licenses ----"
mkdir -p "$APP/Contents/Resources/Licenses"
cp "Vendor/ffmpeg" "$APP/Contents/Resources/ffmpeg"
chmod 755 "$APP/Contents/Resources/ffmpeg"
cp -R Vendor/licenses/. "$APP/Contents/Resources/Licenses/"
cp Resources/ThirdPartyNotices.txt "$APP/Contents/Resources/ThirdPartyNotices.txt"

# Clear extra attributes, then sign the nested binary before the app bundle.
xattr -cr "$APP" || true
codesign --force --sign - "$APP/Contents/Resources/ffmpeg"
codesign --force --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Ad-hoc signature verified."

# Gatekeeper will reject this on purpose: there is no Developer ID certificate.
spctl --assess --type execute --verbose=2 "$APP" || echo "spctl rejection is expected for an ad-hoc signature."

echo "---- architectures ----"
lipo -info "$APP/Contents/MacOS/MP4 to MP3"
lipo -info "$APP/Contents/Resources/ffmpeg"
vtool -show-build "$APP/Contents/MacOS/MP4 to MP3"
/usr/libexec/PlistBuddy -c "Print :CFBundleDisplayName" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$APP/Contents/Info.plist"

echo "---- disk image ----"
STAGE="$ROOT/dist/stage"
rm -rf "$ROOT/dist"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
# The copy can drop the signature's seal if resource forks are added. Sign again.
xattr -cr "$STAGE/MP4 to MP3.app" || true
codesign --force --sign - "$STAGE/MP4 to MP3.app/Contents/Resources/ffmpeg"
codesign --force --sign - "$STAGE/MP4 to MP3.app"

OUTPUT="$ROOT/dist/MP4-to-MP3.dmg"
rm -f "$OUTPUT"
if ! command -v create-dmg >/dev/null 2>&1; then
  brew install create-dmg
fi
set +e
create-dmg \
  --volname "MP4 to MP3" \
  --background "$ROOT/packaging/dmg-background.png" \
  --window-pos 200 120 \
  --window-size 640 420 \
  --icon-size 120 \
  --icon "MP4 to MP3.app" 160 210 \
  --hide-extension "MP4 to MP3.app" \
  --app-drop-link 480 210 \
  --no-internet-enable \
  "$OUTPUT" \
  "$STAGE"
status=$?
set -e
if [[ ! -f "$OUTPUT" ]] || [[ "$(stat -f%z "$OUTPUT")" -lt 100000 ]]; then
  echo "create-dmg did not produce a usable disk image (status $status). Falling back to hdiutil."
  rm -f "$OUTPUT"
  ln -sfn /Applications "$STAGE/Applications"
  hdiutil create -volname "MP4 to MP3" -srcfolder "$STAGE" -ov -format UDZO "$OUTPUT"
fi

echo "Disk image: $OUTPUT ($(stat -f%z "$OUTPUT") bytes)"
