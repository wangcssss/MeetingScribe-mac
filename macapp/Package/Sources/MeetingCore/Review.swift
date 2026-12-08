import Foundation

/// 报告里引用的**原话**。
///
/// 这是整个产品的核心交互单元：一条结论 → 一段原话 → 一个时间点 → 点回转写。
public struct Quote: Codable, Hashable, Identifiable {
    public var id: UUID
    public var speaker: String?
    /// 原话（必须逐字出自转写）。
    public var text: String
    /// 时间点（秒）。
    public var timestamp: Double?

    public init(id: UUID = UUID(), speaker: String? = nil, text: String, timestamp: Double? = nil) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.timestamp = timestamp
    }

    public var timeLabel: String? {
        guard let timestamp else { return nil }
        return String(format: "%02d:%02d", Int(timestamp) / 60, Int(timestamp) % 60)
    }
}

/// 对**一条检查项**的核对结果。
///
/// 注意 `companyView` 和 `employeeView` 是**分别推导**的，不是同一段话复制两遍。
/// 同一句「会给你写推荐」，两个视角的结论完全不同 —— 这是双视角的全部价值所在。
public struct Finding: Codable, Hashable, Identifiable {
    public var id: UUID
    /// 对应 `RuleCheck.id`。
    public var ruleID: String
    /// 转写里的事实是否触发了这条检查项。
    public var triggered: Bool
    /// 公司视角的结论。
    public var companyView: String
    /// 员工视角的结论。
    public var employeeView: String
    /// 依据的原话。
    public var quotes: [Quote]
    /// 缺失的关键信息（转写里没提到、但判断这条所必需的）。
    public var missing: [String]

    public init(id: UUID = UUID(),
                ruleID: String,
                triggered: Bool,
                companyView: String = "",
                employeeView: String = "",
                quotes: [Quote] = [],
                missing: [String] = []) {
        self.id = id
        self.ruleID = ruleID
        self.triggered = triggered
        self.companyView = companyView
        self.employeeView = employeeView
        self.quotes = quotes
        self.missing = missing
    }
}

/// 证据清单里的一条：这场沟通里**哪句话是有共识的、哪句话是单方主张**。
public struct EvidenceItem: Codable, Hashable, Identifiable {
    public enum Kind: String, Codable, Hashable, CaseIterable {
        /// 双方都提到或都确认
        case mutual
        /// 只有一方说过，对方没接话
        case unilateral
        /// 提到了但没有明确回应
        case unanswered
        /// **这个话题在转写里压根没出现**（模型列的是缺失项，不是引文）。
        ///
        /// 为什么单独分一类：实测 M1 的输出里会把「工会通知程序」这种
        /// **转写中从未出现**的话题标成「未明确回应」。
        /// 但「未明确回应」的前提是「有人提了」——
        /// 标错了就是在暗示一段并不存在的对话。
        /// 所以代码会**按转写核对**：找不到对应原话的「未明确回应」改判成这一类。
        case notRaised

        public var displayName: String {
            switch self {
            case .mutual: return "双方确认"
            case .unilateral: return "单方主张"
            case .unanswered: return "未明确回应"
            case .notRaised: return "转写未提及"
            }
        }

        /// 解析模型给的类别。
        ///
        /// **必须同时认中文和英文** —— prompt 里让模型填的是中文
        /// （「双方确认」/「单方主张」/「未明确回应」），而 rawValue 是英文。
        /// 只认英文的话，模型返回的每一项都会被兜底成 `unilateral`，
        /// 「双方确认」这个分类在生产里等于不存在。
        public init(modelValue raw: String) {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            switch key {
            case "mutual", "双方确认", "双方都确认", "双方均确认":
                self = .mutual
            case "unanswered", "未明确回应", "未回应", "没有回应":
                self = .unanswered
            case "notRaised", "转写未提及", "未提及", "没有提到":
                self = .notRaised
            default:
                self = .unilateral
            }
        }
    }

