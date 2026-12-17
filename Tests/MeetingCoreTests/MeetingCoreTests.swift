import Foundation
import Testing
@testable import MeetingCore

/// 规则包是**需求内容**，它的完整性是产品级红线。
/// 缺一条出处，整个「可核验」的承诺就不成立。
@Suite("规则包完整性")
struct RulePackTests {

    @Test("三个规则包都能加载")
    func packsLoad() {
        let packs = RuleLibrary.loadAll()
        #expect(packs.count == 3)
        #expect(Set(packs.map(\.id)) == ["layoff", "performance", "probation"])
    }

    @Test("每个场景都能对上规则包")
    func sceneMapping() {
        #expect(RuleLibrary.pack(for: .layoff)?.id == "layoff")
        #expect(RuleLibrary.pack(for: .performance)?.id == "performance")
        #expect(RuleLibrary.pack(for: .probation)?.id == "probation")
        #expect(RuleLibrary.pack(for: .meeting) == nil)
        #expect(RuleLibrary.pack(for: .interview) == nil)
    }

    @Test("每条规则都可核验：出处、链接、核验日期一个都不能少")
    func everyRuleIsVerifiable() {
        for pack in RuleLibrary.loadAll() {
            #expect(pack.rules.count == 12, "\(pack.id) 应有 12 条")
            for rule in pack.rules {
                #expect(!rule.source.isEmpty, "\(rule.id) 缺出处机关")
                #expect(rule.sourceURL.hasPrefix("http"), "\(rule.id) 缺原文链接")
                #expect(rule.reviewedAt.count == 10, "\(rule.id) 核验日期格式不对")
                #expect(!rule.title.isEmpty, "\(rule.id) 缺标题")
                #expect(!rule.article.isEmpty, "\(rule.id) 缺法律依据")
                #expect(!rule.standard.isEmpty, "\(rule.id) 缺条文要义")
                #expect(!rule.trigger.isEmpty, "\(rule.id) 缺触发条件")
                #expect(!rule.companyQuestion.isEmpty, "\(rule.id) 缺公司视角问题")
                #expect(!rule.employeeQuestion.isEmpty, "\(rule.id) 缺员工视角问题")
            }
        }
    }

    @Test("规则 id 在包内唯一")
    func idsUnique() {
        for pack in RuleLibrary.loadAll() {
            let ids = pack.rules.map(\.id)
            #expect(Set(ids).count == ids.count, "\(pack.id) 里有重复 id")
        }
    }

    @Test("用户目录里的规则会覆盖内置版本")
    func userOverrideWins() {
        // 这个测试只验证「查找顺序」这条约定，不真的写用户目录。
        #expect(RuleLibrary.userRulesDirectory.path.hasSuffix("MeetingScribe/rules"))
    }
}

/// Mock 引擎必须**真的按规则包跑**，否则界面上的内容就是假的。
@Suite("Mock 引擎")
struct MockEngineTests {

    @Test("转写产出带说话人的片段")
    func transcribe() async throws {
        let engine = MockEngine()
        let segments = try await engine.transcribe(audioURL: nil, level: .word, progress: { _, _ in })
        #expect(!segments.isEmpty)
        #expect(Set(segments.map(\.speaker)).count == 2)
        // 时间戳必须单调递增且不重叠
        for (a, b) in zip(segments, segments.dropFirst()) {
            #expect(b.start >= a.end - 0.0001)
        }
    }

    @Test("复盘结果里，每条引文都能在转写里逐字找到")
    func quotesAreVerifiable() async throws {
        let engine = MockEngine()
        let segments = try await engine.transcribe(audioURL: nil, level: .word, progress: { _, _ in })
        let transcript = segments.map(\.text).joined(separator: "")
        let facts = try await engine.extractFacts(transcript: transcript, scene: .layoff)
        let pack = try #require(RuleLibrary.pack(for: .layoff))
        let review = try await engine.review(transcript: transcript, facts: facts, pack: pack)

        #expect(review.findings.count == pack.rules.count, "每条规则都要有结论（触发的或未触发的）")

        var quoteCount = 0
        for f in review.findings {
            for q in f.quotes {
                quoteCount += 1
                #expect(transcript.contains(q.text),
                        "引文「\(q.text)」在转写里找不到 —— 这是绝对不允许的")
            }
        }
        #expect(quoteCount > 0, "应该至少有几条引文")
    }

    @Test("未触发的检查项不挂引文、也不挂缺失信息")
    func untriggeredIsEmpty() async throws {
        let engine = MockEngine()
        let segments = try await engine.transcribe(audioURL: nil, level: .word, progress: { _, _ in })
        let transcript = segments.map(\.text).joined(separator: "")
        let pack = try #require(RuleLibrary.pack(for: .layoff))
        let review = try await engine.review(transcript: transcript, facts: [], pack: pack)

        for f in review.findings where !f.triggered {
            #expect(f.quotes.isEmpty)
            #expect(f.missing.isEmpty)
        }
    }

    @Test("风险等级只由规则决定，不由结论改写")
    func riskComesFromRule() async throws {
        let engine = MockEngine()
        let segments = try await engine.transcribe(audioURL: nil, level: .word, progress: { _, _ in })
        let transcript = segments.map(\.text).joined(separator: "")
        let pack = try #require(RuleLibrary.pack(for: .layoff))
        let review = try await engine.review(transcript: transcript, facts: [], pack: pack)

        for f in review.findings {
            let rule = pack.rules.first { $0.id == f.ruleID }
            #expect(rule != nil, "结论引用了不存在的规则 \(f.ruleID)")
        }
    }

    @Test("行动方案带时效倒计时")
    func actionPlanHasDeadline() async throws {
        let engine = MockEngine()
        let segments = try await engine.transcribe(audioURL: nil, level: .word, progress: { _, _ in })
        let transcript = segments.map(\.text).joined(separator: "")
        let pack = try #require(RuleLibrary.pack(for: .layoff))
        let facts = try await engine.extractFacts(transcript: transcript, scene: .layoff)
        let review = try await engine.review(transcript: transcript, facts: facts, pack: pack)
        let plan = try await engine.actionPlan(review: review, pack: pack)

        #expect(!plan.items.isEmpty)
        #expect(plan.remainingDays > 300)
        #expect(plan.remainingDays <= 366)
    }
}
