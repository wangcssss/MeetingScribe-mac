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
    let onSettings: () -> Void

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

            Button(action: onSettings) {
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
    @State private var showSettings = false
    @State private var showEstimator = false
    @State private var pendingImportTitle: String?

    public init() {}

    public var body: some View {
        HStack(spacing: 0) {
            IconRail(mode: $mode, onSettings: { showSettings = true })

            Group {
                switch mode {
                case .home:
                    HomeView(search: $search,
                             onOpen: { open($0) },
                             onShowAll: { mode = .meetings },
                             onImport: { pendingImportTitle = $0 },
                             onSettings: { showSettings = true },
                             onEstimator: { showEstimator = true })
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
        .sheet(isPresented: $showSettings) { SettingsSheet().environmentObject(store) }
        .sheet(isPresented: $showEstimator) { EstimatorSheet() }
        // 导入前必须告知「音频会离开本机」—— 这是产品的底线，不是可选项。
        .confirmationDialog(
            "音频会上传到模型服务商",
            isPresented: Binding(get: { pendingImportTitle != nil },
                                 set: { if !$0 { pendingImportTitle = nil } }),
            titleVisibility: .visible
        ) {
            if let title = pendingImportTitle {
                Button("继续并开始转写") {
                    let t = title
                    Task { await store.createMeeting(title: t, scene: store.defaultScene) }
                    self.pendingImportTitle = nil
                }
            }
            Button("取消", role: .cancel) { pendingImportTitle = nil }
        } message: {
            Text("转写、要素与复盘都在 MiniMax 的云端接口完成：音频会整段上传，识别结束后才丢弃。"
                 + "会议记录与归档音频留在本机。")
        }
        // ⌘O 导入录音 —— 之前这个通知**没人接**，按了没反应。
        .onReceive(NotificationCenter.default.publisher(for: .importAudio)) { _ in
            mode = .home
            pendingImportTitle = "导入的录音 " + Self.timeLabel()
        }
        // ⌘F 搜索会议 —— 之前只有列表页在接收，在首页/详情页按了没反应。
        .onReceive(NotificationCenter.default.publisher(for: .focusMeetingSearch)) { _ in
            mode = .meetings
            store.pendingSearchFocus = true
        }
    }

    private func open(_ meeting: Meeting) {
        store.select(meeting.id)
        mode = .detail
    }

    private static func timeLabel() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }
}
