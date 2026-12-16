#!/bin/bash
# 编译并运行测试
#
# 用法：
#   bash build_tests.sh              # 编译 + 跑全部测试
#   bash build_tests.sh --build      # 只编译不运行
#   bash build_tests.sh --offline    # 只跑不联网的部分（流程测试里涉及模型调用的那几条会跳过）
#
# 测试用的持久化目录是临时目录，**不会碰用户真实数据**。
#
# 两套测试：
#   SmokeTest  —— 单元级：API、规则包、解析、算法（32 组）
#   FlowTest   —— 流程级：用户从打开 App 到拿到复盘报告，每条流程断言**可观测的状态变化**
#                 这一套是这个项目以前完全没有的 —— 之前只测逻辑不测流程，
#                 于是「按钮点了没反应」「流程断在半路」一直没人发现。

set -euo pipefail
cd "$(dirname "$0")"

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

# 流程测试：要把视图层也编进来（它要真的构造界面状态）。
# App.swift 有 @main，会和测试的 @main 冲突，所以不编 App.swift。
swiftc -I "$BUILD" -L "$BUILD" -lMeetingCore \
  -sdk "$SDK" -target "$TARGET" \
  -framework SwiftUI -framework AVFoundation -framework AppKit \
  -o "$TEST/FlowTest" \
  Sources/MeetingScribe/AppState.swift \
  Sources/MeetingScribe/Notifications.swift \
  Sources/MeetingScribe/Services/*.swift \
  Sources/MeetingScribe/Views/*.swift \
  Tools/flow_test.swift

echo "==> 完成：$TEST/SmokeTest  $TEST/FlowTest"
echo

if [ "${1:-}" != "--build" ]; then
    echo "════════ 单元测试 ════════"
    "$TEST/SmokeTest"
    echo
    echo "════════ 流程测试 ════════"
    OFFLINE_ARG=""
    [ "${1:-}" = "--offline" ] && OFFLINE_ARG="--offline"
    # 流程测试要造一条真实会议数据；用 seed 造一份演示库到临时目录。
    FLOW_STORE="$TEST/flow-store"
    rm -rf "$FLOW_STORE"
    mkdir -p "$FLOW_STORE"
    if [ -x "$BUILD/seed" ]; then
        "$BUILD/seed" --dir "$FLOW_STORE" >/dev/null 2>&1 || true
    fi
    if [ -z "$(ls -A "$FLOW_STORE" 2>/dev/null)" ]; then
        echo "⚠️ 造不出演示数据，流程测试改用真实存储（只读）"
        "$TEST/FlowTest" $OFFLINE_ARG
    else
        "$TEST/FlowTest" --dir "$FLOW_STORE" $OFFLINE_ARG
    fi
fi
