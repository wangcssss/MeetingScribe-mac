import MeetingCore
import SwiftUI

import UniformTypeIdentifiers

/// App 外壳 —— 腾讯会议结构：
/// **极窄图标栏 + 大留白主区**，三个主区状态（首页 / 会议列表 / 详情）。
///
/// 原来是 `NavigationSplitView`（220 pt 侧栏 + 详情）。改掉的原因是：
/// 侧栏是给「文字列表」用的，而这个 App 已经有独立的主区，
/// 再套一层侧栏等于把 220 pt 永远浪费在列表上，主区被挤成一条。
/// 现在列表移到主区（按腾讯会议「全部会议」的做法），左栏只放导航。
struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var recorder = RecorderService()
    @State private var showRecorder = false
    @State private var showEstimator = false
    @State private var isImporting = false
    @State private var renamingMeeting: Meeting?
    @State private var toast: String?
    /// 左栏当前在哪一屏。
    @State private var railMode: RailMode = .home
    /// 首页/列表页的搜索词。
    @State private var searchText = ""

    var body: some View {
        HStack(spacing: 0) {
            IconRail(mode: $railMode)

            ZStack {
                switch railMode {
                case .home:
                    HomeView(searchText: $searchText,
                             onStartRecording: { showRecorder = true },
                             onImport: { isImporting = true },
                             onEstimator: { showEstimator = true },
                             onAPI: openSettings,
                             onOpenMeeting: openMeeting,
                             onShowAll: { railMode = .meetings })
                case .meetings:
                    MeetingListView(searchText: $searchText,
                                    onlyWithReview: false,
                                    onOpen: openMeeting)
                case .reviews:
                    MeetingListView(searchText: $searchText,
                                    onlyWithReview: true,
                                    onOpen: openMeeting)
                case .detail:
                    DetailView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.canvasBg)
        // 底部居中的搜索胶囊（腾讯会议首页那一排）。
        // 放在外层而不是 HomeView 里 —— 这样它相对**整个窗口**居中，
        // 不会因为左边多了一条图标栏而偏右。
        .overlay(alignment: .bottom) {
            if railMode == .home {
                SearchPill(text: $searchText) {
                    // 回车 = 去完整列表里看（首页只显示最近几条）
                    railMode = .meetings
                }
                .frame(width: 420)
                .padding(.bottom, 26)
            }
        }
        .fileImporter(isPresented: $isImporting,
                      allowedContentTypes: AudioPrep.allowedContentTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                // 真正入队由 AppState 决定（它会先过一遍云端上传确认）
                state.importFiles(urls)
            }
        }
        // 上传前明确告知音频会离开本机。
        // 闸门在 AppState.importFiles 里，这里只是把「等确认」这件事显示出来。
        .confirmationDialog(
            "音频将上传到云端",
            isPresented: Binding(
                get: { state.pendingUploadConsent != nil },
                set: { if !$0 { state.cancelPendingUpload() } }
            ),
            titleVisibility: .visible
        ) {
            Button("继续上传") { state.confirmPendingUpload() }
            Button("取消", role: .cancel) { state.cancelPendingUpload() }
        } message: {
            Text("""
            转写与纪要都在 MiniMax 的云端接口完成：音频会整段上传，识别结束后才丢弃。\
            涉及薪资、社保、个人处境的内容会因此离开本机。

            如需关闭这个提示，可在「设置」里关掉。
            """)
        }
        .sheet(item: $renamingMeeting) { meeting in
            RenameSheet(
                title: "重命名会议",
                initial: meeting.title,
                placeholder: "会议名称"
            ) { newName in
                state.rename(meetingID: meeting.id, to: newName)
            }
        }
        .sheet(isPresented: $showRecorder) {
            RecorderSheet(recorder: recorder) { url in
                state.importFiles([url])
            }
        }
        .sheet(isPresented: $showEstimator) {
            EstimatorSheet()
        }
        .overlay(alignment: .bottom) {
            if let message = toast ?? state.importNotice {
                Text(message)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.cardStroke, lineWidth: 0.5))
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // 导入提示由 AppState 发出（因为导入可能被云端确认拦一道，不一定立刻发生）
        .onChange(of: state.importNotice) { notice in
            guard notice != nil else { return }
            toast = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if state.importNotice != nil { state.importNotice = nil }
            }
        }
        // 导出失败要告诉用户原因 —— 之前是 catch 后 return nil，
        // 用户点了**什么都没发生**，也不知道为什么。
        .onChange(of: state.exportError) { message in
            guard let message, !message.isEmpty else { return }
            showToast(message)
            state.exportError = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .startRecording)) { _ in
            showRecorder = true
        }
        // 选中会议就进详情 —— 导入完自动跳过去，用户不用自己去列表里找。
        .onChange(of: state.selectedMeetingID) { _ in
            if state.selectedMeetingID != nil { railMode = .detail }
        }
        .safeAreaInset(edge: .top) {
            if let error = state.loadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Theme.subtleFill)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBar(meeting: state.selectedMeeting)
        }
        .modifier(MenuCommands(isImporting: $isImporting,
                              renamingMeeting: $renamingMeeting,
                              showToast: showToast))
    }

    /// 打开一场会议：选中并进详情。
    private func openMeeting(_ meeting: Meeting) {
        state.selectedMeetingID = meeting.id
        railMode = .detail
    }

    /// 打开 macOS 原生设置窗。
    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) { return }
        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }

    func showToast(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation { toast = nil }
        }
    }
}

