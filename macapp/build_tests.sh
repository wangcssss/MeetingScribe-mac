#!/bin/bash
# 编译并运行冒烟测试
#
# 用法：
#   bash build_tests.sh          # 编译 + 运行
#   bash build_tests.sh --build  # 只编译不运行
#
# 测试用的持久化目录是临时目录，**不会碰用户真实数据**。

set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --show-sdk-path --sdk macosx)"
TARGET="arm64-apple-macos13.0"
BUILD=".build"
TEST="$BUILD/test"

echo "==> 编译核心模块（复用 build_macos.sh 的 key 注入逻辑）"
SKIP_APP=1 bash build_macos.sh

# 用 build_macos.sh 实际选中的 SDK —— 默认的 macOS 27 SDK 缺 SwiftUIMacros 插件，
# 会报 "plugin for module 'SwiftUIMacros' not found"。详见 sdk.sh。
source ./sdk.sh
SDK="$(pick_sdk)"
echo "    使用 SDK：$SDK"

echo "==> 编译测试"
mkdir -p "$TEST"
# 只编 AppState + Keychain（App.swift 有 @main，会和测试的 @main 冲突）
swiftc -I "$BUILD" -L "$BUILD" -lMeetingCore \
  -sdk "$SDK" -target "$TARGET" \
  -framework SwiftUI -framework AVFoundation -framework AppKit \
  -o "$TEST/SmokeTest" \
  Sources/MeetingScribe/AppState.swift \
  Sources/MeetingScribe/Services/Keychain.swift \
  Sources/MeetingScribe/Services/PlaybackService.swift \
  Sources/MeetingScribe/Views/CommonViews.swift \
  Tests/SmokeTest.swift

echo "==> 完成：$TEST/SmokeTest"
echo

if [ "${1:-}" != "--build" ]; then
    "$TEST/SmokeTest"
fi
