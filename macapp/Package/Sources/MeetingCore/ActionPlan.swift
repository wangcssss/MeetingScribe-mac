import Foundation

/// 行动方案 —— 复盘之后的「接下来」。
///
/// **为什么单独一层**：复盘报告被 AdviceFilter 守成纯事实层（中立、可辩护、
/// 不指导任何人怎么做）。但用户看完报告的第一个问题永远是「所以我该怎么办」。
/// 与其让模型在事实层越界、再被过滤器删成残缺句子，不如把两层拆开：
/// 事实层继续零建议；行动层**只允许**四种句式（可选路径 / 法定后果 / 办理流程 / 时限提醒），
/// 每条必须挂清单内的规则出处 —— 建议的合法性来自「它对应哪条标准」，而不是模型的自信。
public struct ActionPlan: Codable, Hashable {

    /// 允许输出的四种句式。schema 里锁成枚举，模型给第五类会被拒。
    public enum Kind: String, Codable, CaseIterable, Hashable {
        /// 用户可以选的走向（协商解除 / 仲裁 / 继续上班等），只列路径不推荐路径
        case option
        /// 法定后果：某情形成立时法律规定是什么（第46/47/87条那种）
        case consequence
        /// 办理流程：去哪、带什么、大概什么顺序
        case process
        /// 时限提醒：法定期限本身（仲裁时效等），不是「你要赶紧」
        case deadline

        public var displayName: String {
            switch self {
            case .option: return "可选路径"
            case .consequence: return "法定后果"
            case .process: return "办理流程"
            case .deadline: return "时限提醒"
            }
        }

        /// 同时认中文和英文（同 EvidenceItem.Kind 的教训：只认一边等于分类不存在）。
        /// 四类之外**没有兜底** —— 第五类句式正是这层要拒的东西。
        public init?(modelValue raw: String) {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            switch key {
            case "option", "可选路径", "路径":
                self = .option
            case "consequence", "法定后果", "后果":
                self = .consequence
            case "process", "办理流程", "流程":
                self = .process
            case "deadline", "时限提醒", "时限":
                self = .deadline
            default:
                return nil
            }
        }
    }

    /// 清单项：一条行动，必须挂规则出处。
    public struct Item: Codable, Hashable, Identifiable {
        public var id: UUID
        public var kind: Kind
        public var text: String
        /// 出处规则 id（清单外会被丢弃 —— 行动层同样不允许发明法条）。
        public var ruleID: String

        public init(id: UUID = UUID(), kind: Kind, text: String, ruleID: String) {
            self.id = id
            self.kind = kind
            self.text = text
            self.ruleID = ruleID
        }
    }

    /// 一句话定性：这场对话在清单标准下是什么性质（描述，不是建议）。
    public var characterization: String
    /// 定性所依据的规则 id（UI 上做成可点回的出处 chip）。
    public var characterizationRuleIDs: [String]
    public var items: [Item]
    /// true = 模型这一步失败后按清单本地整理的索引，UI 要如实标注。
    public var isFallback: Bool
    public var rulePackID: String
    public var generatedAt: Date

    public init(characterization: String,
                characterizationRuleIDs: [String] = [],
                items: [Item] = [],
                isFallback: Bool = false,
                rulePackID: String = "",
                generatedAt: Date = Date()) {
        self.characterization = characterization
        self.characterizationRuleIDs = characterizationRuleIDs
        self.items = items
        self.isFallback = isFallback
        self.rulePackID = rulePackID
        self.generatedAt = generatedAt
    }
}

/// 法定时限的本地推算。
///
/// **不让模型算日期** —— 时效计算错一天的代价是用户错过权利，
/// 这类算术只信代码（和补偿估算器同一个纪律）。
public enum StatutoryDeadline {

    public struct Status {
        /// 期限总天数。
        public var totalDays: Int
        /// 已过天数（可为负：会议日期在未来时）。
        public var elapsedDays: Int
        /// 剩余天数（过期为 0）。
        public var remainingDays: Int
        public var expired: Bool
    }

