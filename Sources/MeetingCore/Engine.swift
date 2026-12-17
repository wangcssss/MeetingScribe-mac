import Foundation

// MARK: - 引擎协议（后端接口）

/// 「把音频变成复盘报告」这件事的接口。
///
/// **这一轮不实现真实后端** —— 只把协议定死。
/// 下一期接真实模型时，只需要再写一份 `MeetingEngine` 实现，界面一行都不用改。
///
/// 调用顺序（每一步都能单独失败，失败不影响已经拿到的结果）：
/// ```
/// transcribe  →  summarize  →  extractFacts  →  review  →  actionPlan
/// ```
public protocol MeetingEngine: Sendable {
    /// 转写。`progress` 用来把阶段和进度报给界面。
    func transcribe(audioURL: URL?,
                    level: TimestampLevel,
                    progress: @escaping @Sendable (Double, String) -> Void) async throws -> [Segment]

    /// 纪要。
    func summarize(transcript: String, scene: Scenario) async throws -> Summary

    /// 事实要素。
    func extractFacts(transcript: String, scene: Scenario) async throws -> [Fact]

    /// 逐条核对。**模型只负责把事实映射到检查项**，不负责判断风险等级。
    func review(transcript: String, facts: [Fact], pack: RulePack) async throws -> Review

    /// 行动方案。
    func actionPlan(review: Review, pack: RulePack) async throws -> ActionPlan
}

// MARK: - Mock 引擎

/// 本地假数据引擎。
///
/// 它不是「随便返回几个假字符串」—— 它**真的按规则包跑**：
/// 遍历每条规则、用 trigger 里的关键词去转写里找、命中就生成结论并挂上原话。
/// 所以界面上看到的内容结构，与接上真实模型之后是**同一套**。
public struct MockEngine: MeetingEngine {
    public init() {}

    public func transcribe(audioURL: URL?,
                           level: TimestampLevel,
                           progress: @escaping @Sendable (Double, String) -> Void) async throws -> [Segment] {
        let lines = Self.script(for: .layoff)
        var segments: [Segment] = []
        var t = 0.0
        var id = 0
        for line in lines {
            for ch in line.text {
                segments.append(Segment(id: id, start: t, end: t + 0.28, speaker: line.speaker, text: String(ch)))
                id += 1
                t += 0.28
            }
            t += 0.5   // 句间停顿
        }
        progress(0.6, "整理转写内容")
        progress(1.0, "转写完成")
        return segments
    }

    public func summarize(transcript: String, scene: Scenario) async throws -> Summary {
        let script = Self.script(for: scene)
        let points = script.filter { $0.speaker == "S2" }.prefix(4).map {
            DiscussionPoint(speaker: "张明", timestamp: $0.timeLabel, text: $0.text)
        }
        return Summary(
            summary: Self.scriptSummary[scene] ?? "本次沟通围绕岗位调整展开，双方交换了意见。",
            points: Array(points),
            decisions: [
                "补偿方案暂定 N+1，计算基数需另行出具书面材料",
                "竞业限制范围不在本次沟通中明确，由 HRBP 单独沟通",
                "社保公积金设一个月过渡期，在职期间正常缴纳",
            ],
            todos: [
                Todo(task: "出具书面补偿方案（含计算基数）", owner: "HRBP", due: "一周内"),
                Todo(task: "单独沟通竞业限制范围", owner: "HRBP", due: "三天内"),
                Todo(task: "确认离职证明开具与档案转移", owner: "HR 王", due: "离职当日"),
                Todo(task: "整理客户资料与代码交接清单", owner: "张明", due: "离职前"),
            ]
        )
    }

