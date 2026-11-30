#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS_DIR="$ROOT_DIR/ios"
OUT_DIR="$ROOT_DIR/build"
DERIVED_DIR="$OUT_DIR/DerivedData"
APP_NAME="MyTalkingBob"

rm -rf "$OUT_DIR/Payload" "$OUT_DIR/${APP_NAME}.ipa" "$IOS_DIR/build"
mkdir -p "$OUT_DIR/Payload"

set +e
xcodebuild \
  -project "$IOS_DIR/${APP_NAME}.xcodeproj" \
  -target "$APP_NAME" \
  -configuration Release \
  -sdk iphoneos \
  SYMROOT="$DERIVED_DIR/Build/Products" \
  OBJROOT="$DERIVED_DIR/Build/Intermediates" \
  ARCHS=arm64 \
  IPHONEOS_DEPLOYMENT_TARGET=12.0 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build
XCODE_STATUS=$?
set -e

APP_PATH="$DERIVED_DIR/Build/Products/Release-iphoneos/${APP_NAME}.app"

if [[ $XCODE_STATUS -ne 0 || ! -d "$APP_PATH" ]]; then
  echo "xcodebuild could not finish (likely missing downloaded iOS Platform component for ibtool)."
  echo "Falling back to direct xcrun swiftc arm64 iOS 12.0 build..."
  APP_PATH="$OUT_DIR/${APP_NAME}.app"
  rm -rf "$APP_PATH"
  mkdir -p "$APP_PATH"

  xcrun --sdk iphoneos swiftc \
    -target arm64-apple-ios12.0 \
    -swift-version 5 \
    -O \
    -parse-as-library \
    -emit-executable \
    -o "$APP_PATH/${APP_NAME}" \
    "$IOS_DIR/${APP_NAME}/AppDelegate.swift" \
    "$IOS_DIR/${APP_NAME}/Models/"*.swift \
    "$IOS_DIR/${APP_NAME}/Services/"*.swift \
    "$IOS_DIR/${APP_NAME}/UI/"*.swift

  cp "$IOS_DIR/${APP_NAME}/Info.plist" "$APP_PATH/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable ${APP_NAME}" "$APP_PATH/Info.plist" || true
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.mytalkingbob.hub" "$APP_PATH/Info.plist" || true
  /usr/libexec/PlistBuddy -c "Set :CFBundleName ${APP_NAME}" "$APP_PATH/Info.plist" || true
  /usr/libexec/PlistBuddy -c "Add :MinimumOSVersion string 12.0" "$APP_PATH/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Set :MinimumOSVersion 12.0" "$APP_PATH/Info.plist"
  printf 'APPL????' > "$APP_PATH/PkgInfo"
fi

cp -R "$APP_PATH" "$OUT_DIR/Payload/"
(
  cd "$OUT_DIR"
  zip -qry "${APP_NAME}.ipa" Payload
)

echo "Built IPA: $OUT_DIR/${APP_NAME}.ipa"