    /// 仲裁时效一年（《劳动争议调解仲裁法》第27条），自权利人知道或应当知道
    /// 权利被侵害之日起算。这里**以会议日期近似起算点**，UI 必须把这个口径写出来。
    public static func arbitrationLimitation(reference: Date, now: Date = Date()) -> Status {
        let calendar = Calendar.current
        let oneYear = calendar.date(byAdding: .year, value: 1, to: reference) ?? reference
        let elapsed = calendar.dateComponents([.day], from: reference, to: now).day ?? 0
        let remaining = calendar.dateComponents([.day], from: now, to: oneYear).day ?? 0
        return Status(totalDays: 365,
                      elapsedDays: elapsed,
                      remainingDays: max(0, remaining),
                      expired: remaining <= 0)
    }
}

/// 行动方案的 prompt / schema / 解析 / 本地兜底。
///
/// 纪律与 ReviewBuilder 同构：模型只做「把已核对的触发项整理成四种句式」，
/// 规则 id 锁枚举、类别锁枚举、空句丢弃 —— 它不能引入清单外的东西。
public enum ActionPlanBuilder {

    public static func prompt(review: Review, pack: RulePack) -> String {
        let rulesText = pack.rules.map { rule in
            """
            [规则 \(rule.id)] \(rule.title)
              法律依据：\(rule.article)
              触发条件：\(rule.trigger)
            """
        }.joined(separator: "\n")

        let triggeredText = review.triggeredFindings.map { f in
            let rule = pack.rules.first { $0.id == f.ruleID }
            let title = rule?.title ?? f.ruleID
            return "- \(f.ruleID)「\(title)」\n  公司视角：\(f.companyView)\n  员工视角：\(f.employeeView)"
        }.joined(separator: "\n")

        return """
        这是一场对话按检查清单核对后的**已触发项**（结论均出自逐条核对，不要重新判断）：

        \(triggeredText.isEmpty ? "（没有触发项）" : triggeredText)

        检查清单（ruleId 只能从这里取）：
        \(rulesText)

        请把它整理成「接下来怎么办」的行动方案，只输出 JSON，格式为：
        {
          "characterization": "一句话定性",
          "characterizationRuleIds": ["r-01"],
          "items": [
            {"kind": "可选路径", "text": "……", "ruleId": "r-01"}
          ]
        }

        严格要求：
        1. characterization 是一句**中性定性**：说清这场对话里离职是谁发起的、
           以什么名义进行、哪些法定标准已经对上了。不写「你应该」。
        2. characterizationRuleIds 和 items 里的 ruleId **只能用清单里给过的**，
           不得引入清单之外的法条、条款、金额或期限。
        3. items 每条的 kind 只能是四类之一：「可选路径」「法定后果」「办理流程」「时限提醒」。
           - 可选路径：把当事人**可以选的走向**并列列出（如协商解除、申请仲裁、继续履行），
             只列路径和各自的法定条件，**不推荐走哪条**。
           - 法定后果：某情形成立时**法律规定是什么**（如未提前三十日书面通知解除的代通知金义务），
             用「依照第X条，……」的陈述句，不说「你可以主张」。
           - 办理流程：办某件事的**公开流程**（去哪里办、通常需要什么材料），不编造具体地址和电话。
           - 时限提醒：**法定的**期限本身（如仲裁时效一年），不写「你要尽快」。
        4. 金额一律不算、不猜 —— 数额由估算器按输入计算，这里不要出现具体补偿金额。
        5. items 给 4~7 条，只围绕已触发项；没有触发项就给 1~2 条通用「时限提醒」「办理流程」。
        6. 不要给针对个人的法律意见；个案定性以检查清单结论为准，措辞用「符合 / 不符合第X条的标准」。
        """
    }

