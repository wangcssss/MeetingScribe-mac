import Foundation

// ============================================================
// 多家模型接入的骨架层。
//
// 设计原则（2026-12 决策）：
// - **协议只认底层原语**：`chat` + `transcribe` + Key 管理。
//   纪要/要素/复盘这些高层任务是「chat + MeetingCore 引擎」的组合，
//   与供应商无关，放在协议扩展的默认实现里 ——
//   新接一家只需实现低层原语，管线白得。
// - **高层链按任务分开**：复盘必须非推理模型、要素要能扛长 JSON——
//   这些实测结论每家不同，所以 `modelChain(for:)` 是协议要求，
//   各家给各家的（MiniMax 的值见 `Config.*Fallbacks`）。
// - **「官方时长包」将来只是注册表里的另一行**：baseURL 指向
//   自建转发网关，客户端代码不需要 BYO / 官方两条路径。
// ============================================================

/// 一次 LLM 调用属于哪类任务。不同任务的模型链不同（实测结论差异很大）。
public enum ModelTask: String, CaseIterable, Sendable {
    case summary   // 纪要（分块摘要 + 合并）
    case facts     // 要素抽取
    case review    // 法律复盘（长 prompt，必须非推理模型打头）
    case actionPlan // 行动方案（复盘之后的四种句式，短输出，同 review 链）
    case align     // 跨片说话人对齐
}

/// 供应商的鉴权风格 —— adapter 写签名时按这个分派。
public enum AuthStyle: String, Sendable {
    case bearer          // Authorization: Bearer sk-...（MiniMax / 通义 / OpenAI / DeepSeek…）
    case urlSignature    // 讯飞：appid + apikey + 参数拼 URL 签名
    case tc3Hmac         // 腾讯云：SecretId/SecretKey 的 TC3-HMAC-SHA256
    case appidToken      // 火山：X-Api-App-Key + X-Api-Access-Key 请求头
}

/// ASR 能力描述。业务层（切片、进度、能力降级提示）读这份数据。
public struct ASRCapability: Sendable {
    /// 单次请求的音频时长上限（秒）。超过要切片。
    public var maxSeconds: Double
    /// 单次请求的体积上限（字节）。
    public var maxBytes: Int
    /// 建议切片时长（秒），留余量避开硬限。
    public var sliceSeconds: Double
    /// 是否支持说话人分离。**本产品的刚需**：没有它，
    /// 要素的 speaker、复盘的双视角、跨片对齐全都退化。
    public var supportsDiarization: Bool
    /// 是否支持字级时间戳（决定「字级模式」选项是否可用）。
    public var supportsWordTimestamps: Bool
    /// 是否为「提交任务 → 轮询结果」的异步形态（通义/腾讯文件版）。
    /// 同步 multipart 与异步 job 是两种客户端骨架，UI 进度语义也不同。
    public var isAsyncJob: Bool

    public init(maxSeconds: Double, maxBytes: Int, sliceSeconds: Double,
                supportsDiarization: Bool, supportsWordTimestamps: Bool,
                isAsyncJob: Bool) {
        self.maxSeconds = maxSeconds
        self.maxBytes = maxBytes
        self.sliceSeconds = sliceSeconds
        self.supportsDiarization = supportsDiarization
        self.supportsWordTimestamps = supportsWordTimestamps
        self.isAsyncJob = isAsyncJob
    }
}

/// 接入状态。`planned` 的 provider 会出现在设置页里，但选了会提示未开放。
public enum ProviderStatus: String, Sendable {
    case implemented
    case planned
}

/// 一家供应商的静态描述。设置页 / 首启向导直接渲染这张表。
public struct ProviderDescriptor: Sendable {
    public enum ID: String, CaseIterable, Sendable {
        case minimax
        case dashscope   // 阿里百炼（通义）：paraformer ASR + qwen LLM
        case doubao      // 火山引擎豆包语音 + 方舟 LLM
    }

