import MeetingCore
import SwiftUI

/// 左栏模式。
enum RailMode: Hashable {
    case home, meetings, reviews, detail
}

/// 左侧图标栏。
///
/// 56 pt 窄栏，只有图标 —— 会议标题和元信息在主区，
/// 塞进侧栏只会把主区挤窄还看不清。
struct IconRail: View {
    @Binding var mode: RailMode

    var body: some View {
        VStack(spacing: T.s12) {
            Button {
                mode = .home
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(mode == .home ? .white : T.ink2)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: T.rRow, style: .continuous)
                            .fill(T.brand)
                            .opacity(mode == .home ? 1 : 0)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("首页")
            .help("首页")

            item(.meetings, "waveform", "会议")
            item(.reviews, "checkmark.seal", "回顾")

            Spacer(minLength: 0)

            Button {} label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(T.ink2)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
            .help("设置")
        }
        .padding(.vertical, T.s16)
        .frame(width: 56)
        .background(T.subtle)
    }

    private func item(_ target: RailMode, _ icon: String, _ label: String) -> some View {
        Button {
            mode = target
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isActive(target) ? .white : T.ink2)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: T.rRow, style: .continuous)
                        .fill(T.brand)
                        .opacity(isActive(target) ? 1 : 0)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    /// 详情页归属于「会议」入口 —— 左栏高亮要停在会议上。
    private func isActive(_ target: RailMode) -> Bool {
        switch target {
        case .meetings: return mode == .meetings || mode == .detail
        default: return mode == target
        }
    }
}

/// App 外壳：图标栏 + 主区。
public struct AppShell: View {
    @EnvironmentObject private var store: AppStore
    @State private var mode: RailMode = .home
    @State private var search = ""

    public init() {}

    public var body: some View {
        HStack(spacing: 0) {
            IconRail(mode: $mode)

            Group {
                switch mode {
                case .home:
                    HomeView(search: $search,
                             onOpen: { open($0) },
                             onShowAll: { mode = .meetings })
                case .meetings:
                    MeetingListView(search: $search, onlyWithReview: false) { open($0) }
                case .reviews:
                    MeetingListView(search: $search, onlyWithReview: true) { open($0) }
                case .detail:
                    if let m = store.selected {
                        DetailView(meeting: m)
                    } else {
                        EmptyState(systemImage: "waveform.badge.magnifyingglass",
                                   title: "选择一次会议",
                                   message: "从左边的「会议」里挑一场。")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(T.canvas)
        }
    }

    private func open(_ meeting: Meeting) {
        store.select(meeting.id)
        mode = .detail
    }
}