/// 处理菜单项 / 快捷键发出来的通知。
///
/// 单独抽成 Modifier 有两个原因：
/// 1. 八个 `.onReceive` 串在同一个视图上，Swift 的类型检查器会吃不消
/// 2. 菜单命令和界面逻辑分开，改快捷键时不用动视图
struct MenuCommands: ViewModifier {
    @EnvironmentObject private var state: AppState
    @Binding var isImporting: Bool
    @Binding var renamingMeeting: Meeting?
    let showToast: (String) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .importAudio)) { _ in
                isImporting = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .regenerateSummary)) { _ in
                guard let id = state.selectedMeetingID else { return }
                state.regenerateSummary(meetingID: id)
            }
            .onReceive(NotificationCenter.default.publisher(for: .renameMeeting)) { note in
                guard let id = note.object as? UUID else { return }
                guard let meeting = state.meeting(withID: id) else { return }
                renamingMeeting = meeting
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportMeetingMarkdown)) { _ in
                guard let meeting = state.selectedMeeting,
                      let url = state.exportMarkdown(meeting) else {
                    showToast("还没有可导出的纪要")
                    return
                }
                showToast("已导出到 \(url.lastPathComponent)")
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportAllMeetings)) { _ in
                guard let url = state.exportAllMeetings(scope: .all) else { return }
                showToast("已导出到 \(url.lastPathComponent)")
            }
            .onReceive(NotificationCenter.default.publisher(for: .exportFilteredMeetings)) { _ in
                guard let url = state.exportAllMeetings(scope: .filtered) else { return }
                showToast("已导出到 \(url.lastPathComponent)")
            }
    }
}

extension AudioPrep {
    /// 文件选择器允许的类型。
    static var allowedContentTypes: [UTType] {
        var types: [UTType] = [.audio, .mpeg4Audio]
        for ext in ["mp3", "wav", "aiff", "aif", "flac", "m4a", "aac", "opus", "ogg", "caf", "mp4"] {
            if let t = UTType(filenameExtension: ext), !types.contains(t) {
                types.append(t)
            }
        }
        return types
    }

    /// 拖放进来的文件是不是音频。
    ///
    /// 文件选择器有类型过滤，拖放没有 —— 不查的话，拖个 PDF 进来
    /// 会先建一条会议记录，再在转写阶段失败，白花一次网络请求的名额。
    static func isSupportedAudioFile(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath,
              let type = UTType(filenameExtension: url.pathExtension.lowercased()) else {
            return false
        }
        return allowedContentTypes.contains { type.conforms(to: $0) }
    }
}
