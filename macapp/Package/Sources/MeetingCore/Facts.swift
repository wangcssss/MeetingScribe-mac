import Foundation

/// 一条从转写里抽出的**事实要素**。
///
/// 这一层是「引擎通用、规则包垂直」架构的地基：
/// - **要素与场景无关** —— 任何对话都能抽出「决定了什么、承诺了什么、金额多少、
///   什么时候、谁提了什么要求、谁有异议、怎么安排的」。
/// - **规则才是垂直的** —— 裁员场景配裁员的规则包，绩效谈话配绩效的。
///
/// 每条要素都带**原话引用**（`quote`）和**时间点**（`timestamp`）——
/// 这是整个产品跟竞品最不一样的地方：结论可以点回原话。
public struct Fact: Codable, Hashable, Identifiable {
    /// 要素大类。粗分类，具体名字交给 `label`（同一个大类在不同场景含义不同）。
    public enum Kind: String, Codable, CaseIterable, Hashable {
        case decision     // 决定 / 结论
        case commitment   // 承诺
        case condition    // 条件 / 方案 / 金额
        case reason       // 理由
        case demand       // 诉求
        case objection    // 异议 / 争议
        case arrangement  // 安排 / 程序 / 方式

        public var displayName: String {
            switch self {
            case .decision: return "决定"
            case .commitment: return "承诺"
            case .condition: return "条件/方案"
            case .reason: return "理由"
            case .demand: return "诉求"
            case .objection: return "异议"
            case .arrangement: return "安排/程序"
            }
        }

