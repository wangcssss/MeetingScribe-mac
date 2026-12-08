import Foundation

/// MiniMax API 客户端（`ModelProviding` 的第一家实现，也是默认实现）。
///
/// 实测要点（详见 docs/api-notes.md）：
/// - ASR 走 `POST /v1/speech_to_text`（multipart），**不是** OpenAI 风格的 /v1/audio/transcriptions
/// - chat 接口不接受音频输入，别把音频塞进 content
/// - 纪要用 `response_format={"type":"json_object"}` 拿结构化结果，比解析 Markdown 稳
///
/// 高层任务（纪要/要素/复盘/对齐）不在这里 —— 它们是协议扩展的默认实现
/// （见 `ModelProviders.swift`），本类只提供 chat/transcribe 原语和 MiniMax 专有的
/// 错误码映射、重试语义。
public actor MiniMaxClient: ModelProviding {

    public static let shared = MiniMaxClient()

    private let baseURL = URL(string: "https://api.minimaxi.com")!
    private let session: URLSession
    private var apiKey: String

    /// 纪要模型的降级链。
    ///
    /// 可注入是为了**确定性地测出降级逻辑**（测试里塞一个已下线的模型当第一棒，
    /// 就能稳定验证「换模型」这条路走通了），生产用 `Config.llmModelFallbacks`。
    private let models: [String]

    /// 内置默认 key（构建时由 build_macos.sh 注入，来源见 `Config.defaultAPIKey` 的注释）。
    /// 用户可在 App 设置里覆盖，覆盖后存 Keychain。
    public init(defaultKey: String = Config.defaultAPIKey,
                models: [String] = Config.llmModelFallbacks) {
        self.apiKey = defaultKey
        self.models = models.isEmpty ? Config.llmModelFallbacks : models
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: cfg)
    }

    public func setAPIKey(_ key: String) { apiKey = key }

    public func currentKey() -> String { apiKey }

    public func hasKey() -> Bool { !apiKey.isEmpty }

    /// 最近一次**真正跑通**的纪要模型。
    ///
    /// 主力模型过载时会自动降级，所以这里不一定等于 `Config.llmModel` ——
    /// 界面上要如实显示降级到了哪个模型，别让用户以为一直在用 M3.1。
    public private(set) var lastUsedModel: String = Config.llmModel

    // MARK: - 失败分类

    /// 一次调用的失败详情：HTTP 状态 + MiniMax 业务码 + 原始消息。
    ///
    /// 分开记 HTTP 状态和业务码，是为了区分**两种重试语义**：
    /// - **被拒了**（过载 2064 / 限流 1002 / 并发超限 1045 …）：请求根本没被处理，
    ///   重试不会重复扣费，可以放心重试。
    /// - **超时**（1001 / 2066）：请求**可能已经处理完只是响应没回来**，
    ///   重试有可能把同一段音频算两次。
    ///
    /// 错误码对照官方表：<https://platform.minimaxi.com/docs/api-reference/errorcode>
    public struct CallFailure: Error {
        public var httpStatus: Int
        public var businessCode: Int?
        public var message: String
        /// **额度被推理吃光**（`finish_reason == "length"` 且正文为空）。
        ///
        /// 这是推理模型的典型失败模式：M3.1-Flash 在复盘任务上实测
        /// 8000 个 completion token **全部**是 reasoning_tokens，
        /// 正文 0 字符，`finish_reason` 报 `length`。
        /// 这种情况下**加预算**才是对的解法 —— 原样重试或换模型都可能一样失败。
        public var budgetExhausted: Bool

        /// 官方写明「请稍后重试」的业务码。
        public static let retryableCodes: Set<Int> = [1000, 1001, 1002, 1024, 1033, 1045, 2064, 2066, 2160]

        /// 模型下线 / 套餐不支持 —— 重试没用，只能换模型。
        public static let modelUnavailableCodes: Set<Int> = [2022, 2061, 2068, 2069]

        /// 单次请求的 token 额度上限。推理模型需要更多空间，
        /// 但也不能无限加 —— 推理 token 按输出价计费，加预算等于加钱。
        public static let maxTokenBudget = 32000

        public init(httpStatus: Int, businessCode: Int?, message: String, budgetExhausted: Bool = false) {
            self.httpStatus = httpStatus
            self.businessCode = businessCode
            self.message = message
            self.budgetExhausted = budgetExhausted
        }

        /// 这个模型本身用不了，换下一个模型才有意义。
        public var isModelUnavailable: Bool {
            guard let code = businessCode else { return false }
            return Self.modelUnavailableCodes.contains(code)
        }

        /// 请求**肯定没被处理** → 重试安全。
        public var isRejected: Bool {
            if let code = businessCode {
                return code != 1001 && code != 2066 && Self.retryableCodes.contains(code)
            }
            return [408, 429, 500, 502, 503, 504, 529].contains(httpStatus)
        }

        /// 超时类：可能已经被处理过了。
        public var isAmbiguousTimeout: Bool {
            businessCode == 1001 || businessCode == 2066 || httpStatus == 408
        }

        /// 对话请求用：一次几分钱，重试成本可以忽略。
        public var isRetryableForChat: Bool { isRejected || isAmbiguousTimeout }

        /// ASR 用：一小时音频 ¥2.50，只在「肯定没被处理」时才重试。
        public var isRetryableForASR: Bool { isRejected }

        /// 转成给用户看的错误。
        public var error: MeetingError {
            if let code = businessCode {
                return MiniMaxClient.mapBusinessCode(code, message: message)
            }
            switch httpStatus {
            case 401, 403: return .unauthorized(message)
            case 402: return .insufficientBalance
            case 413: return .fileTooLarge(0)
            case 422: return .contentFiltered(message)
            case 429: return .rateLimited(message)
            default: return .api(status: httpStatus, message: message)
            }
        }
    }

    /// 重试退避表（纳秒）：1 秒 → 2 秒 → 4 秒。
    ///
    /// 官方对 2064「服务集群负载较高」给的处理办法就是「请稍后重试」，
    /// 那就该真的等一下再试，而不是一次失败就把整场会议判死。
    private static let retryBackoff: [UInt64] = [
        1_000_000_000,
        2_000_000_000,
        4_000_000_000,
    ]

    // MARK: - ASR

    /// 调用 ASR 转写。单次音频需 ≤500 秒 / ≤50MB。
    ///
    /// 带**保守重试**：只在「请求肯定没被处理」的错误上重试
    /// （过载 / 限流 / 服务暂不可用）。超时类错误不重试 ——
    /// 请求可能已经处理完并扣过费了，再发一次就是重复付费。
    public func transcribe(audio: Data,
                           filename: String,
                           mimeType: String = "audio/wav",
                           timestampLevel: String = "sentence") async throws -> ASRResponse {
        guard !apiKey.isEmpty else { throw MeetingError.missingAPIKey }
        guard audio.count <= 50 * 1024 * 1024 else {
            throw MeetingError.fileTooLarge(audio.count / 1024 / 1024)
        }

        var attempts = 0
        while true {
            do {
                return try await transcribeOnce(audio: audio, filename: filename,
                                                mimeType: mimeType, timestampLevel: timestampLevel)
            } catch let failure as CallFailure {
                guard attempts < Self.retryBackoff.count, failure.isRetryableForASR else {
                    throw failure.error
                }
                try? await Task.sleep(nanoseconds: Self.retryBackoff[attempts])
                attempts += 1
            }
        }
    }

    private func transcribeOnce(audio: Data,
                                filename: String,
                                mimeType: String,
                                timestampLevel: String) async throws -> ASRResponse {
        let (body, boundary) = Self.multipart(
            fields: [
                "model": "asr-1.0",
                "response_format": "verbose_json",
                "timestamp_level": timestampLevel,
            ],
            fileData: audio,
            filename: filename,
            mimeType: mimeType
        )

        let (data, response) = try await send(path: "/v1/speech_to_text",
                                              body: body,
                                              contentType: "multipart/form-data; boundary=\(boundary)")
        try check(response, data: data)
        do {
            return try JSONDecoder().decode(ASRResponse.self, from: data)
        } catch {
            throw MeetingError.decoding(String(describing: error))
        }
    }

    /// 导出 SRT 字幕（由接口直接生成）。
    ///
    /// ⚠️ **会把 ASR 费用翻倍** —— 这一趟等于把同一段音频重新识别一遍。
    /// 常规流程请用 `SubtitleRenderer.srt(from:)` 从已有的转写片段本地生成，
    /// 零成本且字幕与正文永远一致。这里保留是为了将来需要词级字幕时可用。
    public func subtitle(audio: Data,
                         filename: String,
                         mimeType: String = "audio/wav") async throws -> String {
        guard !apiKey.isEmpty else { throw MeetingError.missingAPIKey }
        let (body, boundary) = Self.multipart(
            fields: ["model": "asr-1.0", "response_format": "srt"],
            fileData: audio,
            filename: filename,
            mimeType: mimeType
        )
        let (data, response) = try await send(path: "/v1/speech_to_text",
                                              body: body,
                                              contentType: "multipart/form-data; boundary=\(boundary)")
        try check(response, data: data)
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - 协议一致性（见 ModelProviders.swift）

    /// 任务 → 模型链。纪要/对齐用注入链（测试可换），
    /// 要素/复盘用实测钉死的专用链（`Config.*Fallbacks`）。
    public func modelChain(for task: ModelTask) -> [String] {
        switch task {
        case .summary, .align: return models
        case .facts: return Config.factModelFallbacks
        case .review, .actionPlan: return Config.reviewModelFallbacks
        }
    }

    public func lastUsedChatModel() -> String { lastUsedModel }

    public func asrCapability() -> ASRCapability {
        ModelProviders.descriptor(.minimax).asr!
    }

    // 高层任务（summarize / summarizeLong / extractFacts / review / alignSpeakers）
    // 已上移到 `ModelProviding` 的协议扩展默认实现 —— 它们是「chat + MeetingCore 引擎」
    // 的组合，与供应商无关；本类只需提供 chat/transcribe 原语和上面的链。

    /// 纯文本对话（说话人命名 / 角色推测用）。
    ///
    /// 带**重试 + 模型降级**两件事：
    /// - **重试**：官方错误码表把「服务集群负载较高（2064）」「请求超时（1001）」
    ///   这些都归为「请稍后重试」，一次失败就放弃是不对的。
    /// - **降级**：主力模型过载时依次换 M3 → M1（见 `Config.llmModelFallbacks`）。
    ///
    /// 为什么必须做：一场会议要发好几次 LLM 请求（分块摘要 + 合并 + 跨片说话人对齐），
    /// 撞上一次瞬时故障整场会议就报废，代价比重试大得多。
    ///
    /// 发一次 chat 请求。
    ///
    /// - Parameters:
    ///   - models: 本次调用专用的模型链。`nil` = 用客户端默认链。
    ///     不同任务的模型链**不一样**（见 `Config.reviewModelFallbacks`）：
    ///     复盘这种长 prompt 在推理模型上会把预算全烧在思考里，M1 才是实测能跑通的。
    ///   - jsonSchema: 强结构化输出约束（`response_format.type == "json_schema"`）。
    ///     实测 M1 和 M3.1-Flash **都接受**这个参数（不是 400），
    ///     用它可以把 `ruleId` / `kind` 锁成枚举，模型想编也编不出来。
    ///     注意：它**不减少** reasoning token 量 —— 这两件事互不相干。
    ///   - validate: 内容校验器。返回 false 表示这次输出**不能用**
    ///     （最常见的是 JSON 格式错误或被截断），按可重试失败处理 ——
    ///     重试 → 换模型，而不是让整条管线死在这一步。
    public func chat(prompt: String,
                     jsonMode: Bool = false,
                     maxTokens: Int = 2000,
                     models: [String]? = nil,
                     jsonSchema: [String: Any]? = nil,
                     validate: ((String) -> Bool)? = nil) async throws -> String {
        guard !apiKey.isEmpty else { throw MeetingError.missingAPIKey }

        let chain = (models?.isEmpty == false) ? models! : self.models

        var lastFailure: CallFailure?
        var retried = 0
        var triedModels = 0
        // token 额度。推理模型可能把整个额度耗在思考上、正文一个字不剩，
        // 那种情况下**加预算**才是对的解法（实测复盘任务 8000 全被推理吃掉）。
        // 所以额度是可变的：撞到「额度用尽」就往上加，加到上限还不行才换模型。
        var budget = maxTokens
        // 预算只加一次：加完还不行就说明「这个模型对这条 prompt 不行」，
        // 该换模型而不是继续烧 token。
        var budgetBumped = false

        for model in chain {
            triedModels += 1
            var attempts = 0
            while true {
                do {
                    let content = try await chatOnce(prompt: prompt, jsonMode: jsonMode,
                                                    maxTokens: budget, model: model,
                                                    jsonSchema: jsonSchema)
                    // 内容校验不通过 → 当成一次可重试的失败。
                    //
                    // 为什么必须放在循环里：实测 M1 的 json_schema 模式**偶发**输出
                    // 被截断的 JSON（内容停在 `"speaker": "说话人 1",` 这种半路，
                    // finish_reason 却报 "stop"）。
                    // 以前这种失败发生在**解析阶段**（chat 已返回），
                    // 整个管线直接死在那一步 —— 一次偶发的格式错误就报废一场复盘。
                    if let validate, !validate(content) {
                        throw CallFailure(httpStatus: 200,
                                         businessCode: 1000,
                                         message: "模型返回的内容格式不完整，已丢弃并重试")
                    }
                    lastUsedModel = model
                    return content
                } catch let failure as CallFailure {
                    lastFailure = failure

                    // 模型本身不可用（下线 / 套餐不支持）→ 立刻换下一个，别在死模型上耗时间
                    if failure.isModelUnavailable { break }

                    // 不可重试的错误（余额不足 / Key 无效 / 内容涉敏…）→ 换模型也没用，直接抛
                    guard failure.isRetryableForChat else { throw failure.error }

                    // 额度被推理吃光 → 加预算重试，**不要退避**（不是服务端的错，等也没用）
                    if failure.budgetExhausted {
                        // **一步加到顶，不要逐级爬。**
                        //
                        // 实测（2026-11-18，复盘 prompt 14262 字符）：
                        // M3.1-Flash 在 8000 预算下正文为空，在 32000 预算下成功
                        // （reasoning 16472 + 正文，finish=stop）。
                        // 也就是说它需要**约 4 倍**预算。
                        // 逐级 ×1.8 爬（8000→14400→25920→32000）会把
                        // 8000+14400+25920+32000 = 80320 个 token 全烧掉，
                        // 其中 57920 个是白烧的 —— 而且推理 token **按输出价计费**。
                        // 直接跳到顶：8000 + 32000 = 40000，省一半。
                        if budget < CallFailure.maxTokenBudget && !budgetBumped {
                            budget = CallFailure.maxTokenBudget
                            budgetBumped = true
                            retried += 1
                            continue
                        }
                        // 预算已经拉满还写不出正文 → 这个模型对这条 prompt 不行，换下一个
                        break
                    }

                    // 重试额度还没用完 → 等一下再试同一个模型
                    if attempts < Self.retryBackoff.count {
                        try? await Task.sleep(nanoseconds: Self.retryBackoff[attempts])
                        attempts += 1
                        retried += 1
                        continue
                    }

                    // 这个模型已经试够了 → 退出内层循环，去试**下一个兜底模型**。
                    // （踩过的坑：这里原来直接抛错，结果降级链形同虚设 ——
                    //   主力模型过载到重试用完，正是最该降级的时候。）
                    break
                }
            }
        }

        let failure = lastFailure ?? CallFailure(httpStatus: 0, businessCode: nil, message: "未知错误")
        if failure.isRetryableForChat {
            throw MeetingError.serverBusy(
                "已重试 \(retried) 次、换过 \(triedModels) 个模型仍失败：\(failure.message)")
        }
        throw failure.error
    }

    private func chatOnce(prompt: String,
                          jsonMode: Bool,
                          maxTokens: Int,
                          model: String,
                          jsonSchema: [String: Any]? = nil) async throws -> String {
        var payload: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": prompt]],
            "max_completion_tokens": maxTokens,
        ]
        // 强约束优先：给了 schema 就用 schema，否则退回宽松的 json_object。
        //
        // 实测（2026-11-18）：官方文档写「当前仅 MiniMax-Text-01 支持 json_schema」，
        // 但实测 **M3.1-Flash 和 M1 都接受**这个参数（返回 200，不是 400），
        // 并且 M1 的输出确实落在 schema 的枚举里。
        // 文档那句已经过时 —— 遇到「文档说不支持但实际支持」的情况，以实测为准。
        if let jsonSchema {
            payload["response_format"] = [
                "type": "json_schema",
                "json_schema": jsonSchema,
            ]
        } else if jsonMode {
            payload["response_format"] = ["type": "json_object"]
        }

        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await send(path: "/v1/text/chatcompletion_v2",
                                              body: body,
                                              contentType: "application/json")
        try check(response, data: data)

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MeetingError.decoding("响应不是 JSON 对象")
        }
        if let base = root["base_resp"] as? [String: Any],
           let code = base["status_code"] as? Int, code != 0 {
            let msg = base["status_msg"] as? String ?? "未知错误"
            throw CallFailure(httpStatus: response.statusCode, businessCode: code, message: msg)
        }
        guard let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw MeetingError.decoding("响应缺少 choices[0].message")
        }
        // `content` 可能**整个字段不存在**或者**是 null** ——
        // 这两种都等价于「正文是空的」，不能当成解析错误。
        //
        // 踩过的坑：原来这里写的是 `let content = message["content"] as? String`，
        // 一旦接口返回 `"content": null`（推理模型把预算烧光时的典型返回），
        // 强转直接失败，抛出的是 `MeetingError.decoding` ——
        // 而它**不是** `CallFailure`，所以重试和降级链路全都走不到，
        // 一次瞬时的空响应就把整场复盘打断了。
        let content = (message["content"] as? String) ?? ""
        // 空内容当成一次失败，让重试和降级链接管。
        //
        // 为什么会空：M3.1-Flash 是**推理模型**，`max_completion_tokens` 里
        // 要先扣 `reasoning_tokens`。额度给小了，模型思考完就没剩什么写正文，
        // 于是 content 是空串（实测 max=16 时就踩到；复盘任务上 max=8000 也一样，
        // 8000 个 token 全成了 reasoning_tokens，finish_reason 报 length）。
        // 这里再兜一层：万一额度又被调小了，也不能拿空串当成功返回。
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // finish_reason == "length" → 额度用完被截断。
            // 这是**预算问题**，要加额度；换模型或原样重试都可能同样失败。
            let truncated = (choices.first?["finish_reason"] as? String) == "length"
            throw CallFailure(httpStatus: response.statusCode,
                             businessCode: 1000,
                             message: truncated
                                ? "模型返回了空内容（推理 token 吃光了额度，需要更多 max_completion_tokens）"
                                : "模型返回了空内容（推理模型 token 额度可能不够）",
                             budgetExhausted: truncated)
        }
        // **截断**的正文必须当成失败，不能当成功返回。
        //
        // 这是实测踩到的：要素抽取时 M3.1-Flash 把 4000 个 token 的 90% 花在推理上，
        // 剩下的正文是**半个 JSON**（`{"facts": [{"kind": "demand", ... "speaker": "说话人`）——
        // 非空，所以过了上面那道检查，但解析必然失败，
        // 报出来的是「返回内容不是合法 JSON」，完全指不到真正的原因。
        //
        // `finish_reason == "length"` 意味着正文被硬生生砍断在半路。
        // 这种情况归类成「额度用尽」（budgetExhausted）→ 上层会加预算重来。
        if (choices.first?["finish_reason"] as? String) == "length" {
            throw CallFailure(httpStatus: response.statusCode,
                             businessCode: 1000,
                             message: "模型输出被截断（finish_reason=length，正文不完整），需要更多 max_completion_tokens",
                             budgetExhausted: true)
        }
        return content
    }

    // MARK: - 连通性自检

    /// 用一次极小的对话请求验证当前 Key 是否真的可用。
    ///
    /// 为什么需要它：以前要验证 Key 只能导入一段录音，等失败之后才知道不对，
    /// 而且「Key 无效」「Key 类型不对」「余额不足」「网络不通」四种故障
    /// 在界面上长得一模一样，全叫「接口返回错误」。自检把这四种分开，
    /// 一次请求几厘钱。
    public func testConnection() async throws -> String {
        guard !apiKey.isEmpty else { throw MeetingError.missingAPIKey }
        if Config.isSubscriptionKey(apiKey) {
            throw MeetingError.api(
                status: 0,
                message: "当前是订阅套餐 Key（sk-cp- 开头），只能用于 Coding Plan，付不了转写和纪要的费用。请在开放平台创建按量付费 API Key。"
            )
        }
        let content = try await chat(prompt: "只回复两个字：正常", maxTokens: 256)
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - HTTP

    private func send(path: String, body: Data, contentType: String) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await session.upload(for: req, from: body)
            guard let http = response as? HTTPURLResponse else {
                throw MeetingError.decoding("非 HTTP 响应")
            }
            return (data, http)
        } catch let err as MeetingError {
            throw err
        } catch {
            throw MeetingError.network(error)
        }
    }

    /// 检查 HTTP 状态，失败时抛出带业务码的 `CallFailure`（供上层决定要不要重试）。
    private func check(_ response: HTTPURLResponse, data: Data) throws {
        let status = response.statusCode
        guard !(200...299).contains(status) else { return }

        let msg = Self.errorMessage(from: data)
        // 400 混着好几类错误：时长超限最常见，单独认出来给用户一句人话
        if status == 400 && (msg.contains("500s") || msg.contains("duration")) {
            throw MeetingError.audioTooLong(0)
        }
        throw Self.failure(httpStatus: status, data: data)
    }

    /// 从响应体里抽出业务码，还原成一次可分类的失败。
    static func failure(httpStatus: Int, data: Data) -> CallFailure {
        let message = errorMessage(from: data)
        return CallFailure(httpStatus: httpStatus,
                           businessCode: internalCode(from: message),
                           message: message)
    }

    /// 把接口返回的错误信息变成可操作的错误类型。
    ///
    /// 关键：**内部错误码藏在消息里**，形如 `insufficient balance (1008)`。
    /// ASR 接口的 HTTP 状态码比较笼统（402 可能是余额也可能是额度），
    /// 靠抠出消息末尾的码再查表，才能给出准确的提示。
    static func errorFromMessage(_ message: String, status: Int) -> MeetingError {
        switch status {
        case 402: return .insufficientBalance
        case 413: return .fileTooLarge(0)
        case 422: return .contentFiltered(message)
        case 429: return .rateLimited(message)
        default: break
        }
        if let code = internalCode(from: message) {
            let mapped = mapBusinessCode(code, message: message)
            if case .api = mapped { return .api(status: status, message: message) }
            return mapped
        }
        return .api(status: status, message: message)
    }

    /// 从错误消息末尾抠出内部错误码：`"insufficient balance (1008)"` → `1008`。
    static func internalCode(from message: String) -> Int? {
        guard let open = message.lastIndex(of: "("),
              let close = message.lastIndex(of: ")"), open < close else { return nil }
        let inner = message[message.index(after: open)..<close]
        return Int(inner.trimmingCharacters(in: .whitespaces))
    }

    /// 把 MiniMax 的业务错误码（`base_resp.status_code`）映射成可操作的错误类型。
    ///
    /// chat 接口的失败**不在 HTTP 状态码里** —— HTTP 200 但 `choices` 是 null、
    /// 错误藏在 `base_resp` 里。不映射的话用户只会看到「接口返回错误（1008）」这种天书。
    /// 码表：https://platform.minimaxi.com/docs/api-reference/errorcode
    public static func mapBusinessCode(_ code: Int, message: String) -> MeetingError {
        switch code {
        case 1004, 2049:                 // 未授权 / 无效的 API Key
            return .unauthorized(message)
        case 1008, 2053:                 // 余额不足 / 积分不足
            return .insufficientBalance
        case 1002, 1045, 2045, 2046, 2047, 2062:  // 频率/并发/速率超限
            return .rateLimited(message)
        case 1026, 1027, 1040:           // 输入/输出/音频涉敏
            return .contentFiltered(message)
        case 1001, 1024, 1033, 1039, 2064, 2066, 2160:  // 超时 / 内部错误 / 负载高 / ASR 暂不可用
            return .serverBusy(message)
        default:
            return .api(status: code, message: message)
        }
    }

    private static func errorMessage(from data: Data) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = root["error"] as? [String: Any], let m = err["message"] as? String {
                return m
            }
            if let base = root["base_resp"] as? [String: Any], let m = base["status_msg"] as? String, !m.isEmpty {
                return m
            }
        }
        return String(data: data, encoding: .utf8)?.prefix(200).description ?? "未知错误"
    }

    // MARK: - multipart

    /// 组装 multipart/form-data，返回 (body, boundary)。
    /// boundary 必须与 Content-Type 头里的一致，否则服务端解析失败。
    static func multipart(fields: [String: String],
                          fileData: Data,
                          filename: String,
                          mimeType: String) -> (Data, String) {
        let boundary = "----MeetingScribe\(UUID().uuidString)"
        var body = Data()
        for (k, v) in fields {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".utf8))
            body.append(Data("\(v)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return (body, boundary)
    }
}

/// 一个说话人在某一片里的全部发言（用于跨片对齐）。
public struct SpeakerProfile: Hashable {
    public var localID: String
    public var text: String

    public init(localID: String, text: String) {
        self.localID = localID
        self.text = text
    }
}