    public var id: UUID
    public var text: String
    public var kind: Kind
    public var speakers: [String]
    public var timestamp: Double?

    public init(id: UUID = UUID(),
                text: String,
                kind: Kind,
                speakers: [String] = [],
                timestamp: Double? = nil) {
        self.id = id
        self.text = text
        self.kind = kind
        self.speakers = speakers
        self.timestamp = timestamp
    }

    public var timeLabel: String? {
        guard let timestamp else { return nil }
        return String(format: "%02d:%02d", Int(timestamp) / 60, Int(timestamp) % 60)
    }
}

/// 一份复盘报告。
public struct Review: Codable, Hashable {
    /// 对每条检查项的核对结果（含未触发的）。
    public var findings: [Finding]
    /// 证据清单。
    public var evidence: [EvidenceItem]
    /// 生成时用的规则包 id。
    public var rulePackID: String
    public var generatedAt: Date

    public init(findings: [Finding] = [],
                evidence: [EvidenceItem] = [],
                rulePackID: String = "",
                generatedAt: Date = Date()) {
        self.findings = findings
        self.evidence = evidence
        self.rulePackID = rulePackID
        self.generatedAt = generatedAt
    }

    /// 触发了的检查项（按风险从高到低）。
    public var triggeredFindings: [Finding] {
        findings
            .filter(\.triggered)
            .sorted { lhs, rhs in
                let l = RulePackLibrary.pack(id: rulePackID)?.rules.first { $0.id == lhs.ruleID }?.risk.severityIndex ?? 99
                let r = RulePackLibrary.pack(id: rulePackID)?.rules.first { $0.id == rhs.ruleID }?.risk.severityIndex ?? 99
                return l < r
            }
    }

    /// 按规则顺序排（检查清单的原始顺序，比按风险排更好读 —— 读者知道自己在看第几条）。
    public func finding(for ruleID: String) -> Finding? {
        findings.first { $0.ruleID == ruleID }
    }
}

/// 复盘报告生成器。
///
/// **架构纪律（这条是产品的可辩护性所在）**：
/// 模型只做两件事 —— ①把事实映射到检查项 ②把结论对齐到原话。
/// 它**不能**做三件事：
/// - 不能引入清单之外的法条或标准（找不到的 ruleId 会被丢掉）
/// - 不能修改风险等级（等级来自规则，见 `parse`）
/// - 不能输出话术建议（prompt 里明确禁止）
public enum ReviewBuilder {

