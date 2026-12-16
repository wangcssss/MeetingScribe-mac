import MeetingCore
import SwiftUI


// MARK: - 要素清单

/// 要素清单：把这场对话拆成结构化事实，每条挂原话和时间点。
///
/// 这个页面对**所有场景**都有用 —— 要素是通用能力，规则包才是垂直的。
struct FactsPane: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if !meeting.facts.isEmpty {
                    CopyButton(title: "复制要素") {
                        MarkdownRenderer.plainFacts(meeting.facts)
                    }
                }
                Spacer()
                Text("\(meeting.facts.count) 条")
                    .font(Theme.meta)
                    .foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
            .background(Theme.subtleFill)

            Rectangle().fill(Theme.cardStroke).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if meeting.facts.isEmpty {
                        EmptyStateView(systemImage: "list.bullet.rectangle",
                                       title: meeting.status == .done ? "暂无要素" : "尚未提取",
                                       message: meeting.status == .done
                                           ? "这场会议还没有抽取要素。重新生成纪要时会一并重做，不需要重新识别音频。"
                                           : "转写完成后会自动抽取要素。",
                                       action: meeting.status == .done
                                           ? { state.regenerateSummary(meetingID: meeting.id) }
                                           : nil,
                                       actionTitle: meeting.status == .done ? "重新生成纪要" : nil)
                    } else {
                        ForEach(groupedFacts, id: \.kind) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                SectionHeader(group.kind.displayName, systemImage: Self.kindIcon(group.kind)) {
                                    Text("\(group.items.count) 条")
                                        .font(Theme.meta)
                                        .foregroundStyle(Theme.ink3)
                                }
                                ForEach(group.items) { fact in
                                    FactRow(fact: fact,
                                            speakerColor: SpeakerPalette.color(for: fact.speaker ?? "S1"),
                                            onJump: { state.jumpToTranscript(query: fact.quote, timestamp: fact.timestamp) })
                                }
                            }
                        }

                        Label("标「单方主张」的要素表示：这件事只有一方说过，另一方没有接话。",
                              systemImage: "info.circle")
                            .font(Theme.meta)
                            .foregroundStyle(Theme.ink2)
                    }
                }
                .padding(20)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 大类 → SF Symbol。图标帮扫读定位分类，颜色仍走默认 accent。
    static func kindIcon(_ kind: Fact.Kind) -> String {
        switch kind {
        case .decision: return "checkmark.seal"
        case .commitment: return "hand.raised"
        case .condition: return "banknote"
        case .reason: return "lightbulb"
        case .demand: return "person.bust"
        case .objection: return "exclamationmark.bubble"
        case .arrangement: return "calendar"
        }
    }

    /// 按要素大类分组，组内保持抽取顺序。
    private var groupedFacts: [(kind: Fact.Kind, items: [Fact])] {
        let order: [Fact.Kind] = [.decision, .condition, .commitment, .reason, .demand, .objection, .arrangement]
        return order.compactMap { kind in
            let items = meeting.facts.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind, items)
        }
    }
}

/// 一条要素。
private struct FactRow: View {
    let fact: Fact
    let speakerColor: Color
    let onJump: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // 色点与转写页左侧色条同源，先看色再看名字
                    Circle().fill(speakerColor).frame(width: 6, height: 6)
                    Text(fact.label)
                        .font(Theme.sectionTitle)
                        .foregroundStyle(Theme.ink)
                    Text(fact.value)
                        .font(Theme.body)
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    // 标签紧跟在内容后面 —— 推到最右边会让人看不出它说的是哪一条
                    if !fact.bilateral {
                        TagChip(text: "单方主张",
                                tint: Theme.staffInk,
                                fill: Theme.staffFill)
                    }
                    Spacer(minLength: 0)
                }

                if !fact.detail.isEmpty {
                    Text(fact.detail)
                        .font(Theme.secondary)
                        .foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 引文行与复盘页「依据原话」同一套字阶，跨页扫读节奏一致
                if !fact.quote.isEmpty {
                    Button(action: onJump) {
                        QuoteLine(label: fact.timeLabel, text: fact.quote)
                    }
                    .buttonStyle(.plain)
                    .help("跳到转写里的这句原话")
                }
            }
        }
    }
}

