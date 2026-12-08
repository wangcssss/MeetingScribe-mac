#!/bin/bash
# 构建 MeetingScribe.app 和 MeetingScribe.dmg
#
# 不需要 Xcode —— 用 Command Line Tools 自带的 swiftc 直接编译。
# 用法：bash build_macos.sh

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MeetingScribe"
DISPLAY_NAME="MeetingScribe"
BUNDLE_ID="com.local.meetingscribe"
VERSION="1.0"
MIN_MAC="13.0"
# SDK 由 sdk.sh 挑 —— 它会实测哪个 SDK 真能编译 SwiftUI。
# 默认的 macOS 27 SDK 依赖 libSwiftUIMacros.dylib，而 CLT 里没带这个插件，
# 直接用会报 "plugin for module 'SwiftUIMacros' not found"。详见 sdk.sh。
source "$(dirname "$0")/sdk.sh"
SDK="$(pick_sdk)"
TARGET="arm64-apple-macos${MIN_MAC}"
BUILD=".build"
APP="${BUILD}/${APP_NAME}.app"
DMG="${BUILD}/${APP_NAME}.dmg"

echo "==> 读取 API Key"
# 取 Key 的优先级（从高到低）：
#   1. 环境变量 MEETINGSCRIBE_API_KEY
#   2. ~/.meetingscribe/api_key   （推荐，权限 600；Tools/save_key.sh 写入）
#   3. ~/.codex/.env 的 MINIMAX_API_KEY  （兜底，但那是 Codex 自己的配置，
#      而且通常是「订阅套餐 Key」，付不了按量付费的钱 —— 见下面的警告）
#
# 曾经的教训：这个脚本一上来就偷读 ~/.codex/.env，拿到的往往是 sk-cp- 开头的
# Coding Plan 订阅 Key。它跟「按量付费 API Key」是两套体系，订阅 Key 付不了
# ASR/纪要的钱，调用一律返回 1008 insufficient balance，排查起来绕了三轮。
KEY=""
KEY_SOURCE=""
# ${VAR+set} 而不是 ${VAR:-}：发布场景要能用「MEETINGSCRIBE_API_KEY= 置空」
# 关掉后面的回落链。用 -n 判空会把「显式置空」当成「没设」，继续读
# ~/.meetingscribe/api_key —— 1.0 内测 DMG 的 Key 就是这么泄进包里、
# 被 strings 直接抠出来的。
if [ -n "${MEETINGSCRIBE_API_KEY+set}" ]; then
  KEY="$MEETINGSCRIBE_API_KEY"
  if [ -z "$KEY" ]; then
    KEY_SOURCE="MEETINGSCRIBE_API_KEY 显式置空 —— 本次构建不内置 Key"
  else
    KEY_SOURCE="环境变量 MEETINGSCRIBE_API_KEY"
  fi
elif [ -f "$HOME/.meetingscribe/api_key" ]; then
  KEY=$(tr -d '"'"'"' \r\n' < "$HOME/.meetingscribe/api_key")
  KEY_SOURCE="$HOME/.meetingscribe/api_key"
elif [ -f "$HOME/.codex/.env" ]; then
  KEY=$(grep -m1 '^MINIMAX_API_KEY=' "$HOME/.codex/.env" | cut -d= -f2- | tr -d '"'"'"' \r\n')
  KEY_SOURCE="$HOME/.codex/.env"
fi
if [ -n "$KEY" ]; then
  echo "    已找到（长度 ${#KEY}，来源 ${KEY_SOURCE}）"
else
  echo "    未找到 —— App 启动后需在「设置」里填写 API Key"
fi
case "$KEY" in
  sk-cp-*)
    echo ""
    echo "    ⚠️  这个 Key 是「订阅套餐 Key」（sk-cp- 开头），不是按量付费 Key。"
    echo "        订阅 Key 只能用于 Coding Plan，付不了 ASR / 纪要的调用费，"
    echo "        调用会返回 1008 insufficient balance。"
    echo "        请在 platform.minimax.cn/console/keys 创建一个按量付费 API Key，"
    echo "        然后写入 ~/.meetingscribe/api_key（见 Tools/save_key.sh）。"
    echo ""
    ;;
