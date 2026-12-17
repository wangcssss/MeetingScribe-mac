import Foundation

// MARK: - 场景

/// 一场对话是什么性质。
///
/// 场景决定两件事：**要素的口径** 和 **要不要出复盘报告**。
public enum Scenario: String, Codable, CaseIterable, Identifiable, Sendable {
    case meeting = "会议"
    case brainstorm = "头脑风暴"
    case interview = "访谈"
    case layoff = "裁员沟通"
    case performance = "绩效谈话"
    case probation = "试用期不通过"

    public var id: String { rawValue }

    /// 有没有配套的检查清单。有 → 出复盘报告。
    public var rulePackID: String? {
        switch self {
        case .layoff: return "layoff"
        case .performance: return "performance"
        case .probation: return "probation"
        default: return nil
        }
    }

    public var hasRulePack: Bool { rulePackID != nil }

    /// 这个场景在界面上该用什么颜色。
    ///
    /// **有规则包的用品牌色** —— 一眼看出这场会不会有复盘报告。
    public var isReviewable: Bool { hasRulePack }
}

// MARK: - 状态

public enum MeetingStatus: String, Codable, Sendable {
    case queued = "排队中"
    case transcribing = "转写中"
    case analyzing = "分析中"
    case done = "已完成"
    case failed = "失败"
    case needRetry = "待重试"

    public var isBusy: Bool {
        self == .queued || self == .transcribing || self == .analyzing
    }
}

// MARK: - 时间戳精度

public enum TimestampLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case sentence = "句级"
    case word = "字级"

    public var id: String { rawValue }
}

// MARK: - 会议

/// 一次对话。这是产品的**中心实体**。
public struct Meeting: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var fileName: String
    public var createdAt: Date
    public var scene: Scenario
    public var status: MeetingStatus
    public var progress: Double
    /// 人类可读的当前阶段（「转写中」「整理行动方案」）。
    public var stage: String
    /// 错误信息必须是**人话**，不是错误码。
    public var errorMessage: String?
    public var duration: Double
    public var timestampLevel: TimestampLevel?
    /// 说话人自定义名（S1 → 「HR 王」）。
    public var speakerNames: [String: String]
    /// 本地音频路径。
    public var sourcePath: String?
    public var segments: [Segment]
    public var summary: Summary?
    public var facts: [Fact]
    public var review: Review?
    public var actionPlan: ActionPlan?

    public init(id: UUID = UUID(),
                title: String,
                fileName: String = "",
                createdAt: Date = Date(),
                scene: Scenario = .meeting,
                status: MeetingStatus = .queued,
                progress: Double = 0,
                stage: String = "",
                errorMessage: String? = nil,
                duration: Double = 0,
                timestampLevel: TimestampLevel? = nil,
                speakerNames: [String: String] = [:],
                sourcePath: String? = nil,
                segments: [Segment] = [],
                summary: Summary? = nil,
                facts: [Fact] = [],
                review: Review? = nil,
                actionPlan: ActionPlan? = nil) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.createdAt = createdAt
        self.scene = scene
        self.status = status
        self.progress = progress
        self.stage = stage
        self.errorMessage = errorMessage
        self.duration = duration
        self.timestampLevel = timestampLevel
        self.speakerNames = speakerNames
        self.sourcePath = sourcePath
        self.segments = segments
        self.summary = summary
        self.facts = facts
        self.review = review
        self.actionPlan = actionPlan
    }

    /// 说话人显示名。
    public func displayName(for speaker: String) -> String {
        speakerNames[speaker] ?? "说话人 \(speaker.replacingOccurrences(of: "S", with: ""))"
    }

    public var durationLabel: String {
        let m = Int(duration) / 60, s = Int(duration) % 60
        return "\(m) 分 \(s) 秒"
    }

    public var speakerCount: Int {
        Set(segments.map(\.speaker)).count
    }
}

// MARK: - 转写片段

public struct Segment: Identifiable, Codable, Hashable, Sendable {
    public var id: Int
    public var start: Double
    public var end: Double
    public var speaker: String
    public var text: String

    public init(id: Int, start: Double, end: Double, speaker: String, text: String) {
        self.id = id
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
    }

    /// 时间标签 `mm:ss.SS`。
    public var timeLabel: String {
        String(format: "%02d:%05.2f", Int(start) / 60, start.truncatingRemainder(dividingBy: 60))
    }
}

// MARK: - 纪要

public struct Summary: Codable, Hashable, Sendable {
    public var summary: String
    public var points: [DiscussionPoint]
    public var decisions: [String]
    public var todos: [Todo]

    public init(summary: String, points: [DiscussionPoint], decisions: [String], todos: [Todo]) {
        self.summary = summary
        self.points = points
        self.decisions = decisions
        self.todos = todos
    }
}

public struct DiscussionPoint: Codable, Hashable, Sendable {
    public var speaker: String?
    public var timestamp: String?
    public var text: String

