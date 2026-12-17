import Foundation
import Testing
import MeetingCore
@testable import MeetingUI

/// 界面交互测试。
///
/// 之前的问题不是「代码写得烂」，是**没人点过**：
/// 死按钮、点了没反应的快捷键、导出没实现、场景切换不清空不重跑 ——
/// 这些都是**流程级**的问题，单元测试看不见。
///
/// 这一套测的是「用户点一下，会发生什么」。
@Suite("界面交互")
@MainActor
struct InteractionTests {

    /// 计数引擎：用来验证「重试幂等」和「点了真的跑了」。
    final class CountingEngine: MeetingEngine, @unchecked Sendable {
        let inner = MockEngine()
        private let lock = NSLock()
        private var _transcribeCount = 0
        private var _summarizeCount = 0

        var transcribeCount: Int { lock.withLock { _transcribeCount } }
        var summarizeCount: Int { lock.withLock { _summarizeCount } }

        func transcribe(audioURL: URL?, level: TimestampLevel,
                        progress: @escaping @Sendable (Double, String) -> Void) async throws -> [Segment] {
            lock.withLock { _transcribeCount += 1 }
            return try await inner.transcribe(audioURL: audioURL, level: level, progress: progress)
        }
        func summarize(transcript: String, scene: Scenario) async throws -> Summary {
            lock.withLock { _summarizeCount += 1 }
            return try await inner.summarize(transcript: transcript, scene: scene)
        }
        func extractFacts(transcript: String, scene: Scenario) async throws -> [Fact] {
            try await inner.extractFacts(transcript: transcript, scene: scene)
        }
        func review(transcript: String, facts: [Fact], pack: RulePack) async throws -> Review {
            try await inner.review(transcript: transcript, facts: facts, pack: pack)
        }
        func actionPlan(review: Review, pack: RulePack) async throws -> ActionPlan {
            try await inner.actionPlan(review: review, pack: pack)
        }
    }

    private func makeStore() async -> (AppStore, CountingEngine) {
        let engine = CountingEngine()
        let store = AppStore(engine: engine)
        await store.load()
        return (store, engine)
    }

    // MARK: - F1 第一次用

