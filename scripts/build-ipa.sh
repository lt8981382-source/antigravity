#!/usr/bin/env bash
# Build an UNSIGNED .ipa on a Mac with Xcode + XcodeGen installed.
# Produces dist/AntigravityAI-unsigned.ipa and a sha256 file.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS="$ROOT/iOS"
DIST="$ROOT/dist"

command -v xcodebuild >/dev/null 2>&1 || {
  echo "xcodebuild not found. Run this on macOS with Xcode 15+." >&2
  exit 1
}

command -v xcodegen >/dev/null 2>&1 || {
  echo "xcodegen not found. Install with: brew install xcodegen" >&2
  exit 1
}

echo "==> Generating Xcode project"
(cd "$IOS" && xcodegen generate)

echo "==> Building Release for iphoneos without signing"
(cd "$IOS" && xcodebuild \
  -project AntigravityAI.xcodeproj \
  -scheme AntigravityAI \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build)

APP="$IOS/build/Build/Products/Release-iphoneos/AntigravityAI.app"
[ -d "$APP" ] || { echo "App bundle missing: $APP" >&2; exit 1; }
[ -f "$APP/AntigravityAI" ] || { echo "Executable missing in app bundle" >&2; exit 1; }

echo "==> Packaging IPA"
# Only clean our own outputs; never delete unrelated files in dist/ (e.g. source zip).
mkdir -p "$DIST"
rm -rf "$DIST/Payload"
rm -f "$DIST/AntigravityAI-unsigned.ipa" "$DIST/AntigravityAI-unsigned.ipa.sha256"
mkdir -p "$DIST/Payload"
cp -R "$APP" "$DIST/Payload/"
(cd "$DIST" && zip -qry AntigravityAI-unsigned.ipa Payload)
shasum -a 256 "$DIST/AntigravityAI-unsigned.ipa" > "$DIST/AntigravityAI-unsigned.ipa.sha256"

echo "==> Done"
ls -lh "$DIST"
echo "The IPA is UNSIGNED. Sign it with your own certificate before installing."
