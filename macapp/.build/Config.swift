import Foundation

/// 构建期注入的配置。
///
/// `defaultAPIKey` 由 `build_macos.sh` 读取后生成到 `Config.generated.swift`，
/// 取 Key 的优先级是：
///   1. 环境变量 `MEETINGSCRIBE_API_KEY`
///   2. `~/.meetingscribe/api_key`（推荐，见 `Tools/save_key.sh`）
///   3. `~/.codex/.env` 的 `MINIMAX_API_KEY`（兜底，通常是订阅套餐 Key，见下）
///
/// 用户可在 App 设置里覆盖，覆盖值存 Keychain，优先级最高。
public enum Config {
    /// 内置默认 key（可能为空 —— 此时 App 会在设置里提示填写）。
    public static var defaultAPIKey: String = GeneratedConfig.defaultAPIKey

    /// 判断这是不是「订阅套餐 Key」（`sk-cp-` 开头）。
    ///
    /// 订阅套餐 Key 与按量付费 API Key **不可互换**：订阅 Key 走的是 Coding Plan
    /// 的额度池，付不了 ASR / 纪要的调用费，用它调 `/v1/speech_to_text` 或
    /// `/v1/text/chatcompletion_v2` 一律返回 `1008 insufficient balance`。
    /// 拿这种 Key 去构建，App 能编译、能启动，但一发请求就报余额不足。
    public static func isSubscriptionKey(_ key: String) -> Bool {
        key.hasPrefix("sk-cp-")
    }

    public static let asrModel = "asr-1.0"
    public static let llmModel = "MiniMax-M3.1-Flash"

    /// 纪要用的模型，**按顺序兜底**。
    ///
    /// 实测（2026-11-17）：主力模型 `MiniMax-M3.1-Flash` 在高峰期会返回
    /// `2064 服务集群负载较高`（HTTP 529 `overloaded_error`），实测连续 6 次请求、
    /// 间隔 10 秒全挂，而同一时刻 `MiniMax-M1` 完全正常。
    ///
    /// 一场会议要发好几次 LLM 请求（分块摘要 + 合并 + 跨片说话人对齐），
    /// 撞上一次瞬时故障整场就报废 —— 所以必须能自动降级。
    ///
    /// 顺序按「质量递减、可用性递增」排：
    /// M3.1-Flash（主力，日常最快）→ M3（上一代，更大）→ M1（老，但基本一直在）。
    /// 注意 M2.7 / M2.5 / M2.1 / M2 都已下线（错误码 2069），别再写进去。
    public static let llmModelFallbacks = [llmModel, "MiniMax-M3", "MiniMax-M1"]

    /// 复盘任务专用的模型链，**故意和纪要链分开**。
    ///
    /// 实测（2026-11-18，复盘 prompt 14262 字符 / 12 条规则 / 8000 token 预算）：
    ///
    /// | 模型 | 耗时 | finish_reason | reasoning_tokens | content |
    /// |---|---|---|---|---|
    /// | M3.1-Flash（json_object） | 112s | length | 8000 | **0 字符** |
    /// | M3.1-Flash（json_schema） | 181s | length | 8000 | **0 字符** |
    /// | M3（json_object） | 129s | length | 8000 | **0 字符** |
    /// | **M1（json_object）** | **109s** | **stop** | **0** | **7390 字符** ✅ |
    /// | **M1（json_schema）** | **120s** | **stop** | **0** | **6227 字符** ✅ |
    ///
    /// 结论：**推理模型在这个任务上不可用**。M3.1-Flash / M3 会把**整个**
    /// `max_completion_tokens` 耗在思考上，正文一个字不剩，`finish_reason` 报 `length`。
    /// `json_schema` 强约束**不能**减少推理量（实测 8000 一样被吃光）——
    /// 它解决的是「输出格式」问题，不是「推理预算」问题。
    ///
    /// M1 的 `reasoning_tokens` 恒为 0，是这个长 prompt 任务上唯一稳定的选择。
    /// 代价是 M1 相对老，但复盘要的是**结构稳定**而不是文采，且实测它的
    /// 12 条核对结果、引文准确率、双视角区分度都达标（见 tests/【30】）。
    ///
    /// 兜底仍然保留 M3 / M3.1-Flash：万一 M1 过载，得有个能顶上的。
    public static let reviewModelFallbacks = ["MiniMax-M1", "MiniMax-M3", "MiniMax-M3.1-Flash"]

