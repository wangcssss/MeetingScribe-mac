#!/bin/bash
# 选一个**能真正编译 SwiftUI** 的 SDK。
#
# 背景（2026-11-17 实测踩到的坑）：
# macOS 27 的 Command Line Tools 把 SwiftUI 的 `@State` 改成了**宏**
# （`@attached(accessor, ...) public macro State() = #externalMacro(module: "SwiftUIMacros", ...)`），
# 编译时要加载 `libSwiftUIMacros.dylib`。
# 但 CLT 27.2.0.0.1792721180 这个包里**没有**这个插件 ——
# `usr/lib/swift/host/plugins/` 只有 libObservationMacros / libSwiftMacros / libTestingMacros。
# 于是用 27 SDK 编译会直接失败：
#   error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found
#   note: plugin for module 'SwiftUIMacros' not found
#
# 本项目的部署目标是 macOS 13，用 26.5 SDK 完全够用。
# 所以这里**实测**每个候选 SDK：编一个带 `@State` 的最小 SwiftUI 文件，
# 第一个编得过的就是它 —— 不靠猜、不靠版本号。
#
# 用法：source sdk.sh; SDK="$(pick_sdk)"

pick_sdk() {
  local default_sdk
  default_sdk="$(xcrun --show-sdk-path --sdk macosx 2>/dev/null || echo "")"

  local candidates=()
  [ -n "$default_sdk" ] && candidates+=("$default_sdk")
  local clt="/Library/Developer/CommandLineTools/SDKs"
  for name in MacOSX26.5.sdk MacOSX26.sdk; do
    [ -d "$clt/$name" ] && candidates+=("$clt/$name")
  done

  local tmp
  tmp="$(mktemp -d)"
  cat > "$tmp/probe.swift" <<'EOF'
import SwiftUI
struct __Probe: View {
    @State private var n = 0
    var body: some View { Text("\(n)") }
}
EOF

  for sdk in "${candidates[@]}"; do
    [ -d "$sdk" ] || continue
    if swiftc -sdk "$sdk" -target arm64-apple-macos13.0 \
              -o "$tmp/probe" "$tmp/probe.swift" >/dev/null 2>&1; then
      rm -rf "$tmp"
      if [ "$sdk" != "$default_sdk" ]; then
        echo "    注意：默认 SDK（$(basename "$default_sdk")）缺少 SwiftUIMacros 插件，" >&2
        echo "          已自动改用 ${sdk}（部署目标 macOS 13，26.5 SDK 足够）。" >&2
      fi
      echo "$sdk"
      return 0
    fi
  done

  rm -rf "$tmp"
  echo "    找不到能编译 SwiftUI 的 SDK。" >&2
  echo "    已试过：${candidates[*]}" >&2
  echo "    装 Xcode（App Store）或更新 Command Line Tools 后重试。" >&2
  return 1
}