    /// ruleId 与 kind 都锁枚举 —— 和复盘 schema 同一招：软约束会漏，枚举不会。
    public static func jsonSchema(for pack: RulePack) -> [String: Any] {
        let ruleIDs = pack.rules.map(\.id)
        return [
            "name": "action_plan",
            "description": "复盘之后的行动方案（四种句式）",
            "schema": [
                "type": "object",
                "required": ["characterization", "characterizationRuleIds", "items"],
                "properties": [
                    "characterization": ["type": "string"],
                    "characterizationRuleIds": ["type": "array", "items": ["type": "string",
                                                                            "enum": ruleIDs]],
                    "items": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "required": ["kind", "text", "ruleId"],
                            "properties": [
                                "kind": ["type": "string",
                                         "enum": ["可选路径", "法定后果", "办理流程", "时限提醒"]],
                                "text": ["type": "string"],
                                "ruleId": ["type": "string", "enum": ruleIDs],
                            ],
                        ],
                    ],
                ],
            ],
        ]
    }

    public static func isParsable(_ raw: String, pack: RulePack) -> Bool {
        (try? parse(raw, pack: pack)) != nil
    }

    /// 解析。不信任模型的三处：
    /// 1. 清单外的 ruleId → 该条丢弃（行动层同样不允许发明法条）
    /// 2. kind 落在四类之外 → 该条丢弃
    /// 3. 空 text / 超 8 条 → 截断
    public static func parse(_ raw: String, pack: RulePack) throws -> ActionPlan {
        let root = try FactExtractor.jsonObject(raw)

        let characterization = ((root["characterization"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
        guard !characterization.isEmpty else {
            throw MeetingError.decoding("行动方案缺少 characterization")
        }

        var charRuleIDs: [String] = []
        if let ids = root["characterizationRuleIds"] as? [Any] {
            charRuleIDs = (ids.compactMap { $0 as? String }).filter { id in
                pack.rules.contains { $0.id == id }
            }
        }

        var items: [ActionPlan.Item] = []
        var seen: Set<String> = []
        if let arr = root["items"] as? [Any] {
            for element in arr {
                guard let d = element as? [String: Any] else { continue }
                let text = ((d["text"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
                let ruleID = (d["ruleId"] as? String) ?? (d["rule_id"] as? String) ?? ""
                guard !text.isEmpty,
                      pack.rules.contains(where: { $0.id == ruleID }),
                      let kind = ActionPlan.Kind(modelValue: (d["kind"] as? String) ?? "")
                else { continue }
                // 同一规则同一类别只留一条 —— 模型爱把「协商解除」写三遍。
                let key = "\(kind.rawValue)|\(ruleID)|\(text.prefix(20))"
                guard seen.insert(key).inserted else { continue }
                items.append(ActionPlan.Item(kind: kind, text: text, ruleID: ruleID))
                if items.count >= 8 { break }
            }
        }
        guard !items.isEmpty else {
            throw MeetingError.decoding("行动方案的 items 全部落在清单之外或句式不合法")
        }

        return ActionPlan(characterization: characterization,
                          characterizationRuleIDs: charRuleIDs,
                          items: items,
                          isFallback: false,
                          rulePackID: pack.id)
    }

    /// 本地兜底：模型这一步失败时，按清单把触发项整理成可点的索引。
    ///
    /// 内容只有「哪条标准触发了、出自哪一条」—— 它**不新增任何判断**，
    /// 所以不需要模型在场，也保证 UI 永远不空。isFallback 会如实显示。
    public static func localFallback(review: Review, pack: RulePack) -> ActionPlan {
        let triggered = review.triggeredFindings
        let topTitles = triggered.prefix(2).compactMap { f in
            pack.rules.first { $0.id == f.ruleID }?.title
        }
        let characterization = triggered.isEmpty
            ? "按这份检查清单核对，这场对话没有触发项。以下仅为时限与流程提示。"
            : "这场对话触发了清单里的 \(triggered.count) 项"
                + (topTitles.isEmpty ? "" : "（含「\(topTitles.joined(separator: "」「"))」）")
                + "。行动清单未能由模型整理，以下为按检查清单生成的索引。"

        var items: [ActionPlan.Item] = []
        for f in triggered.prefix(5) {
            guard let rule = pack.rules.first(where: { $0.id == f.ruleID }) else { continue }
            items.append(ActionPlan.Item(kind: .consequence,
                                         text: "「\(rule.title)」已触发（\(rule.article)），"
                                             + "复盘里该条的双视角结论和原话是后续所有决定的事实基础，先把它核对清楚。",
                                         ruleID: rule.id))
        }
        if items.isEmpty {
            items.append(ActionPlan.Item(kind: .deadline,
                                         text: "劳动争议申请仲裁的时效期间为一年（《劳动争议调解仲裁法》第27条），"
                                             + "自知道或应当知道权利被侵害之日起计算。",
                                         ruleID: pack.rules.first?.id ?? ""))
        }

        return ActionPlan(characterization: characterization,
                          characterizationRuleIDs: Array(triggered.prefix(3).map(\.ruleID)),
                          items: items,
                          isFallback: true,
                          rulePackID: pack.id)
    }
}
