import Foundation

/// 一条**可核验**的检查项。
///
/// 设计原则来自 §24.4 的调研结论：不能只写「依据劳动合同法第 47 条」，
/// 要写成「第 47 条 · 出处机关 · 核验日期 · 原文摘录」——
/// 让每条结论都能被第三方独立核对。
///
/// 另一个硬约束：**风险等级由规则决定，模型不能改**（见 `ReviewBuilder`）。
/// 这样模型只做「把事实映射到检查项 + 对齐原话」，不做法律判断。
public struct RuleCheck: Codable, Hashable, Identifiable {
    public enum Risk: String, Codable, CaseIterable, Hashable {
        case high
        case medium
        case low
        case info

        public var displayName: String {
            switch self {
            case .high: return "高"
            case .medium: return "中"
            case .low: return "低"
            case .info: return "提示"
            }
        }

        /// 界面配色用的序号（0 最严重）。
        public var severityIndex: Int {
            switch self {
            case .high: return 0
            case .medium: return 1
            case .low: return 2
            case .info: return 3
            }
        }
    }

    public var id: String
    /// 短标题，如「经济补偿计算」。
    public var title: String
    /// 法律依据（法名 + 条号）。
    public var article: String
    /// 标准：条文要义，**照抄或忠实转述**，不能夹带规则之外的判断。
    public var standard: String
    /// 触发条件：什么样的事实出现时，这条才相关。
    public var trigger: String
    /// 风险等级（规则预设，模型不可更改）。
    public var risk: Risk
    /// 公司视角要回答的问题。
    public var companyQuestion: String
    /// 员工视角要回答的问题。
    public var employeeQuestion: String
    /// 出处机关。
    public var source: String
    /// 原文链接。
    public var sourceURL: String
    /// 核验日期（YYYY-MM-DD）—— 规则库必须能说明「这条什么时候核过」。
    public var reviewedAt: String

    public init(id: String,
                title: String,
                article: String,
                standard: String,
                trigger: String,
                risk: Risk,
                companyQuestion: String,
                employeeQuestion: String,
                source: String,
                sourceURL: String,
                reviewedAt: String) {
        self.id = id
        self.title = title
        self.article = article
        self.standard = standard
        self.trigger = trigger
        self.risk = risk
        self.companyQuestion = companyQuestion
        self.employeeQuestion = employeeQuestion
        self.source = source
        self.sourceURL = sourceURL
        self.reviewedAt = reviewedAt
    }
}

/// 一份**规则包**：某个场景下的一组检查项。
///
/// 架构上「引擎通用、规则包垂直」：
/// 要素抽取、规则校验、双视角推导、可溯源 —— 这些是引擎；
/// 而「裁员对话该查哪几条」是规则包，可以一份份往上加。
public struct RulePack: Codable, Hashable {
    public var id: String
    public var name: String
    public var summary: String
    /// 免责声明 —— 每次展示报告都要带着。
    public var disclaimer: String
    public var rules: [RuleCheck]

    public init(id: String,
                name: String,
                summary: String,
                disclaimer: String,
                rules: [RuleCheck]) {
        self.id = id
        self.name = name
        self.summary = summary
        self.disclaimer = disclaimer
        self.rules = rules
    }
}

/// 规则包目录。
public enum RulePackLibrary {

    /// 查某个场景对应的规则包。没有规则包的场景只出要素、不出复盘报告。
    public static func pack(for scene: Config.Scene) -> RulePack? {
        switch scene {
        case .layoff: return RulePackLibrary.layoff
        case .performance: return RulePackLibrary.performance
        case .probation: return RulePackLibrary.probation
        default: return nil
        }
    }

    /// 按 id 查规则包（复盘报告里只存 id，避免把整份规则库塞进每场会议的存储）。
    public static func pack(id: String) -> RulePack? {
        all.first { $0.id == id }
    }

    public static let all: [RulePack] = [RulePackLibrary.layoff, RulePackLibrary.performance, RulePackLibrary.probation]

    // MARK: - 裁员沟通