    /// 核对 prompt。
    ///
    /// 把**整份检查清单**连同标准、触发条件、两个视角的问题一起给模型，
    /// 而不是让模型「凭知识分析这场对话合不合法」——
    /// 后者不可核验，也无法保证结论有出处。
    public static func prompt(transcript: String,
                              facts: [Fact],
                              pack: RulePack) -> String {
        let rulesText = pack.rules.map { rule in
            """
            [规则 \(rule.id)] \(rule.title)
              法律依据：\(rule.article)
              标准：\(rule.standard)
              触发条件：\(rule.trigger)
              风险等级：\(rule.risk.displayName)（已定，不要修改）
              公司视角要回答：\(rule.companyQuestion)
              员工视角要回答：\(rule.employeeQuestion)
            """
        }.joined(separator: "\n")

        let factsText = facts.isEmpty ? "（未抽取到要素）" : facts.map { fact in
            let t = fact.timeLabel.map { "[\($0)] " } ?? ""
            let who = fact.speaker ?? "未知"
            return "- \(fact.kind.displayName)·\(fact.label)：\(fact.value)"
                + (fact.detail.isEmpty ? "" : "（\(fact.detail)）")
                + "  来源：\(t)\(who)「\(fact.quote)」"
                + (fact.bilateral ? "  [双方确认]" : "  [单方主张]")
        }.joined(separator: "\n")

        return """
        以下是录音转写内容（每行格式为 `[mm:ss.SS] 说话人：内容`）：

        \(transcript)

        已抽取的事实要素：
        \(factsText)

        现在按下面这份**检查清单**逐条核对。每条检查项给了法律标准、触发条件、风险等级，
        以及公司视角和员工视角各自要回答的问题。

        检查清单：
        \(rulesText)

        只输出 JSON，格式为：
        {
          "findings": [
            {
              "ruleId": "r-02",
              "triggered": true,
              "companyView": "……",
              "employeeView": "……",
              "quotes": [{"speaker": "说话人 1", "text": "原话", "timestamp": 42.5}],
              "missing": ["转写里没有提到的关键信息"]
            }
          ],
          "evidence": [
            {"text": "……", "kind": "双方确认", "speakers": ["说话人 1", "说话人 2"], "timestamp": 12.0}
          ]
        }

        严格要求：
        1. **每一条清单里的规则都要输出**，没触发的也输出，triggered 填 false，两个视角写「未触发」。
        2. 只用清单里给出的标准做判断，**不得引入清单之外的法条、条款或标准**。
        3. 风险等级由清单决定，你既不要输出也不要修改。
        4. quotes 里的 text 必须**逐字**出现在转写中；找不到能支撑结论的原话，就写进 missing，不要编。
           （系统会逐条核对引文：核对不上的引文会被丢弃，并记为「未采信」。）
        5. companyView 和 employeeView 只陈述「这条标准在这场对话里意味着什么、事实是否对得上」，
           **不要写「你应该怎么谈」「你可以主张什么」这类话术或行动建议**。
        6. 不要给针对个人的法律意见，用「是否符合标准」「存在程序风险」「事实尚不明确」这类表述。
        7. evidence 里列这场沟通中**说法不一致 / 没人接话**的地方，分三类：
           - 「双方确认」「单方主张」：text 必须是**转写里的原话**（逐字）；
           - 某个话题被提起过但没人回应：text 用**那句原话**，kind 填「未明确回应」；
           - 某个话题**压根没在转写里出现过**：text 写这个话题的名字（不是原话），
             kind 填「未明确回应」——系统会核对并改标为「转写未提及」。
        8. 事实不足时在 missing 里写清楚缺什么，**不要猜**。
        """
    }

