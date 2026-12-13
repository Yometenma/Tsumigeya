#!/usr/bin/env bash
set -euo pipefail

# 构建并打包未签名 Tsumigeya iOS .ipa（无需付费开发者账号，可用于自签工具或 Xcode 真机重签）。
# 用法：TSUMIGEYA_VERSION=1.2.3 ./scripts/package-ios-unsigned.sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
if [ -z "${TSUMIGEYA_VERSION:-}" ]; then
    echo "请显式传入 TSUMIGEYA_VERSION（例如 TSUMIGEYA_VERSION=1.2.3 ./scripts/package-ios-unsigned.sh）" >&2
    exit 1
fi
VERSION="$TSUMIGEYA_VERSION"
DERIVED_DATA="/tmp/tsmg-ios-derived"
STAGE_DIR="/tmp/tsmg-ios-ipa-stage"
DIST_DIR="$IOS_ROOT/dist"
IPA_PATH="$DIST_DIR/Tsumigeya-${VERSION}-unsigned.ipa"

cleanup() {
    rm -rf "$DERIVED_DATA" "$STAGE_DIR"
}
trap cleanup EXIT

mkdir -p "$DIST_DIR" "$STAGE_DIR/Payload"

xcodebuild \
    -project "$IOS_ROOT/TsumigeyaIOS.xcodeproj" \
    -scheme TsumigeyaIOS \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -derivedDataPath "$DERIVED_DATA" \
    MARKETING_VERSION="$VERSION" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    clean build

APP_PATH="$DERIVED_DATA/Build/Products/Release-iphoneos/Tsumigeya.app"
if [ ! -d "$APP_PATH" ]; then
    echo "未找到构建产物: $APP_PATH" >&2
    exit 1
fi

cp -R "$APP_PATH" "$STAGE_DIR/Payload/"
rm -f "$IPA_PATH"

(
    cd "$STAGE_DIR"
    /usr/bin/zip -qry "$IPA_PATH" Payload
)

echo "已生成未签名 IPA: $IPA_PATH"
