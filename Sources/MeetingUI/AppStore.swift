import Foundation
import MeetingCore
import SwiftUI

/// App 状态。
///
/// **这一版没有真实后端** —— 引擎是 `MockEngine`，但它**真的按规则包跑**，
/// 所以界面上的结构与接上模型之后完全一致。
@MainActor
public final class AppStore: ObservableObject {
    @Published public var meetings: [Meeting] = []
    @Published public var selectedID: UUID?
    /// 新建会议时用的默认场景。
    @Published public var defaultScene: Scenario = .layoff

    public let engine: MeetingEngine

    public init(engine: MeetingEngine = MockEngine()) {
        self.engine = engine
    }

    // MARK: 载入

    public func load() async {
        guard meetings.isEmpty else { return }
        meetings = await Self.demoMeetings(engine: engine)
        selectedID = meetings.first?.id
    }

    public var selected: Meeting? {
        guard let id = selectedID else { return nil }
        return meetings.first { $0.id == id }
    }

    public func select(_ id: UUID) { selectedID = id }

    // MARK: 动作

    /// 导入一段录音（这一版是 mock：直接生成一段转写）。
    public func importDemo(title: String, scene: Scenario) async {
        var m = Meeting(title: title, fileName: title + ".wav", scene: scene,
                        status: .transcribing, progress: 0, stage: "转写中")
        meetings.insert(m, at: 0)
        selectedID = m.id
        await runPipeline(for: m.id)
    }

    /// 跑完整条链：转写 → 纪要 → 要素 → 复盘 → 行动方案。
    public func runPipeline(for id: UUID) async {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return }
        let scene = meetings[index].scene
        let pack = RuleLibrary.pack(for: scene)

        meetings[index].status = .transcribing
        meetings[index].stage = "转写中"
        meetings[index].progress = 0.1

