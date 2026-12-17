import MeetingCore
import SwiftUI
import AppKit

/// 会议详情页。
///
/// **信息架构**：主线 = 这个场景最值钱的那份产出（复盘 / 纪要），
/// 转写、要素、字幕是**底部抽屉**。
///
/// 为什么不切 tab：五个 tab 是数据结构的排列，不是用户的思维顺序；
/// 而且从复盘点「依据原话」跳到转写 tab 之后**没有回去的路**。
/// 抽屉让「结论 ↔ 原文」变成开合关系，关掉就回到结论。
public struct DetailView: View {
    @EnvironmentObject private var store: AppStore
    let meeting: Meeting

    @State private var drawer: DrawerKind?
    @State private var copied = false
    @State private var showSettings = false
    @State private var showEstimator = false
    @State private var pendingScene: Scenario?
    @State private var renaming = false
    @State private var deleting = false

    enum DrawerKind: String, Identifiable {
        case transcript, facts, subtitle
        var id: String { rawValue }
        var title: String {
            switch self {
            case .transcript: return "完整转写"
            case .facts: return "事实要素"
            case .subtitle: return "字幕"
            }
        }
        var icon: String {
            switch self {
            case .transcript: return "text.alignleft"
            case .facts: return "list.bullet.rectangle"
            case .subtitle: return "captions.bubble"
            }
        }
    }

