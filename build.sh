#!/bin/bash
# 构建脚本。
#
# ## 为什么需要它
#
# macOS 27 的 Command Line Tools 把 SwiftUI 的 `@State` 改成了**宏**，
# 编译时要加载 `libSwiftUIMacros.dylib` ——
# 但 CLT 27.2.0.1792721180 这个包里**没有**这个插件：
#
#     error: external macro implementation type 'SwiftUIMacros.StateMacro'
#            could not be found for macro 'State()';
#            plugin for module 'SwiftUIMacros' not found
#
# **这不是代码问题** —— 写一个只有 `@State private var n = 0` 的最小文件，
# 同样失败。逐个 SDK 实测，能编过 SwiftUI 的是 26.5。
#
# 所以这里**实测**每个候选 SDK，编译一个带 `@State` 的最小 SwiftUI 文件，
# 第一个编得过的就是它 —— 不靠猜版本号。
#
# 用法：
#   ./build.sh            构建（debug）
#   ./build.sh release    构建（release）
#   ./build.sh test       构建并跑测试
#   ./build.sh run        构建并运行

set -euo pipefail
cd "$(dirname "$0")"

TARGET="arm64-apple-macos13.0"

# ── 选一个能真正编译 SwiftUI 的 SDK ──
pick_sdk() {
    local clt="/Library/Developer/CommandLineTools/SDKs"
    local tmp
    tmp="$(mktemp -d)/probe.swift"
    cat > "$tmp" <<'EOF'
import SwiftUI
struct P: View {
    @State private var n = 0
    var body: some View { Text("\(n)") }
}
EOF
    for sdk in "$clt"/MacOSX26.5.sdk "$clt"/MacOSX26.sdk "$clt"/MacOSX.sdk; do
        [ -d "$sdk" ] || continue
        if swiftc -typecheck -sdk "$sdk" -target "$TARGET" "$tmp" >/dev/null 2>&1; then
            echo "$sdk"
            rm -rf "$(dirname "$tmp")"
            return 0
        fi
    done
    rm -rf "$(dirname "$tmp")"
    echo "找不到能编译 SwiftUI 的 SDK。" >&2
    return 1
}

SDK="$(pick_sdk)"
if [ "$SDK" != "$(xcrun --show-sdk-path --sdk macosx)" ]; then
    echo "注意：默认 SDK 缺 SwiftUIMacros 插件，已改用 $(basename "$SDK")"
fi
export SDKROOT="$SDK"

case "${1:-debug}" in
    test)
        # Swift Testing 的 `@Test` / `@Suite` 是宏，编译时要加载
        # `libTestingMacros.dylib`。它在 CLT 里的位置是
        # `usr/lib/swift/host/plugins/testing/` —— **子目录**里，
        # SPM 默认不一定扫得到（实测时好时坏）。
        # 显式指定就稳定了。
        MACRO_PLUGIN="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
        if [ -f "$MACRO_PLUGIN" ]; then
            swift test -Xswiftc -load-plugin-library -Xswiftc "$MACRO_PLUGIN"
        else
            swift test
        fi
        ;;
    release)
        swift build -c release
        ;;
    run)
        swift build
        swift run MeetingScribe
        ;;
    *)
        swift build
        echo
        echo "产物：.build/debug/MeetingScribe"
        ;;
esac
