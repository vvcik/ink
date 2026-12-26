#!/bin/bash
# ink 本地构建未签名 IPA（在 Mac 上运行）
set -e
cd "$(dirname "$0")"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "未找到 xcodegen，正在用 Homebrew 安装…"
  brew install xcodegen
fi

echo "生成 Xcode 工程…"
xcodegen generate

echo "构建中（未签名）…"
xcodebuild \
  -project XiangSeReader.xcodeproj \
  -scheme XiangSeReader \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP_PATH="build/Build/Products/Release-iphoneos/XiangSeReader.app"
if [ ! -d "$APP_PATH" ]; then
  echo "构建失败：未找到 .app 产物"
  exit 1
fi

rm -rf Payload ink-unsigned.ipa
mkdir Payload
cp -R "$APP_PATH" Payload/
zip -qry -9 ink-unsigned.ipa Payload
rm -rf Payload

echo "完成：$(pwd)/ink-unsigned.ipa（$(du -h ink-unsigned.ipa | cut -f1)）"
open -R ink-unsigned.ipa
