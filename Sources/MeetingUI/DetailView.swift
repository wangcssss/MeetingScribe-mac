import MeetingCore
import SwiftUI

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
        }
        .overlay(alignment: .bottom) { drawerOverlay }
        .animation(.easeInOut(duration: 0.2), value: drawer)
        .onChange(of: store.transcriptJump) { jump in
            if jump != nil { drawer = .transcript }
        }
        .onExitCommand { drawer = nil }
    }

    // MARK: 顶栏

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
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(T.f11)
                        .foregroundStyle(T.riskHigh)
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
                .accessibilityLabel("复制报告")
                .help("复制复盘报告（纯文本）")

                IconButton(systemImage: "square.and.arrow.down", label: "导出") {}
                IconButton(systemImage: "ellipsis", label: "更多操作") {}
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
                    if s != meeting.scene {
                        Task { await store.changeScene(meeting.id, to: s) }
                    }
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
        .accessibilityLabel("场景：\(meeting.scene.rawValue)")
        .help("场景决定要素与复盘口径。切换会重新分析，但不重新转写。")
    }

    // MARK: 抽屉入口

    private var drawerBar: some View {
        HStack(spacing: T.s8) {
            drawerChip(.transcript, count: meeting.segments.count)
            if !meeting.facts.isEmpty { drawerChip(.facts, count: meeting.facts.count) }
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
        .accessibilityLabel("打开\(kind.title)")
    }

    // MARK: 主线

    @ViewBuilder
    private var mainLine: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T.s24) {
                if meeting.scene.isReviewable {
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

    // MARK: 抽屉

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

    private func copyReport() {
        guard let review = meeting.review else { return }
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
}

// MARK: - 复盘主线

/// 复盘主线：定性 → 事实要素 → 逐条核对 → 证据清单 → 接下来。
struct ReviewColumn: View {
    @EnvironmentObject private var store: AppStore
    let meeting: Meeting

    private var pack: RulePack? { RuleLibrary.pack(id: meeting.review?.rulePackID ?? "") }
    private var findings: [Finding] {
        meeting.review?.findings.filter(\.triggered) ?? []
    }

    var body: some View {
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
                FactsBlock(facts: meeting.facts)
            }

            if let pack {
                VStack(alignment: .leading, spacing: T.s12) {
                    SectionTitle("逐条核对", systemImage: "checkmark.seal", tint: T.brandInk) {
                        Text("\(findings.count) / \(pack.rules.count) 项触发")
                            .font(T.f11)
                            .foregroundStyle(T.ink3)
                    }
                    if let disclaimer = pack.disclaimer.isEmpty ? nil : pack.disclaimer {
                        Text(disclaimer)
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
                            Button {
                                store.jumpToTranscript(query: q.text, timestamp: q.timestamp)
                            } label: {
                                HStack(alignment: .top, spacing: T.s8) {
                                    if let label = q.timeLabel {
                                        Text(label)
                                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                            .foregroundStyle(T.brandInk)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(T.brandSoft, in: Capsule())
                                    }
                                    Text("「\(q.text)」")
                                        .font(T.f12)
                                        .foregroundStyle(T.ink2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("跳到原话")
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

/// 事实要素。
struct FactsBlock: View {
    let facts: [Fact]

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
                                Text("「\(f.quote)」")
                                    .font(T.f11)
                                    .foregroundStyle(T.ink3)
                                    .fixedSize(horizontal: false, vertical: true)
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
struct SummaryColumn: View {
    let meeting: Meeting

    var body: some View {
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

struct TranscriptColumn: View {
    let meeting: Meeting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T.s8) {
                if meeting.segments.isEmpty {
                    EmptyState(systemImage: "waveform", title: "没有转写内容")
                } else {
                    ForEach(Array(meeting.segments.enumerated()), id: \.element.id) { i, seg in
                        HStack(alignment: .top, spacing: T.s8) {
                            Text(seg.timeLabel)
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(T.ink3)
                                .frame(width: 48, alignment: .leading)
                            Text(seg.text)
                                .font(T.f13)
                                .foregroundStyle(T.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                        .overlay(alignment: .bottom) {
                            if i < meeting.segments.count - 1 {
                                Rectangle().fill(T.hairline.opacity(0.5)).frame(height: 0.5)
                            }
                        }
                    }
                }
            }
            .padding(T.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct FactsColumn: View {
    let meeting: Meeting

    var body: some View {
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
                                Text("「\(f.quote)」")
                                    .font(T.f11).foregroundStyle(T.ink3)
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

struct SubtitleColumn: View {
    let meeting: Meeting

    var body: some View {
        VStack(spacing: T.s12) {
            EmptyState(systemImage: "captions.bubble",
                       title: "字幕",
                       message: "这一版还没有生成字幕 —— 下一期接上导出时一起做。")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
