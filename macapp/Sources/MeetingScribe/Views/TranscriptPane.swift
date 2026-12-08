import MeetingCore
import SwiftUI


struct TranscriptPane: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    /// 预置搜索词。默认 nil；离屏渲染 / 预览用来看高亮效果。
    var initialQuery: String? = nil
    @State private var editingSpeaker: RenameTarget?
    @State private var deletingSpeaker: String?
    @State private var query: String = ""
    @State private var matchIndex: Int = 0
    /// 紧凑模式：隐藏每行下方的「词级时间」摘要，优先显示更多对话。
    /// 默认开 —— 1 小时字级转写按舒适模式排，读起来要翻几十屏。
    @AppStorage("MeetingScribe.transcriptCompact") private var compact = true
    /// 被「跳到原话」钉住的行。
    ///
    /// 搜索命中是按 query 算的；而复盘引用的原话可能跨行，
    /// 按文本搜会搜不到 —— 所以另外记一个按时间戳定位的行 id。
    @State private var pinnedLineID: Int?
    /// 钉住那一行里要额外高亮的引文。
    @State private var pinnedQuote: String?
    /// 已经处理过的跳转请求 token，避免同一请求被应用两次。
    @State private var lastJumpToken: Int = 0
    /// 悬停中的行（控制 ⋯ 菜单和播放按钮的显隐）。
    @State private var hoverLineID: Int?
    /// 上一次自动跟随滚动到的行。播放中每 0.2 秒都会重算播放位，
    /// 只有跨行时才真的滚动，否则画面会一直轻微抽动。
    @State private var lastFollowedID: Int?
    @FocusState private var searchFocused: Bool

    /// 一次渲染 pass 的行样式上下文。
    ///
    /// 为什么要传进来：`meeting.lines` 在字级模式下每次访问都重新聚合，
    /// 命中集合 / 播放位判断如果每行现算，就是 O(n²)。
    /// 这里在 body 顶部算一次，行视图只做查表。
    private struct RowCtx {
        var matchIDs: Set<Int>
        var currentID: Int?
        /// 播放进度（秒）。nil = 当前没有在播这场会议。
        var playhead: Double?
        var canPlay: Bool
    }

    /// 按说话人分组的可读行。
    /// 句级：一行 = 一个片段；字级：聚合成句子行，行内还能展开看每个字的时间点。
    private func groups(from lines: [SegmentAggregator.Line]) -> [(speaker: String, lines: [SegmentAggregator.Line])] {
        var order: [String] = []
        var buckets: [String: [SegmentAggregator.Line]] = [:]
        for line in lines {
            if buckets[line.speaker] == nil { order.append(line.speaker) }
            buckets[line.speaker, default: []].append(line)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    /// 命中搜索词的行下标（按时间顺序）。
    private func matchedIndices(_ lines: [SegmentAggregator.Line]) -> [Int] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return lines.indices.filter { lines[$0].text.localizedCaseInsensitiveContains(q) }
    }

    /// 当前命中的行（用于滚动定位和高亮）。被「跳到原话」钉住的行优先。
    private func currentMatchID(_ lines: [SegmentAggregator.Line], matches: [Int]) -> Int? {
        if let pinnedLineID { return pinnedLineID }
        guard !matches.isEmpty else { return nil }
        let idx = min(max(matchIndex, 0), matches.count - 1)
        return lines[matches[idx]].id
    }

    var body: some View {
        if meeting.segments.isEmpty {
            // 之前不管什么状态都显示「转写中…」—— 转写失败时也一直转，
            // 用户会以为还在跑，而不是已经失败了。
            switch meeting.status {
            case .failed:
                StatusPlaceholder(icon: "exclamationmark.triangle.fill",
                                  color: .orange,
                                  title: "没有转写内容",
                                  detail: "这次转写失败了。源文件还在的话可以直接重试；不在了就重新导入。",
                                  actionTitle: "重新转写",
                                  action: { state.retryTranscribe(meetingID: meeting.id) })
            case .done, .needRetry:
                StatusPlaceholder(icon: "text.badge.xmark",
                                  color: .secondary,
                                  title: "暂无转写",
                                  detail: "这场会议没有可显示的转写内容。可以重新导入音频。")
            case .queued, .uploading, .summarizing:
                ProgressView("转写中…")
                    .progressViewStyle(.circular)
                    .padding(.top, 60)
                SkeletonBlock(groups: 4)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        } else {
            // 每轮渲染只聚合一次；行视图全部基于这几份结果查表。
            let lines = meeting.lines
            let matches = matchedIndices(lines)
            let ctx = RowCtx(
                matchIDs: Set(matches.map { lines[$0].id }),
                currentID: currentMatchID(lines, matches: matches),
                playhead: state.playback.meetingID == meeting.id ? state.playback.currentTime : nil,
                canPlay: state.audioURL(for: meeting) != nil
            )
            VStack(spacing: 0) {
                // 转写内搜索
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("在转写中搜索", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onSubmit { navigate(1) }
                    if !query.isEmpty {
                        Text(matches.isEmpty ? "无结果" : "\(min(matchIndex + 1, matches.count)) / \(matches.count)")
                            .font(Theme.meta.monospacedDigit())
                            .foregroundStyle(matches.isEmpty ? Color.orange : Color.secondary)
                        Button { navigate(-1) } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(matches.isEmpty)
                        .help("上一个命中（⇧↩）")
                        Button { navigate(1) } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(matches.isEmpty)
                        .help("下一个命中（↩）")
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清除搜索")
                    }
                    Spacer()
                    Picker("", selection: $state.transcriptOrder) {
                        ForEach(AppState.TranscriptOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                    .help("显示顺序：时间顺序 / 按说话人")
                    Menu {
                        Toggle("紧凑模式", isOn: $compact)
                    } label: {
                        Image(systemName: compact
                              ? "rectangle.compress.vertical"
                              : "rectangle.expand.vertical")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("紧凑模式隐藏每行的词级时间摘要")
                    CopyButton(title: "复制转写") {
                        MarkdownRenderer.transcriptText(meeting.segments,
                                                       speakerNames: meeting.speakerNames,
                                                       aggregated: meeting.isWordLevel)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Theme.subtleFill)

                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: compact ? 4 : 12) {
                            if state.transcriptOrder == .time {
                                // 时间顺序：顺着「谁在第几分钟说了什么」往下读。
                                // 复盘时这是主要用法，所以是默认。
                                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                    let previous = index > 0 ? lines[index - 1].speaker : nil
                                    lineRow(line, showSpeakerTag: previous != line.speaker, ctx: ctx)
                                        .id(line.id)
                                        // 左侧留出色条的位置，否则色条会压住时间戳的首字符
                                        .padding(.leading, 12)
                                        .background(rowBackground(line, ctx: ctx))
                                }
                            } else {
                                // 按说话人分组：想看「这个人一共说了什么」时用。
                                ForEach(groups(from: lines), id: \.speaker) { group in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            SpeakerAvatar(
                                                name: meeting.displayName(for: group.speaker),
                                                color: SpeakerPalette.color(for: group.speaker),
                                                size: 20)
                                            Text(meeting.displayName(for: group.speaker))
                                                .font(Theme.secondary.weight(.medium))
                                            Text(meeting.isWordLevel
                                                 ? "\(group.lines.count) 行 · \(group.lines.reduce(0) { $0 + $1.parts.count }) 字"
                                                 : "\(group.lines.count) 段")
                                                .font(Theme.meta)
                                                .foregroundStyle(.secondary)

                                            speakerMenu(group.speaker)
                                        }

                                        ForEach(group.lines) { line in
                                            lineRow(line, showSpeakerTag: false, ctx: ctx)
                                                .id(line.id)
                                                .background(rowBackground(line, ctx: ctx))
                                        }
                                    }
                                    .padding(.leading, 12)
                                    .overlay(alignment: .leading) {
                                        Rectangle()
                                            .fill(SpeakerPalette.color(for: group.speaker))
                                            .frame(width: 2.5)
                                    }
                                }
                            }
                        }
                        .padding(20)
                        .frame(maxWidth: 860, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // 单参数 onChange 是 macOS 13 的写法（两参数版本要 macOS 14）
                    .onChange(of: matchIndex) { _ in scrollToMatch(lines: lines, proxy: proxy) }
                    .onChange(of: query) { _ in scrollToMatch(lines: lines, proxy: proxy) }
                    // 「跳到原话」：复盘/要素里点了某句引用，这里定位并高亮
                    .onChange(of: state.transcriptJump) { jump in
                        guard let jump else { return }
                        guard jump.token != lastJumpToken else { return }
                        lastJumpToken = jump.token
                        if let id = applyJump(jump, lines: lines) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(id, anchor: .center)
                            }
                        }
                    }
                    // 播放跟随：进度跨入下一行时把它滚到中间。
                    // 只在播放中生效 —— 暂停后 currentTime 不再动，画面也就稳住。
                    .onChange(of: state.playback.currentTime) { t in
                        guard state.playback.meetingID == meeting.id,
                            state.playback.isPlaying else { return }
                        guard let line = line(at: t, in: meeting.lines) else { return }
                        if line.id != lastFollowedID {
                            lastFollowedID = line.id
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(line.id, anchor: .center)
                            }
                        }
                    }
                }
            }
            .sheet(item: $editingSpeaker) { target in
                SpeakerRenameSheet(
                    speaker: target.id,
                    currentName: meeting.speakerNames[target.id] ?? "说话人 \(suffix(target.id))",
                    onSave: { newName in
                        state.setSpeakerName(newName, speaker: target.id, meetingID: meeting.id)
                    }
                )
            }
            .onReceive(NotificationCenter.default.publisher(for: .focusTranscriptSearch)) { _ in
                searchFocused = true
            }
            .onAppear {
                if let initialQuery, !initialQuery.isEmpty {
                    query = initialQuery
                }
                // 切到这一页时可能带着一个待处理的跳转请求
                // （从复盘页点了原话 → 详情页切到转写页 → 这一页刚创建）
                if let jump = state.transcriptJump, jump.token != lastJumpToken {
                    lastJumpToken = jump.token
                    _ = applyJump(jump, lines: meeting.lines)
                }
            }
            .confirmationDialog(
                "删除说话人 \(displayName(for: deletingSpeaker))？",
                isPresented: Binding(
                    get: { deletingSpeaker != nil },
                    set: { if !$0 { deletingSpeaker = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let speaker = deletingSpeaker {
                        state.deleteSpeaker(speaker, meetingID: meeting.id)
                    }
                    deletingSpeaker = nil
                }
                Button("取消", role: .cancel) { deletingSpeaker = nil }
            } message: {
                Text("该说话人的全部发言会从转写中移除，剩余说话人会重新编号。")
            }
        }
    }

    /// 行的底色：播放位 > 当前命中 > 其他命中。
    private func rowBackground(_ line: SegmentAggregator.Line, ctx: RowCtx) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(rowFillColor(line, ctx: ctx))
    }

    private func rowFillColor(_ line: SegmentAggregator.Line, ctx: RowCtx) -> Color {
        if let t = ctx.playhead, line.start <= t, t < line.end {
            return Color.accentColor.opacity(0.12)
        }
        if line.id == ctx.currentID { return Color.yellow.opacity(0.28) }
        if ctx.matchIDs.contains(line.id) { return Color.yellow.opacity(0.12) }
        return Color.clear
    }

    /// 播放位所在行（用于高亮和跟随滚动）。
    private func line(at t: Double, in lines: [SegmentAggregator.Line]) -> SegmentAggregator.Line? {
        lines.first { $0.start <= t && t < $0.end }
    }

    /// 一行转写。字级模式下可以展开，查看每个字/词各自的时间点。
    ///
    /// `showSpeakerTag` 为 true 时在行首贴说话人头像。
    /// 时间顺序下只在「换了人」时贴 —— 连续同一人的多行不重复贴标签，
    /// 否则满屏标签反而读不下去。
    @ViewBuilder
    private func lineRow(_ line: SegmentAggregator.Line,
                         showSpeakerTag: Bool,
                         ctx: RowCtx) -> some View {
        HStack(alignment: .top, spacing: 10) {
            timeCell(line, ctx: ctx)
            VStack(alignment: .leading, spacing: compact ? 1 : 3) {
                if showSpeakerTag {
                    HStack(spacing: 6) {
                        SpeakerAvatar(
                            name: meeting.displayName(for: line.speaker),
                            color: SpeakerPalette.color(for: line.speaker),
                            size: 18)
                        Text(meeting.displayName(for: line.speaker))
                            .font(Theme.meta.weight(.medium))
                            .foregroundStyle(SpeakerPalette.color(for: line.speaker))
                        // ⋯ 平时藏起来：1 小时会议满屏的省略号比内容还抢眼睛。
                        // 用透明度而不是条件渲染，避免 hover 时行宽跳动。
                        speakerMenu(line.speaker)
                            .opacity(hoverLineID == line.id ? 1 : 0)
                    }
                }
                highlightedText(line.text, lineID: line.id)
                    .font(Theme.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if meeting.isWordLevel && line.parts.count > 1 && !compact {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(line.parts) { part in
                                HStack(spacing: 8) {
                                    Text(part.timeLabel)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 62, alignment: .leading)
                                    Text(part.text)
                                        .font(Theme.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .padding(.top, 2)
                    } label: {
                        Text("\(line.parts.count) 个字/词 · \(line.timeLabel) → \(endLabel(line))")
                            .font(Theme.meta)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { inside in
            hoverLineID = inside ? line.id : (hoverLineID == line.id ? nil : hoverLineID)
        }
    }

    /// 时间戳一格。有可回放的音频时它就是个「从这里播放」按钮 ——
    /// 正文保留文本选择，点击热区放在左侧时间上，两者不打架。
    @ViewBuilder
    private func timeCell(_ line: SegmentAggregator.Line, ctx: RowCtx) -> some View {
        let isActive = ctx.playhead.map { line.start <= $0 && $0 < line.end } ?? false
        let label = Text(line.timeLabel)
            .font(Theme.meta.monospacedDigit())
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            .frame(width: 62, alignment: .leading)
        if ctx.canPlay {
            Button {
                playFrom(line)
            } label: {
                HStack(spacing: 3) {
                    if hoverLineID == line.id || isActive {
                        Image(systemName: isActive && state.playback.isPlaying
                              ? "speaker.wave.2.fill" : "play.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Color.accentColor)
                    }
                    label
                }
            }
            .buttonStyle(.plain)
            .help("从 \(line.timeLabel) 回放")
        } else {
            label
        }
    }

    /// 从这一行开始播。未载入时先 load 再 seek（转写行点击是最常见的入口）。
    private func playFrom(_ line: SegmentAggregator.Line) {
        guard let url = state.audioURL(for: meeting) else { return }
        if state.playback.meetingID != meeting.id {
            state.playback.load(url: url, meetingID: meeting.id)
        }
        lastFollowedID = line.id
        state.playback.seek(to: line.start, play: true)
    }

    /// 说话人的操作菜单（重命名 / 让 AI 推测角色 / 删除）。
    ///
    /// 时间顺序下没有分组标题，菜单挂在说话人标签旁边，
    /// 否则换成时间顺序就丢失了这些入口。
    private func speakerMenu(_ speaker: String) -> some View {
        Menu {
            Button("重命名") { editingSpeaker = RenameTarget(id: speaker) }
            Button("让 AI 推测角色") {
                Task { await state.inferSpeakerNames(meetingID: meeting.id) }
            }
            Divider()
            Button("删除此说话人", role: .destructive) {
                deletingSpeaker = speaker
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("重命名 / 删除此说话人")
    }

    /// 命中搜索词的**所有**片段加底色（不是只标第一处 —— 一屏里同一个词出现多次很常见）。
    private func highlightedText(_ text: String, lineID: Int) -> Text {
        var attributed = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            // AttributedString 只有「找第一处」的 API，而这个 SDK 的索引平移
            // 方法又不全 —— 直接在 String 域把所有命中切成段，逐段染色再拼回去。
            var pieces: [(String, Bool)] = []
            var searchFrom = text.startIndex
            while let hit = text.range(of: q, options: .caseInsensitive,
                                       range: searchFrom..<text.endIndex) {
                if hit.lowerBound > searchFrom {
                    pieces.append((String(text[searchFrom..<hit.lowerBound]), false))
                }
                pieces.append((String(text[hit]), true))
                searchFrom = hit.upperBound
            }
            if searchFrom < text.endIndex {
                pieces.append((String(text[searchFrom..<text.endIndex]), false))
            }
            var merged = AttributedString()
            for (piece, isHit) in pieces {
                var part = AttributedString(piece)
                if isHit { part.backgroundColor = .yellow.opacity(0.45) }
                merged.append(part)
            }
            attributed = merged
        }
        // 钉住的那一行，把引文本身再高亮一次（颜色和搜索命中区分开）
        if lineID == pinnedLineID,
           let pq = pinnedQuote, !pq.isEmpty,
           let range = attributed.range(of: pq, options: .caseInsensitive) {
            attributed[range].backgroundColor = .orange.opacity(0.45)
        }
        return Text(attributed)
    }

    /// 处理「跳到原话」请求。返回要滚动到的行 id（没有就 nil）。
    ///
    /// 优先按**时间戳**定位而不是文本搜索 —— 复盘引用的原话可能跨行，
    /// 按文本搜会一条都搜不到。
    @discardableResult
    private func applyJump(_ jump: AppState.TranscriptJump,
                           lines: [SegmentAggregator.Line]) -> Int? {
        var target: SegmentAggregator.Line?
        if let ts = jump.timestamp {
            target = lines.first { $0.start <= ts && ts <= $0.end }
            if target == nil {
                target = lines.min { abs($0.start - ts) < abs($1.start - ts) }
            }
        }
        if let target {
            pinnedLineID = target.id
            pinnedQuote = jump.query
            // 清掉搜索词，否则界面上会显示「无结果」——引文已经高亮在那一行了
            query = ""
            matchIndex = 0
            return target.id
        }
        // 没有时间点 → 退回文本搜索
        pinnedLineID = nil
        pinnedQuote = nil
        query = jump.query
        matchIndex = 0
        let matches = matchedIndices(lines)
        return currentMatchID(lines, matches: matches)
    }

    /// 上一个 / 下一个命中。
    private func navigate(_ delta: Int) {
        let count = matchedIndices(meeting.lines).count
        guard count > 0 else { return }
        matchIndex = (matchIndex + delta + count) % count
    }

    /// 滚动到当前命中的行。
    private func scrollToMatch(lines: [SegmentAggregator.Line], proxy: ScrollViewProxy) {
        let matches = matchedIndices(lines)
        guard let id = currentMatchID(lines, matches: matches) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    private func endLabel(_ line: SegmentAggregator.Line) -> String {
        String(format: "%02d:%05.2f",
               Int(line.end) / 60,
               line.end.truncatingRemainder(dividingBy: 60))
    }

    private func displayName(for speaker: String?) -> String {
        guard let speaker else { return "" }
        return meeting.speakerNames[speaker] ?? "说话人 \(suffix(speaker))"
    }

    private func suffix(_ speaker: String) -> String {
        Int(speaker.replacingOccurrences(of: "S", with: "")) .map(String.init) ?? speaker
    }
}

/// 要重命名的说话人。
///
/// 之前为了让 `sheet(item:)` 能吃 String，给 String 加了全局
/// `@retroactive Identifiable` —— 整个进程里所有 `[String]` 都会悄悄
/// 获得免 id 渲染的能力，坑掉以后所有 ForEach 的误用检查。本地包一层就够了。
struct RenameTarget: Identifiable, Equatable {
    /// 说话人编号（S1/S2…）
    let id: String
}

/// 说话人重命名。
struct SpeakerRenameSheet: View {
    let speaker: String
    let currentName: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("命名说话人")
                .font(.headline)

            TextField("说话人名称", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { save() }

            Text("API 只返回匿名的 S1/S2 编号，你可以手动改成「张三 / 李四」。")
                .font(Theme.secondary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            name = currentName
            focused = true
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}
