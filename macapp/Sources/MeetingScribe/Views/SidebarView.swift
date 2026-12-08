import MeetingCore
import SwiftUI

import UniformTypeIdentifiers

struct SidebarView: View {
    @EnvironmentObject private var state: AppState
    @State private var renamingMeeting: Meeting?
    @State private var deletingMeeting: Meeting?
    @State private var isDropTarget = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // 搜索 + 排序
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("搜索会议或转写内容", text: $state.meetingSearchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !state.meetingSearchText.isEmpty {
                    Button {
                        state.meetingSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("清除搜索")
                }
                Menu {
                    ForEach(AppState.MeetingSortOrder.allCases) { order in
                        Button {
                            state.meetingSortOrder = order
                        } label: {
                            if state.meetingSortOrder == order {
                                Label(order.rawValue, systemImage: "checkmark")
                            } else {
                                Text(order.rawValue)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("排序方式")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            // 胶囊搜索框：和窗口边缘留出呼吸感，比通栏灰条更像 macOS 原生搜索
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(8)

            Divider()

            List(selection: $state.selectedMeetingID) {
                Section {
                    if state.filteredMeetings.isEmpty {
                        if state.meetings.isEmpty {
                            Text("还没有会议记录")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        } else {
                            Text("没有匹配「\(state.meetingSearchText)」的会议")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        }
                    }
                    ForEach(state.filteredMeetings) { meeting in
                        MeetingRow(meeting: meeting)
                            .tag(meeting.id)
                            .contextMenu {
                                Button("重命名") { renamingMeeting = meeting }
                                Divider()
                                Button("删除", role: .destructive) { deletingMeeting = meeting }
                            }
                    }
                } header: {
                    HStack {
                        Text(state.meetingSearchText.isEmpty ? "最近会议" : "搜索结果")
                        Spacer()
                        if state.filteredMeetings.count != state.meetings.count {
                            Text("\(state.filteredMeetings.count) / \(state.meetings.count)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let audio = urls.filter { AudioPrep.isSupportedAudioFile($0) }
            if audio.count < urls.count {
                state.importNotice = "已忽略 \(urls.count - audio.count) 个非音频文件"
            }
            if !audio.isEmpty { state.importFiles(audio) }
            return !audio.isEmpty
        } isTargeted: { isTargeted in
            isDropTarget = isTargeted
        }
        .overlay(alignment: .top) {
            // 拖放时的视觉反馈 —— 不然用户不知道拖进去了没有
            if isDropTarget {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.doc.fill")
                        Text("松手即可导入")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    Spacer()
                }
                .padding(.top, 10)
                .transition(.opacity)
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
        .onReceive(NotificationCenter.default.publisher(for: .focusMeetingSearch)) { _ in
            searchFocused = true
        }
    }
}

struct MeetingRow: View {
    let meeting: Meeting

    private var statusColor: Color {
        switch meeting.status {
        case .queued, .uploading, .summarizing: return .orange
        case .done: return .green
        case .failed: return .red
        case .needRetry: return .yellow
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: iconName)
                .font(.system(size: 13))
                .foregroundStyle(statusColor)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(meeting.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    // 场景徽标：只有非默认场景才占位置，普通会议保持干净
                    if meeting.sceneValue != .meeting {
                        Text(meeting.sceneValue.rawValue)
                            .font(Theme.meta)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.12),
                                       in: Capsule())
                    }
                }
                Text(subtitle)
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if meeting.status.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, 2)
            }
        }
        .padding(.vertical, 2)
        .help(helpText)
        .onTapGesture(count: 2) {
            NotificationCenter.default.post(name: .renameMeeting, object: meeting.id)
        }
        .id(meeting.id)
    }

    /// 悬停提示：失败时把具体原因带上，不然只能点进去才知道出了什么事。
    private var helpText: String {
        var text = "双击重命名，右键可重命名或删除"
        if let error = meeting.errorMessage, !error.isEmpty {
            text += "\n\n\(error)"
        }
        return text
    }

    private var iconName: String {
        switch meeting.status {
        case .queued: return "clock"
        case .uploading, .summarizing: return "waveform"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .needRetry: return "arrow.clockwise.circle"
        }
    }

    private var subtitle: String {
        switch meeting.status {
        case .queued: return "排队中"
        case .uploading, .summarizing: return meeting.stage
        case .failed:
            // 直接显示失败原因的前缀，不用点进去才知道出了什么事
            guard let error = meeting.errorMessage, !error.isEmpty else { return "失败" }
            return error.count > 18 ? String(error.prefix(18)) + "…" : error
        case .needRetry: return "\(dateLabel) · 待生成纪要"
        case .done:
            let speakers = Set(meeting.segments.map(\.speaker)).count
            return "\(dateLabel) · \(speakers) 人 · \(meeting.durationLabel)"
        }
    }

    /// 列表里显示日期：会议一多，只靠标题猜时间是不够的。
    /// 今天 / 昨天用相对说法，更早的用「11月18日」，跨年补年份。
    private var dateLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(meeting.createdAt) { return "今天" }
        if calendar.isDateInYesterday(meeting.createdAt) { return "昨天" }

        let formatter = calendar.component(.year, from: meeting.createdAt)
            == calendar.component(.year, from: Date())
            ? Self.monthDayFormatter
            : Self.fullDateFormatter
        return formatter.string(from: meeting.createdAt)
    }

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日"
        return f
    }()
}

/// 通用重命名弹窗。
struct RenameSheet: View {
    let title: String
    let initial: String
    let placeholder: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)

            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { save() }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            text = initial
            focused = true
        }
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}