    public init(meeting: Meeting) {
        self.meeting = meeting
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(T.hairline).frame(height: 0.5)
            drawerBar
            Rectangle().fill(T.hairline).frame(height: 0.5)

            mainLine
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 播放条常驻底部：点「依据原话」之后要能立刻听到那句话，
            // 所以它不能被抽屉盖住 —— 抽屉只盖在它上面一层。
            if store.audioPlayer.duration > 0 {
                Rectangle().fill(T.hairline).frame(height: 0.5)
                PlayerBar(meeting: meeting)
            }
        }
        .overlay(alignment: .bottom) { drawerOverlay }
        .animation(.easeInOut(duration: 0.2), value: drawer)
        .onChange(of: store.transcriptJump) { jump in
            if jump != nil { drawer = .transcript }
        }
        .onExitCommand { drawer = nil }
        .onChange(of: meeting.id) { _ in
            drawer = nil
            store.loadAudio(for: meeting)
        }
        .onAppear { store.loadAudio(for: meeting) }
        .sheet(isPresented: $showSettings) { SettingsSheet().environmentObject(store) }
        .sheet(isPresented: $showEstimator) { EstimatorSheet() }
        .sheet(isPresented: $renaming) {
            RenameSheet(initial: meeting.title) { new in
                store.rename(meeting.id, to: new)
            }
        }
        .confirmationDialog("删除这场会议？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除", role: .destructive) { store.remove(meeting.id) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("转写和复盘会一起删除，无法恢复。")
        }
        .confirmationDialog(
            "改成「\(pendingScene?.rawValue ?? "")」场景？",
            isPresented: Binding(get: { pendingScene != nil },
                                 set: { if !$0 { pendingScene = nil } }),
            titleVisibility: .visible
        ) {
            if let scene = pendingScene {
                Button("重新分析") {
                    Task { await store.changeScene(meeting.id, to: scene) }
                    pendingScene = nil
                }
            }
            Button("取消", role: .cancel) { pendingScene = nil }
        } message: {
            // 切换场景会清空派生内容 —— 必须说清楚代价，否则用户以为只是改个标签。
            Text("会用已有转写重新分析（约几秒，只调用文本模型）。"
                 + "当前的纪要、要素、复盘和行动方案会先清空，按新场景重新生成。")
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(alignment: .top, spacing: T.s12) {
            VStack(alignment: .leading, spacing: T.s4) {
                HStack(spacing: T.s8) {
                    Text(meeting.title)
                        .font(T.f17)
                        .foregroundStyle(T.ink)
                        .lineLimit(1)
                    sceneMenu
                }
                HStack(spacing: T.s8) {
                    if !meeting.segments.isEmpty {
                        Text("\(meeting.speakerCount) 位说话人")
                        Text(meeting.durationLabel)
                    }
                    if meeting.status != .done {
                        StatusPill(text: meeting.status.rawValue,
                                   color: meeting.status == .failed ? T.riskHigh : T.ink3)
                    }
                }
                .font(T.f11)
                .foregroundStyle(T.ink3)

                if let err = meeting.errorMessage, !err.isEmpty {
                    HStack(spacing: T.s8) {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(T.f11)
                            .foregroundStyle(T.riskHigh)
                        // F4：出错要能重试，而且重试**幂等**（store.retry 里挡住了忙的时候）
                        Button("重试") {
                            Task { await store.retry(meeting.id) }
                        }
                        .font(T.f11)
                        .buttonStyle(.borderless)
                        .disabled(meeting.status.isBusy)
                    }
                }
            }
            Spacer(minLength: T.s12)

            HStack(spacing: T.s4) {
                Button {
                    copyReport()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                        Text(copied ? "已复制" : "复制")
                            .font(T.f12)
                    }
                    .foregroundStyle(copied ? T.brandInk : T.ink2)
                    .padding(.horizontal, T.s8)
                    .padding(.vertical, 5)
                    .background(T.subtle, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(meeting.review == nil && meeting.summary == nil)
                .accessibilityLabel("复制报告")
                .help("复制复盘报告（纯文本）")

                // 导出：一个图标钮挂一个菜单，**不要给图标再挂 chevron**（双下拉信号）
                Menu {
                    if meeting.review != nil {
                        Button("导出复盘报告（Markdown）") { exportReview() }
                    }
                    Button("导出会议纪要（Markdown）") { exportSummary() }
                    Button("导出完整转写（文本）") { exportTranscript() }
                    Button("导出字幕（SRT）") { exportSubtitle() }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(T.ink2)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("导出")
                .help("导出纪要 / 复盘 / 转写 / 字幕")

                Menu {
                    if !meeting.segments.isEmpty && !meeting.status.isBusy {
                        Button("重新生成纪要与复盘") {
                            Task { await store.runAnalysisOnly(for: meeting.id) }
                        }
                        Divider()
                    }
                    Button("重命名…") { renaming = true }
                    Divider()
                    Button("删除…", role: .destructive) { deleting = true }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(T.ink2)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("更多操作")
            }
        }
        .padding(.horizontal, T.s24)
        .padding(.vertical, T.s12)
        .background(T.canvas)
    }

    private var sceneMenu: some View {
        Menu {
            ForEach(Scenario.allCases) { s in
                Button {
                    if s != meeting.scene { pendingScene = s }
                } label: {
                    if s == meeting.scene {
                        Label("\(s.rawValue)（当前）", systemImage: "checkmark")
                    } else {
                        Text(s.rawValue)
                    }
                }
            }
        } label: {
            // **有规则包的场景用品牌色** —— 一眼看出这场会不会有复盘报告。
            let reviewable = meeting.scene.isReviewable
            HStack(spacing: 3) {
                Text(meeting.scene.rawValue)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(T.f11)
            .foregroundStyle(reviewable ? T.brandInk : T.ink2)
            .padding(.horizontal, T.s8)
            .padding(.vertical, 3)
            .background(reviewable ? T.brandSoft : T.subtle, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(meeting.status.isBusy || meeting.segments.isEmpty)
        .accessibilityLabel("场景：\(meeting.scene.rawValue)")
        .help("场景决定要素与复盘口径。切换会重新分析，但不重新转写。")
    }

    // MARK: - 抽屉入口

    private var drawerBar: some View {
        HStack(spacing: T.s8) {
            drawerChip(.transcript, count: meeting.segments.count)
            if !meeting.facts.isEmpty { drawerChip(.facts, count: meeting.facts.count) }
            if !meeting.segments.isEmpty { drawerChip(.subtitle, count: nil) }
            Spacer()
        }
        .padding(.horizontal, T.s24)
        .padding(.vertical, T.s8)
        .background(T.canvas)
    }

    private func drawerChip(_ kind: DrawerKind, count: Int?) -> some View {
        Button {
            drawer = (drawer == kind) ? nil : kind
        } label: {
            HStack(spacing: 5) {
                Image(systemName: kind.icon).font(.system(size: 11, weight: .medium))
                Text(kind.title).font(T.f12)
                if let count { Text("\(count)").font(T.f11).foregroundStyle(T.ink3) }
            }
            .foregroundStyle(drawer == kind ? T.brandInk : T.ink2)
            .padding(.horizontal, T.s12)
            .padding(.vertical, 5)
            .background(drawer == kind ? T.brandSoft : T.subtle, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(meeting.segments.isEmpty && kind != .facts)
        .accessibilityLabel("打开\(kind.title)")
    }

    // MARK: - 主线

    @ViewBuilder
    private var mainLine: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T.s24) {
                if meeting.status == .failed && meeting.summary == nil {
                    EmptyState(systemImage: "exclamationmark.triangle",
                               title: "这场会议没能处理完",
                               message: meeting.errorMessage ?? "出错了，重试一次试试。")
                } else if meeting.scene.isReviewable {
                    ReviewColumn(meeting: meeting)
                } else {
                    SummaryColumn(meeting: meeting)
                }
            }
            .padding(.horizontal, T.s24)
            .padding(.vertical, T.s20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 抽屉

    @ViewBuilder
    private var drawerOverlay: some View {
        if let drawer {
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture { self.drawer = nil }

                VStack(spacing: 0) {
                    HStack(spacing: T.s8) {
                        Image(systemName: drawer.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(T.brandInk)
                        Text(drawer.title)
                            .font(T.f13.weight(.semibold))
                            .foregroundStyle(T.ink)
                        Spacer()
                        IconButton(systemImage: "xmark", label: "关闭") { self.drawer = nil }
                    }
                    .padding(.horizontal, T.s16)
                    .padding(.vertical, T.s8)
                    .background(T.subtle)

                    Rectangle().fill(T.hairline).frame(height: 0.5)

                    switch drawer {
                    case .transcript: TranscriptColumn(meeting: meeting)
                    case .facts: FactsColumn(meeting: meeting)
                    case .subtitle: SubtitleColumn(meeting: meeting)
                    }
                }
                .frame(height: 560)
                .background(T.canvas)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: T.rCard,
                                               bottomLeadingRadius: 0,
                                               bottomTrailingRadius: 0,
                                               topTrailingRadius: T.rCard,
                                               style: .continuous))
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: T.rCard,
                                           bottomLeadingRadius: 0,
                                           bottomTrailingRadius: 0,
                                           topTrailingRadius: T.rCard,
                                           style: .continuous)
                        .strokeBorder(T.hairline, lineWidth: 0.5)
                )
            }
            .transition(.move(edge: .bottom))
        }
    }

    // MARK: - 动作

    private func copyReport() {
        guard let review = meeting.review else {
            var lines: [String] = ["【\(meeting.title)】\(meeting.scene.rawValue)"]
            if let s = meeting.summary { lines.append(s.summary) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
            return
        }
        var lines: [String] = []
        lines.append("【\(meeting.title)】\(meeting.scene.rawValue) · 复盘报告")
        lines.append("")
        for f in meeting.facts {
            lines.append("· \(f.label)：\(f.value)" + (f.quote.isEmpty ? "" : "　「\(f.quote)」"))
        }
        lines.append("")
        for f in review.findings where f.triggered {
            lines.append("■ \(f.ruleID)　公司视角：\(f.companyView)")
            lines.append("　　　　　员工视角：\(f.employeeView)")
            for q in f.quotes { lines.append("　　「\(q.text)」") }
            for m in f.missing { lines.append("　　还缺：\(m)") }
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private func exportReview() {
        guard let url = store.exportReview(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func exportSummary() {
        guard let url = store.exportSummary(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func exportTranscript() {
        guard let url = store.exportTranscript(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    private func exportSubtitle() {
        guard let url = store.exportSubtitle(meeting) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - 复盘主线

/// 复盘主线：定性 → 事实要素 → 逐条核对 → 证据清单 → 接下来。
public struct ReviewColumn: View {
    @EnvironmentObject private var store: AppStore
    let meeting: Meeting

    private var pack: RulePack? { RuleLibrary.pack(id: meeting.review?.rulePackID ?? "") }
    private var findings: [Finding] {
        meeting.review?.findings.filter(\.triggered) ?? []
    }

    public init(meeting: Meeting) { self.meeting = meeting }

    public var body: some View {
        VStack(alignment: .leading, spacing: T.s24) {
            if let plan = meeting.actionPlan {
                Card {
                    VStack(alignment: .leading, spacing: T.s8) {
                        TagChip(text: "定性")
                        Text(plan.characterization)
                            .font(T.f13)
                            .foregroundStyle(T.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !meeting.facts.isEmpty {
                FactsBlock(facts: meeting.facts, meeting: meeting)
            }

            if let pack {
                VStack(alignment: .leading, spacing: T.s12) {
                    SectionTitle("逐条核对", systemImage: "checkmark.seal", tint: T.brandInk) {
                        Text("\(findings.count) / \(pack.rules.count) 项触发")
                            .font(T.f11)
                            .foregroundStyle(T.ink3)
                    }
                    if !pack.disclaimer.isEmpty {
                        Text(pack.disclaimer)
                            .font(T.f11)
                            .foregroundStyle(T.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(T.s12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(T.brandSoft, in: RoundedRectangle(cornerRadius: T.rCard, style: .continuous))
                    }
                    ForEach(findings) { f in
                        FindingBlock(finding: f, rule: pack.rules.first { $0.id == f.ruleID })
                    }
                }
            }

            if let review = meeting.review, !review.evidence.isEmpty {
                EvidenceBlock(items: review.evidence)
            }

            if let plan = meeting.actionPlan {
                ActionBlock(plan: plan)
            }
        }
    }
}

/// 一条检查项的核对结果。
struct FindingBlock: View {
    @EnvironmentObject private var store: AppStore
    let finding: Finding
    let rule: RuleCheck?

    @State private var showStandard = false

    private var risk: RuleCheck.Risk { rule?.risk ?? .info }
    private var color: Color {
        switch risk {
        case .high: return T.riskHigh
        case .medium: return T.riskMedium
        case .low: return T.riskLow
        case .info: return T.riskInfo
        }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: T.s12) {
                HStack(spacing: T.s8) {
                    Text(rule?.title ?? finding.ruleID)
                        .font(T.f13.weight(.semibold))
                        .foregroundStyle(T.ink)
                    SolidBadge(text: risk.displayName, color: color)
                    Spacer()
                    if let rule {
                        Button {
                            showStandard.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showStandard ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(rule.article)
                                    .font(T.f11)
                            }
                            .foregroundStyle(T.ink3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("看法律依据")
                    }
                }

                if showStandard, let rule {
                    VStack(alignment: .leading, spacing: T.s8) {
                        Text(rule.standard)
                            .font(T.f12)
                            .foregroundStyle(T.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(T.s12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(T.subtle, in: RoundedRectangle(cornerRadius: T.rRow, style: .continuous))
                        HStack(spacing: T.s8) {
                            Text("出处：\(rule.source)")
                            Text("核验：\(rule.reviewedAt)")
                            if let url = URL(string: rule.sourceURL) {
                                Link("打开原文", destination: url)
                            }
                        }
                        .font(T.f11)
                        .foregroundStyle(T.ink3)
                    }
                }

                // 双视角：**底色必须明显** ——
                // 原来 6% 的透明度在屏幕上几乎看不出是两栏，
                // 而「两边结论相反」恰恰是这个产品最值钱的结构。
                HStack(alignment: .top, spacing: T.s8) {
                    viewColumn(title: "公司视角", text: finding.companyView,
                               fill: T.companyFill, ink: T.companyInk)
                    viewColumn(title: "员工视角", text: finding.employeeView,
                               fill: T.staffFill, ink: T.staffInk)
                }

                if !finding.quotes.isEmpty {
                    VStack(alignment: .leading, spacing: T.s8) {
                        SectionTitle("依据原话", systemImage: "text.quote", tint: T.ink3)
                        ForEach(finding.quotes) { q in
                            QuoteRow(quote: q)
                        }
                    }
                }

                if !finding.missing.isEmpty {
                    VStack(alignment: .leading, spacing: T.s4) {
                        SectionTitle("还缺这些信息", systemImage: "questionmark.circle", tint: T.staffInk)
                        ForEach(finding.missing, id: \.self) { m in
                            Text("· " + m)
                                .font(T.f12)
                                .foregroundStyle(T.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func viewColumn(title: String, text: String, fill: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: T.s8) {
            Text(title)
                .font(T.f11.weight(.semibold))
                .foregroundStyle(ink)
            Text(text)
                .font(T.f12)
                .foregroundStyle(T.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(T.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: T.rRow, style: .continuous))
    }
}

/// 可点击的引文行：点一下跳到转写并从那句开始播。
struct QuoteRow: View {
    @EnvironmentObject private var store: AppStore
    let quote: Quote

    var body: some View {
        Button {
            store.jumpToTranscript(query: quote.text, timestamp: quote.timestamp)
        } label: {
            HStack(alignment: .top, spacing: T.s8) {
                if let label = quote.timeLabel {
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(T.brandInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(T.brandSoft, in: Capsule())
                }
                Text("「\(quote.text)」")
                    .font(T.f12)
                    .foregroundStyle(T.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "play.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(T.brandInk)
                    .padding(.top, 1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("跳到原话并播放")
    }
}

/// 事实要素。
struct FactsBlock: View {
    @EnvironmentObject private var store: AppStore
    let facts: [Fact]
    let meeting: Meeting

    var body: some View {
        VStack(alignment: .leading, spacing: T.s12) {
            SectionTitle("事实要素", systemImage: "list.bullet.rectangle", tint: T.ink) {
                Text("每条都带原话")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
            }
            Card {
                VStack(alignment: .leading, spacing: T.s12) {
                    ForEach(facts) { f in
                        VStack(alignment: .leading, spacing: T.s4) {
                            HStack(alignment: .firstTextBaseline, spacing: T.s8) {
                                // 标签一律中性 —— 橙/蓝留给「有没有争议」这个判断本身，
                                // 否则整屏都是色块，反而看不出哪条要紧。
                                TagChip(text: f.label, tint: T.ink2, fill: T.subtle)
                                Text(f.value)
                                    .font(T.f13)
                                    .foregroundStyle(T.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if !f.bilateral {
                                    SolidBadge(text: "单方", color: T.ink3)
                                }
                            }
                            if !f.quote.isEmpty {
                                // 要素的引文也要能跳 —— 之前只有复盘的能跳，这里断了。
                                Button {
                                    store.jumpToTranscript(query: f.quote, timestamp: f.timestamp)
                                } label: {
                                    HStack(alignment: .top, spacing: T.s8) {
                                        Text("「\(f.quote)」")
                                            .font(T.f11)
                                            .foregroundStyle(T.ink3)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Image(systemName: "play.circle")
                                            .font(.system(size: 11))
                                            .foregroundStyle(T.brandInk)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("跳到原话并播放")
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 证据清单。
struct EvidenceBlock: View {
    let items: [EvidenceItem]

    private func color(_ kind: EvidenceItem.Kind) -> Color {
        switch kind {
        case .mutual: return T.riskLow
        case .unilateral: return T.staffInk
        case .unanswered: return T.ink3
        case .notRaised: return T.ink3
        }
    }

    private func fill(_ kind: EvidenceItem.Kind) -> Color {
        switch kind {
        case .mutual: return T.subtle
        case .unilateral: return T.staffFill
        case .unanswered: return T.subtle
        case .notRaised: return T.subtle
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: T.s12) {
            SectionTitle("证据清单", systemImage: "checklist", tint: T.ink) {
                Text("双方确认 / 单方主张 / 没谈拢 / 压根没提")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
            }
            Card {
                VStack(alignment: .leading, spacing: T.s12) {
                    ForEach(items) { item in
                        HStack(alignment: .top, spacing: T.s8) {
                            TagChip(text: item.kind.rawValue,
                                    tint: color(item.kind), fill: fill(item.kind))
                            Text(item.text)
                                .font(T.f12)
                                .foregroundStyle(T.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }
}

/// 行动方案 + 时效。
struct ActionBlock: View {
    let plan: ActionPlan

    var body: some View {
        VStack(alignment: .leading, spacing: T.s12) {
            SectionTitle("接下来", systemImage: "arrow.turn.down.right", tint: T.ink)
            Card {
                VStack(alignment: .leading, spacing: T.s12) {
                    ForEach(plan.items) { item in
                        HStack(alignment: .top, spacing: T.s8) {
                            TagChip(text: item.kind.rawValue)
                            Text(item.text)
                                .font(T.f12)
                                .foregroundStyle(T.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                    if plan.isExpired {
                        Label("劳动仲裁时效已过（一年）", systemImage: "exclamationmark.triangle.fill")
                            .font(T.f11)
                            .foregroundStyle(T.riskHigh)
                    } else {
                        Label("劳动仲裁时效还剩 \(plan.remainingDays) 天", systemImage: "clock")
                            .font(T.f11)
                            .foregroundStyle(T.ink3)
                    }
                }
            }
        }
    }
}

// MARK: - 纪要主线

/// 纪要主线（没有规则包的场景）。
public struct SummaryColumn: View {
    let meeting: Meeting

    public init(meeting: Meeting) { self.meeting = meeting }

    public var body: some View {
        VStack(alignment: .leading, spacing: T.s24) {
            if let s = meeting.summary {
                if !s.summary.isEmpty {
                    VStack(alignment: .leading, spacing: T.s8) {
                        SectionTitle("概要", systemImage: "text.alignleft", tint: T.ink)
                        Text(s.summary)
                            .font(T.f13)
                            .foregroundStyle(T.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !s.points.isEmpty {
                    VStack(alignment: .leading, spacing: T.s8) {
                        SectionTitle("讨论要点", systemImage: "text.bubble", tint: T.ink)
                        Card {
                            VStack(alignment: .leading, spacing: T.s12) {
                                ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                                    HStack(alignment: .top, spacing: T.s8) {
                                        if let t = p.timestamp {
                                            Text(t)
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(T.ink3)
                                                .frame(width: 42, alignment: .leading)
                                        }
                                        Text(p.text)
                                            .font(T.f13)
                                            .foregroundStyle(T.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                }
                if !s.decisions.isEmpty {
                    VStack(alignment: .leading, spacing: T.s8) {
                        SectionTitle("决议事项", systemImage: "checkmark.seal.fill", tint: T.riskLow)
                        Card {
                            VStack(alignment: .leading, spacing: T.s8) {
                                ForEach(s.decisions, id: \.self) { d in
                                    HStack(alignment: .top, spacing: T.s8) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(T.riskLow)
                                        Text(d)
                                            .font(T.f13)
                                            .foregroundStyle(T.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                }
                if !s.todos.isEmpty {
                    VStack(alignment: .leading, spacing: T.s8) {
                        SectionTitle("待办事项", systemImage: "list.bullet", tint: T.brandInk)
                        Card {
                            VStack(spacing: 0) {
                                ForEach(Array(s.todos.enumerated()), id: \.offset) { i, t in
                                    HStack(alignment: .top, spacing: T.s12) {
                                        Text(t.task)
                                            .font(T.f13)
                                            .foregroundStyle(T.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: T.s12)
                                        Text(t.owner)
                                            .font(T.f11)
                                            .foregroundStyle(T.ink2)
                                        Text(t.due)
                                            .font(T.f11)
                                            .foregroundStyle(T.ink3)
                                    }
                                    .padding(.vertical, T.s12)
                                    .overlay(alignment: .bottom) {
                                        if i < s.todos.count - 1 {
                                            Rectangle().fill(T.hairline).frame(height: 0.5)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                EmptyState(systemImage: "doc.text", title: "还没有纪要")
            }
        }
    }
}

// MARK: - 抽屉内容

/// 转写。**字级片段先聚合成可读的行** —— 否则一屏只能看十几个字。
public struct TranscriptColumn: View {
    @EnvironmentObject private var store: AppStore
    let meeting: Meeting

    public init(meeting: Meeting) { self.meeting = meeting }

    private var lines: [SegmentAggregator.Line] {
        if meeting.timestampLevel == .word {
            return SegmentAggregator.lines(from: meeting.segments)
        }
        return meeting.segments.enumerated().map {
            SegmentAggregator.Line(id: $0.offset, start: $0.element.start, end: $0.element.end,
                                   speaker: $0.element.speaker, text: $0.element.text,
                                   parts: [$0.element])
        }
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if meeting.segments.isEmpty {
                        EmptyState(systemImage: "waveform", title: "没有转写内容")
                    } else {
                        ForEach(lines) { line in
                            HStack(alignment: .top, spacing: T.s8) {
                                Text(line.timeLabel)
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(T.ink3)
                                    .frame(width: 48, alignment: .leading)
                                Text(line.text)
                                    .font(T.f13)
                                    .foregroundStyle(T.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Button {
                                    store.audioPlayer.play(from: line.start)
                                } label: {
                                    Image(systemName: "play.circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(T.ink3)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("从这句播放")
                            }
                            .padding(.vertical, 5)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(T.hairline.opacity(0.6)).frame(height: 0.5)
                            }
                            .id(line.id)
                        }
                    }
                }
                .padding(T.s16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: store.transcriptJump) { jump in
                guard let jump else { return }
                // 按时间戳定位到行
                if let ts = jump.timestamp,
                   let target = lines.first(where: { $0.start <= ts && ts <= $0.end }) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(target.id, anchor: .center)
                    }
                }
            }
        }
    }
}

public struct FactsColumn: View {
    @EnvironmentObject private var store: AppStore
    let meeting: Meeting

    public init(meeting: Meeting) { self.meeting = meeting }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T.s12) {
                if meeting.facts.isEmpty {
                    EmptyState(systemImage: "list.bullet.rectangle", title: "没有要素")
                } else {
                    ForEach(meeting.facts) { f in
                        VStack(alignment: .leading, spacing: T.s4) {
                            HStack(spacing: T.s8) {
                                TagChip(text: f.label, tint: T.ink2, fill: T.subtle)
                                Text(f.value).font(T.f13).foregroundStyle(T.ink)
                                if !f.bilateral { SolidBadge(text: "单方", color: T.ink3) }
                            }
                            if !f.quote.isEmpty {
                                Button {
                                    store.jumpToTranscript(query: f.quote, timestamp: f.timestamp)
                                } label: {
                                    HStack(alignment: .top, spacing: T.s8) {
                                        Text("「\(f.quote)」")
                                            .font(T.f11).foregroundStyle(T.ink3)
                                        Image(systemName: "play.circle")
                                            .font(.system(size: 11)).foregroundStyle(T.brandInk)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.bottom, T.s12)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(T.hairline).frame(height: 0.5)
                        }
                    }
                }
            }
            .padding(T.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

public struct SubtitleColumn: View {
    let meeting: Meeting

    public init(meeting: Meeting) { self.meeting = meeting }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T.s4) {
                let srt = SubtitleRenderer.srt(from: meeting.segments)
                if srt.isEmpty {
                    EmptyState(systemImage: "captions.bubble", title: "没有字幕")
                } else {
                    Text(srt)
                        .font(.system(size: 11).monospaced())
                        .foregroundStyle(T.ink2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(T.s16)
        }
    }
}

// MARK: - 播放条

/// 常驻底部的播放条。
struct PlayerBar: View {
    @EnvironmentObject private var store: AppStore
    let meeting: Meeting

    var body: some View {
        HStack(spacing: T.s12) {
            Button {
                store.audioPlayer.toggle()
            } label: {
                Image(systemName: store.audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(T.brand))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.audioPlayer.isPlaying ? "暂停" : "播放")

            Text(Self.time(store.audioPlayer.currentTime))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(T.ink3)
                .frame(width: 40, alignment: .leading)

            Slider(value: Binding(
                get: { store.audioPlayer.currentTime },
                set: { store.audioPlayer.seek(to: $0) }),
                in: 0...max(store.audioPlayer.duration, 0.01))
                .controlSize(.small)

            Text(Self.time(store.audioPlayer.duration))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(T.ink3)
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, T.s16)
        .padding(.vertical, T.s8)
        .background(T.canvas)
    }

    private static func time(_ s: Double) -> String {
        String(format: "%02d:%02d", Int(s) / 60, Int(s) % 60)
    }
}

/// 重命名弹窗。
struct RenameSheet: View {
    let initial: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @FocusState private var focused: Bool

    init(initial: String, onSave: @escaping (String) -> Void) {
        self.initial = initial
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: T.s16) {
            Text("重命名会议").font(T.f15).foregroundStyle(T.ink)
            TextField("会议名称", text: $text)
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
        .padding(T.s20)
        .frame(width: 360)
        .onAppear {
            text = initial
            focused = true
        }
    }

    private func save() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        onSave(t)
        dismiss()
    }
}
