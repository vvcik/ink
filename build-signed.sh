#!/bin/bash
# ink 本地构建签名 IPA（.p12 证书 + .mobileprovision 描述文件）
# 使用前：
#   1. 双击 .p12 导入钥匙串（输入证书密码）
#   2. 双击 .mobileprovision 安装描述文件
#   3. 把下面四个变量填好（获取方法见 README 或聊天说明）
set -e
cd "$(dirname "$0")"

# ===== 填这里 =====
IDENTITY="Apple Distribution: Guangzhou Lingluzhe Network Technology Co., Ltd. (UF9C93V52M)"        # 证书名，如 "iPhone Distribution: XXXXX (TEAMID)"
PROFILE_NAME="202602041426367018850"    # 描述文件名称（Name 字段）
BUNDLE_ID="nsk-963.v-team.cn"       # 描述文件绑定的 Bundle ID（通配符可填 com.ink.novelreader）
TEAM_ID="UF9C93V52M"         # 团队 ID（证书名括号里的 10 位字符）
# ==================

if [ -z "$IDENTITY" ] || [ -z "$PROFILE_NAME" ] || [ -z "$BUNDLE_ID" ] || [ -z "$TEAM_ID" ]; then
  echo "请先打开 build-signed.sh，填好顶部的四个变量。"
  echo "查看证书名：  security find-identity -v -p codesigning"
  echo "查看描述文件：ls ~/Library/MobileDevice/Provisioning\\ Profiles/"
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "未找到 xcodegen，正在用 Homebrew 安装…"
  brew install xcodegen
fi

echo "生成 Xcode 工程…"
xcodegen generate

echo "构建签名中…"
xcodebuild \
  -project XiangSeReader.xcodeproj \
  -scheme XiangSeReader \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$IDENTITY" \
  PROVISIONING_PROFILE_SPECIFIER="$PROFILE_NAME" \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  build

APP_PATH="build/Build/Products/Release-iphoneos/XiangSeReader.app"
if [ ! -d "$APP_PATH" ]; then
  echo "构建失败：未找到 .app 产物"
  exit 1
fi

echo "验证签名…"
codesign -dv "$APP_PATH" 2>&1 | grep -E "Authority|TeamIdentifier" || true

rm -rf Payload ink.ipa
mkdir Payload
cp -R "$APP_PATH" Payload/
zip -qry -9 ink.ipa Payload
rm -rf Payload

echo "完成：$(pwd)/ink.ipa（$(du -h ink.ipa | cut -f1)）"
open -R ink.ipa