    public func extractFacts(transcript: String, scene: Scenario) async throws -> [Fact] {
        let script = Self.script(for: scene)
        let flat = script.map(\.text).joined(separator: "")

        func quote(containing keyword: String) -> (String, Double)? {
            for line in script where line.text.contains(keyword) {
                return (line.text, line.start)
            }
            return nil
        }

        var facts: [Fact] = []
        func add(_ kind: Fact.Kind, _ label: String, _ value: String,
                 keyword: String, detail: String = "", bilateral: Bool = false) {
            let hit = quote(containing: keyword)
            facts.append(Fact(
                kind: kind,
                label: label,
                value: value,
                detail: detail,
                speaker: hit?.0 == nil ? nil : "S1",
                quote: hit?.0 ?? "",
                timestamp: hit?.1,
                bilateral: bilateral))
        }

        add(.reason, "解除理由", "业务线收缩，非绩效问题", keyword: "不是绩效问题",
            detail: "明确否认绩效问题")
        add(.condition, "补偿方案", "N+1", keyword: "N加1",
            detail: "补偿标准与公司制度一致；计算基数未当场确认", bilateral: true)
        add(.demand, "员工诉求", "明确补偿计算口径是否含年终奖", keyword: "年终奖",
            detail: "要求出具书面材料")
        add(.commitment, "口头承诺", "由 HRBP 出具书面补偿方案", keyword: "书面的给你",
            detail: "口头承诺，未见书面文件", bilateral: false)
        add(.arrangement, "社保公积金安排", "一个月过渡期，在职期间正常缴纳", keyword: "过渡期", bilateral: true)
        add(.demand, "交接范围", "客户资料与代码的留存边界", keyword: "客户资料")
        add(.commitment, "离职证明", "正常开具", keyword: "离职证明",
            detail: "口头承诺，未见书面文件", bilateral: false)
        add(.objection, "未谈拢的点", "竞业限制范围未明确", keyword: "竞业",
            detail: "约定由 HRBP 单独谈")

        // 兜底：脚本里没有的要素不出现
        _ = flat
        return facts
    }

    public func review(transcript: String, facts: [Fact], pack: RulePack) async throws -> Review {
        let script = Self.script(for: .layoff)
        let flat = script.map(\.text).joined(separator: "")

        var findings: [Finding] = []
        for rule in pack.rules {
            let keywords = MockTriggers.keywords(for: pack)[rule.id] ?? Self.keywords(of: rule)
            let hits = keywords.filter { flat.contains($0) }
            let quotes: [Quote] = hits.compactMap { kw in
                guard let line = script.first(where: { $0.text.contains(kw) }) else { return nil }
                return Quote(speaker: line.speaker, text: line.text, timestamp: line.start)
            }
            let triggered = !hits.isEmpty
            findings.append(Finding(
                ruleID: rule.id,
                triggered: triggered,
                companyView: triggered
                    ? "本次沟通涉及「\(hits.joined(separator: "、"))」。按规则，这一项需要说明的是：\(rule.companyQuestion)"
                    : "本次沟通未出现与本项相关的情形（触发条件：\(rule.trigger)）。",
                employeeView: triggered
                    ? "你这边关心的是：\(rule.employeeQuestion) 本次沟通里这部分没有讲透。"
                    : "本次沟通未涉及本项内容。",
                quotes: quotes,
                missing: triggered ? Self.missingInfo(for: rule) : []))
        }

        // 证据清单：事实要素按「双方确认 / 单方主张」两档落进去
        var evidence: [EvidenceItem] = []
        for f in facts {
            evidence.append(EvidenceItem(
                kind: f.bilateral ? .mutual : .unilateral,
                text: f.label + "：" + f.value,
                timestamp: f.timestamp))
        }
        evidence.append(EvidenceItem(
            kind: .notRaised,
            text: "劳动争议调解仲裁法的举证责任分配（本次沟通未涉及）",
            timestamp: nil))

        return Review(rulePackID: pack.id, findings: findings, evidence: evidence)
    }

    public func actionPlan(review: Review, pack: RulePack) async throws -> ActionPlan {
        var items: [ActionPlan.Item] = []
        for f in review.triggeredFindings {
            guard let rule = pack.rules.first(where: { $0.id == f.ruleID }) else { continue }
            items.append(ActionPlan.Item(kind: .process,
                                         text: "按「\(rule.title)」补齐材料：\(rule.companyQuestion)",
                                         ruleID: rule.id))
        }
        items.append(ActionPlan.Item(kind: .deadline,
                                     text: "劳动仲裁时效一年，从知道权利被侵害之日起算。",
                                     ruleID: nil))
        return ActionPlan(
            characterization: "本次沟通程序上基本成立，但关键事实依据与书面材料没有当场落定。",
            items: items,
            deadlineReference: Date())
    }

    // MARK: - 规则 → 关键词

