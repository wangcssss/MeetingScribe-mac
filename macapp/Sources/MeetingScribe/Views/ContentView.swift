import MeetingCore
import SwiftUI

import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var recorder = RecorderService()
    @State private var showRecorder = false
    @State private var showEstimator = false
    @State private var isImporting = false
    @State private var renamingMeeting: Meeting?
    @State private var toast: String?

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } detail: {
            DetailView()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                // 主操作：带文字的录音按钮，一眼知道是什么。
                // 单独抽成子视图 —— 内联写在 ContentView 里会让类型检查器很难受。
                RecorderButton { showRecorder = true }

                Button {
                    isImporting = true
                } label: {
                    // 箭头朝上 = 把文件送进 App（导入），避免和「下载」混淆
                    Label("导入文件", systemImage: "square.and.arrow.up")
                }
                .help("从本地导入录音文件")

                // 行动包入口：谈完话最先要的是「这对我意味着多少钱」
                Button {
                    showEstimator = true
                } label: {
                    Label("补偿估算", systemImage: "banknote")
                }
                .help("按《劳动合同法》第47条估算 N / N+1 / 2N")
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
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 6, y: 2)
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
        .onReceive(NotificationCenter.default.publisher(for: .startRecording)) { _ in
            showRecorder = true
        }
        .safeAreaInset(edge: .top) {
            if let error = state.loadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.orange.opacity(0.12))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBar(meeting: state.selectedMeeting)
        }
        .modifier(MenuCommands(isImporting: $isImporting,
                              renamingMeeting: $renamingMeeting,
                              showToast: showToast))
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
                guard let url = state.exportAllMeetings() else {
                    showToast("没有可导出的会议")
                    return
                }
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

/// 工具栏上的「录音」按钮。
///
/// 用自定义样式而非 `.borderedProminent` —— macOS 26 的 Liquid Glass
/// 工具栏会弱化 `.tint`，红色出不来。图标也自绘，不依赖新版 SF Symbol
/// （`record.circle` 是 macOS 26 才有的符号，本项目部署目标是 macOS 13）。
struct RecorderButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                ZStack {
                    Circle().fill(Color.white)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.red)
                }
                .frame(width: 16, height: 16)
                Text("录音")
                    .fontWeight(.medium)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(
                    LinearGradient(colors: [Color(red: 0.94, green: 0.27, blue: 0.25),
                                             Color(red: 0.79, green: 0.16, blue: 0.16)],
                                   startPoint: .top, endPoint: .bottom)
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("开始录音")
    }
}