    /// 裁员 / 终止劳动关系沟通的检查项。
    ///
    /// 三部法的来源都在 2026-11-17 逐条核对过，条文原文照抄官方页面。
    public static let layoff = RulePack(
        id: "layoff",
        name: "裁员沟通",
        summary: "对照《劳动合同法》《社会保险法》《劳动争议调解仲裁法》，核对解除方式、补偿基数、法定程序和证据留存。",
        disclaimer: "本报告是对转写内容与法律标准的逐条对照，用于梳理事实与风险，不构成法律意见。具体案件请咨询执业律师。",
        rules: [
            RuleCheck(
                id: "r-01",
                title: "解除方式与法定情形",
                article: "《劳动合同法》第36条、第39条、第40条",
                standard: "用人单位与劳动者协商一致，可以解除劳动合同（第36条）。劳动者有第39条列明情形的，用人单位可以解除劳动合同。符合第40条情形的，用人单位提前三十日以书面形式通知劳动者本人或者额外支付劳动者一个月工资后，可以解除劳动合同。",
                trigger: "出现了解除、辞退或离职安排，但转写里没有说明依据的是哪一种法定情形",
                risk: .high,
                companyQuestion: "本次解除采用的是哪一种法定情形？支撑该情形的事实理由，在这次沟通里讲清楚了吗？",
                employeeQuestion: "解除的理由和依据有没有讲清楚？对方援引的是哪一条，你是否当场要求过说明？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-02",
                title: "协商解除与「自愿离职」的区分",
                article: "《劳动合同法》第36条、第46条第（二）项",
                standard: "用人单位与劳动者协商一致，可以解除劳动合同（第36条）。用人单位依照本法第三十六条规定向劳动者提出解除劳动合同并与劳动者协商一致解除劳动合同的，应当向劳动者支付经济补偿（第46条第（二）项）。",
                trigger: "转写里出现「自愿离职」「自己提出要走」「不干了」这类表述，或者双方口头商定了离职安排但没有书面协议",
                risk: .high,
                companyQuestion: "离职性质在文件上写的是协商解除还是劳动者个人辞职？两种写法对应的补偿和程序完全不同。",
                employeeQuestion: "有没有让你签过写着「个人原因辞职」「自愿离职」的文件？签字前对方有没有说明这跟协商解除的区别？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-03",
                title: "经济补偿计算基数与年限",
                article: "《劳动合同法》第47条",
                standard: "经济补偿按劳动者在本单位工作的年限，每满一年支付一个月工资的标准向劳动者支付。六个月以上不满一年的，按一年计算；不满六个月的，向劳动者支付半个月工资的经济补偿。劳动者月工资高于用人单位所在直辖市、设区的市级人民政府公布的本地区上年度职工月平均工资三倍的，向其支付经济补偿的标准按职工月平均工资三倍的数额支付，向其支付经济补偿的年限最高不超过十二年。本条所称月工资是指劳动者在劳动合同解除或者终止前十二个月的平均工资。",
                trigger: "转写里提到了补偿金额、N、N+1、2N 或工作年限",
                risk: .high,
                companyQuestion: "补偿基数用的是解除前十二个月的平均工资，还是某个别的口径？年限有没有按「满一年／不满六个月付半月」的规则算过？",
                employeeQuestion: "对方给的基数是税前月工资还是税后？年限是按整年算还是按你实际入职日期算的？有没有把你入职前的经历也算进去？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-04",
                title: "提前三十日通知或代通知金",
                article: "《劳动合同法》第40条",
                standard: "有下列情形之一的，用人单位提前三十日以书面形式通知劳动者本人或者额外支付劳动者一个月工资后，可以解除劳动合同：（一）劳动者患病或者非因工负伤，在规定的医疗期满后不能从事原工作，也不能从事由用人单位另行安排的工作的；（二）劳动者不能胜任工作，经过培训或者调整工作岗位，仍不能胜任工作的；（三）劳动合同订立时所依据的客观情况发生重大变化，致使劳动合同无法履行，经用人单位与劳动者协商，未能就变更劳动合同内容达成协议的。",
                trigger: "属于第40条情形（不能胜任工作、客观情况重大变化、医疗期满等），但转写里没有提到提前三十日书面通知，也没有提到额外支付一个月工资",
                risk: .high,
                companyQuestion: "有没有提前三十日书面通知，或者额外支付一个月工资代替通知期？这笔有没有入账？",
                employeeQuestion: "从通知到最后的日期，中间隔了多少天？对方有没有给过书面通知，或者提过用一个月工资替代？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-05",
                title: "违法解除的赔偿金（2N）",
                article: "《劳动合同法》第48条、第87条",
                standard: "用人单位违反本法规定解除或者终止劳动合同，劳动者要求继续履行劳动合同的，用人单位应当继续履行；劳动者不要求继续履行劳动合同或者劳动合同已经不能继续履行的，用人单位应当依照本法第八十七条规定支付赔偿金（第48条）。用人单位违反本法规定解除或者终止劳动合同的，应当依照本法第四十七条规定的经济补偿标准的二倍向劳动者支付赔偿金（第87条）。",
                trigger: "解除方式可能不符合第39条、第40条要件，或者缺少第40条要求的法定程序，同时公司一方仍按普通解除处理",
                risk: .high,
                companyQuestion: "如果这次解除被认定不符合法定情形，你方要承担的是经济补偿标准的二倍赔偿金，这笔风险是否评估过？",
                employeeQuestion: "如果后续协商不成、进入仲裁，除了经济补偿，是否存在主张二倍赔偿金的可能？哪些事实对你有利？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-06",
                title: "单方解除的工会通知程序",
                article: "《劳动合同法》第43条",
                standard: "用人单位单方解除劳动合同，应当事先将理由通知工会。用人单位违反法律、行政法规规定或者劳动合同约定的，工会有权要求用人单位纠正。用人单位应当研究工会的意见，并将处理结果书面通知工会。",
                trigger: "解除是用人单位单方决定，且转写里没有提到通知工会",
                risk: .medium,
                companyQuestion: "单方解除前有没有通知工会？有没有把处理结果书面回给工会？",
                employeeQuestion: "有没有通知工会？公司是否在履行这项程序？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-07",
                title: "书面通知与送达留存",
                article: "《劳动合同法》第40条、第50条第3款",
                standard: "用人单位提前三十日以书面形式通知劳动者本人……可以解除劳动合同（第40条）。用人单位对已经解除或者终止的劳动合同的文本，至少保存二年备查（第50条第3款）。",
                trigger: "通知方式是口头、电话、当面宣布或会议宣布，转写里没有出现书面送达",
                risk: .medium,
                companyQuestion: "解除通知有没有书面送达本人？合同文本和通知材料有没有留档？留了多久？",
                employeeQuestion: "你是通过什么方式得知这次安排的？有没有收到过任何书面文件？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-08",
                title: "经济性裁员的法定程序",
                article: "《劳动合同法》第41条",
                standard: "有下列情形之一，需要裁减人员二十人以上或者裁减不足二十人但占企业职工总数百分之十以上的，用人单位提前三十日向工会或者全体职工说明情况，听取工会或者职工的意见后，裁减人员方案经向劳动行政部门报告，可以裁减人员。",
                trigger: "涉及批量裁员（人数达到二十人以上，或不足二十人但占职工总数百分之十以上）",
                risk: .high,
                companyQuestion: "是否达到法定人数门槛？有没有提前三十日说明情况、听取意见并向劳动行政部门报告？",
                employeeQuestion: "这次裁员的人数规模是否达到法定门槛？公司有没有履行听取意见和报告的义务？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-09",
                title: "离职证明与档案社保转移",
                article: "《劳动合同法》第50条",
                standard: "用人单位应当在解除或者终止劳动合同时出具解除或者终止劳动合同的证明，并在十五日内为劳动者办理档案和社会保险关系转移手续。劳动者应当按照双方约定，办理工作交接。",
                trigger: "转写里涉及离职证明、工作交接、档案或社保转移",
                risk: .medium,
                companyQuestion: "离职证明什么时候出具？档案和社保关系转移有没有在十五日内办？",
                employeeQuestion: "离职证明有没有拿到？上面写的离职原因是什么？社保和公积金什么时候停缴？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-10",
                title: "经济补偿的支付时点",
                article: "《劳动合同法》第50条第2款",
                standard: "用人单位依照本法有关规定应当向劳动者支付经济补偿的，在办结工作交接时支付。",
                trigger: "转写里提到了工作交接、补偿支付时间或「离职后再发」这类安排",
                risk: .medium,
                companyQuestion: "补偿在哪个环节支付？工作交接的清单是什么？有没有约定分期？",
                employeeQuestion: "补偿是什么时候付、一次性还是分期？有没有以「完成交接」为前置条件？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-11",
                title: "社会保险缴纳与停缴",
                article: "《社会保险法》第58条、第60条",
                standard: "用人单位应当自用工之日起三十日内为其职工向社会保险经办机构申请办理社会保险登记。未办理社会保险登记的，由社会保险经办机构核定其应当缴纳的社会保险费（第58条）。用人单位应当自行申报、按时足额缴纳社会保险费，非因不可抗力等法定事由不得缓缴、减免（第60条）。",
                trigger: "转写里提到了社保、公积金、断缴、折现或者「社保自己交」这类安排",
                risk: .high,
                companyQuestion: "离职当月的社保由谁申报缴纳？有没有把应缴部分折算成钱让员工自己交？",
                employeeQuestion: "离职当月和之后社保是怎么衔接的？有没有让你自己补缴或者折现？折现部分怎么算的？",
                source: "中国人大网（全国人民代表大会）",
                sourceURL: "http://www.npc.gov.cn/npc/c2/c30834/201905/t20190521_296659.html",
                reviewedAt: "2026-11-17"),

            RuleCheck(
                id: "r-12",
                title: "举证责任与证据留存",
                article: "《劳动争议调解仲裁法》第6条",
                standard: "发生劳动争议，当事人对自己提出的主张，有责任提供证据。与争议事项有关的证据属于用人单位掌握管理的，用人单位应当提供；用人单位不提供的，应当承担不利后果。",
                trigger: "转写里存在双方说法不一致的事实（单方主张），或者涉及考勤、工资、社保等由用人单位掌握的材料",
                risk: .info,
                companyQuestion: "考勤、工资支付记录、社保缴纳记录这些由公司掌握的材料，是否齐备且能被调取？",
                employeeQuestion: "哪些事实在这次沟通里只有一方说过？公司掌握的那些记录（考勤、工资、社保）你手里有没有副本？",
                source: "中国人大网（全国人民代表大会常务委员会）",
                sourceURL: "http://npc.gov.cn/c2986/c4488/201905/t20190523_48437.html",
                reviewedAt: "2026-11-18"),
        ])