        /// 解析模型给的类别。**中英文都认**。
        ///
        /// prompt 里约束模型用英文 token，但模型偶尔会自作主张返回中文；
        /// 只认英文的话全部要素会兜底成 `decision`，
        /// 页面上的分类就全乱了 —— 而且是静默的，不报错。
        public init(modelValue raw: String) {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            switch key {
            case "decision", "决定", "结论":
                self = .decision
            case "commitment", "承诺":
                self = .commitment
            case "condition", "条件", "方案", "金额":
                self = .condition
            case "reason", "理由", "原因":
                self = .reason
            case "demand", "诉求", "要求":
                self = .demand
            case "objection", "异议", "争议":
                self = .objection
            case "arrangement", "安排", "程序", "方式":
                self = .arrangement
            default:
                self = .decision
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    /// 具体要素名。模型按场景给，例如裁员场景下的「解除方式」「补偿方案」「离职日期」。
    public var label: String
    /// 要素的值，例如「N+1」「2026-12-31」「协商解除」。
    public var value: String
    /// 补充说明（金额口径、附加条件等）。
    public var detail: String
    /// 谁说的（说话人编号）。
    public var speaker: String?
    /// 原话引用 —— 必须逐字出自转写。
    public var quote: String
    /// 时间点（秒，全局时间轴）。
    public var timestamp: Double?
    /// 双方是否都确认 / 都提到。
    ///
    /// `false` = 只有一方说过、对方没接话 → 这是**争议点**，复盘时最值得盯。
    public var bilateral: Bool

    public init(id: UUID = UUID(),
                kind: Kind,
                label: String,
                value: String,
                detail: String = "",
                speaker: String? = nil,
                quote: String = "",
                timestamp: Double? = nil,
                bilateral: Bool = false) {
        self.id = id
        self.kind = kind
        self.label = label
        self.value = value
        self.detail = detail
        self.speaker = speaker
        self.quote = quote
        self.timestamp = timestamp
        self.bilateral = bilateral
    }

    /// 时间戳标签（mm:ss）。
    public var timeLabel: String? {
        guard let timestamp else { return nil }
        return String(format: "%02d:%02d", Int(timestamp) / 60, Int(timestamp) % 60)
    }
}

/// 要素抽取器：把一段转写拆成结构化事实。
///
/// 与 `SummaryBuilder` 的分工：
/// - `SummaryBuilder` 是**生成式**的（归纳、润色、按主题）
/// - `FactExtractor` 是**抽取式**的（逐条事实、带原话、带时间点）
///
/// 后者才是复盘的地基 —— 风险结论必须指回原话，否则模型就是在编。
public enum FactExtractor {

    /// 单次送入模型的转写字符上限。超过则分段抽取。
    public static let chunkLimit = 8000

    /// 抽取 prompt。
    ///
    /// 两条硬约束写进了 prompt：
    /// 1. `quote` 必须逐字出自转写（否则结论就指不回原话）
    /// 2. `timestamp` 必须是转写里 `[mm:ss.SS]` 对应的秒数（要能点回原话）
    public static func prompt(for transcript: String, scene: Config.Scene = .meeting) -> String {
        """
        以下是录音转写内容（每行格式为 `[mm:ss.SS] 说话人：内容`，时间戳是这条发言的开始时间）：

        \(transcript)

        请从这段对话中抽取**事实要素**。这是对「刚刚发生了什么」的客观提取，不是评价、不是建议。

        要素大类（kind）与本次场景的重点：
        \(scene.factKindGuide)

        只输出 JSON，格式为：
        {
          "facts": [
            {
              "kind": "condition",
              "label": "补偿方案",
              "value": "N+1（12 个月工资 + 1 个月代通知金）",
              "detail": "下个月 15 号前一次性付清",
              "speaker": "说话人 1",
              "quote": "给你 N 加 1，下个月十五号之前打到你卡上",
              "timestamp": 42.5,
              "bilateral": false
            }
          ]
        }

        字段说明：
        - kind：只能是 decision / commitment / condition / reason / demand / objection / arrangement 之一
        - label：具体要素名，按本次场景命名，例如「解除方式」「补偿方案」「离职日期」「口头承诺」
        - value：要素的值，尽量用原文里的说法
        - detail：补充信息（口径、前提、附加条件）；没有就留空字符串
        - speaker：说这句话的人，照抄转写里的说话人名
        - quote：**逐字**摘自转写的连续片段，不允许改写、翻译或拼接
        - timestamp：quote 在转写里的开始时间（秒，用数字，如 42.5）；**找不到就不要输出这个字段**
        - bilateral：这条事实**双方都提到或都确认**填 true；只有一方说过、另一方没接话填 false

        严格要求：
        - 只抽取转写里真实出现的内容，不要推测、不要补充、不要编造
        - 宁可少抽也不要凑数：某类要素这场没提到，就不要硬造一条
        - 转写含混的地方，在 detail 里写「转写不清需核实」
        - 同一个事实不要拆成多条，合并成一条
        - detail 只描述**这场对话里发生了什么**，**不要写行动建议**
          （不要出现「应要求…」「建议…」「可以主张…」这类话）
        """
    }

    /// 强结构化输出的 JSON Schema（`response_format.type == "json_schema"`）。
    ///
    /// 把 `kind` 锁成枚举，模型就不可能返回「决定/事项」这种自造词。
    /// 之前是靠 `Kind(modelValue:)` 兜底 —— 能兜住，但会**静默**降级成 `decision`，
    /// 页面上的分类看着正常，其实全是兜底值。用 schema 从源头堵住。
    ///
    /// 实测（2026-11-18）：官方文档说「当前仅 MiniMax-Text-01 支持」，
    /// 但实测 M1 与 M3.1-Flash 都接受这个参数（200，不是 400）。
    public static var jsonSchema: [String: Any] {
        [
            "name": "meeting_facts",
            "description": "从对话中抽取出的事实要素",
            "schema": [
                "type": "object",
                "required": ["facts"],
                "properties": [
                    "facts": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "required": ["kind", "label", "value", "detail",
                                         "speaker", "quote", "bilateral"],
                            "properties": [
                                "kind": ["type": "string",
                                         "enum": Fact.Kind.allCases.map(\.rawValue)],
                                "label": ["type": "string"],
                                "value": ["type": "string"],
                                "detail": ["type": "string"],
                                "speaker": ["type": "string"],
                                "quote": ["type": "string"],
                                // 注意：这里**不能**写 ["number", "null"]。
                                // MiniMax 的 schema 校验器只接受单个字符串类型，
                                // 联合类型会被拒（错误码 2013：
                                // "Mismatch type string with value array"）。
                                // 所以 timestamp 不用必填 —— 找不到就不输出这个字段。
                                "timestamp": ["type": "number"],
                                "bilateral": ["type": "boolean"],
                            ],
                        ],
                    ],
                ],
            ],
        ]
    }

    /// 分段抽取时的合并 prompt。
    public static func mergePrompt(drafts: [String]) -> String {
        """
        以下是同一段对话分段抽取出的要素（JSON）：

        \(drafts.joined(separator: "\n\n"))

        请合并成一份完整的要素列表：去掉重复的（quote 相同的只保留一条），
        保留全部有效信息，不要新增草稿里没有的要素。

        只输出 JSON，格式为：
        {"facts": [{"kind":"...","label":"...","value":"...","detail":"...","speaker":"...","quote":"...","timestamp":null,"bilateral":false}]}
        """
    }