    public var id: ID
    public var displayName: String
    public var authStyle: AuthStyle
    public var supportsASR: Bool
    public var supportsChat: Bool
    /// ASR 能力（不支持转写则为 nil）。
    public var asr: ASRCapability?
    /// 去哪拿 Key（首启向导展示的链接文案，不自动打开外部域名以外的东西）。
    public var keyHelp: String
    public var status: ProviderStatus
    /// 实测/待验证事项的备忘。写「未验证」比不写诚实。
    public var notes: String

    public init(id: ID, displayName: String, authStyle: AuthStyle,
                supportsASR: Bool, supportsChat: Bool, asr: ASRCapability?,
                keyHelp: String, status: ProviderStatus, notes: String) {
        self.id = id
        self.displayName = displayName
        self.authStyle = authStyle
        self.supportsASR = supportsASR
        self.supportsChat = supportsChat
        self.asr = asr
        self.keyHelp = keyHelp
        self.status = status
        self.notes = notes
    }
}

/// 供应商注册表。
public enum ModelProviders {

    /// 默认供应商 —— 重构前后行为一致都靠它。
    public static let defaultID: ProviderDescriptor.ID = .minimax

    public static let all: [ProviderDescriptor] = [
        ProviderDescriptor(
            id: .minimax,
            displayName: "MiniMax",
            authStyle: .bearer,
            supportsASR: true,
            supportsChat: true,
            asr: ASRCapability(maxSeconds: Config.maxASRSeconds,
                               maxBytes: Config.maxASRBytes,
                               sliceSeconds: Config.sliceSeconds,
                               supportsDiarization: true,
                               supportsWordTimestamps: true,
                               isAsyncJob: false),
            keyHelp: "platform.minimaxi.com → API Key 管理（要按量付费 Key，sk-cp- 开头的是订阅 Key，付不了调用费）",
            status: .implemented,
            notes: "全部限制为实测值（asr-1.0 ≤500s/50MB；复盘链 M1 打头）"),
        ProviderDescriptor(
            id: .dashscope,
            displayName: "阿里百炼（通义）",
            authStyle: .bearer,
            supportsASR: true,
            supportsChat: true,
            asr: nil,   // 能力参数待 adapter 实测后填（paraformer-v2 录音文件识别）
            keyHelp: "bailian.console.aliyun.com → API-KEY 管理，一个 Key 同时覆盖转写与 qwen 系列",
            status: .planned,
            notes: "⚠️ 已知的坑：paraformer 录音文件识别是**异步 job**，且入参要求**公网可访问的音频 URL**，不是 multipart 上传 —— adapter 要么配临时中转存储，要么走 WebSocket 实时接口。上限/分离效果/计费均需实测"),
        ProviderDescriptor(
            id: .doubao,
            displayName: "火山引擎（豆包）",
            authStyle: .appidToken,
            supportsASR: true,
            supportsChat: true,
            asr: nil,
            keyHelp: "volcengine.com → 控制台 → 语音技术（appid + access token，与 Bearer 体系不同）",
            status: .planned,
            notes: "文件识别接口的鉴权头与配额需实测；中文效果口碑强，但 json_schema 支持度各家不同，复盘链必须单独验证"),
    ]

    public static func descriptor(_ id: ProviderDescriptor.ID) -> ProviderDescriptor {
        all.first { $0.id == id } ?? all[0]
    }

    public static var defaultDescriptor: ProviderDescriptor { descriptor(defaultID) }
}

// MARK: - 协议

/// 对话（LLM）原语。
public protocol ChatProviding: Sendable {
    func setAPIKey(_ key: String) async
    func currentKey() async -> String
    func hasKey() async -> Bool
    /// 该供应商在指定任务上的模型链（含降级顺序，实测钉出来的）。
    func modelChain(for task: ModelTask) async -> [String]
    /// 最近一次真正跑通的模型（降级后界面要如实显示）。
    func lastUsedChatModel() async -> String
    /// 最小成本自检：区分 Key 无效 / 余额不足 / 网络 / 订阅 Key。
    func testConnection() async throws -> String
    func chat(prompt: String,
              jsonMode: Bool,
              maxTokens: Int,
              models: [String]?,
              jsonSchema: [String: Any]?,
              validate: ((String) -> Bool)?) async throws -> String
}

