import Foundation

// MARK: - 转写结果

/// 一段发言。start/end 单位为秒（全局时间轴，切片合并后已加偏移）。
public struct Segment: Identifiable, Codable, Hashable {
    public var id: Int
    public var start: Double
    public var end: Double
    /// 说话人编号，如 "S1"。API 只给匿名编号，由 SpeakerAligner 统一重编。
    public var speaker: String
    public var text: String

    public init(id: Int, start: Double, end: Double, speaker: String, text: String) {
        self.id = id
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
    }

    /// 时间戳格式化：mm:ss.SS
    public var timeLabel: String {
        String(format: "%02d:%05.2f", Int(start) / 60, start.truncatingRemainder(dividingBy: 60))
    }
}

/// ASR 接口返回体（verbose_json）。
public struct ASRResponse: Decodable {
    public let text: String
    public let duration: Double
    public let n_speakers: Int?
    public let segments: [Segment]?

    public init(text: String, duration: Double, n_speakers: Int?, segments: [Segment]?) {
        self.text = text
        self.duration = duration
        self.n_speakers = n_speakers
        self.segments = segments
    }
}

// MARK: - 纪要

public struct DiscussionPoint: Codable, Hashable {
    public var speaker: String?
    public var timestamp: String?
    public var text: String

    public init(speaker: String? = nil, timestamp: String? = nil, text: String) {
        self.speaker = speaker
        self.timestamp = timestamp
        self.text = text
    }
}

public struct Todo: Codable, Hashable, Identifiable {
    public var task: String
    public var owner: String?
    public var due: String?

    public var id: String { task + (owner ?? "") }

    public init(task: String, owner: String? = nil, due: String? = nil) {
        self.task = task
        self.owner = owner
        self.due = due
    }
}

public struct Summary: Codable, Hashable {
    public var summary: String
    public var points: [DiscussionPoint]
    public var decisions: [String]
    public var todos: [Todo]

    public init(summary: String = "",
                points: [DiscussionPoint] = [],
                decisions: [String] = [],
                todos: [Todo] = []) {
        self.summary = summary
        self.points = points
        self.decisions = decisions
        self.todos = todos
    }
}

// MARK: - 会议

public enum MeetingStatus: String, Codable, Hashable {
    case queued      = "queued"       // 排队中
    case uploading   = "uploading"    // 上传/转写中
    case summarizing = "summarizing"  // 生成纪要中
    case done        = "done"         // 完成
    case failed      = "failed"       // 失败
    case needRetry   = "need_retry"   // 转写完成但纪要失败（断网等），可重试

    public var displayName: String {
        switch self {
        case .queued: return "排队中"
        case .uploading: return "转写中"
        case .summarizing: return "生成纪要中"
        case .done: return "已完成"
        case .failed: return "失败"
        case .needRetry: return "待生成纪要"
        }
    }

    public var isTerminal: Bool { self == .done || self == .failed }
    public var isBusy: Bool { self == .queued || self == .uploading || self == .summarizing }
}

/// 一次录音的处理结果。
public struct Meeting: Identifiable, Codable {
    public var id: UUID
    public var title: String
    public var fileName: String
    public var createdAt: Date
    public var status: MeetingStatus
    public var stage: String
    public var progress: Double
    public var errorMessage: String?

    public var duration: Double
    public var segments: [Segment]
    public var summary: Summary?
    public var subtitle: String?
    /// 说话人自定义名（原始编号 → 显示名）
    public var speakerNames: [String: String]
    /// 源音频路径。转写失败时可据此重试；为 nil 表示源文件已不可用。
    public var sourcePath: String?
    /// 本次转写用的时间戳精度（"sentence" / "word"）。nil = 句级（老数据）。
    public var timestampLevel: String?
    /// 录这场会议时的场景（"meeting" / "brainstorm" / "interview" / "裁员沟通"）。nil = 会议（老数据）。
    ///
    /// 场景**记在每场会议上**，而不是用全局设置 —— 否则改一次设置，
    /// 之前所有会议的纪要风格就全乱了，而且重新生成纪要时不知道该用哪个场景。
    public var scene: String?