    // MARK: - 绩效谈话

    /// 绩效考核面谈 / 绩效反馈沟通的检查项。
    ///
    /// **这个包存在的意义**：验证「引擎通用、规则包垂直」。
    /// 要素抽取、规则校验、双视角推导、引文验真、时间点校正 ——
    /// 这些引擎代码**一行都没有改**，只挂上这份包，就多出一个可用的场景。
    ///
    /// 条文来源都在 2026-11-18 逐条从官方页面核对过：
    /// - 《劳动合同法》→ 广州市人力资源和社会保障局
    /// - 《劳动争议调解仲裁法》→ 中国人大网
    public static let performance = RulePack(
        id: "performance",
        name: "绩效谈话",
        summary: "对照《劳动合同法》《劳动争议调解仲裁法》，核对考核制度程序、考核结论依据、不能胜任的法定处理路径和举证责任。",
        disclaimer: "本报告是对转写内容与法律标准的逐条对照，用于梳理事实与风险，不构成法律意见。具体案件请咨询执业律师。",
        rules: [
            RuleCheck(
                id: "p-01",
                title: "考核制度的民主程序与公示",
                article: "《劳动合同法》第4条",
                standard: "用人单位在制定、修改或者决定有关劳动报酬、工作时间、休息休假、劳动安全卫生、保险福利、职工培训、劳动纪律以及劳动定额管理等直接涉及劳动者切身利益的规章制度或者重大事项时，应当经职工代表大会或者全体职工讨论，提出方案和意见，与工会或者职工代表平等协商确定。用人单位应当将直接涉及劳动者切身利益的规章制度和重大事项决定公示，或者告知劳动者。",
                trigger: "转写里出现了考核结果、绩效等级、扣减绩效工资等依据某套考核制度作出的处理，但没提到这套制度本身是否经讨论、协商、公示或告知",
                risk: .high,
                companyQuestion: "本次考核依据的规章制度，经过职工代表大会或者全体职工讨论了吗？与工会或者职工代表平等协商确定了吗？公示或者告知过劳动者吗？",
                employeeQuestion: "你知不知道这次考核依据的是哪一份制度？什么时候公示或者告知过？有没有征求过职工代表的意见？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-02",
                title: "考核结论的事实依据",
                article: "《劳动合同法》第4条、《劳动争议调解仲裁法》第6条",
                standard: "用人单位应当依法建立和完善劳动规章制度，保障劳动者享有劳动权利、履行劳动义务（第4条）。发生劳动争议，当事人对自己提出的主张，有责任提供证据。与争议事项有关的证据属于用人单位掌握管理的，用人单位应当提供；用人单位不提供的，应当承担不利后果（调解仲裁法第6条）。",
                trigger: "转写里出现了考核结论（等级不合格、绩效扣减、末位等），但没有说明依据的是哪些具体事实、数据或事件",
                risk: .high,
                companyQuestion: "这个考核结论背后具体是哪几件事、哪些数据？这些记录在公司手里齐不齐？",
                employeeQuestion: "对方说的是哪些具体事实？这些事实在公司系统里能不能调出来核对？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-03",
                title: "考核结论的书面送达与申辩",
                article: "《劳动合同法》第4条第2款",
                standard: "用人单位应当将直接涉及劳动者切身利益的规章制度和重大事项决定公示，或者告知劳动者。",
                trigger: "考核结论只是口头宣布，转写里没有出现任何书面材料、也没有给员工陈述或申辩的机会",
                risk: .medium,
                companyQuestion: "考核结论有没有书面送达员工本人？有没有给过员工说明和申辩的机会？材料有没有留档？",
                employeeQuestion: "你有没有拿到过书面的考核结果？当场有没有让你说明情况或者申辩？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-04",
                title: "「考核不合格」与「不能胜任工作」的区分",
                article: "《劳动合同法》第40条第（二）项",
                standard: "劳动者不能胜任工作，经过培训或者调整工作岗位，仍不能胜任工作的，用人单位提前三十日以书面形式通知劳动者本人或者额外支付劳动者一个月工资后，可以解除劳动合同（第40条第（二）项）。",
                trigger: "转写里把「考核不合格」「绩效不达标」直接等同于「不能胜任工作」，或者反过来用考核结论直接推导解除",
                risk: .high,
                companyQuestion: "你方说的「不能胜任」，对应的是岗位本身的要求，还是一次考核的结论？这两者是不是被当成一回事了？",
                employeeQuestion: "对方有没有说这是「考核没通过」，还是说「不能胜任工作」？这两个说法在法律上不是一回事，你当场分清了吗？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-05",
                title: "不能胜任后的培训或调岗",
                article: "《劳动合同法》第40条第（二）项",
                standard: "劳动者不能胜任工作，经过培训或者调整工作岗位，仍不能胜任工作的……可以解除劳动合同（第40条第（二）项）。",
                trigger: "出现了「不能胜任」的处理安排，但转写里没有提到培训，也没有提到调整工作岗位",
                risk: .high,
                companyQuestion: "认定不能胜任之后，安排了培训还是调岗？有没有留下培训或调岗的记录？改进期多长？",
                employeeQuestion: "有没有人跟你说过这次要培训或者换个岗位？有没有书面通知改进期有多长、怎么复核？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-06",
                title: "调岗与劳动合同变更需协商一致",
                article: "《劳动合同法》第35条",
                standard: "用人单位与劳动者协商一致，可以变更劳动合同约定的内容。变更劳动合同，应当采用书面形式。变更后的劳动合同文本由用人单位和劳动者各执一份。",
                trigger: "转写里提到调岗、换岗、改职责、变动薪酬或工作地点，但没有协商一致和书面形式",
                risk: .medium,
                companyQuestion: "调岗有没有协商一致？变更后的劳动合同有没有书面形式、双方各执一份？",
                employeeQuestion: "岗位变动是口头通知还是书面变更？劳动合同文本有没有重新签？原岗位的约定去哪了？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-07",
                title: "不得以考核结论直接解除",
                article: "《劳动合同法》第39条、第40条",
                standard: "劳动者有下列情形之一的，用人单位可以解除劳动合同：（一）在试用期间被证明不符合录用条件的；（二）严重违反用人单位的规章制度的；……（第39条）。有下列情形之一的，用人单位提前三十日以书面形式通知劳动者本人或者额外支付劳动者一个月工资后，可以解除劳动合同：（二）劳动者不能胜任工作，经过培训或者调整工作岗位，仍不能胜任工作的……（第40条）。",
                trigger: "转写里出现了以考核结论为由解除、辞退、不续约的表述，但既没有第39条的情节，也没有第40条要求的培训或调岗环节",
                risk: .high,
                companyQuestion: "如果这次以考核结论解除，第39条和第40条的哪一项被满足了？前一步程序走完了吗？",
                employeeQuestion: "对方是以「严重违纪」还是「不能胜任」为由？这两种理由需要的程序完全不同，你听到的是哪一种？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-08",
                title: "严重违纪的适用条件",
                article: "《劳动合同法》第39条第（二）项",
                standard: "劳动者有下列情形之一的，用人单位可以解除劳动合同：……（二）严重违反用人单位的规章制度的……（第39条）。",
                trigger: "转写里提到「违纪」「违反规定」并据此作出处理，但没说清是哪一条具体规定、违纪事实是什么、情节是否达到「严重」",
                risk: .medium,
                companyQuestion: "指的是规章制度里的哪一条？对应的具体行为是什么？凭什么算「严重」？",
                employeeQuestion: "对方说的是哪一条规定？你做的哪件事被认定为违反？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-09",
                title: "试用期内的解除限制",
                article: "《劳动合同法》第21条、第39条第（一）项",
                standard: "在试用期中，除劳动者有本法第三十九条和第四十条第一项、第二项规定的情形外，用人单位不得解除劳动合同。用人单位在试用期解除劳动合同的，应当向劳动者说明理由（第21条）。在试用期间被证明不符合录用条件的，用人单位可以解除劳动合同（第39条第（一）项）。",
                trigger: "员工处于试用期，且转写里出现了辞退、不续约、按不合格处理的表述",
                risk: .high,
                companyQuestion: "解除时有没有向劳动者说明理由？录用条件有没有事先告知过并且有考核记录？",
                employeeQuestion: "对方有没有告诉你解除的理由？你的录用条件是什么时候、以什么形式告知的？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-10",
                title: "单方解除的工会通知程序",
                article: "《劳动合同法》第43条",
                standard: "用人单位单方解除劳动合同，应当事先将理由通知工会。用人单位违反法律、行政法规规定或者劳动合同约定的，工会有权要求用人单位纠正。用人单位应当研究工会的意见，并将处理结果书面通知工会。",
                trigger: "解除是用人单位单方决定，且转写里没有提到通知工会",
                risk: .medium,
                companyQuestion: "单方解除前有没有通知工会？有没有把处理结果书面回给工会？",
                employeeQuestion: "有没有通知工会？公司是否在履行这项程序？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-11",
                title: "书面通知与材料留存",
                article: "《劳动合同法》第40条、第50条第3款",
                standard: "用人单位提前三十日以书面形式通知劳动者本人或者额外支付劳动者一个月工资后，可以解除劳动合同（第40条）。用人单位对已经解除或者终止的劳动合同的文本，至少保存二年备查（第50条第3款）。",
                trigger: "通知方式是口头、电话、当面宣布或会议宣布，转写里没有出现书面送达",
                risk: .medium,
                companyQuestion: "解除通知有没有书面送达本人？合同文本和通知材料有没有留档？留了多久？",
                employeeQuestion: "你是通过什么方式得知这次安排的？有没有收到过任何书面文件？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-11-18"),

            RuleCheck(
                id: "p-12",
                title: "举证责任与证据留存",
                article: "《劳动争议调解仲裁法》第6条",
                standard: "发生劳动争议，当事人对自己提出的主张，有责任提供证据。与争议事项有关的证据属于用人单位掌握管理的，用人单位应当提供；用人单位不提供的，应当承担不利后果。",
                trigger: "转写里存在双方说法不一致的事实（单方主张），或者涉及考勤、工资、社保等由用人单位掌握的材料",
                risk: .info,
                companyQuestion: "考核记录、过程材料、改进期跟踪这些由公司掌握的材料，是否齐备且能被调取？",
                employeeQuestion: "哪些事实在这次沟通里只有一方说过？公司掌握的那些记录你手里有没有副本？",
                source: "中国人大网（全国人民代表大会常务委员会）",
                sourceURL: "http://npc.gov.cn/c2986/c4488/201905/t20190523_48437.html",
                reviewedAt: "2026-11-18"),
        ])