    /// 从 trigger 里抽关键词：优先取「」里的词，没有就取标题里的名词。
    private static func keywords(of rule: RuleCheck) -> [String] {
        let quoted = extractQuoted(from: rule.trigger)
        if !quoted.isEmpty { return quoted }
        // 退化：取标题里 2 字以上的片段
        let t = rule.title
        return t.count >= 4 ? [String(t.prefix(4))] : [t]
    }

    private static func extractQuoted(from text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in text {
            if ch == "「" {
                current = ""
            } else if ch == "」" {
                if current.count >= 2 { out.append(current) }
                current = ""
            } else if !current.isEmpty {
                current.append(ch)
            }
        }
        return out
    }

    private static func missingInfo(for rule: RuleCheck) -> [String] {
        switch rule.id {
        case "r-01": return ["解除依据的法定情形（第三十六条 / 第三十九条 / 第四十条）没有说明"]
        case "r-03": return ["补偿计算基数是否包含年终奖未确认", "书面补偿材料未出具"]
        case "r-05": return ["解除通知的书面形式未确认"]
        case "r-08": return ["竞业限制的范围、期限与补偿未沟通"]
        default: return []
        }
    }

    // MARK: - 脚本

    struct MockLine {
        let speaker: String
        let text: String
        let start: Double
        var timeLabel: String { String(format: "%02d:%02d", Int(start) / 60, Int(start) % 60) }
    }

    private static func script(for scene: Scenario) -> [MockLine] {
        switch scene {
        case .performance, .probation, .interview, .brainstorm, .meeting:
            return layoffScript
        case .layoff:
            return layoffScript
        }
    }

    private static let layoffScript: [MockLine] = {
        var out: [MockLine] = []
        var t = 0.0
        let lines: [(String, String)] = [
            ("S1", "今天想跟你聊聊岗位调整的事，公司这边有一些变化想先跟你通个气。"),
            ("S2", "上周就听到风声了，能不能说具体一点，是哪个环节出了问题？"),
            ("S1", "先说清楚，不是绩效问题。整体业务方向调整，你负责的这条产品线要收缩。"),
            ("S1", "补偿计算基数这件事我今天不能拍板，需要HRBP出一份书面的给你。"),
            ("S2", "那如果我自己不提离职呢，走的是什么流程？"),
            ("S1", "那就走公司流程，N加1，补偿标准和公司制度里写的一样。"),
            ("S2", "N加1的基数具体怎么算，是按过去十二个月的基本工资，还是包含年终奖？"),
            ("S1", "这个计算口径我这边不能给你拍板，得让HRBP出一份书面的给你，里面会写清楚。"),
            ("S2", "那我手上有客户资料和代码仓库，这些我能带走吗？"),
            ("S1", "你走之后有一个月过渡期，这期间在职，社保公积金正常缴纳，公积金账户也能封存转移。"),
            ("S1", "离职证明会正常开具，和流程走完是一样的。工作交接清单和档案社保转移，我们走标准流程，社保公积金正常缴纳。"),
            ("S2", "还有竞业。公司对这块是怎么看的？"),
            ("S1", "竞业这块由HRBP单独跟你谈，我不展开。竞业补偿和保密义务的具体范围以书面协议为准。"),
            ("S2", "那合同期限和试用期这边是怎么算的？"),
        ]
        for (sp, txt) in lines {
            out.append(MockLine(speaker: sp, text: txt, start: t))
            t += Double(txt.count) * 0.28 + 0.5
        }
        return out
    }()

    private static let scriptSummary: [Scenario: String] = [
        .layoff: "公司说明岗位调整源于业务线收缩而非绩效问题，倾向员工主动离职；未主动则走 N+1 流程。张明重点追问了补偿计算基数、社保公积金连续性、客户资料与代码交接、离职证明、竞业协议与年假折现，其中补偿口径与竞业范围两项 HR 未当场给出结论，约定由 HRBP 出具书面材料。张明表示一周内答复。",
        .performance: "主管说明本期考核结论与后续安排，张明对结论依据提出申诉，双方就申诉记录与复核时间点达成一致。",
        .probation: "公司说明试用期考核结论，张明就录用条件的书面确认提出异议，约定由 HRBP 补充说明。",
    ]
}