    /// 要素抽取专用的模型链。
    ///
    /// 实测（2026-11-18，3672 字符 prompt / 4000 token 预算）：
    ///
    /// | 模型 | 耗时 | finish | reasoning | 结果 |
    /// |---|---|---|---|---|
    /// | M3.1-Flash | — | **length** | 被推理吃掉 | 正文被截断成**半个 JSON** |
    /// | **M1** | **50s** | **stop** | **0** | 10 条要素，类别全合法，9/10 引文逐字属实 |
    ///
    /// 所以要素也走 M1 打头。实测 M1 的 10 条要素覆盖了 7 个类别，
    /// 时间点 10/10 全对，唯一一条「不逐字」的是**跨行引文**
    /// （横跨 [00:35] 和 [00:52] 两行）—— 是真的，不是编造。
    public static let factModelFallbacks = ["MiniMax-M1", llmModel, "MiniMax-M3"]

    public static let apiBase = "https://api.minimaxi.com"

    /// 单次 ASR 硬限制（官方文档）。
    public static let maxASRSeconds: Double = 500
    public static let maxASRBytes = 50 * 1024 * 1024

    /// 切片目标时长，留 20 秒余量。
    public static let sliceSeconds: Double = 480

    /// 时间戳精度。
    ///
    /// 字级（`word`）：中文按字、英文按词，每个单元都带自己的时间点。
    /// 响应结构和句级**完全一样**，只是粒度更细 —— 1 小时中文会议约 1.5 万个单元。
    /// 字级片段会用 `SegmentAggregator` 聚合成可读的行，
    /// 每个字的时间点依然保留，行内可展开查看。
    public enum TimestampLevel: String, Codable, CaseIterable, Identifiable {
        case sentence = "sentence"
        case word = "word"

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .sentence: return "句级"
            case .word: return "字级"
            }
        }

        public var detail: String {
            switch self {
            case .sentence:
                return "每段一句话。段落少、好读，纪要抽取也更准。"
            case .word:
                return "每个字/词单独打时间点，能精确定位到原话。代价是段落数暴增，1 小时中文会议约 1.5 万段。"
            }
        }
    }

    /// 供 App 展示的纪要 prompt 里的场景类型。
    public enum Scene: String, CaseIterable, Identifiable {
        case meeting = "会议"
        case brainstorm = "头脑风暴"
        case interview = "访谈"
        /// 裁员 / 终止劳动关系沟通。
        ///
        /// 这是第一个**带规则包**的场景：有规则包才会出复盘报告，
        /// 没有的只出要素（要素本身对所有场景都有用）。
        case layoff = "裁员沟通"
        /// 绩效考核面谈 / 绩效反馈沟通。
        ///
        /// 第二个**带规则包**的场景 —— 它的存在是为了验证
        /// 「引擎通用、规则包垂直」不是一句口号：
        /// 要素抽取、规则校验、双视角推导、可溯源这套引擎**一行都不用改**，
        /// 只挂一份新的规则包，就长出一个新场景。
        case performance = "绩效谈话"
        /// 试用期考核 / 试用期不通过沟通。
        ///
        /// 第三个劳动法垂类包。它和前两个共用全部引擎，
        /// 差异只在「这场对话该查哪几条」—— 验证包族扩展是内容工作而非工程。
        case probation = "试用期考核"

        public var id: String { rawValue }

        public var extraInstruction: String {
            switch self {
            case .meeting: return "这是会议记录，重点关注议题、结论和分工。"
            case .brainstorm: return "这是头脑风暴记录，重点关注想法、可行方案和待探索方向，不要强行归类为决议。"
            case .interview: return "这是访谈记录，重点关注受访者的观点、痛点和诉求，避免臆测。"
            case .layoff: return "这是一次裁员/终止劳动关系沟通的记录，重点关注解除方式、补偿方案、程序是否到位、以及双方各自的表述。不要评价对错，只梳理事实。"
            case .performance: return "这是一次绩效反馈/考核面谈的记录，重点关注考核结论的依据、程序是否合规、以及双方各自的表述。不要评价对错，只梳理事实。"
            case .probation: return "这是一次试用期考核/转正沟通的记录，重点关注录用条件是否事先明示、是否有「被证明不符合」的具体依据、试用期时长与工资是否合规、以及离职的发起方和名义（单位解除还是员工自行辞职）。不要评价对错，只梳理事实。"
            }
        }

        /// 要素抽取时，各类要素在这个场景下具体指什么。
        ///
        /// 要素**大类**是通用的（决定/承诺/条件/理由/诉求/异议/安排），
        /// 但同一个大类在不同场景下指的是不同东西 —— 会议里的「决定」是议程结论，
        /// 裁员里的「决定」是解除方式。所以这一层必须按场景给。
        public var factKindGuide: String {
            switch self {
            case .meeting:
                return """
                - decision 决定/结论：会议最终定了什么
                - commitment 承诺：谁答应做什么
                - condition 条件/方案/金额：涉及的条件、预算、报价、时限
                - reason 理由：为什么这么定、依据是什么
                - demand 诉求：与会者提出的要求或主张
                - objection 异议/争议：没谈拢或被质疑的点
                - arrangement 安排/程序/方式：时间、分工、流程、交付方式
                """
            case .brainstorm:
                return """
                - decision 决定/结论：明确拍板的事（没有就少抽，不要把想法当决定）
                - commitment 承诺：谁认领了什么
                - condition 条件/方案/金额：想法的前提、投入、收益设想
                - reason 理由：想法的出发点
                - demand 诉求：提出的诉求
                - objection 异议/争议：被质疑的点
                - arrangement 安排/程序/方式：接下来怎么验证、分几批做
                """
            case .interview:
                return """
                - decision 决定/结论：受访者明确表达的态度或选择
                - commitment 承诺：受访者承诺或被承诺的事
                - condition 条件/方案/金额：提到的条件、预算、时间要求
                - reason 理由：观点背后的原因
                - demand 诉求：受访者的诉求
                - objection 异议/争议：访谈中被追问或回避的点
                - arrangement 安排/程序/方式：后续动作
                """
            case .layoff:
                return """
                - decision 决定/结论：解除方式、离职日期这类已定的事项
                - commitment 承诺：口头承诺（补偿什么时候发、会不会写推荐、年后补发等）
                - condition 条件/方案/金额：补偿方案（N / N+1 / 2N、具体金额、支付日期）
                - reason 理由：给出的解除理由
                - demand 诉求：员工当面提出的诉求与异议
                - objection 异议/争议：双方没谈拢的点
                - arrangement 安排/程序/方式：通知方式、交接安排、社保处理
                """
            case .performance:
                return """
                - decision 决定/结论：本次考核结论、等级、后续处理决定（改进计划/调岗/培训/解除意向）
                - commitment 承诺：承诺改进的措施、复核时间点、提供的资源与支持
                - condition 条件/方案/金额：考核周期、目标值、改进期长度、培训或调岗方案
                - reason 理由：给出考核结论所依据的事实（数据、事件、行为）
                - demand 诉求：员工当面提出的诉求（申诉、澄清事实、说明资源不足等）
                - objection 异议/争议：员工对考核结论的异议、双方没谈拢的点
                - arrangement 安排/程序/方式：改进计划的执行与复核安排、书面材料是否出具
                """
            case .probation:
                return """
                - decision 决定/结论：转正/不转正/延长试用期的结论和宣布日期
                - commitment 承诺：口头承诺（补评估机会、内推、转正时间、补偿等）
                - condition 条件/方案/金额：录用条件是什么、试用期长短、试用期工资数额与打折口径、最后工作日
                - reason 理由：给出的「不符合录用条件/不合适」的具体依据（哪条标准、哪次考核、哪些事实）
                - demand 诉求：员工当面提出的诉求（要求出示录用条件、要求书面结论、协商补偿等）
                - objection 异议/争议：员工对考核结论或程序提出的质疑、双方没谈拢的点
                - arrangement 安排/程序/方式：是否书面通知、是否要求自行写辞职、社保公积金处理、交接安排
                """
            }
        }

        /// 这个场景对应的规则包 id。`nil` = 没有规则包，只出要素不出复盘报告。
        public var rulePackID: String? {
            switch self {
            case .layoff: return "layoff"
            case .performance: return "performance"
            case .probation: return "probation"
            default: return nil
            }
        }

        /// 是否支持生成复盘报告（需要规则包）。
        public var supportsReview: Bool { rulePackID != nil }
    }
}
