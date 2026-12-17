import Foundation

/// 一条**可核验**的检查项。
///
/// 硬约束（产品级，不许妥协）：
/// 1. 每条必须有 `source` + `sourceURL` + `reviewedAt` —— 缺一条就不算可核验。
/// 2. `risk` 由规则决定，**模型输出里的风险等级一律丢弃**。
/// 3. 模型给的 `ruleID` 必须在规则包里，否则整条丢弃。
public struct RuleCheck: Codable, Hashable, Identifiable, Sendable {
    public enum Risk: String, Codable, CaseIterable, Hashable, Sendable {
        case high, medium, low, info

        public var displayName: String {
            switch self {
            case .high: return "高"
            case .medium: return "中"
            case .low: return "低"
            case .info: return "提示"
            }
        }

        /// 排序序号（0 最严重）。
        public var severity: Int {
            switch self {
            case .high: return 0
            case .medium: return 1
            case .low: return 2
            case .info: return 3
            }
        }
    }

    public var id: String
    public var title: String
    /// 法律依据（法名 + 条号）。
    public var article: String
    /// 条文要义。照抄或忠实转述，不能夹带规则之外的判断。
    public var standard: String
    /// 什么事实出现时，这条才相关。
    public var trigger: String
    public var risk: Risk
    /// 公司视角要回答什么。
    public var companyQuestion: String
    /// 员工视角要回答什么。
    public var employeeQuestion: String
    /// 出处机关。
    public var source: String
    /// 原文链接。
    public var sourceURL: String
    /// 核验日期（YYYY-MM-DD）。
    public var reviewedAt: String

    public init(id: String, title: String, article: String, standard: String, trigger: String,
                risk: Risk, companyQuestion: String, employeeQuestion: String,
                source: String, sourceURL: String, reviewedAt: String) {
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

    /// 可核验性检查。缺任何一项都不算合格。
    public var isVerifiable: Bool {
        !source.isEmpty && !sourceURL.isEmpty && !reviewedAt.isEmpty
    }
}

/// 一个场景的整套检查清单。
public struct RulePack: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var disclaimer: String
    public var rules: [RuleCheck]

    public init(id: String, name: String, disclaimer: String, rules: [RuleCheck]) {
        self.id = id
        self.name = name
        self.disclaimer = disclaimer
        self.rules = rules
    }
}

/// 规则包仓库。
///
/// **规则包是数据不是代码** —— 存在 `Resources/rules/*.json`，
/// 并且**运行时优先读用户目录下的同名文件**，所以改一条法条口径不需要重新发版。
public enum RuleLibrary {
    /// 用户可写目录：放这里的规则会**覆盖**内置版本。
    public static var userRulesDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("MeetingScribe/rules", isDirectory: true)
    }

    /// 载入全部规则包。用户目录优先。
    public static func loadAll() -> [RulePack] {
        var packs: [RulePack] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // 内置副本
        let bundled = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "rules") ?? []
        for url in bundled {
            if let pack = decode(url, decoder: decoder) { packs.append(pack) }
        }
        // 用户覆盖
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: userRulesDirectory,
                                                includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" {
            guard let pack = decode(url, decoder: decoder) else { continue }
            // 同 id 覆盖
            if let i = packs.firstIndex(where: { $0.id == pack.id }) {
                packs[i] = pack
            } else {
                packs.append(pack)
            }
        }
        return packs.sorted { $0.id < $1.id }
    }

    private static func decode(_ url: URL, decoder: JSONDecoder) -> RulePack? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(RulePack.self, from: data)
    }

    public static func pack(id: String) -> RulePack? {
        loadAll().first { $0.id == id }
    }

    /// 场景对应的规则包。
    public static func pack(for scene: Scenario) -> RulePack? {
        guard let id = scene.rulePackID else { return nil }
        return pack(id: id)
    }
}
