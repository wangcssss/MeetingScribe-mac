import MeetingCore
import SwiftUI


struct DetailView: View {
    @EnvironmentObject private var state: AppState
    @State private var tab: Tab = .summary
    @State private var renamingMeeting: Meeting?
    @State private var deletingMeeting: Meeting?
    /// 等待用户确认的场景切换。切换场景会重跑文本模型，必须说清楚代价。
    @State private var pendingScene: Config.Scene?
    @State private var isDropTarget = false

    enum Tab: String, CaseIterable, Identifiable {
        case summary = "纪要"
        case facts = "要素"
        case review = "复盘"
        case transcript = "转写"
        case subtitle = "字幕"
        var id: String { rawValue }
    }

    /// 当前会议可用的 tab。
    ///
    /// 「复盘」只在场景带规则包时出现（裁员 / 绩效）——
    /// 没有规则包就不该给一个空页面。
    private func tabs(for meeting: Meeting) -> [Tab] {
        Tab.allCases.filter { tab in
            switch tab {
            case .review: return meeting.sceneValue.supportsReview
            default: return true
            }
        }
    }

    var body: some View {
        Group {
            if let meeting = state.selectedMeeting {
                VStack(spacing: 0) {
                    header(meeting)
                    Divider()
                    // 播放条：音频文件还在就常驻，切 tab 不消失 ——
                    // 「点原话跳时间点」之后要能在任何页听到声音。
                    if state.audioURL(for: meeting) != nil {
                        PlayerBar(meeting: meeting)
                        Divider()
                    }
                    Picker("", selection: $tab) {
                        ForEach(tabs(for: meeting)) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)

                    Divider()

                    content(meeting)
                }
            } else {
                emptyState
            }
        }
        // 主区域也接收拖放。之前只有侧栏能接，空态却写着「拖入音频」——
        // 用户把文件拖到中间的大片空白区时没有任何反应。
        .dropDestination(for: URL.self) { urls, _ in
            let audio = urls.filter { AudioPrep.isSupportedAudioFile($0) }
            if audio.count < urls.count {
                state.importNotice = "已忽略 \(urls.count - audio.count) 个非音频文件"
            }
            if !audio.isEmpty { state.importFiles(audio) }
            return !audio.isEmpty
        } isTargeted: { isDropTarget = $0 }
        .overlay { dropOverlay }
        .toolbar {
            if let meeting = state.selectedMeeting {
                ToolbarItemGroup(placement: .primaryAction) {
                    if meeting.status == .needRetry {
                        Button {
                            state.regenerateSummary(meetingID: meeting.id)
                        } label: {
                            Label("重试生成纪要", systemImage: "arrow.clockwise")
                        }
                        .help("转写已完成，重新生成纪要")
                    }
                    if meeting.status == .failed {
                        Button {
                            state.retryTranscribe(meetingID: meeting.id)
                        } label: {
                            Label("重新转写", systemImage: "arrow.clockwise")
                        }
                        .help("重新识别音频")
                    }
                    Menu {
                        Button("导出 Markdown 纪要") { exportMarkdown(meeting) }
                        if meeting.review != nil {
                            Button("导出复盘报告") { exportReview(meeting) }
                        }
                        Button("导出完整转写") { exportTranscript(meeting) }
                        Button("导出 SRT 字幕") { exportSubtitle(meeting) }
                        Divider()
                        Button("导出全部会议纪要…") {
                            NotificationCenter.default.post(name: .exportAllMeetings, object: nil)
                        }
                        Button("只导出当前筛选出的会议…") {
                            NotificationCenter.default.post(name: .exportFilteredMeetings, object: nil)
                        }
                    } label: {
                        // 纯图标，**不挂 chevron** ——
                        // 图标本身已经是「向下导出」，再挂一个下拉指示器就是双信号。
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink2)
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(meeting.segments.isEmpty)
                    .help("导出纪要 / 复盘 / 转写 / 字幕")

                    Menu {
                        if !meeting.segments.isEmpty && !meeting.status.isBusy {
                            Button("重新生成纪要") {
                                state.regenerateSummary(meetingID: meeting.id)
                            }
                            if meeting.sceneValue.supportsReview {
                                Button("重新生成复盘") {
                                    state.regenerateReview(meetingID: meeting.id)
                                }
                            }
                            Divider()
                        }
                        Button("重命名") { renamingMeeting = meeting }
                        Divider()
                        Button("删除", role: .destructive) { deletingMeeting = meeting }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink2)
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("更多操作")
                }
            }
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
        .confirmationDialog(
            "删除「\(deletingMeeting?.title ?? "")」？",
            isPresented: Binding(
                get: { deletingMeeting != nil },
                set: { if !$0 { deletingMeeting = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let meeting = deletingMeeting { state.remove(meeting) }
                deletingMeeting = nil
            }
            Button("取消", role: .cancel) { deletingMeeting = nil }
        } message: {
            Text("该会议的转写和纪要会一起删除，此操作不可撤销。")
        }
        .confirmationDialog(
            "改成「\(pendingScene?.rawValue ?? "")」场景？",
            isPresented: Binding(
                get: { pendingScene != nil },
                set: { if !$0 { pendingScene = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let scene = pendingScene, let id = state.selectedMeetingID {
                Button("重新分析") {
                    state.changeScene(meetingID: id, to: scene)
                    tab = .summary
                    pendingScene = nil
                }
            }
            Button("取消", role: .cancel) { pendingScene = nil }
        } message: {
            Text(sceneChangeMessage)
        }
        .onReceive(NotificationCenter.default.publisher(for: .retryTranscribe)) { _ in
            guard let meeting = state.selectedMeeting else { return }
            state.retryTranscribe(meetingID: meeting.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .deleteMeeting)) { _ in
            guard let meeting = state.selectedMeeting else { return }
            deletingMeeting = meeting
        }
        .onReceive(NotificationCenter.default.publisher(for: .exportReviewReport)) { _ in
            guard let meeting = state.selectedMeeting, meeting.review != nil else { return }
            exportReview(meeting)
        }
        // 复盘 / 要素里点了原话 → 切到转写页，定位由 TranscriptPane 处理
        .onChange(of: state.transcriptJump) { jump in
            if jump != nil { tab = .transcript }
        }
        // 从裁员/绩效会议切到普通会议时，复盘 tab 会从列表里消失。
        // 不重置的话，Picker 没有选中项，内容却还停在复盘页 —— 看起来像坏了。
        .onChange(of: state.selectedMeetingID) { _ in
            guard let meeting = state.selectedMeeting else { return }
            if !tabs(for: meeting).contains(tab) { tab = .summary }
        }
        // 场景切换会改变可用 tab（复盘只在裁员 / 绩效场景出现）。
        // 会议 ID 没变，上面那个 onChange 不会触发 —— 不重置的话会停在已消失的复盘页。
        .onChange(of: state.selectedMeeting?.scene) { _ in
            guard let meeting = state.selectedMeeting else { return }
            if !tabs(for: meeting).contains(tab) { tab = .summary }
        }
    }

    private func header(_ meeting: Meeting) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 10) {
                    Text(meeting.title).font(.title3.weight(.semibold))
                    sceneMenu(meeting)
                }
                HStack(spacing: 6) {
                    Text(meeting.fileName)
                    if meeting.duration > 0 {
                        MetaDot()
                        Text(meeting.durationLabel)
                    }
                    if !meeting.segments.isEmpty {
                        MetaDot()
                        Text("\(Set(meeting.segments.map(\.speaker)).count) 位说话人")
                    }
                    // 状态徽标：时间戳精度 / 纪要未生成，圆点 + 文案统一样式
                    if meeting.isWordLevel {
                        StatusBadge(label: "字级时间戳", color: .orange)
                    }
                    if meeting.status == .needRetry {
                        StatusBadge(label: "纪要未生成", color: .orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                // 错误提示：只要有就显示。
                // 「完成」状态也可能带错误 —— 比如纪要和要素都好了，但复盘报告没生成出来，
                // 这时候用户必须知道少了一块。之前只在 status != .done 时显示，会把它藏掉。
                if let error = meeting.errorMessage, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if meeting.status.isBusy {
                ProgressView(value: meeting.progress) {
                    Text(meeting.stage).font(.caption)
                }
                .frame(width: 190)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    /// 场景菜单：这场会议按什么口径出要素和复盘。
    ///
    /// 之前场景只在设置里，而且导入后就固定了 —— 选错场景等于直接丢掉复盘。
    /// 放在标题旁边，是为了让「这场会议是什么场景」和「还能改」都看得见。
    private func sceneMenu(_ meeting: Meeting) -> some View {
        Menu {
            ForEach(Config.Scene.allCases) { scene in
                Button {
                    if scene != meeting.sceneValue { pendingScene = scene }
                } label: {
                    if scene == meeting.sceneValue {
                        Label("\(scene.rawValue)（当前）", systemImage: "checkmark")
                    } else {
                        Text(scene.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(meeting.sceneValue.rawValue)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(Color.accentColor)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(meeting.status.isBusy || meeting.segments.isEmpty)
        .help("会议场景：决定要素和复盘口径。切换会用已有转写重新分析，不重新识别音频。")
    }

    private var sceneChangeMessage: String {
        let wantsReview = pendingScene?.supportsReview == true
        let outputs = wantsReview ? "纪要、要素和复盘" : "纪要和要素"
        return "会用已有转写重新生成\(outputs)，只调用文本模型，不重新识别音频（约几分钱）。当前派生内容会先清空。"
    }

    /// 拖放时的整页反馈：拖到主区域也要知道「松手就能导入」。
    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTarget {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(6)

                Label("松手即可导入", systemImage: "arrow.down.doc.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .padding(.top, 14)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }


    @ViewBuilder
    private func content(_ meeting: Meeting) -> some View {
        switch tab {
        case .summary:
            SummaryPane(meeting: meeting)
        case .facts:
            FactsPane(meeting: meeting)
        case .review:
            ReviewPane(meeting: meeting)
        case .transcript:
            TranscriptPane(meeting: meeting)
        case .subtitle:
            SubtitlePane(meeting: meeting)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 44))
                .foregroundStyle(.tertiary)
            Text(state.meetings.isEmpty ? "还没有会议" : "选择一次会议，或导入录音")
                .font(.headline)
            Text(state.meetings.isEmpty
                 ? "导入一段录音，或直接开始录音。音频会上传到云端完成转写和纪要。"
                 : "拖入 m4a / mp3 / wav 等音频文件，或点下面的按钮。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                Button {
                    NotificationCenter.default.post(name: .importAudio, object: nil)
                } label: {
                    Label("导入录音", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    NotificationCenter.default.post(name: .startRecording, object: nil)
                } label: {
                    Label("开始录音", systemImage: "mic.fill")
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)

            Text("也可以直接把音频文件拖进这个窗口")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func exportMarkdown(_ meeting: Meeting) {
        guard let url = state.exportMarkdown(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func exportTranscript(_ meeting: Meeting) {
        guard let url = state.exportTranscript(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func exportSubtitle(_ meeting: Meeting) {
        guard let url = state.exportSubtitle(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func exportReview(_ meeting: Meeting) {
        guard let url = state.exportReview(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