// MARK: - 复盘报告

/// 复盘报告：按规则包逐条核对，公司视角与员工视角并列。
///
/// 界面上刻意把两栏放在一起 —— 这不是重复，是**同一份事实的两种合法性推导**，
/// 结论经常相反。分开放会让读者以为只有一个结论。
///
/// 腾讯会议式改版要点：
/// - 风险等级改成**实色块 + 白字**（扫视定位比淡底快得多）
/// - 双视角改成**明显底色**的左右两列（原来 6% 透明度几乎看不出区别）
/// - 依据原话的时间戳改成**可点胶囊**
struct ReviewPane: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting

    /// 风险筛选。nil = 全部风险等级。
    @State private var riskFilter: RuleCheck.Risk?
    /// 默认只看已触发项 —— 9 条全铺开太长，用户先看风险，再决定要不要看覆盖。
    @State private var showUntriggered = false
    /// 复盘看完，下一个问题几乎总是「那我能拿多少」，就地给入口。
    @State private var showEstimator = false

    private var pack: RulePack? { RulePackLibrary.pack(id: meeting.review?.rulePackID ?? "") }

    var body: some View {
        ScrollViewReader { proxy in
            let review = meeting.review
            let activePack = pack
            // 筛选结果在 body 顶部算一次往下传：之前工具条目录、正文列表各算一遍，
            // 每次渲染重复 O(规则×结论) 的过滤。
            let rules: [RuleCheck] = {
                guard let review, let activePack else { return [] }
                return visibleRules(review, activePack)
            }()

            VStack(spacing: 0) {
                toolbar(proxy, review: review, rules: rules)
                Rectangle().fill(Theme.cardStroke).frame(height: 0.5)

                // 筛选栏固定在正文之上：用发丝线与正文分开，
                // 滚动时筛选仍在，正文之间也不再靠大片空白撑层级。
                if review != nil && activePack != nil {
                    filterBar(review: review, pack: activePack)
                    Rectangle().fill(Theme.cardStroke).frame(height: 0.5)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let review, let activePack {
                            disclaimer(activePack)
                            // 行动层放在核对结论之前：读者先看「接下来」，再往下钻证据。
                            if let plan = meeting.actionPlan {
                                ActionPlanCard(plan: plan,
                                               meeting: meeting,
                                               pack: activePack,
                                               onJump: { ruleID in
                                                   proxy.scrollTo(ruleID, anchor: .top)
                                               })
                            } else {
                                Card {
                                    HStack(spacing: 10) {
                                        if state.generatingPlanMeetingIDs.contains(meeting.id) {
                                            // 生成要走一次模型调用（几十秒到几分钟）。
                                            // 之前这里什么都不显示，用户不知道是卡住了还是没点上。
                                            ProgressView()
                                                .controlSize(.small)
                                            Text("行动方案生成中…（要跑一次模型，通常几十秒）")
                                                .font(Theme.secondary)
                                                .foregroundStyle(Theme.ink2)
                                        } else {
                                            Text("可单独补生成行动方案（定性 / 行动清单 / 时效倒计时），不会重跑复盘。")
                                                .font(Theme.secondary)
                                                .foregroundStyle(Theme.ink2)
                                        }
                                        Spacer()
                                        if !state.generatingPlanMeetingIDs.contains(meeting.id) {
                                            BrandCapsuleButton(title: "生成行动方案",
                                                              systemImage: "sparkles") {
                                                state.generateActionPlan(meetingID: meeting.id)
                                            }
                                        }
                                    }
                                }
                            }
                            if rules.isEmpty {
                                Text("当前筛选下没有检查项。可以打开「显示未触发项」，或点「全部」清除风险筛选。")
                                    .font(Theme.secondary)
                                    .foregroundStyle(Theme.ink2)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: Theme.cornerInner, style: .continuous))
                            } else {
                                ForEach(rules) { rule in
                                    if let finding = review.finding(for: rule.id) {
                                        FindingCard(rule: rule,
                                                    finding: finding,
                                                    onJump: { quote in
                                                        state.jumpToTranscript(query: quote.text, timestamp: quote.timestamp)
                                                    })
                                            .id(rule.id)
                                    }
                                }
                            }
                            Rectangle().fill(Theme.cardStroke).frame(height: 0.5)
                            evidence(review)
                        } else if meeting.review == nil && meeting.sceneValue.supportsReview && meeting.status.isBusy {
                            // 生成中用骨架屏：提前交代版式，等待感比转圈短得多。
                            VStack(alignment: .leading, spacing: 14) {
                                SectionHeader("复盘生成中", systemImage: "hourglass")
                                SkeletonBlock(groups: 3)
                            }
                        } else {
                            EmptyStateView(systemImage: "shield.lefthalf.filled",
                                           title: meeting.sceneValue.supportsReview ? "复盘报告未生成" : "该场景暂无规则包",
                                           message: meeting.sceneValue.supportsReview
                                               ? "转写已经完成。重新核对一遍检查清单不会重新识别音频。"
                                               : "「\(meeting.sceneValue.rawValue)」场景目前没有配套的检查清单，只提供要素抽取。",
                                           action: meeting.sceneValue.supportsReview
                                               ? { state.regenerateReview(meetingID: meeting.id) }
                                               : nil,
                                           actionTitle: meeting.sceneValue.supportsReview ? "重新生成复盘" : nil)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 860, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        // 换会议时清掉筛选：上一个会议的「高 5」留到下一个会议，
        // 会让用户以为新会议只有 2 条检查项。
        .onChange(of: meeting.id) { _ in
            riskFilter = nil
            showUntriggered = false
        }
    }

    /// 顶部工具条。
    ///
    /// 腾讯会议式：**复制 / 重新生成 / 补偿估算** 都用文字胶囊，
    /// 「目录」收成一个纯图标按钮（原来是一个带 chevron 的 Menu，
    /// 图标本身已是 list.bullet，再挂一个下拉指示器是双信号）。
    private func toolbar(_ proxy: ScrollViewProxy, review: Review?, rules: [RuleCheck]) -> some View {
        HStack(spacing: 8) {
            if let review {
                CopyCapsuleButton(title: "复制报告") {
                    MarkdownRenderer.plainReview(review, pack: pack,
                                                 plan: meeting.actionPlan,
                                                 deadlineReference: meeting.createdAt)
                }
            }
            if meeting.sceneValue.supportsReview {
                QuietCapsuleButton(title: "重新生成", systemImage: "arrow.clockwise") {
                    state.regenerateReview(meetingID: meeting.id)
                }
                .disabled(meeting.status.isBusy)
                .help("重新核对一遍检查清单")

                QuietCapsuleButton(title: "补偿估算", systemImage: "banknote") {
                    showEstimator = true
                }
                .help("按《劳动合同法》第 47 条估算 N / N+1 / 2N（纯本地计算，不联网）")
                .sheet(isPresented: $showEstimator) { EstimatorSheet() }
            }
            Spacer()
            if let review {
                Text("\(review.findings.count) 项检查 · \(review.triggeredFindings.count) 项触发")
                    .font(Theme.meta)
                    .foregroundStyle(Theme.ink3)
                if pack != nil {
                    Menu {
                        ForEach(rules) { rule in
                            Button(rule.title) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    proxy.scrollTo(rule.id, anchor: .top)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.ink2)
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("跳到某条检查项")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(Theme.subtleFill)
    }

    /// 风险筛选胶囊栏 + 未触发开关。
    private func filterBar(review: Review?, pack: RulePack?) -> some View {
        let counts = Dictionary(grouping: review?.triggeredFindings ?? []) { rule -> RuleCheck.Risk in
            pack?.rules.first { $0.id == rule.ruleID }?.risk ?? .info
        }
        return HStack(spacing: 8) {
            filterChip(title: "全部",
                       tint: Theme.brandInk,
                       selected: riskFilter == nil) {
                riskFilter = nil
            }
            ForEach(RuleCheck.Risk.allCases, id: \.self) { risk in
                let n = counts[risk]?.count ?? 0
                filterChip(title: "\(risk.displayName) \(n)",
                           tint: risk.solid,
                           selected: riskFilter == risk,
                           enabled: n > 0) {
                    riskFilter = (riskFilter == risk ? nil : risk)
                }
            }
            Spacer(minLength: 8)
            Toggle("显示未触发项", isOn: $showUntriggered)
                .toggleStyle(.checkbox)
                .font(Theme.meta)
                .help("默认只显示触发的检查项；打开后可看全部核对覆盖")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(Theme.canvasBg)
    }

    private func disclaimer(_ pack: RulePack) -> some View {
        Label(pack.disclaimer, systemImage: "exclamationmark.shield")
            .font(Theme.meta)
            .foregroundStyle(Theme.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: Theme.cornerInner, style: .continuous))
    }

    /// 风险筛选 + 是否显示未触发项。
    private func visibleRules(_ review: Review, _ pack: RulePack) -> [RuleCheck] {
        pack.rules.filter { rule in
            guard let finding = review.finding(for: rule.id) else { return false }
            if let riskFilter, rule.risk != riskFilter { return false }
            if !showUntriggered && !finding.triggered { return false }
            return true
        }
    }

    /// 筛选胶囊：选中态 = 白底 + 该风险色文字 + 实色圆点；未选中 = 透明底。
    private func filterChip(title: String,
                            tint: Color,
                            selected: Bool,
                            enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(enabled ? tint : tint.opacity(0.3))
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(Theme.meta.weight(selected ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(selected ? Theme.card : Color.clear, in: Capsule())
            .overlay(
                Capsule().strokeBorder(selected ? tint.opacity(0.35) : Color.clear, lineWidth: 0.5)
            )
            .foregroundStyle(enabled ? (selected ? tint : Theme.ink2)
                                     : Theme.ink3.opacity(0.6))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func evidence(_ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("证据清单", systemImage: "checklist")
            if review.evidence.isEmpty {
                Text("（没有识别出需要特别留意的分歧点）")
                    .font(Theme.secondary)
                    .foregroundStyle(Theme.ink2)
            } else {
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(review.evidence) { item in
                            HStack(alignment: .top, spacing: 9) {
                                TagChip(text: item.kind.displayName,
                                        tint: item.kind.inkColor,
                                        fill: item.kind.fillColor)
                                if let label = item.timeLabel {
                                    Text(label)
                                        .font(Theme.meta.monospacedDigit())
                                        .foregroundStyle(Theme.ink3)
                                        .frame(width: 42, alignment: .leading)
                                }
                                Text(item.text)
                                    .font(Theme.body)
                                    .foregroundStyle(Theme.ink)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 一条检查项的核对结果卡。
private struct FindingCard: View {
    let rule: RuleCheck
    let finding: Finding
    let onJump: (Quote) -> Void
    @State private var showStandard = false

    var body: some View {
        Card(radius: Theme.cornerInner) {
            VStack(alignment: .leading, spacing: 10) {
                // 标题行：风险等级用**实色块 + 白字**（SolidBadge）。
                // 未触发时整块变灰，不再另起一套小方块徽章。
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(rule.title)
                        .font(Theme.sectionTitle)
                        .foregroundStyle(Theme.ink)
                    if finding.triggered {
                        SolidBadge(label: rule.risk.displayName, color: rule.risk.solid)
                    } else {
                        SolidBadge(label: "未触发", color: Theme.ink3.opacity(0.55))
                    }
                    Spacer(minLength: 0)
                }

                Button {
                    showStandard.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showStandard ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                        Text(rule.article)
                            .font(Theme.meta)
                        Text(showStandard ? "收起标准" : "看标准原文与出处")
                            .font(Theme.meta)
                            .foregroundStyle(Theme.brandInk)
                    }
                    .foregroundStyle(Theme.ink2)
                }
                .buttonStyle(.plain)

                if showStandard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(rule.standard)
                            .font(Theme.secondary)
                            .foregroundStyle(Theme.ink2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: Theme.cornerInner, style: .continuous))
                        HStack(spacing: 6) {
                            Text("出处：\(rule.source)")
                            MetaDot()
                            Text("核验日期：\(rule.reviewedAt)")
                            if let url = URL(string: rule.sourceURL) {
                                Link("打开原文", destination: url)
                            }
                        }
                        .font(Theme.meta)
                        .foregroundStyle(Theme.ink3)
                    }
                }

                if finding.triggered {
                    // 双栏：同一份事实，两种推导。**底色要明显** ——
                    // 原来 6% 透明度在屏幕上几乎看不出区别，
                    // 读者会以为两栏是同一段话。
                    HStack(alignment: .top, spacing: 10) {
                        viewColumn(title: "公司视角", icon: "building.2",
                                   text: finding.companyView,
                                   fill: Theme.companyFill,
                                   ink: Theme.companyInk)
                        viewColumn(title: "员工视角", icon: "person.crop.circle",
                                   text: finding.employeeView,
                                   fill: Theme.staffFill,
                                   ink: Theme.staffInk)
                    }

                    if !finding.quotes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader("依据原话", systemImage: "text.quote", iconColor: Theme.ink3)
                            ForEach(finding.quotes) { quote in
                                Button { onJump(quote) } label: {
                                    QuoteLine(label: quote.timeLabel, text: quote.text)
                                }
                                .buttonStyle(.plain)
                                .help("跳到转写里的这句原话")
                            }
                        }
                    }

                    if !finding.missing.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            SectionHeader("还缺这些信息", systemImage: "questionmark.circle",
                                          iconColor: Theme.staffInk)
                            ForEach(finding.missing, id: \.self) { m in
                                Text("· \(m)")
                                    .font(Theme.secondary)
                                    .foregroundStyle(Theme.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func viewColumn(title: String, icon: String, text: String, fill: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ink)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
            }
            Text(text.isEmpty ? "（未触发）" : text)
                .font(Theme.body)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(11)
        // 两栏等高：HStack 的高度取最高的一栏，再把这个高度分给矮的一栏，
        // 内容仍然顶对齐 —— 底边不齐看着像没对齐。
        //
        // **顺序很关键**：先撑高、再上底色。反过来的话底色块只画到内容自然高度，
        // 撑出来的那段是透明的，等高就白做了。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(fill, in: RoundedRectangle(cornerRadius: Theme.cornerInner, style: .continuous))
    }
}

// MARK: - 公共片段

/// 引文行：时间戳做成可点胶囊，整行可点跳回转写。
struct QuoteLine: View {
    let label: String?
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let label {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.brandInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.brandSoft, in: Capsule())
            }
            Text("「\(text)」")
                .font(Theme.secondary)
                .foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 配色

extension RuleCheck.Risk {
    /// 淡底色（筛选点、图标用）。
    var tint: Color {
        switch self {
        case .high: return Color(hex: 0xE5484D)
        case .medium: return Color(hex: 0xF76B15)
        case .low: return Color(hex: 0xD9A441)
        case .info: return Color(hex: 0x8A8A8E)
        }
    }

    /// 实色（徽标底，白字）。扫视定位比淡底快得多。
    var solid: Color {
        switch self {
        case .high: return Color(hex: 0xE5484D)
        case .medium: return Color(hex: 0xF76B15)
        case .low: return Color(hex: 0xC98A2E)
        case .info: return Color(hex: 0x8A8A8E)
        }
    }
}

extension EvidenceItem.Kind {
    var tint: Color {
        switch self {
        case .mutual: return Theme.dynamic(light: 0x2E9E5B, dark: 0x6FCB96)
        case .unilateral: return Theme.staffInk
        case .unanswered: return Theme.dynamic(light: 0x8A8A8E, dark: 0x9A9AA0)
        // 「转写未提及」是缺失信息，不是有人说过话 —— 用更淡的颜色区分开
        case .notRaised: return Theme.dynamic(light: 0x8A8A8E, dark: 0x6F6D66)
        }
    }

    var inkColor: Color {
        switch self {
        case .mutual: return Theme.dynamic(light: 0x1F7A45, dark: 0x8FDDB2)
        case .unilateral: return Theme.staffInk
        case .unanswered: return Theme.dynamic(light: 0x5C5C61, dark: 0xB9B9BE)
        case .notRaised: return Theme.dynamic(light: 0x8A8A8E, dark: 0x8A8A8E)
        }
    }

    var fillColor: Color {
        switch self {
        case .mutual: return Theme.dynamic(light: 0xE3F5EA, dark: 0x16301F)
        case .unilateral: return Theme.staffFill
        case .unanswered: return Theme.dynamic(light: 0xF2F3F5, dark: 0x252529)
        case .notRaised: return Theme.dynamic(light: 0xF7F7F8, dark: 0x1F1F22)
        }
    }
}