/// 转写（ASR）原语。
public protocol Transcribing: Sendable {
    func asrCapability() async -> ASRCapability
    func transcribe(audio: Data,
                    filename: String,
                    mimeType: String,
                    timestampLevel: String) async throws -> ASRResponse
}

/// 一家完整的供应商（转写 + 对话）。业务层（AppState）只认这个协议。
public protocol ModelProviding: ChatProviding, Transcribing {
    func summarize(transcript: String, scene: Config.Scene) async throws -> Summary
    func summarizeLong(transcript: String, scene: Config.Scene) async throws -> Summary
    func extractFacts(transcript: String, scene: Config.Scene) async throws -> [Fact]
    func review(transcript: String, facts: [Fact], pack: RulePack) async throws -> Review
    func makeActionPlan(review: Review, pack: RulePack) async throws -> ActionPlan
    func alignSpeakers(baseline: [SpeakerProfile], chunk: [SpeakerProfile]) async throws -> [String: String]
}

// MARK: - 调用便利

extension ChatProviding {
    /// 三参便捷版：内部高层管线和零散调用（角色推测等）用它。
    public func chat(prompt: String, jsonMode: Bool = false, maxTokens: Int = 2000) async throws -> String {
        try await chat(prompt: prompt, jsonMode: jsonMode, maxTokens: maxTokens,
                       models: nil, jsonSchema: nil, validate: nil)
    }
}

// ============================================================
// 高层任务 = chat 原语 + MeetingCore 引擎（供应商无关）。
//
// 这些默认实现就是原来 MiniMaxClient 里的高层方法，逐段搬过来；
// 唯一的泛化是把写死的 `Config.*Fallbacks` 换成 `modelChain(for:)`，
// 因为「复盘必须非推理模型打头」这类结论是按供应商实测的，每家不同。
// 新接一家：实现 ChatProviding + Transcribing，这五个白得。
// ============================================================
extension ModelProviding {

    /// 生成纪要（结构化 JSON）。
    public func summarize(transcript: String, scene: Config.Scene = .meeting) async throws -> Summary {
        let prompt = SummaryBuilder.prompt(for: transcript, scene: scene)
        let content = try await chat(prompt: prompt, jsonMode: true, maxTokens: 6000,
                                     models: await modelChain(for: .summary),
                                     jsonSchema: nil, validate: nil)
        return try SummaryBuilder.parse(content)
    }

    /// 长转写：分段摘要后合并。
    public func summarizeLong(transcript: String, scene: Config.Scene = .meeting) async throws -> Summary {
        let chunks = SummaryBuilder.split(transcript)
        let chain = await modelChain(for: .summary)
        guard chunks.count > 1 else { return try await summarize(transcript: transcript, scene: scene) }
        var drafts: [String] = []
        for chunk in chunks {
            let draft = try await chat(prompt: SummaryBuilder.prompt(for: chunk, scene: scene),
                                       jsonMode: true, maxTokens: 4000,
                                       models: chain, jsonSchema: nil, validate: nil)
            drafts.append(draft)
        }
        let merged = try await chat(prompt: SummaryBuilder.mergePrompt(drafts: drafts),
                                    jsonMode: true, maxTokens: 6000,
                                    models: chain, jsonSchema: nil, validate: nil)
        return try SummaryBuilder.parse(merged)
    }