        do {
            let segments = try await engine.transcribe(audioURL: nil, level: .word) { p, stage in
                Task { @MainActor in
                    guard let i = self.meetings.firstIndex(where: { $0.id == id }) else { return }
                    self.meetings[i].progress = p * 0.5
                    self.meetings[i].stage = stage
                }
            }
            guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
            meetings[i].segments = segments
            meetings[i].duration = segments.last?.end ?? 0
            meetings[i].status = .analyzing
            meetings[i].stage = "生成纪要中"
            meetings[i].progress = 0.55

            let transcript = segments.map(\.text).joined(separator: "")

            let summary = try await engine.summarize(transcript: transcript, scene: scene)
            guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
            meetings[i].summary = summary
            meetings[i].stage = "提取事实要素中"
            meetings[i].progress = 0.7

            let facts = try await engine.extractFacts(transcript: transcript, scene: scene)
            guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
            meetings[i].facts = facts
            meetings[i].progress = 0.8

            if let pack {
                meetings[i].stage = "逐条核对检查清单"
                meetings[i].progress = 0.85
                let review = try await engine.review(transcript: transcript, facts: facts, pack: pack)
                guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
                meetings[i].review = review
                meetings[i].stage = "整理行动方案"
                meetings[i].progress = 0.92
                let plan = try await engine.actionPlan(review: review, pack: pack)
                guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
                meetings[i].actionPlan = plan
            }

            guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
            meetings[i].status = .done
            meetings[i].stage = "完成"
            meetings[i].progress = 1
        } catch {
            guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
            meetings[i].status = .failed
            meetings[i].stage = "失败"
            meetings[i].errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 换场景 → 派生内容清空 + 重跑分析（不重跑转写）。
    public func changeScene(_ id: UUID, to scene: Scenario) async {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        guard meetings[i].scene != scene else { return }
        meetings[i].scene = scene
        meetings[i].summary = nil
        meetings[i].facts = []
        meetings[i].review = nil
        meetings[i].actionPlan = nil
        await runAnalysisOnly(for: id)
    }

    /// 只重跑分析层（纪要/要素/复盘/行动方案），不重跑转写。
    public func runAnalysisOnly(for id: UUID) async {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        let scene = meetings[i].scene
        let segments = meetings[i].segments
        guard !segments.isEmpty else { return }
        meetings[i].status = .analyzing
        meetings[i].stage = "重新分析中"
        meetings[i].progress = 0.3

        let transcript = segments.map(\.text).joined(separator: "")
        if let summary = try? await engine.summarize(transcript: transcript, scene: scene) {
            meetings[i].summary = summary
        }
        if let facts = try? await engine.extractFacts(transcript: transcript, scene: scene) {
            meetings[i].facts = facts
        }
        if let pack = RuleLibrary.pack(for: scene) {
            if let review = try? await engine.review(transcript: transcript, facts: meetings[i].facts, pack: pack) {
                meetings[i].review = review
                if let plan = try? await engine.actionPlan(review: review, pack: pack) {
                    meetings[i].actionPlan = plan
                }
            }
        }
        meetings[i].status = .done
        meetings[i].stage = "完成"
        meetings[i].progress = 1
    }

    /// 跳转请求：复盘/要素里点了原话。
    @Published public var transcriptJump: TranscriptJump?

    public struct TranscriptJump: Equatable {
        let query: String
        let timestamp: Double?
        let token: Int
    }

    public func jumpToTranscript(query: String, timestamp: Double?) {
        transcriptJump = TranscriptJump(query: query, timestamp: timestamp, token: (transcriptJump?.token ?? 0) + 1)
    }

    // MARK: 演示数据

    private static func demoMeetings(engine: MeetingEngine) async -> [Meeting] {
        var out: [Meeting] = []

        // 一场裁员沟通（有复盘）
        var layoff = Meeting(title: "与张明的岗位调整沟通",
                             fileName: "20261115_岗位调整沟通.wav",
                             createdAt: Date().addingTimeInterval(-3600 * 26),
                             scene: .layoff,
                             status: .done,
                             progress: 1,
                             stage: "完成",
                             duration: 169.8,
                             timestampLevel: .word,
                             speakerNames: ["S1": "HR 王", "S2": "张明"])
        layoff.segments = (try? await engine.transcribe(audioURL: nil, level: .word, progress: { _, _ in })) ?? []
        layoff.duration = layoff.segments.last?.end ?? layoff.duration
        let t1 = layoff.segments.map(\.text).joined(separator: "")
        layoff.summary = try? await engine.summarize(transcript: t1, scene: .layoff)
        layoff.facts = (try? await engine.extractFacts(transcript: t1, scene: .layoff)) ?? []
        if let pack = RuleLibrary.pack(for: .layoff) {
            layoff.review = try? await engine.review(transcript: t1, facts: layoff.facts, pack: pack)
            if let r = layoff.review {
                layoff.actionPlan = try? await engine.actionPlan(review: r, pack: pack)
            }
        }
        out.append(layoff)

        // 一场绩效谈话（有复盘）
        var perf = Meeting(title: "李婷的 Q3 绩效反馈面谈",
                           fileName: "20261202_绩效面谈.wav",
                           createdAt: Date().addingTimeInterval(-3600 * 50),
                           scene: .performance,
                           status: .done,
                           progress: 1,
                           stage: "完成",
                           duration: 135.2,
                           timestampLevel: .word,
                           speakerNames: ["S1": "王主管", "S2": "李婷"])
        perf.segments = layoff.segments
        perf.duration = 135.2
        let t2 = perf.segments.map(\.text).joined(separator: "")
        perf.summary = try? await engine.summarize(transcript: t2, scene: .performance)
        perf.facts = (try? await engine.extractFacts(transcript: t2, scene: .performance)) ?? []
        if let pack = RuleLibrary.pack(for: .performance) {
            perf.review = try? await engine.review(transcript: t2, facts: perf.facts, pack: pack)
            if let r = perf.review {
                perf.actionPlan = try? await engine.actionPlan(review: r, pack: pack)
            }
        }
        out.append(perf)

        // 一场普通会议（只有纪要，没有规则包）
        var mtg = Meeting(title: "V2.4 版本评审",
                          fileName: "20261205_版本评审.wav",
                          createdAt: Date().addingTimeInterval(-3600 * 8),
                          scene: .meeting,
                          status: .done,
                          progress: 1,
                          stage: "完成",
                          duration: 91.5,
                          timestampLevel: .sentence,
                          speakerNames: ["S1": "产品经理", "S2": "技术负责人"])
        mtg.segments = (try? await engine.transcribe(audioURL: nil, level: .sentence, progress: { _, _ in })) ?? []
        mtg.duration = 91.5
        let t3 = mtg.segments.map(\.text).joined(separator: "")
        mtg.summary = try? await engine.summarize(transcript: t3, scene: .meeting)
        mtg.facts = []
        out.append(mtg)

        // 一场还在排队（展示状态）
        out.append(Meeting(title: "季度述职录音",
                           fileName: "20261216_述职.wav",
                           createdAt: Date().addingTimeInterval(-3600 * 2),
                           scene: .performance,
                           status: .queued,
                           progress: 0,
                           stage: "排队中"))

        return out
    }
}