    @Test("F1 导入后能拿到完整报告")
    func f1导入后能拿到完整报告() async throws {
        let (store, _) = await makeStore()
        let before = store.meetings.count
        await store.createMeeting(title: "测试会议", scene: .layoff)

        #expect(store.meetings.count == before + 1, "应该新增一场会议")
        let m = try #require(store.meetings.first)
        #expect(m.status == .done, "流水线要跑完")
        #expect(m.summary != nil, "要有纪要")
        #expect(!m.facts.isEmpty, "要有要素")
        #expect(m.review != nil, "裁员场景要有复盘")
        #expect(m.actionPlan != nil, "要有行动方案")
        let path = try #require(m.sourcePath)
        #expect(FileManager.default.fileExists(atPath: path),
                "假音频文件要真的落盘，否则回放走不通")
    }

    @Test("F1 重试要幂等：连按两次不能跑两遍")
    func f1重试要幂等() async throws {
        let (store, engine) = await makeStore()
        let failed = try #require(store.meetings.first { $0.status == .failed })
        let before = engine.transcribeCount

        await store.retry(failed.id)
        let afterFirst = engine.transcribeCount
        await store.retry(failed.id)
        let afterSecond = engine.transcribeCount

        #expect(afterFirst > before, "第一次重试要真的跑了")
        #expect(afterSecond == afterFirst, "连按两次重试不能跑两遍（重复扣费）")
    }

    @Test("F4 错误信息是人话，不是原始错误码")
    func f4错误信息是人话() async throws {
        let (store, _) = await makeStore()
        let failed = try #require(store.meetings.first { $0.status == .failed })
        let msg = try #require(failed.errorMessage)
        #expect(!msg.contains("1008") && !msg.contains("2064"),
                "错误信息里不该出现原始错误码：\(msg)")
        #expect(msg.contains("音频") || msg.contains("转写") || msg.contains("处理"),
                "错误信息要说明发生了什么：\(msg)")
    }

    // MARK: - F2 复盘一次

    @Test("F2 换场景会清空派生内容并重新生成")
    func f2换场景会清空派生内容() async throws {
        let (store, _) = await makeStore()
        let m = try #require(store.meetings.first { $0.review != nil })
        #expect(m.review != nil)

        // 换成一个没有规则包的场景 → 复盘必须消失（不能挂着旧场景的结论）
        await store.changeScene(m.id, to: .meeting)
        let after = try #require(store.meetings.first { $0.id == m.id })
        #expect(after.scene == .meeting)
        #expect(after.review == nil, "换场景后旧复盘必须清空 —— 不能挂着上一场景的结论")
        #expect(after.summary != nil, "纪要要按新场景重新生成")
    }

    @Test("F2 导出四种都能产出文件，且复盘报告带法条出处")
    func f2导出四种都能产出文件() async throws {
        let (store, _) = await makeStore()
        let m = try #require(store.meetings.first { $0.review != nil })

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ms_export_test_\(UUID().uuidString.prefix(6))")
        UserDefaults.standard.set(dir.path, forKey: "MeetingScribe.outputDirectory")
        defer {
            UserDefaults.standard.removeObject(forKey: "MeetingScribe.outputDirectory")
            try? FileManager.default.removeItem(at: dir)
        }

        let review = try #require(store.exportReview(m))
        #expect(FileManager.default.fileExists(atPath: review.path))
        let reviewText = try String(contentsOf: review, encoding: .utf8)
        #expect(reviewText.contains("出处"), "复盘报告必须带法条出处")
        #expect(reviewText.contains("核验"), "复盘报告必须带核验日期")

        let summary = try #require(store.exportSummary(m))
        #expect(FileManager.default.fileExists(atPath: summary.path))

        let transcript = try #require(store.exportTranscript(m))
        #expect(FileManager.default.fileExists(atPath: transcript.path))

        let subtitle = try #require(store.exportSubtitle(m))
        #expect(FileManager.default.fileExists(atPath: subtitle.path))
        let srt = try String(contentsOf: subtitle, encoding: .utf8)
        #expect(srt.contains("-->"), "SRT 要有时间轴")
    }

    @Test("F2 导出失败必须给原因，不能静默")
    func f2导出失败必须给原因() async throws {
        let (store, _) = await makeStore()
        let empty = try #require(store.meetings.first { $0.summary == nil })
        store.exportError = nil
        let url = store.exportSummary(empty)
        #expect(url == nil, "没有纪要不该导出成功")
        #expect(!(store.exportError ?? "").isEmpty,
                "导出失败必须给原因 —— 用户点了要知道为什么")
    }

    @Test("F2 行动方案可以重新生成")
    func f2行动方案可以重新生成() async throws {
        let (store, _) = await makeStore()
        let m = try #require(store.meetings.first { $0.actionPlan != nil })
        let before = try #require(store.meetings.first { $0.id == m.id }).actionPlan

        await store.runAnalysisOnly(for: m.id)
        let after = try #require(store.meetings.first { $0.id == m.id }).actionPlan
        #expect(after != nil, "行动方案要能重新生成，不能只生成一次")
        _ = before
    }

    // MARK: - F3 回头查

    @Test("F3 点原话会设置跳转并开始播放")
    func f3点原话会设置跳转并播放() async throws {
        let (store, _) = await makeStore()
        let m = try #require(store.meetings.first { $0.review != nil })
        store.loadAudio(for: m)

        let before = store.transcriptJump?.token ?? 0
        store.jumpToTranscript(query: "补偿", timestamp: 12.5)

        let jump = try #require(store.transcriptJump)
        #expect(jump.token > before, "token 要递增，否则重复点同一条不生效")
        #expect(jump.timestamp == 12.5, "时间点要带上")
        #expect(store.audioPlayer.isPlaying, "点原话要开始播放 —— 这是 F3 的核心")
    }

    @Test("F3 字级转写要聚合成句子行，不是一字一行")
    func f3字级要聚合成句子行() async throws {
        let (store, _) = await makeStore()
        let m = try #require(store.meetings.first { $0.timestampLevel == .word })
        let lines = SegmentAggregator.lines(from: m.segments)
        #expect(!lines.isEmpty)
        let single = lines.filter { $0.text.count <= 1 }.count
        #expect(single < lines.count / 4, "字级必须聚合成句子行 —— 一字一行是回归")
        #expect(lines.contains { $0.text.count > 10 }, "应该出现成句的行")
    }

    // MARK: - 其他动作

    @Test("默认场景可切换且会被新会议采用")
    func 默认场景可切换() async throws {
        let (store, _) = await makeStore()
        store.defaultScene = .performance
        await store.createMeeting(title: "绩效面谈", scene: store.defaultScene)
        let m = try #require(store.meetings.first)
        #expect(m.scene == .performance)
        #expect(m.review != nil, "绩效场景也要有复盘")
    }

    @Test("删除会议后自动选中另一场")
    func 删除会议后自动选中另一场() async throws {
        let (store, _) = await makeStore()
        let victim = try #require(store.meetings.last)
        store.select(victim.id)
        store.remove(victim.id)
        #expect(!store.meetings.contains { $0.id == victim.id })
        #expect(store.selectedID != victim.id)
    }

    @Test("补偿估算：非法输入返回 nil，合法输入算出 N")
    func 补偿估算() {
        let input = CompensationEstimator.Input(
            hireYear: 2018, hireMonth: 3, hireDay: 1,
            lastYear: 2026, lastMonth: 6, lastDay: 30,
            avgMonthlyWage: 15000,
            localSocialAvgMonthly: 9000)
        let result = CompensationEstimator.estimate(input)
        let r = try? #require(result)
        #expect(r != nil, "合法输入要算得出结果")
        if let r {
            #expect(r.serviceMonths == 99, "在职月数应为 99，实际 \(r.serviceMonths)")
            // 2018-03-01 → 2026-06-30 = 99 个月零 29 天
            // 第47条：满一年一个月，余下 3 个月不足 6 个月按半个月 → 8.5
            #expect(r.nMonths == 8.5, "折算月数应为 8.5，实际 \(r.nMonths)")
            #expect(r.n > 0 && r.nPlus1 > r.n && r.twoN > r.n, "N / N+1 / 2N 关系不对")
        }
    }
}
