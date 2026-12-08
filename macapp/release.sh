#!/bin/bash
# MeetingScribe 发布流水线：构建 → （可选）Developer ID 签名 → DMG → （可选）公证装订
#
# 与 build_macos.sh 的关系：先调用它完成编译与 ad-hoc 出包，本脚本只负责
# 「上线就绪」这一段：换成 Developer ID 身份、加 hardened runtime、
# 走 notarytool 公证并把票据装订进 DMG。
#
# 没有 Developer ID 证书时不会失败 —— 产出 ad-hoc 包 + 明确的 Gatekeeper 提示，
# 供内测分发；正式对外分发必须补 Apple Developer 账号（见 RELEASE.md）。
#
# 用法：
#   bash release.sh
#   可选环境变量：
#     BUNDLE_ID=com.yourdomain.meetingscribe   替换分发 Bundle ID
#     RELEASE_VERSION=1.0.0 RELEASE_BUILD=2    覆盖版本号
#     APPLE_ID=xx  APP_PASSWORD=xxxx-xxxx-...  TEAM_ID=YYYYYYYYYY
#       （Apple ID + App 专用密码公证）
#     或 APPLE_API_KEY=/path/to/APIKey.p8 APPLE_API_KEY_ID=... APPLE_API_ISSUER=...
#       （App Store Connect API 密钥公证，CI 推荐）

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MeetingScribe"
OUT="release"
APP=".build/${APP_NAME}.app"
PLIST="${APP}/Contents/Info.plist"

# 发布包一律不内置 Key（商业化口径，见 RELEASE.md 第 4 节）：没显式设过
# 环境变量就置空，阻断 build_macos.sh 向 ~/.meetingscribe/api_key 的回落。
# 要出自用带 Key 的内测包，须显式 export 一个非空 MEETINGSCRIBE_API_KEY。
if [ -z "${MEETINGSCRIBE_API_KEY+set}" ]; then
  export MEETINGSCRIBE_API_KEY=""
  echo "    发布模式：不内置 API Key（用户自带 Key，或后续兑换码激活）"
fi

echo "==> 第一步：完整构建（编译 + ad-hoc DMG）"
bash build_macos.sh

echo "==> 第二步：按发布参数覆写 Info.plist"
if [ -n "${BUNDLE_ID:-}" ]; then
  plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$PLIST"
  echo "    Bundle ID → $BUNDLE_ID"
fi
if [ -n "${RELEASE_VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$RELEASE_VERSION" "$PLIST"
fi
if [ -n "${RELEASE_BUILD:-}" ]; then
  plutil -replace CFBundleVersion -string "$RELEASE_BUILD" "$PLIST"
fi
plutil -lint "$PLIST" >/dev/null
VERSION=$(plutil -extract CFBundleShortVersionString raw "$PLIST")
BUILD_NO=$(plutil -extract CFBundleVersion raw "$PLIST")

# 找 Developer ID Application 证书
IDENTITY=$(security find-identity -v -p codesigning | \
  grep -m1 '"Developer ID Application' | sed 's/.*"\(.*\)"/\1/' || true)

mkdir -p "$OUT"
DMG="${OUT}/${APP_NAME}-${VERSION}-arm64.dmg"

if [ -z "$IDENTITY" ]; then
  echo
  echo "==> ⚠️ 未找到 Developer ID Application 证书，走 ad-hoc 内测通道"
  echo "    ad-hoc 签名没有稳定身份，每次构建的 TeamIdentifier 都是随机值，"
  echo "    macOS 的 TCC（麦克风）与钥匙串授权会被视为不同 App 反复弹窗；"
  echo "    从网络下载的用户还会被 Gatekeeper 拦截，需右键-打开绕过。"
  echo "    正式对外分发前必须补 Developer ID + 公证，步骤见 RELEASE.md。"
  # 重打 DMG（Info.plist 可能已覆写）
  rm -rf .build/stage "$DMG"
  mkdir -p .build/stage
  cp -R "$APP" .build/stage/
  ln -sf /Applications .build/stage/Applications
  # ad-hoc 重签（覆写 plist 会使旧签名失效）
  codesign --force --sign - "$APP/Contents/MacOS/${APP_NAME}"
  codesign --force --sign - "$APP"
  hdiutil create -srcfolder .build/stage -volname "$APP_NAME" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG" >/dev/null
  echo "$DMG" > "$OUT/latest.txt"
  echo "    产出：$DMG ($(du -sh "$DMG" | cut -f1)) —— 仅限内测"
  exit 0
fi

echo "==> 第三步：Developer ID 签名（hardened runtime）"
echo "    身份：$IDENTITY"
codesign --force --options runtime --timestamp \
  --entitlements release.entitlements \
  --sign "$IDENTITY" "$APP/Contents/MacOS/${APP_NAME}"
codesign --force --options runtime --timestamp \
  --entitlements release.entitlements \
  --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> 第四步：重打 DMG（签名后的 App）"
rm -rf .build/stage "$DMG"
mkdir -p .build/stage
cp -R "$APP" .build/stage/
ln -sf /Applications .build/stage/Applications
hdiutil create -srcfolder .build/stage -volname "$APP_NAME" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG" >/dev/null

# 判断有没有公证凭据
HAVE_NOTARY_CREDS=0
if [ -n "${APPLE_API_KEY:-}" ] && [ -n "${APPLE_API_KEY_ID:-}" ] && [ -n "${APPLE_API_ISSUER:-}" ]; then
  HAVE_NOTARY_CREDS=1
  NOTARY_ARGS=(--key "$APPLE_API_KEY" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER")
elif [ -n "${APPLE_ID:-}" ] && [ -n "${APP_PASSWORD:-}" ] && [ -n "${TEAM_ID:-}" ]; then
  HAVE_NOTARY_CREDS=1
  NOTARY_ARGS=(--apple-id "$APPLE_ID" --password "$APP_PASSWORD" --team-id "$TEAM_ID")
fi

if [ "$HAVE_NOTARY_CREDS" = "0" ]; then
  echo
  echo "==> ⚠️ 已 Developer ID 签名，但未提供公证凭据（跳过 notarize）。"
  echo "    设置 APPLE_ID/APP_PASSWORD/TEAM_ID 或 API 密钥三件套后重跑本脚本。"
  echo "$DMG" > "$OUT/latest.txt"
  exit 0
fi

echo "==> 第五步：notarytool 公证（约 1-5 分钟）"
xcrun notarytool submit "$DMG" "${NOTARY_ARGS[@]}" --wait --log-as-json-path "$OUT/notary-log.json"

echo "==> 第六步：装订票据 + 最终校验"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature -vv "$DMG" || true
echo "$DMG" > "$OUT/latest.txt"
echo
echo "==> 发布就绪：$DMG"
echo "    用户双击安装即可，无 Gatekeeper 拦截。"
