import MeetingCore
import SwiftUI


struct SummaryPane: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting

    /// 说话人显示名 → 颜色，以 `speakerNames` 为 key 缓存。
    ///
    /// 原来每次 body 求值都重建一遍字典，纪要里每行取色都白算一次；
    /// 改成 @State 后只在名字表变化时重算一次。
    @State private var colorCache: [String: Color] = [:]

    /// 首帧兜底：onAppear 晚于 body 求值，缓存还没填上时直接现算，
    /// 避免自定义名先闪一下默认蓝再变成对的颜色。
    private var colorMap: [String: Color] {
        if !colorCache.isEmpty { return colorCache }
        return SpeakerPalette.colorMap(speakerNames: meeting.speakerNames)
    }

    private var toolbarRow: some View {
        HStack(spacing: 12) {
            if let summary = meeting.summary {
                CopyButton(title: "复制纪要") {
                    MarkdownRenderer.plainText(summary)
                }
                if !summary.todos.isEmpty {
                    CopyButton(title: "复制待办") {
                        MarkdownRenderer.plainTodos(summary)
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.35))
    }

    var body: some View {
        VStack(spacing: 0) {
            // 工具条：复盘时最常做的是把结论直接粘走，不是导出成文件。
            // 没有纪要（转写失败）时**整行不渲染** —— 只剩灰底空带，看起来像页面坏了。
            if meeting.summary != nil {
                toolbarRow
                Divider()
            }

            ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let summary = meeting.summary {
                    if !summary.summary.isEmpty {
                        section("一句话概要", "text.alignstart") {
                            Text(summary.summary)
                                .font(Theme.body)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if !summary.points.isEmpty {
                        section("讨论要点", "text.bubble") {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(summaryRows(summary.points) {
                                    "\($0.speaker ?? "")|\($0.text)"
                                }) { row in
                                    discussionRow(row.item)
                                }
                            }
                        }
                    }

                    if !summary.decisions.isEmpty {
                        section("决议事项", "checkmark.seal.fill", iconColor: .green) {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(summaryRows(summary.decisions) { $0 }) { row in
                                    Label {
                                        Text(row.item)
                                            .font(Theme.body)
                                            .textSelection(.enabled)
                                    } icon: {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    section("待办事项", "checklist") {
                        if summary.todos.isEmpty {
                            Text("（无）")
                                .font(Theme.secondary)
                                .foregroundStyle(.secondary)
                        } else {
                            todoTable(summary.todos)
                        }
                    }

                    Label("录音中未提及的信息一律标「未指定」，不会替你编造。",
                          systemImage: "info.circle")
                        .font(Theme.meta)
                        .foregroundStyle(.tertiary)
                } else {
                    // 没有纪要时，按当前状态给不同的说明。
                    // 之前不管什么状态都转「生成纪要中…」的圈 ——
                    // 转写失败的用户会永远盯着一个转圈，以为自己还在排队。
                    statusView
                }
            }
            .padding(20)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { rebuildColorMap() }
        .onChange(of: meeting.speakerNames) { _ in rebuildColorMap() }
    }

    // MARK: - 状态区

    /// 忙态骨架屏 + 顶部一行状态小字。
    ///
    /// 文字 + 转圈时内容区是一片空白，用户不知道最终会长成什么样；
    /// 骨架条提前把版式交代出来，等待感知短得多。
    @ViewBuilder
    private var statusView: some View {
        switch meeting.status {
        case .queued:
            EmptyStateView(systemImage: "clock",
                           title: "排队中",
                           message: "前面还有任务在处理，轮到这场就会自动开始。")
        case .uploading:
            busyView(title: "转写中", detail: meeting.stage)
        case .summarizing:
            busyView(title: "生成纪要中",
                     detail: meeting.stage.hasPrefix("按「")
                         ? meeting.stage
                         : "转写已经完成，正在整理纪要。")
        case .failed:
            EmptyStateView(systemImage: "exclamationmark.triangle.fill",
                           title: "转写失败",
                           message: "没有生成纪要 —— 原因见上方提示。源文件还在的话可以直接重试；不在了就重新导入。",
                           action: { state.retryTranscribe(meetingID: meeting.id) },
                           actionTitle: "重新转写")
        case .needRetry:
            EmptyStateView(systemImage: "wifi.exclamationmark",
                           title: "纪要未生成",
                           message: "转写已完成并保存。网络恢复后点下面按钮即可，无需重新识别。",
                           action: { state.regenerateSummary(meetingID: meeting.id) },
                           actionTitle: "重试生成纪要")
        case .done:
            EmptyStateView(systemImage: "text.bubble",
                           title: "暂无纪要",
                           message: "转写和要素都还在，可以只重新生成纪要。",
                           action: { state.regenerateSummary(meetingID: meeting.id) },
                           actionTitle: "重新生成纪要")
        }
    }

    private func busyView(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                StatusBadge(label: title, color: .accentColor)
                Text(detail)
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
            }
            SkeletonBlock()
        }
        .padding(.top, 6)
    }

    // MARK: - 区块

    private func section<Content: View>(_ title: String,
                                        _ systemImage: String,
                                        iconColor: Color = .accentColor,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title, systemImage: systemImage, iconColor: iconColor)
            Card { content() }
        }
    }

    private func discussionRow(_ point: DiscussionPoint) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let speaker = point.speaker, !speaker.isEmpty {
                HStack(spacing: 6) {
                    SpeakerAvatar(name: speaker, color: speakerColor(speaker), size: 20)
                    // 头像只剩首字，名字文本保留，否则「王」「李」没法区分。
                    Text(speaker)
                        .font(Theme.meta)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            if let ts = point.timestamp, !ts.isEmpty {
                Text(ts)
                    .font(Theme.meta.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 62, alignment: .leading)
            }
            Text(point.text)
                .font(Theme.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func todoTable(_ todos: [Todo]) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("事项").frame(maxWidth: .infinity, alignment: .leading)
                Text("负责人").frame(width: 110, alignment: .leading)
                Text("截止时间").frame(width: 130, alignment: .leading)
            }
            .font(Theme.secondary.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(Theme.subtleFill)

            ForEach(summaryRows(todos) { $0.id + ($0.due ?? "") }) { row in
                HStack {
                    Text(row.item.task)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Text(row.item.owner ?? "未指定")
                        .frame(width: 110, alignment: .leading)
                        .foregroundStyle((row.item.owner ?? "").isEmpty ? .secondary : .primary)
                    Text(row.item.due ?? "未指定")
                        .frame(width: 130, alignment: .leading)
                        .foregroundStyle((row.item.due ?? "").isEmpty ? .secondary : .primary)
                }
                .font(Theme.secondary)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .overlay(alignment: .bottom) {
                    if row.index < todos.count - 1 {
                        Rectangle()
                            .fill(Theme.cardStroke)
                            .frame(height: 1)
                            .padding(.horizontal, 12)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
    }

    // MARK: - 说话人取色

    private func rebuildColorMap() {
        colorCache = SpeakerPalette.colorMap(speakerNames: meeting.speakerNames)
    }

    /// 纪要点位只有名字没有编号：先按 `speakerNames` 反查编号取色，
    /// 查不到再按「说话人 N / SN」猜编号，和 SpeakerTag 的兜底行为一致。
    private func speakerColor(_ name: String) -> Color {
        if let color = colorMap[name] { return color }
        let n = Int(name.replacingOccurrences(of: "说话人 ", with: "")
            .replacingOccurrences(of: "S", with: "")) ?? 0
        return SpeakerPalette.colors[max(0, n - 1) % SpeakerPalette.colors.count]
    }
}

/// 稳定行身份：内容为主键、序号兜底。
///
/// 纯 offset 会在重新生成纪要时让新内容复用旧行的身份；
/// 纯内容主键又区分不开两行完全相同的内容。复合两者，
/// 内容变则身份变，内容相同也不会撞车。
private struct SummaryRow<Item>: Identifiable {
    let index: Int
    let item: Item
    let id: String
}

private func summaryRows<Item>(_ items: [Item], key: (Item) -> String) -> [SummaryRow<Item>] {
    items.enumerated().map { (offset, element) in
        SummaryRow(index: offset,
                   item: element,
                   // id 里带内容主键，保证「重新生成后内容变了」能被识别出来
                   id: "\(offset)|\(key(element))")
    }
}

/// 内容区中央的状态占位（排队中 / 转写中 / 失败 / 待生成…）。
struct StatusPlaceholder: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(color)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

/// 带标题的内容块。
struct ContentSection<Content: View>: View {
    let title: String
    let accent: Color
    @ViewBuilder let content: Content

    init(title: String, accent: Color = .accentColor, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accent)
                    .frame(width: 3, height: 13)
                Text(title).font(.subheadline.weight(.semibold))
            }
            content
        }
    }
}

/// 说话人标签。
struct SpeakerTag: View {
    let name: String
    /// 说话人编号。有它就按编号取色，保证和转写页左色条一致；
    /// 没有（纪要点位只有自由文本）时退回按名字猜。
    var speakerID: String? = nil
    /// 直接指定颜色。优先级最高 —— 纪要点位里只有名字，
    /// 要靠 `speakerNames` 反查编号才能对上转写页的颜色。
    var color: Color? = nil

    private var tagColor: Color {
        if let color { return color }
        if let speakerID { return SpeakerPalette.color(for: speakerID) }
        let n = Int(name.replacingOccurrences(of: "说话人 ", with: "")
            .replacingOccurrences(of: "S", with: "")) ?? 0
        return SpeakerPalette.colors[max(0, n - 1) % SpeakerPalette.colors.count]
    }

    var body: some View {
        Text(name)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tagColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(tagColor)
            .fixedSize()
    }
}