esac

echo "==> 生成配置（key 只进编译产物，不写回源码）"
mkdir -p "$BUILD"
cat > "$BUILD/Config.generated.swift" <<EOF
// 由 build_macos.sh 生成，勿手工编辑。
public enum GeneratedConfig {
    public static let defaultAPIKey = "$KEY"
}
EOF
# Config.swift 的 defaultAPIKey 改为引用生成值（仅在编译期的临时副本上做替换）
cp Package/Sources/MeetingCore/Config.swift "$BUILD/Config.swift"
python3 - "$BUILD/Config.swift" <<'PYEOF'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding="utf-8")
s = s.replace(
    'public static var defaultAPIKey: String = ""',
    'public static var defaultAPIKey: String = GeneratedConfig.defaultAPIKey'
)
p.write_text(s, encoding="utf-8")
PYEOF

echo "==> 编译核心模块 MeetingCore"
rm -rf "$BUILD/MeetingCore.swiftmodule" "$BUILD/libMeetingCore.a"
# 用 $BUILD 里的 Config.swift 副本（含生成值），不用源码目录里的那份
CORE_SOURCES=()
for f in Package/Sources/MeetingCore/*.swift; do
  [ "$(basename "$f")" = "Config.swift" ] && continue
  CORE_SOURCES+=("$f")
done
swiftc -emit-module -emit-library -static -module-name MeetingCore \
  -sdk "$SDK" -target "$TARGET" \
  -emit-module-path "$BUILD/MeetingCore.swiftmodule" \
  -o "$BUILD/libMeetingCore.a" \
  "${CORE_SOURCES[@]}" "$BUILD/Config.swift" "$BUILD/Config.generated.swift"

echo "==> 生成图标"
if [ ! -f Sources/MeetingScribe/Resources/AppIcon.icns ] || [ Tools/make_icon.swift -nt Sources/MeetingScribe/Resources/AppIcon.icns ]; then
  swiftc -O -sdk "$SDK" -o "$BUILD/make_icon" Tools/make_icon.swift
  "$BUILD/make_icon" Sources/MeetingScribe/Resources/AppIcon.icns
  echo "    已生成 AppIcon.icns"
fi

echo "==> 编译 App"
if [ "${SKIP_APP:-0}" = "1" ]; then
    echo "    SKIP_APP=1 —— 只编译核心模块，跳过 App / DMG"
    exit 0
fi
swiftc -I "$BUILD" -L "$BUILD" -lMeetingCore \
  -sdk "$SDK" -target "$TARGET" \
  -framework SwiftUI -framework AVFoundation -framework AppKit \
  -o "$BUILD/${APP_NAME}" \
  Sources/MeetingScribe/*.swift Sources/MeetingScribe/Views/*.swift Sources/MeetingScribe/Services/*.swift

echo "==> 组装 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/${APP_NAME}" "$APP/Contents/MacOS/${APP_NAME}"
cp Sources/MeetingScribe/Resources/Info.plist "$APP/Contents/Info.plist"
# 图标（有则复制）
if [ -f Sources/MeetingScribe/Resources/AppIcon.icns ]; then
  cp Sources/MeetingScribe/Resources/AppIcon.icns "$APP/Contents/Resources/"
fi

echo "==> 校验 Info.plist"
plutil -lint "$APP/Contents/Info.plist"

echo "==> 签名（先内层，后外层）"
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/${APP_NAME}"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP" && echo "    签名校验通过"

echo "==> 制作 DMG"
rm -rf "$BUILD/stage" "$DMG"
mkdir -p "$BUILD/stage"
cp -R "$APP" "$BUILD/stage/"
ln -sf /Applications "$BUILD/stage/Applications"
hdiutil create -srcfolder "$BUILD/stage" -volname "$APP_NAME" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG" >/dev/null

echo
echo "==> 完成"
echo "    App:  $APP  ($(du -sh "$APP" | cut -f1))"
echo "    DMG:  $DMG  ($(du -sh "$DMG" | cut -f1))"
echo
echo "    挂载预览：hdiutil attach '$DMG' -nobrowse"