    /// 抽取事实要素（结构化 JSON）。
    ///
    /// 与 `summarize` 是**两条独立的链**：纪要是生成式归纳，要素是逐条事实抽取。
    /// 要素是复盘的地基 —— 报告里每条结论都要指回原话，指不回去就不能给结论。
    public func extractFacts(transcript: String, scene: Config.Scene = .meeting) async throws -> [Fact] {
        let chain = await modelChain(for: .facts)
        let schema = FactExtractor.jsonSchema
        let chunks = FactExtractor.split(transcript)
        guard chunks.count > 1 else {
            let content = try await chat(prompt: FactExtractor.prompt(for: transcript, scene: scene),
                                         jsonMode: true, maxTokens: 4000,
                                         models: chain, jsonSchema: schema,
                                         validate: { FactExtractor.isParsable($0) })
            return try FactExtractor.parse(content, transcript: transcript)
        }
        var drafts: [String] = []
        for chunk in chunks {
            let draft = try await chat(prompt: FactExtractor.prompt(for: chunk, scene: scene),
                                       jsonMode: true, maxTokens: 4000,
                                       models: chain, jsonSchema: schema,
                                       validate: { FactExtractor.isParsable($0) })
            drafts.append(draft)
        }
        let merged = try await chat(prompt: FactExtractor.mergePrompt(drafts: drafts),
                                    jsonMode: true, maxTokens: 4000,
                                    models: chain, jsonSchema: schema,
                                    validate: { FactExtractor.isParsable($0) })
        return try FactExtractor.parse(merged, transcript: transcript)
    }

    /// 生成复盘报告：按规则包逐条核对，给出公司视角和员工视角两个结论。
    ///
    /// 纪律在 `ReviewBuilder` 里：模型只做「把事实映射到检查项 + 对齐原话」，
    /// 风险等级由规则决定，清单外的 ruleId 会被丢掉。
    ///
    /// 转写是**整段**传进去的（不切片）—— 报告要引原话，缺一段就可能引不到。
    /// 代价是 prompt 大，但这是复盘场景，录音本来就不会很长。
    public func review(transcript: String, facts: [Fact], pack: RulePack) async throws -> Review {
        let prompt = ReviewBuilder.prompt(transcript: transcript, facts: facts, pack: pack)
        let content = try await chat(prompt: prompt,
                                     jsonMode: true,
                                     maxTokens: 8000,
                                     models: await modelChain(for: .review),
                                     jsonSchema: ReviewBuilder.jsonSchema(for: pack),
                                     validate: { ReviewBuilder.isParsable($0, pack: pack) })
        // 把转写传进去：引文逐字核对 + 时间点校正都靠它。
        return try ReviewBuilder.parse(content, pack: pack, transcript: transcript)
    }

    /// 复盘之后生成行动方案（四种句式，每条挂清单内出处）。
    ///
    /// 输入只有**已核对的复盘结论**，不再喂转写 —— 行动方案不能引入
    /// 复盘之外的事实；金额也不在这里（那是估算器的活）。
    public func makeActionPlan(review: Review, pack: RulePack) async throws -> ActionPlan {
        let content = try await chat(prompt: ActionPlanBuilder.prompt(review: review, pack: pack),
                                     jsonMode: true,
                                     maxTokens: 3000,
                                     models: await modelChain(for: .actionPlan),
                                     jsonSchema: ActionPlanBuilder.jsonSchema(for: pack),
                                     validate: { ActionPlanBuilder.isParsable($0, pack: pack) })
        return try ActionPlanBuilder.parse(content, pack: pack)
    }

    /// 判断后面各片的说话人与基准片的对应关系。
    /// 实测：纯编号重编和文本相似度都不可靠，LLM 语义判断才准。
    public func alignSpeakers(baseline: [SpeakerProfile],
                              chunk: [SpeakerProfile]) async throws -> [String: String] {
        guard !chunk.isEmpty else { return [:] }
        guard !baseline.isEmpty else {
            return Dictionary(uniqueKeysWithValues: chunk.map { ($0.localID, "新") })
        }
        let prompt = SpeakerAligner.prompt(baseline: baseline, chunk: chunk)
        let content = try await chat(prompt: prompt, jsonMode: true, maxTokens: 600,
                                     models: await modelChain(for: .align),
                                     jsonSchema: nil, validate: nil)
        return SpeakerAligner.parse(content)
    }
}