    public init(speaker: String?, timestamp: String?, text: String) {
        self.speaker = speaker
        self.timestamp = timestamp
        self.text = text
    }
}

public struct Todo: Codable, Hashable, Sendable {
    public var task: String
    public var owner: String
    public var due: String

    public init(task: String, owner: String, due: String) {
        self.task = task
        self.owner = owner
        self.due = due
    }
}

// MARK: - 事实要素

public struct Fact: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case decision = "决定"
        case commitment = "承诺"
        case condition = "条件方案金额"
        case reason = "理由"
        case demand = "诉求"
        case objection = "异议"
        case arrangement = "安排程序"

        public var id: String { rawValue }
    }

    public var id: UUID
    public var kind: Kind
    /// 场景化的名字，如「解除方式」「补偿方案」「离职日期」。
    public var label: String
    public var value: String
    public var detail: String
    public var speaker: String?
    /// 逐字原话。**定位不到就必须清空** —— 不许近似、不许改写。
    public var quote: String
    public var timestamp: Double?
    /// 双方都提到 = true。只有一方说过 = false（「单方主张」）。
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

    public var timeLabel: String? {
        guard let timestamp else { return nil }
        return String(format: "%02d:%02d", Int(timestamp) / 60, Int(timestamp) % 60)
    }
}

// MARK: - 复盘

public struct Review: Codable, Hashable, Sendable {
    public var rulePackID: String
    /// 报告生成时间 —— 导出时要写上，报告才有时效意义。
    public var generatedAt: Date
    public var findings: [Finding]
    public var evidence: [EvidenceItem]

    public init(rulePackID: String,
                generatedAt: Date = Date(),
                findings: [Finding],
                evidence: [EvidenceItem]) {
        self.rulePackID = rulePackID
        self.generatedAt = generatedAt
        self.findings = findings
        self.evidence = evidence
    }

    public func finding(for ruleID: String) -> Finding? {
        findings.first { $0.ruleID == ruleID }
    }

    public var triggeredFindings: [Finding] {
        findings.filter(\.triggered)
    }
}

public struct Finding: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var ruleID: String
    public var triggered: Bool
    /// 公司视角的结论。
    public var companyView: String
    /// 员工视角的结论。**与公司视角分别推导，不是复制。**
    public var employeeView: String
    public var quotes: [Quote]
    /// 还缺哪些信息。
    public var missing: [String]

    public init(id: UUID = UUID(),
                ruleID: String,
                triggered: Bool,
                companyView: String,
                employeeView: String,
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

public struct Quote: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var speaker: String?
    public var text: String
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

public struct EvidenceItem: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case mutual = "双方确认"
        case unilateral = "单方主张"
        case unanswered = "未明确回应"
        /// **转写里压根没提过** —— 与「未明确回应」是两回事：
        /// 后者意味着有人提了但没人接话，这个意味着那段对话根本不存在。
        case notRaised = "转写未提及"

        public var id: String { rawValue }
    }

    public var id: UUID
    public var kind: Kind
    public var text: String
    public var timestamp: Double?

    public init(id: UUID = UUID(), kind: Kind, text: String, timestamp: Double? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.timestamp = timestamp
    }

    public var timeLabel: String? {
        guard let timestamp else { return nil }
        return String(format: "%02d:%02d", Int(timestamp) / 60, Int(timestamp) % 60)
    }
}

// MARK: - 行动方案

public struct ActionPlan: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case option = "可选路径"
        case consequence = "法定后果"
        case process = "办理流程"
        case deadline = "时限提醒"

        public var id: String { rawValue }
    }

    public struct Item: Identifiable, Codable, Hashable, Sendable {
        public var id: UUID
        public var kind: Kind
        public var text: String
        public var ruleID: String?

        public init(id: UUID = UUID(), kind: Kind, text: String, ruleID: String? = nil) {
            self.id = id
            self.kind = kind
            self.text = text
            self.ruleID = ruleID
        }
    }

    /// 一句话定性。
    public var characterization: String
    public var items: [Item]
    /// 劳动仲裁时效（一年）的起算参考日。
    public var deadlineReference: Date
    /// 模型没参与、这条是本地按清单整理的索引 —— 界面必须如实标注。
    public var isFallback: Bool

    public init(characterization: String, items: [Item], deadlineReference: Date, isFallback: Bool = false) {
        self.characterization = characterization
        self.items = items
        self.deadlineReference = deadlineReference
        self.isFallback = isFallback
    }

    /// 距离时效届满还有多少天。
    public var remainingDays: Int {
        let end = Calendar.current.date(byAdding: .year, value: 1, to: deadlineReference) ?? deadlineReference
        return Calendar.current.dateComponents([.day], from: Date(), to: end).day ?? 0
    }

    public var isExpired: Bool { remainingDays <= 0 }
}