    // MARK: - 试用期考核

    /// 试用期考核 / 试用期不通过沟通的检查项。
    ///
    /// 第三个劳动法垂类包。全部条文于 2026-12-07 从官方页面逐字核对
    /// （《劳动合同法》→ 广州市人力资源和社会保障局页，
    /// 与前两个包同源同 URL；《社会保险法》→ 中国人大网）。
    ///
    /// 这个包的主战场是**员工侧**：试用期解除是劳动争议里公司最容易
    /// 「程序上看着对、证据上空空的」情形——所以一半以上的检查项
    /// 都围绕「录用条件有没有明示」「不符合有没有被证明」两件事。
    public static let probation = RulePack(
        id: "probation",
        name: "试用期考核",
        summary: "对照《劳动合同法》《社会保险法》《劳动争议调解仲裁法》，核对试用期本身的合法性、录用条件的明示与证明、解除理由与程序，以及离职的发起方与名义。",
        disclaimer: "本报告是对转写内容与法律标准的逐条对照，用于梳理事实与风险，不构成法律意见。具体案件请咨询执业律师。",
        rules: [
            RuleCheck(
                id: "t-01",
                title: "试用期时长上限",
                article: "《劳动合同法》第19条第1款",
                standard: "劳动合同期限三个月以上不满一年的，试用期不得超过一个月；劳动合同期限一年以上不满三年的，试用期不得超过二个月；三年以上固定期限和无固定期限的劳动合同，试用期不得超过六个月。",
                trigger: "转写里提到了劳动合同期限和试用期时长，两者对照可能超过法定上限",
                risk: .high,
                companyQuestion: "这次约定的合同期限是多长？对应的法定试用期上限是几个月？实际约定的试用期是多少？",
                employeeQuestion: "你的合同签了几年？试用期约定了几个月？这两个数字对照过法定上限吗？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-02",
                title: "只能约定一次试用期（延长需警惕）",
                article: "《劳动合同法》第19条第2款",
                standard: "同一用人单位与同一劳动者只能约定一次试用期。",
                trigger: "转写里出现「延长试用期」「再考察一个月」「转岗后重新试」「离职返聘再设试用期」这类表述",
                risk: .high,
                companyQuestion: "约定的试用期已经用过一次了吗？「延长试用期」在法律上不是续期，而是第二次约定。",
                employeeQuestion: "这次说的「延长」，跟你入职时约定的试用期加起来是多久？对方有没有解释延长的依据？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-03",
                title: "仅约定试用期 / 短合同不得约定试用期",
                article: "《劳动合同法》第19条第3款、第4款",
                standard: "以完成一定工作任务为期限的劳动合同或者劳动合同期限不满三个月的，不得约定试用期。试用期包含在劳动合同期限内。劳动合同仅约定试用期的，试用期不成立，该期限为劳动合同期限。",
                trigger: "转写里提到「先签个试用期合同」「试用期满再签正式合同」，或者合同期限本身很短",
                risk: .medium,
                companyQuestion: "签的是包含试用期的劳动合同，还是单独的试用期协议？后者的「试用期」在法律上不成立。",
                employeeQuestion: "你手里签的是几年合同？有没有出现过「先签试用期、合格再签正式合同」的说法？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-04",
                title: "试用期工资下限",
                article: "《劳动合同法》第20条",
                standard: "劳动者在试用期的工资不得低于本单位相同岗位最低档工资或者劳动合同约定工资的百分之八十，并不得低于用人单位所在地的最低工资标准。",
                trigger: "转写里提到试用期工资数额、打折比例，或谈及转正后的工资变化",
                risk: .medium,
                companyQuestion: "试用期工资是按约定工资的几折发的？低于八成或低于当地最低工资了吗？",
                employeeQuestion: "合同里写的月工资是多少？试用期实际发多少？折扣超过两折了吗？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-05",
                title: "录用条件是否事先明示",
                article: "《劳动合同法》第39条第（一）项、第8条第1款",
                standard: "劳动者在试用期间被证明不符合录用条件的，用人单位可以解除劳动合同（第39条第（一）项）。用人单位招用劳动者时，应当如实告知劳动者工作内容、工作条件、工作地点、职业危害、安全生产状况、劳动报酬，以及劳动者要求了解的其他情况（第8条第1款）。",
                trigger: "公司以「不符合录用条件」为由处理，但转写里没有说明录用条件具体是什么、何时告知、有无签收",
                risk: .high,
                companyQuestion: "你们援引的「录用条件」是哪一份文件？入职时有没有书面告知并留签收？没有明示过的条件不能作为不通过的依据。",
                employeeQuestion: "入职时有没有人给过你书面的录用条件或岗位考核标准？你签收到过吗？这次说的「不符合」对照的是哪一条？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-06",
                title: "「被证明」不符合的证据充分性",
                article: "《劳动合同法》第39条第（一）项、《劳动争议调解仲裁法》第6条",
                standard: "法条要求的是「被证明」不符合录用条件（第39条第（一）项）——举证责任在用人单位。与争议事项有关的证据属于用人单位掌握管理的，用人单位应当提供；用人单位不提供的，应当承担不利后果（调解仲裁法第6条）。",
                trigger: "公司主张不符合录用条件，但转写里只有主观评价（态度、感觉、融入），没有考核记录、数据或具体事件支撑",
                risk: .high,
                companyQuestion: "考核表在哪？量化数据在哪？如果只有「感觉不合适」，这份解除在仲裁里立得住吗？",
                employeeQuestion: "对方举出的具体事实是哪几件？哪件有书面或系统记录？有没有让你确认过考核结果？",
                source: "中国人大网（全国人民代表大会常务委员会）",
                sourceURL: "http://npc.gov.cn/c2986/c4488/201905/t20190523_48437.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-07",
                title: "试用期解除的法定情形限制",
                article: "《劳动合同法》第21条第1款",
                standard: "在试用期中，除劳动者有本法第三十九条和第四十条第一项、第二项规定的情形外，用人单位不得解除劳动合同。",
                trigger: "试用期内被要求离职，但给出的理由不属于第39条或第40条第一、二项（如「团队气场不合」「业务调整」「名额有限」）",
                risk: .high,
                companyQuestion: "这次解除对应39条或40条的哪一项？说不出项，试用期解除就没有法律依据。",
                employeeQuestion: "对方给的理由是什么？这个理由能对应到法定情形吗，还是只是「不合适」？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-08",
                title: "试用期解除必须说明理由",
                article: "《劳动合同法》第21条第2款",
                standard: "用人单位在试用期解除劳动合同的，应当向劳动者说明理由。",
                trigger: "试用期解除只是口头宣布结果，转写里没有具体的理由说明",
                risk: .medium,
                companyQuestion: "解除理由有没有向本人说明？是书面的还是口头的？说明的具体内容是什么？",
                employeeQuestion: "当场有没有人把理由讲清楚？只说了结果还是连依据一起说了？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-09",
                title: "单方解除的工会通知程序",
                article: "《劳动合同法》第43条",
                standard: "用人单位单方解除劳动合同，应当事先将理由通知工会。用人单位违反法律、行政法规规定或者劳动合同约定的，工会有权要求用人单位纠正。用人单位应当研究工会的意见，并将处理结果书面通知工会。",
                trigger: "解除是用人单位单方决定，且转写里没有提到通知工会",
                risk: .medium,
                companyQuestion: "试用期单方解除同样属于单方解除，通知工会了吗？",
                employeeQuestion: "这次解除是单位单方说的，还是跟你协商的？有没有提过工会程序？",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-10",
                title: "试用期社保缴纳",
                article: "《社会保险法》第58条",
                standard: "用人单位应当自用工之日起三十日内为其职工向社会保险经办机构申请办理社会保险登记。未办理社会保险登记的，由社会保险经办机构核定其应当缴纳的社会保险费。",
                trigger: "转写里出现「转正之后才交社保」「试用期没有社保」「社保折现」这类安排",
                risk: .high,
                companyQuestion: "入职当月到谈话这天，社保是足额缴纳的吗？「转正才缴」的说法与法定义务冲突。",
                employeeQuestion: "试用期这几个月的社保交了没有？查过缴纳记录吗？有没有被要求签过放弃社保的文件？",
                source: "中国人大网（全国人民代表大会）",
                sourceURL: "http://www.npc.gov.cn/npc/c2/c30834/201905/t20190521_296659.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-11",
                title: "违法约定试用期的赔偿金",
                article: "《劳动合同法》第83条",
                standard: "用人单位违反本法规定与劳动者约定试用期的，由劳动行政部门责令改正；违法约定的试用期已经履行的，由用人单位以劳动者试用期满月工资为标准，按已经履行的超过法定试用期的期间向劳动者支付赔偿金。",
                trigger: "存在超时限约定或第二次约定试用期（对照 t-01、t-02），且已经实际按违法试用期履行",
                risk: .medium,
                companyQuestion: "如果试用期约定被认定违法，超过法定期限的部分要按转正工资标准支付赔偿金，这个敞口算过吗？",
                employeeQuestion: "你的试用期超法定时限的那几个月，可以按第83条主张赔偿金——先对照 t-01 把期限算清楚。",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),

            RuleCheck(
                id: "t-12",
                title: "「自行辞职」的名义陷阱",
                article: "《劳动合同法》第37条、第46条第（二）项",
                standard: "劳动者在试用期内提前三日通知用人单位，可以解除劳动合同（第37条）。用人单位依照本法第三十六条规定向劳动者提出解除劳动合同并与劳动者协商一致解除劳动合同的，应当向劳动者支付经济补偿（第46条第（二）项）。",
                trigger: "转写里出现「你自己写个辞职申请」「写自愿离职好看点」「走个人流程不用批」这类要求，或者把单位决定说成员工主动离开",
                risk: .high,
                companyQuestion: "解除的发起方到底是谁？如果是公司提出，让员工写「个人原因辞职」会改变文件性质，也让补偿依据消失——这个风险双方都需要知道。",
                employeeQuestion: "这场谈话是对方先提出让你走的吗？如果是，写下「个人原因辞职」这四个字，性质和补偿就全变了。",
                source: "广州市人力资源和社会保障局",
                sourceURL: "https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html",
                reviewedAt: "2026-12-07"),
        ])
}
