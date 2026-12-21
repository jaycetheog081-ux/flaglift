#!/usr/bin/env bash
# Builds an unsigned arm64 IPA at build/FlagLift.ipa.
# Sign it with ESign, AltStore, SideStore, or Xcode afterwards.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-Release}"

bash scripts/fetch_airlift.sh

if ! command -v xcodegen >/dev/null 2>&1; then
    echo "xcodegen not found. Install with: brew install xcodegen" >&2
    exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "xcodebuild not found. Run this on macOS with Xcode installed." >&2
    exit 1
fi

xcodegen generate --spec project.yml

rm -rf build/DerivedData build/Payload build/FlagLift.app build/FlagLift.ipa
mkdir -p build

xcodebuild \
    -project FlagLift.xcodeproj \
    -scheme FlagLift \
    -configuration "$CONFIG" \
    -derivedDataPath build/DerivedData \
    -destination 'generic/platform=iOS' \
    clean build \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGN_ENTITLEMENTS=""

APP_PATH="$(find build/DerivedData/Build/Products -name 'FlagLift.app' -type d | head -n 1)"
if [[ -z "${APP_PATH}" ]] || [[ ! -d "${APP_PATH}" ]]; then
    echo "error: FlagLift.app not found in DerivedData" >&2
    exit 1
fi

mkdir -p build/Payload
cp -R "$APP_PATH" build/Payload/FlagLift.app
rm -rf build/Payload/FlagLift.app/_CodeSignature build/Payload/FlagLift.app/embedded.mobileprovision

(cd build && zip -qr FlagLift.ipa Payload)
rm -rf build/Payload

echo "Built: ${ROOT}/build/FlagLift.ipa"
ls -lh "${ROOT}/build/FlagLift.ipa"
