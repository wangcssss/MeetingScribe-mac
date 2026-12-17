#!/bin/bash
# 打成 .app 装到 /Applications。
#
# SPM 只产出裸可执行文件，macOS 上要当正经 App 跑需要 .app bundle：
# 一个 Info.plist + 一个图标。签名先做 ad-hoc（本机没有 Developer ID）。
#
# 用法：
#   ./package.sh              装到 /Applications/MeetingScribe.app
#   ./package.sh --no-install 只生成 .build/MeetingScribe.app

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MeetingScribe"
BUNDLE_ID="com.local.meetingscribe"
VERSION="1.0"
BUILD="1"
APP=".build/${APP_NAME}.app"

./build.sh release

echo "==> 组装 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/${APP_NAME}" "$APP/Contents/MacOS/${APP_NAME}"

# **SPM 的资源 bundle 必须一起打包**。
# `Bundle.module` 找不到对应 bundle 时会直接 fatalError —— App 起来就崩，
# 而且报错很难看出是「少拷了一个目录」。
for b in .build/release/*.bundle; do
    [ -d "$b" ] || continue
    echo "    打包资源：$(basename "$b")"
    cp -R "$b" "$APP/Contents/Resources/"
done

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>录制会议或谈话的音频，用于生成转写与复盘报告。录音会整段上传到模型服务商完成识别。</string>
</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist"

echo "==> 签名（ad-hoc）"
codesign --force --deep --sign - "$APP" 2>&1 | tail -1
codesign --verify --deep --strict "$APP" && echo "    签名校验通过"

if [ "${1:-}" = "--no-install" ]; then
    echo "完成：$APP"
    exit 0
fi

echo "==> 安装到 /Applications"
if pgrep -x "$APP_NAME" >/dev/null; then
    echo "    先退出正在运行的实例"
    osascript -e "tell application \"${APP_NAME}\" to quit" 2>/dev/null || true
    sleep 2
    pkill -x "$APP_NAME" 2>/dev/null || true
fi
rm -rf "/Applications/${APP_NAME}.app"
cp -R "$APP" "/Applications/${APP_NAME}.app"
echo "    已安装：/Applications/${APP_NAME}.app"
