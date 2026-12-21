#!/usr/bin/env bash
# Builds an unsigned arm64 IPA at build/HotSlop.ipa.
# Sign it with ESign, AltStore, SideStore, or Xcode afterwards.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-Release}"

if ! command -v xcodegen >/dev/null 2>&1; then
    echo "xcodegen not found. Install with: brew install xcodegen" >&2
    exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "xcodebuild not found. Run this on macOS with Xcode installed." >&2
    exit 1
fi

xcodegen generate --spec project.yml

rm -rf build/DerivedData build/Payload build/HotSlop.app build/HotSlop.ipa
mkdir -p build

xcodebuild \
    -project HotSlop.xcodeproj \
    -scheme HotSlop \
    -configuration "$CONFIG" \
    -derivedDataPath build/DerivedData \
    -destination 'generic/platform=iOS' \
    clean build \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGN_ENTITLEMENTS=""

APP_PATH="$(find build/DerivedData/Build/Products -name 'HotSlop.app' -type d | head -n 1)"
if [[ -z "${APP_PATH}" ]] || [[ ! -d "${APP_PATH}" ]]; then
    echo "error: HotSlop.app not found in DerivedData" >&2
    exit 1
fi

mkdir -p build/Payload
cp -R "$APP_PATH" build/Payload/HotSlop.app
rm -rf build/Payload/HotSlop.app/_CodeSignature build/Payload/HotSlop.app/embedded.mobileprovision

(cd build && zip -qr HotSlop.ipa Payload)
rm -rf build/Payload

echo "Built: ${ROOT}/build/HotSlop.ipa"
ls -lh "${ROOT}/build/HotSlop.ipa"