    /// 强结构化输出的 JSON Schema（`response_format.type == "json_schema"`）。
    ///
    /// **为什么要有这个**：prompt 里写「只能用清单里的 ruleId」是**软的**，
    /// 模型偶尔会自己发明一个 `r-13`。代码侧虽然会丢弃清单外的 ruleId，
    /// 但那意味着该条检查**直接消失**（用户看到「12 条里只查了 11 条」）。
    ///
    /// 用 schema 把 ruleId 锁成枚举，把 `kind` 锁成三个中文类别，
    /// 模型想编也编不出来 —— 少一层「静默丢数据」。
    ///
    /// 实测（2026-11-18）：官方文档写「当前仅 MiniMax-Text-01 支持」，
    /// 但实测 **M1 和 M3.1-Flash 都接受**这个参数（200，不是 400），输出也确实落在枚举里。
    public static func jsonSchema(for pack: RulePack) -> [String: Any] {
        let ruleIDs = pack.rules.map(\.id)
        return [
            "name": "layoff_review",
            "description": "裁员沟通的逐条核对结果",
            "schema": [
                "type": "object",
                "required": ["findings", "evidence"],
                "properties": [
                    "findings": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "required": ["ruleId", "triggered", "companyView",
                                         "employeeView", "quotes", "missing"],
                            "properties": [
                                "ruleId": ["type": "string", "enum": ruleIDs],
                                "triggered": ["type": "boolean"],
                                "companyView": ["type": "string"],
                                "employeeView": ["type": "string"],
                                "quotes": [
                                    "type": "array",
                                    "items": [
                                        "type": "object",
                                        // timestamp 不设成必填：
                                        // 找不到就**不要输出这个字段**，
                                        // 系统会自己到转写里去找出真实位置。
                                        "required": ["speaker", "text"],
                                        "properties": [
                                            "speaker": ["type": "string"],
                                            "text": ["type": "string"],
                                            "timestamp": ["type": "number"],
                                        ],
                                    ],
                                ],
                                "missing": ["type": "array", "items": ["type": "string"]],
                            ],
                        ],
                    ],
                    "evidence": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "required": ["text", "kind", "speakers"],
                            "properties": [
                                "text": ["type": "string"],
                                // 中文类别直接锁死，省掉一次「模型填中文、代码只认英文」的坑
                                "kind": ["type": "string",
                                         "enum": ["双方确认", "单方主张", "未明确回应"]],
                                "speakers": ["type": "array", "items": ["type": "string"]],
                                "timestamp": ["type": "number"],
                            ],
                        ],
                    ],
                ],
            ],
        ]
    }

    /// 内容能不能解析成合法的复盘 JSON（**不抛异常**，只回答能不能用）。
    ///
    /// 给 `MiniMaxClient.chat` 的重试链用：解析不了就当这次输出作废，重试。
    /// 实测 M1 的 `json_schema` 模式**偶发**输出被截断的 JSON ——
    /// 这种失败不能直接打死整条管线。
    public static func isParsable(_ raw: String, pack: RulePack) -> Bool {
        (try? parse(raw, pack: pack)) != nil
    }

    /// 解析模型返回的 JSON。
    ///
    /// 这里做了三件「不信任模型」的处理：
    /// 1. 清单里没有的 ruleId **直接丢弃**（防止模型自己发明法条）
    /// 2. 风险等级**从规则库取**，忽略模型输出
    /// 3. 没被模型提到的规则补一条 triggered=false，保持清单完整
    ///
    /// 第四件（2026-11-18 新增）：**引文必须在转写里逐字找得到**。
    /// 找不到的引文会被移出 `quotes`、并记进 `missing`。
    /// 理由很直接：整个产品的价值是「结论能点回原话」，
    /// 一条编造的引文会直接毁掉这份报告的可信度 —— 比没有引文更糟。
    public static func parse(_ raw: String, pack: RulePack, transcript: String = "") throws -> Review {
        let root = try FactExtractor.jsonObject(raw)
        // 转写为空时**不做**引文校验（没有对照物），保持旧行为。
        let locator = transcript.isEmpty ? nil : TranscriptLocator(transcript: transcript)

        var byRule: [String: Finding] = [:]

        if let items = root["findings"] as? [Any] {
            for item in items {
                guard let d = item as? [String: Any] else { continue }
                let ruleID = (d["ruleId"] as? String) ?? (d["rule_id"] as? String) ?? ""
                // 清单之外的规则 → 丢掉
                guard pack.rules.contains(where: { $0.id == ruleID }) else { continue }

                var quotes: [Quote] = []
                var unverified: [String] = []
                if let qItems = d["quotes"] as? [Any] {
                    for q in qItems {
                        guard let qd = q as? [String: Any] else { continue }
                        let text = (qd["text"] as? String) ?? ""
                        guard !text.isEmpty else { continue }
                        var ts: Double?
                        if let t = qd["timestamp"] as? Double {
                            ts = t
                        } else if let s = qd["timestamp"] as? String {
                            ts = Double(s)
                        }

                        // 逐字核对：引文必须在转写里找得到，否则**丢掉**并记进 missing。
                        // 时间点以转写里的真实位置为准（模型给错了就改对）。
                        if let locator {
                            guard let match = locator.locate(text, timestamp: ts) else {
                                unverified.append(text)
                                continue
                            }
                            quotes.append(Quote(speaker: qd["speaker"] as? String,
                                                text: text,
                                                timestamp: match.timestamp ?? ts))
                        } else {
                            quotes.append(Quote(speaker: qd["speaker"] as? String,
                                                text: text,
                                                timestamp: ts))
                        }
                    }
                }

                var missing: [String] = []
                if let m = d["missing"] as? [Any] {
                    missing = m.compactMap { item in
                        if let s = item as? String { return s }
                        if let md = item as? [String: Any] { return md["text"] as? String }
                        return nil
                    }
                }
                // 找不到出处的引文 → 明确记为「缺失信息」，不悄悄吞掉
                if !unverified.isEmpty {
                    missing.append("以下引文在转写中找不到对应原话，未采信："
                                   + unverified.map { "「\($0)」" }.joined(separator: "、"))
                }

                let triggered: Bool
                if let t = d["triggered"] as? Bool {
                    triggered = t
                } else if let s = d["triggered"] as? String {
                    triggered = ["true", "yes", "1"].contains(s.lowercased())
                } else {
                    triggered = true
                }

                // **行动建议兜底**：产品边界是「中立的事实与风险梳理」，
                // 模型偶尔会越界写出「应要求书面载明…」这类话。
                // 这条边界不能只靠 prompt，所以在代码里再删一道（见 `AdviceFilter`）。
                let rawCompany = (d["companyView"] as? String) ?? ""
                let rawEmployee = (d["employeeView"] as? String) ?? ""
                let companyFiltered = AdviceFilter.strip(rawCompany)
                let employeeFiltered = AdviceFilter.strip(rawEmployee)
                var companyView = companyFiltered.cleaned
                var employeeView = employeeFiltered.cleaned
                if companyView.isEmpty && !rawCompany.isEmpty {
                    companyView = "（该视角内容为行动建议，已按产品边界移除）"
                }
                if employeeView.isEmpty && !rawEmployee.isEmpty {
                    employeeView = "（该视角内容为行动建议，已按产品边界移除）"
                }

                byRule[ruleID] = Finding(ruleID: ruleID,
                                        triggered: triggered,
                                        companyView: companyView,
                                        employeeView: employeeView,
                                        quotes: quotes,
                                        missing: missing)
            }
        }

        // 补齐模型没提到的规则 → 保持检查清单完整，用户能看到「12 条里查了哪些」
        var findings: [Finding] = []
        for rule in pack.rules {
            if let f = byRule[rule.id] {
                findings.append(f)
            } else {
                findings.append(Finding(ruleID: rule.id,
                                        triggered: false,
                                        companyView: "未触发",
                                        employeeView: "未触发"))
            }
        }

        var evidence: [EvidenceItem] = []
        if let eItems = root["evidence"] as? [Any] {
            evidence = eItems.compactMap { item -> EvidenceItem? in
                guard let d = item as? [String: Any] else { return nil }
                let text = (d["text"] as? String) ?? ""
                guard !text.isEmpty else { return nil }
                var kind = EvidenceItem.Kind(modelValue: (d["kind"] as? String) ?? "")
                var speakers: [String] = []
                if let s = d["speakers"] as? [Any] {
                    speakers = s.compactMap { $0 as? String }
                }
                var ts: Double?
                if let t = d["timestamp"] as? Double {
                    ts = t
                } else if let s = d["timestamp"] as? String {
                    ts = Double(s)
                }

                // 按转写核对证据项。
                //
                // 分两种情况处理，因为两者的错误代价不一样：
                // - 「双方确认」「单方主张」标的是**原话**，核对不上 = 编造 → 丢掉
                // - 「未明确回应」有可能标的是**话题**（转写里根本没这句）
                //   → 改判成「转写未提及」，保留这个「缺失信息」的信号，
                //     而不是让它冒充一段并不存在的对话
                if let locator {
                    if let match = locator.locate(text, timestamp: ts) {
                        ts = match.timestamp ?? ts
                    } else {
                        if kind == .unanswered {
                            kind = .notRaised
                            ts = nil
                        } else {
                            return nil
                        }
                    }
                }
                return EvidenceItem(text: text, kind: kind, speakers: speakers, timestamp: ts)
            }
        }

        return Review(findings: findings, evidence: evidence, rulePackID: pack.id)
    }
}