    /// 抽取出的事实要素。每条带原话引用和时间点。
    ///
    /// 要素抽取对**所有场景**都跑（它是通用能力），
    /// 但它跟纪要是**两条独立的链**：纪要失败不影响要素，要素失败也不影响纪要。
    public var facts: [Fact]

    /// 复盘报告。只有场景带规则包时才有（裁员 / 绩效）。
    public var review: Review?

    /// 行动方案（复盘之后的「接下来」三段卡）。跟随复盘生成，可单独补生成。
    public var actionPlan: ActionPlan?

    public init(id: UUID = UUID(),
                title: String,
                fileName: String,
                createdAt: Date = Date(),
                status: MeetingStatus = .queued,
                stage: String = "排队中",
                progress: Double = 0,
                errorMessage: String? = nil,
                duration: Double = 0,
                segments: [Segment] = [],
                summary: Summary? = nil,
                subtitle: String? = nil,
                speakerNames: [String: String] = [:],
                sourcePath: String? = nil,
                timestampLevel: String? = nil,
                scene: String? = nil,
                facts: [Fact] = [],
                review: Review? = nil,
                actionPlan: ActionPlan? = nil) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.createdAt = createdAt
        self.status = status
        self.stage = stage
        self.progress = progress
        self.errorMessage = errorMessage
        self.duration = duration
        self.segments = segments
        self.summary = summary
        self.subtitle = subtitle
        self.speakerNames = speakerNames
        self.sourcePath = sourcePath
        self.timestampLevel = timestampLevel
        self.scene = scene
        self.facts = facts
        self.review = review
        self.actionPlan = actionPlan
    }

    /// 是否是字级转写。
    public var isWordLevel: Bool { timestampLevel == "word" }

    // MARK: - 容错解码

    /// 自定义解码：**所有字段都用 `decodeIfPresent` + 默认值**。
    ///
    /// 为什么不能用合成 Codable：合成版本要求每个字段都在 JSON 里，
    /// 少一个 key 就整条解码失败。而 App 存的是**整个数组** ——
    /// 一条老数据缺字段，`decode([Meeting].self)` 整体抛错，
    /// `loadPersisted` 会把文件挪成 corrupt.json，**用户的全部历史记录就没了**。
    ///
    /// 加字段（facts / review）之后，老数据必然没有这两个 key，
    /// 所以容错解码不是锦上添花，是必须的。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        self.id = (try c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        self.title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? "未命名"
        self.fileName = (try c.decodeIfPresent(String.self, forKey: .fileName)) ?? ""
        self.createdAt = d ?? Date()
        self.status = (try c.decodeIfPresent(MeetingStatus.self, forKey: .status)) ?? .queued
        self.stage = (try c.decodeIfPresent(String.self, forKey: .stage)) ?? "排队中"
        self.progress = (try c.decodeIfPresent(Double.self, forKey: .progress)) ?? 0
        self.errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        self.duration = (try c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
        self.segments = (try c.decodeIfPresent([Segment].self, forKey: .segments)) ?? []
        self.summary = try c.decodeIfPresent(Summary.self, forKey: .summary)
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        self.speakerNames = (try c.decodeIfPresent([String: String].self, forKey: .speakerNames)) ?? [:]
        self.sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        self.timestampLevel = try c.decodeIfPresent(String.self, forKey: .timestampLevel)
        self.scene = try c.decodeIfPresent(String.self, forKey: .scene)
        self.facts = (try c.decodeIfPresent([Fact].self, forKey: .facts)) ?? []
        self.review = try c.decodeIfPresent(Review.self, forKey: .review)
        self.actionPlan = try c.decodeIfPresent(ActionPlan.self, forKey: .actionPlan)
    }

    /// 这场会议的场景（老数据默认「会议」）。
    public var sceneValue: Config.Scene {
        scene.flatMap { Config.Scene(rawValue: $0) } ?? .meeting
    }

    /// 转写内容的可读行。
    ///
    /// 句级：一行 = 一个片段。
    /// 字级：把上万个单字聚合成句子行（每个字的时间点仍保留在 `parts` 里）。
    public var lines: [SegmentAggregator.Line] {
        isWordLevel
            ? SegmentAggregator.lines(from: segments)
            : segments.enumerated().map { index, seg in
                SegmentAggregator.Line(id: index, start: seg.start, end: seg.end,
                                       speaker: seg.speaker, text: seg.text, parts: [seg])
              }
    }

    /// 按说话人分组的转写，顺序按首次出现。
    public var speakerGroups: [(speaker: String, segments: [Segment])] {
        var order: [String] = []
        var buckets: [String: [Segment]] = [:]
        for seg in segments {
            if buckets[seg.speaker] == nil { order.append(seg.speaker) }
            buckets[seg.speaker, default: []].append(seg)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    /// 说话人显示名（自定义优先）。
    public func displayName(for speaker: String) -> String {
        speakerNames[speaker] ?? "说话人 \(speakerSuffix(speaker))"
    }

    private func speakerSuffix(_ speaker: String) -> String {
        if let n = Int(speaker.replacingOccurrences(of: "S", with: "")) { return String(n) }
        return speaker
    }

    public var durationLabel: String {
        "\(Int(duration) / 60) 分 \(Int(duration) % 60) 秒"
    }
}

// MARK: - 错误

public enum MeetingError: LocalizedError {
    case missingAPIKey
    case unauthorized(String)
    case insufficientBalance
    /// 请求过于频繁（错误码 1002 / 1045 / HTTP 429）—— 稍后重试即可。
    case rateLimited(String)
    /// 内容涉敏被拦截（错误码 1026 / 1027 / 1040）。
    case contentFiltered(String)
    /// 服务端临时不可用（错误码 1001 / 1024 / 1033 / 2064 / 2160 等）—— 稍后重试即可。
    case serverBusy(String)
    case audioTooLong(Double)
    case fileTooLarge(Int)
    case unsupportedFormat(String)
    case network(Error)
    case api(status: Int, message: String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未配置 API Key。请到「设置」中填写 MiniMax API Key。"
        case .unauthorized(let msg):
            return "API Key 无效或已过期：\(msg)"
        case .insufficientBalance:
            // 1008 有两种成因，光看错误码分不出来：账户真没钱了，
            // 或者拿的是「订阅套餐 Key」（sk-cp-，走 Coding Plan 额度池，付不了按量付费）。
            // 后者更坑 —— 明明刚充了值还是报余额不足，所以两种可能都写上。
            return "MiniMax 账户余额不足，或当前 Key 是订阅套餐 Key（付不了按量付费调用）。请检查开放平台余额，并确认用的是按量付费 API Key。"
        case .rateLimited(let msg):
            return "请求过于频繁（\(msg)），请稍后重试。"
        case .contentFiltered(let msg):
            return "内容被安全策略拦截（\(msg)），请调整内容后重试。"
        case .serverBusy(let msg):
            return "服务端暂时不可用（\(msg)），请稍后重试。"
        case .audioTooLong(let sec):
            return String(format: "音频过长（%.0f 秒），超过单次 500 秒限制。", sec)
        case .fileTooLarge(let mb):
            return "文件过大（\(mb) MB），超过单次 50 MB 限制。"
        case .unsupportedFormat(let f):
            return "不支持的音频格式：\(f)。支持 m4a / mp3 / wav / aac / aiff / flac / opus / ogg。"
        case .network(let err):
            return "网络错误：\(err.localizedDescription)"
        case .api(let status, let msg):
            return "接口返回错误（\(status)）：\(msg)"
        case .decoding(let msg):
            return "解析返回内容失败：\(msg)"
        }
    }
}
