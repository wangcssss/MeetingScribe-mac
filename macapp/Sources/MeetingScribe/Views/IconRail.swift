import SwiftUI
import AppKit

/// 左侧图标导航栏 —— 照抄腾讯会议。
///
/// 63 pt 宽（实测值），无文字标签，选中态是品牌蓝圆角方块 + 白图标。
/// 原来的 `NavigationSplitView` 侧栏被它取代：侧栏是给「文字列表」用的，
/// 会议条目已经有标题和元信息两行，塞进 220 pt 的侧栏反而挤。
enum RailMode: Hashable {
    case home
    case meetings
    case reviews
    /// 某场会议的详情。它归属于「会议」入口，所以左栏高亮仍停在会议上。
    case detail
}

struct IconRail: View {
    @Binding var mode: RailMode

    var body: some View {
        VStack(spacing: 14) {
            // 账号头像（腾讯会议在左上角放头像，带状态角标）
            Button(action: openSettings) {
                ZStack {
                    Circle()
                        .fill(Theme.brand)
                    Text("M")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .help("设置与账户")

            Spacer().frame(height: 8)

            railItem(.home, icon: "house.fill", label: "首页")
            railItem(.meetings, icon: "waveform", label: "会议")
            railItem(.reviews, icon: "clock.arrow.circlepath", label: "回顾")

            Spacer()

            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设置")
        }
        .padding(.vertical, 14)
        .frame(width: Theme.railWidth)
        .background(Theme.railBg)
    }

    /// 详情页归属「会议」入口 —— 左栏高亮要停在会议上，不能整排都不亮。
    private func isActive(_ target: RailMode) -> Bool {
        switch target {
        case .meetings: return mode == .meetings || mode == .detail
        default: return mode == target
        }
    }

    private func railItem(_ target: RailMode, icon: String, label: String) -> some View {
        Button {
            mode = target
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isActive(target) ? .white : Theme.ink2)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.brand)
                        .opacity(isActive(target) ? 1 : 0)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// 打开 macOS 原生设置窗。
    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) { return }
        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }
}