    /// 解析模型返回的 JSON。容忍字段缺失和类型差异。
    ///
    /// - Parameter transcript: 传了就做**引文验真 + 时间点校正**（见 `TranscriptLocator`）。
    ///   要素会直接进复盘 prompt，一条编造的原话会被模型当成事实用 —— 必须先筛掉。
    ///   不传（测试、离线解析）则不做校验，保持旧行为。
    public static func parse(_ raw: String, transcript: String = "") throws -> [Fact] {
        let root = try jsonObject(raw)
        let locator = transcript.isEmpty ? nil : TranscriptLocator(transcript: transcript)
        guard let items = root["facts"] as? [Any] else { return [] }
        return items.compactMap { item -> Fact? in
            guard let d = item as? [String: Any] else { return nil }
            let value = (d["value"] as? String) ?? ""
            var quote = (d["quote"] as? String) ?? ""
            // 价值和原话都是空的 = 这条没有信息量，丢掉
            guard !value.isEmpty || !quote.isEmpty else { return nil }

            let kindRaw = (d["kind"] as? String) ?? ""
            let kind = Fact.Kind(modelValue: kindRaw)

            var timestamp: Double?
            if let t = d["timestamp"] as? Double {
                timestamp = t
            } else if let s = d["timestamp"] as? String {
                // 模型有时会把 "42.5" 写成字符串
                timestamp = Double(s.replacingOccurrences(of: "[", with: "")
                                      .replacingOccurrences(of: "]", with: ""))
            }

            var detail = (d["detail"] as? String) ?? ""
            // detail 也要过行动建议闸 ——
            // 要素页也是报告的一部分，不能出现「员工应要求公司书面确认」这类话。
            detail = AdviceFilter.strip(detail).cleaned
            var bilateral = false
            if let b = d["bilateral"] as? Bool {
                bilateral = b
            } else if let s = d["bilateral"] as? String {
                bilateral = ["true", "yes", "1", "双方确认"].contains(s.lowercased())
            }

            // 引文验真 + 时间点校正
            if let locator, !quote.isEmpty {
                if let match = locator.locate(quote, timestamp: timestamp) {
                    timestamp = match.timestamp ?? timestamp
                } else {
                    // 找不到出处的引文不能留着 —— 宁可没有原话，也不要一条编的原话。
                    // 但要素本身（label/value）可能仍然成立，所以保留要素、清空原话，
                    // 并在 detail 里说明它没有被原话支撑。
                    quote = ""
                    timestamp = nil
                    if detail.isEmpty {
                        detail = "未能在转写中定位到对应原话"
                    } else {
                        detail += "（未能在转写中定位到对应原话）"
                    }
                }
            }

            return Fact(kind: kind,
                        label: (d["label"] as? String) ?? kind.displayName,
                        value: value,
                        detail: detail,
                        speaker: (d["speaker"] as? String),
                        quote: quote,
                        timestamp: timestamp,
                        bilateral: bilateral)
        }
    }

    /// 内容能不能解析成合法的要素 JSON（**不抛异常**，只回答能不能用）。
    ///
    /// 给 `MiniMaxClient.chat` 的重试链用：解析不了就当这次输出作废，重试。
    ///
    /// 为什么需要：实测 M1 的 `json_schema` 模式**偶发**输出被截断的 JSON ——
    /// 内容停在 `"speaker": "说话人 1",` 这种半路，`finish_reason` 却报 `stop`。
    /// 这种失败原本发生在**解析阶段**（chat 已经返回了），
    /// 整个管线直接死在那一步 —— 一次偶发的格式错误就报废一场复盘。
    public static func isParsable(_ raw: String) -> Bool {
        (try? jsonObject(raw)) != nil
    }

    /// 按字符数切分转写，尽量在句子边界断开。
    public static func split(_ transcript: String) -> [String] {
        guard transcript.count > chunkLimit else { return [transcript] }
        let lines = transcript.split(separator: "\n", omittingEmptySubsequences: false)
        var chunks: [String] = []
        var current = ""
        for line in lines {
            if current.count + line.count > chunkLimit && !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            current += line + "\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    /// 抠出 JSON 对象（去掉 ```json 包裹）。
    internal static func jsonObject(_ raw: String) throws -> [String: Any] {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw MeetingError.decoding("模型返回了空内容")
        }
        var text = cleaned
        if text.hasPrefix("```") {
            text = text.components(separatedBy: "```").dropFirst().joined(separator: "\n")
            if text.hasPrefix("json") { text = String(text.dropFirst(4)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 模型偶尔会在 JSON 前后加解释文字，取第一个 { 到最后一个 }
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            text = String(text[start...end])
        }
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // 错误信息要能**定位问题**：只给前 150 字看不出是「被截断」还是「格式乱」。
            // 补上长度和尾部样本 —— 截断的特征是尾部停在半个词上。
            let tail = cleaned.suffix(80)
            throw MeetingError.decoding(
                "返回内容不是合法 JSON（\(cleaned.count) 字符）：开头「\(cleaned.prefix(80))」，结尾「\(tail)」")
        }
        return root
    }
}
