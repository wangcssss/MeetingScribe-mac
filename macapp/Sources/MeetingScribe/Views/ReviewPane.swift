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
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
            .background(.quaternary.opacity(0.35))

            Divider()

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
                                        .foregroundStyle(.tertiary)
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
                            .foregroundStyle(.secondary)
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
                    Text(fact.value)
                        .font(Theme.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    // 标签紧跟在内容后面 —— 推到最右边会让人看不出它说的是哪一条
                    if !fact.bilateral {
                        StatusBadge(label: "单方主张", color: .orange)
                    }
                    Spacer(minLength: 0)
                }

                if !fact.detail.isEmpty {
                    Text(fact.detail)
                        .font(Theme.secondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 引文行与复盘页「依据原话」同一套字阶，跨页扫读节奏一致
                if !fact.quote.isEmpty {
                    Button(action: onJump) {
                        HStack(alignment: .top, spacing: 7) {
                            if let label = fact.timeLabel {
                                Text(label)
                                    .font(Theme.meta.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 42, alignment: .leading)
                            }
                            Text("「\(fact.quote)」")
                                .font(Theme.secondary)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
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
                Divider()

                // 筛选栏固定在正文之上、用 Divider 与正文分开：
                // 滚动时筛选仍在，正文之间也不再靠大片空白撑层级。
                if review != nil && activePack != nil {
                    filterBar(review: review, pack: activePack)
                    Divider()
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
                                        Text("可单独补生成行动方案（定性 / 行动清单 / 时效倒计时），不会重跑复盘。")
                                            .font(Theme.secondary)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button("生成行动方案") {
                                            state.generateActionPlan(meetingID: meeting.id)
                                        }
                                    }
                                }
                            }
                            if rules.isEmpty {
                                Text("当前筛选下没有检查项。可以打开「显示未触发项」，或点「全部」清除风险筛选。")
                                    .font(Theme.secondary)
                                    .foregroundStyle(.secondary)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                            Divider()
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

    /// 顶部工具条：复制 / 重新生成 / 统计 / 目录。
    ///
    /// 目录用 Menu 而不是常驻侧栏：860px 宽的内容区再切一列，
    /// 双视角卡片的正文会被挤成很窄的一条。
    private func toolbar(_ proxy: ScrollViewProxy, review: Review?, rules: [RuleCheck]) -> some View {
        HStack(spacing: 12) {
            if let review {
                CopyButton(title: "复制报告") {
                    MarkdownRenderer.plainReview(review, pack: pack,
                                                 plan: meeting.actionPlan,
                                                 deadlineReference: meeting.createdAt)
                }
            }
            if meeting.sceneValue.supportsReview {
                Button {
                    state.regenerateReview(meetingID: meeting.id)
                } label: {
                    Label("重新生成", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(meeting.status.isBusy)
                .help("重新核对一遍检查清单")

                Button {
                    showEstimator = true
                } label: {
                    Label("补偿估算", systemImage: "banknote")
                }
                .buttonStyle(.borderless)
                .help("按《劳动合同法》第 47 条估算 N / N+1 / 2N（纯本地计算，不联网）")
                .sheet(isPresented: $showEstimator) { EstimatorSheet() }
            }
            Spacer()
            if let review {
                Text("\(review.findings.count) 项检查 · \(review.triggeredFindings.count) 项触发")
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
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
                        Label("目录", systemImage: "list.bullet")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("跳到某条检查项")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.35))
    }

    /// 风险筛选胶囊栏 + 未触发开关。
    private func filterBar(review: Review?, pack: RulePack?) -> some View {
        let counts = Dictionary(grouping: review?.triggeredFindings ?? []) { rule -> RuleCheck.Risk in
            pack?.rules.first { $0.id == rule.ruleID }?.risk ?? .info
        }
        return HStack(spacing: 8) {
            filterChip(title: "全部",
                       tint: .accentColor,
                       selected: riskFilter == nil) {
                riskFilter = nil
            }
            ForEach(RuleCheck.Risk.allCases, id: \.self) { risk in
                let n = counts[risk]?.count ?? 0
                filterChip(title: "\(risk.displayName) \(n)",
                           tint: risk.tint,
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
        .background(Theme.subtleFill)
    }

    private func disclaimer(_ pack: RulePack) -> some View {
        Label(pack.disclaimer, systemImage: "exclamationmark.shield")
            .font(Theme.meta)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 1)
            )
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

    /// 筛选胶囊：选中态 = 该风险色 12% 填充 + 同色文字；未选中 = 统一弱填充。
    private func filterChip(title: String,
                            tint: Color,
                            selected: Bool,
                            enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint.opacity(enabled ? 1 : 0.3))
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(Theme.meta.weight(selected ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(selected ? tint.opacity(0.12) : Theme.subtleFill, in: Capsule())
            .foregroundStyle(enabled ? (selected ? tint : Color.secondary)
                                     : Color.secondary.opacity(0.5))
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
                    .foregroundStyle(.secondary)
            } else {
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(review.evidence) { item in
                            HStack(alignment: .top, spacing: 9) {
                                StatusBadge(label: item.kind.displayName, color: item.kind.tint)
                                if let label = item.timeLabel {
                                    Text(label)
                                        .font(Theme.meta.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 42, alignment: .leading)
                                }
                                Text(item.text)
                                    .font(Theme.body)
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
        Card {
            VStack(alignment: .leading, spacing: 10) {
                // 标题行：风险等级统一成「点 + 字」的 StatusBadge；
                // 未触发时点变灰，不再另起一套小方块徽章。
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(rule.title)
                        .font(Theme.sectionTitle)
                    StatusBadge(label: rule.risk.displayName,
                                color: finding.triggered ? rule.risk.tint : Color.secondary.opacity(0.5))
                    if !finding.triggered {
                        Text("未触发")
                            .font(Theme.meta)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }

                Button {
                    showStandard.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showStandard ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                        Text(rule.article)
                            .font(Theme.meta)
                        Text(showStandard ? "收起标准" : "看标准原文与出处")
                            .font(Theme.meta)
                            .foregroundStyle(Color.accentColor.opacity(0.9))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                if showStandard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(rule.standard)
                            .font(Theme.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        HStack(spacing: 6) {
                            Text("出处：\(rule.source)")
                            MetaDot()
                            Text("核验日期：\(rule.reviewedAt)")
                            if let url = URL(string: rule.sourceURL) {
                                Link("打开原文", destination: url)
                            }
                        }
                        .font(Theme.meta)
                        .foregroundStyle(.secondary)
                    }
                }

                if finding.triggered {
                    // 双栏：同一份事实，两种推导。配色语义保留（公司蓝 / 员工橙），
                    // 改成带描边的内嵌卡片 + SectionHeader 风格小标题。
                    HStack(alignment: .top, spacing: 12) {
                        viewColumn(title: "公司视角", icon: "building.2",
                                   text: finding.companyView, tint: .blue)
                        viewColumn(title: "员工视角", icon: "person.crop.circle",
                                   text: finding.employeeView, tint: .orange)
                    }

                    if !finding.quotes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader("依据原话", systemImage: "text.quote", iconColor: .secondary)
                            ForEach(finding.quotes) { quote in
                                Button { onJump(quote) } label: {
                                    HStack(alignment: .top, spacing: 7) {
                                        if let label = quote.timeLabel {
                                            Text(label)
                                                .font(Theme.meta.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .frame(width: 42, alignment: .leading)
                                        }
                                        Text("「\(quote.text)」")
                                            .font(Theme.secondary)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("跳到转写里的这句原话")
                            }
                        }
                    }

                    if !finding.missing.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            SectionHeader("还缺这些信息", systemImage: "questionmark.circle", iconColor: .orange)
                            ForEach(finding.missing, id: \.self) { m in
                                Text("· \(m)")
                                    .font(Theme.secondary)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func viewColumn(title: String, icon: String, text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title, systemImage: icon, iconColor: tint)
            Text(text.isEmpty ? "（未触发）" : text)
                .font(Theme.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        )
    }
}

// MARK: - 配色

extension RuleCheck.Risk {
    var tint: Color {
        switch self {
        case .high: return .red
        case .medium: return .orange
        case .low: return .yellow
        case .info: return .blue
        }
    }
}

extension EvidenceItem.Kind {
    var tint: Color {
        switch self {
        case .mutual: return .green
        case .unilateral: return .orange
        case .unanswered: return .gray
        // 「转写未提及」是缺失信息，不是有人说过话 —— 用更淡的颜色区分开
        case .notRaised: return .gray.opacity(0.6)
        }
    }
}
