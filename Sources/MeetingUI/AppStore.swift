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
    /// 导出失败的原因。界面弹一次 toast 再清掉。
    @Published public var exportError: String?
    /// 正在生成行动方案的会议。
    @Published public var generatingPlanMeetingIDs: Set<UUID> = []
    /// 跳转请求：复盘/要素里点了原话。
    @Published public var transcriptJump: TranscriptJump?
    /// ⌘F 之后要聚焦搜索框 —— 但列表页可能还没挂载，
    /// 所以先记一个标记，等它 onAppear 时再消费。
    @Published public var pendingSearchFocus = false

    public let engine: MeetingEngine
    /// 播放器。点「依据原话」从这里起播。
    public let audioPlayer = AudioPlayer()

    public init(engine: MeetingEngine = MockEngine()) {
        self.engine = engine
    }

    // MARK: - 载入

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

    // MARK: - 会议操作

    /// 新建一场会议（mock：直接生成转写）。
    public func createMeeting(title: String, scene: Scenario) async {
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

            // 生成一段假音频，回放链路才走得通（点原话要能听到那句话）。
            meetings[i].sourcePath = MockAudio.write(segments: segments)?.path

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

    /// 失败后重试。**幂等**：正在跑的时候再点不会跑第二遍。
    public func retry(_ id: UUID) async {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        guard !meetings[i].status.isBusy else { return }
        if meetings[i].segments.isEmpty {
            await runPipeline(for: id)
        } else {
            await runAnalysisOnly(for: id)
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

    public func rename(_ id: UUID, to title: String) {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        meetings[i].title = t
    }

    public func remove(_ id: UUID) {
        meetings.removeAll { $0.id == id }
        if selectedID == id { selectedID = meetings.first?.id }
    }

    // MARK: - 跳转与播放

    public struct TranscriptJump: Equatable {
        public let query: String
        public let timestamp: Double?
        public let token: Int
        public init(query: String, timestamp: Double?, token: Int) {
            self.query = query
            self.timestamp = timestamp
            self.token = token
        }
    }

    /// 点原话 → 跳到转写 + 从那句开始播。
    public func jumpToTranscript(query: String, timestamp: Double?) {
        transcriptJump = TranscriptJump(query: query, timestamp: timestamp,
                                        token: (transcriptJump?.token ?? 0) + 1)
        if let t = timestamp {
            audioPlayer.play(from: t)
        } else {
            audioPlayer.play()
        }
    }

    /// 载入某场会议的音频。
    public func loadAudio(for meeting: Meeting) {
        guard let path = meeting.sourcePath else { return }
        audioPlayer.load(url: URL(fileURLWithPath: path))
    }

    // MARK: - 导出

    /// 导出目录。未设置 = 「文稿/MeetingScribe」。
    public var outputDirectory: URL {
        let dir = UserDefaults.standard.string(forKey: "MeetingScribe.outputDirectory") ?? ""
        if dir.isEmpty {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return docs.appendingPathComponent("MeetingScribe", isDirectory: true)
        }
        return URL(fileURLWithPath: dir)
    }

    private func write(_ text: String, base: String, ext: String) -> URL? {
        let dir = outputDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var url = dir.appendingPathComponent("\(base).\(ext)")
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base)-\(n).\(ext)")
            n += 1
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            exportError = "导出失败：\(error.localizedDescription)"
            return nil
        }
    }

    public func exportReview(_ meeting: Meeting) -> URL? {
        guard let review = meeting.review else {
            exportError = "这场会议还没有复盘报告可导出。"
            return nil
        }
        let pack = RuleLibrary.pack(id: review.rulePackID)
        let text = MarkdownRenderer.reviewDocument(title: meeting.title, review: review,
                                                   pack: pack, facts: meeting.facts)
        return write(text, base: "\(meeting.title)-复盘报告", ext: "md")
    }

    public func exportSummary(_ meeting: Meeting) -> URL? {
        guard let summary = meeting.summary else {
            exportError = "这场会议还没有纪要可导出。"
            return nil
        }
        let text = MarkdownRenderer.document(title: meeting.title,
                                            fileName: meeting.fileName,
                                            duration: meeting.duration,
                                            segments: meeting.segments,
                                            summary: summary,
                                            speakerNames: meeting.speakerNames,
                                            aggregated: meeting.timestampLevel == .word)
        return write(text, base: meeting.title, ext: "md")
    }

    public func exportTranscript(_ meeting: Meeting) -> URL? {
        let text = MarkdownRenderer.transcriptText(meeting.segments,
                                                  speakerNames: meeting.speakerNames,
                                                  aggregated: meeting.timestampLevel == .word)
        return write(text, base: "\(meeting.title)-转写", ext: "txt")
    }

    public func exportSubtitle(_ meeting: Meeting) -> URL? {
        let srt = SubtitleRenderer.srt(from: meeting.segments)
        guard !srt.isEmpty else {
            exportError = "这场会议还没有可导出的字幕。"
            return nil
        }
        return write(srt, base: meeting.title, ext: "srt")
    }

    // MARK: - 演示数据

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
        layoff.sourcePath = MockAudio.write(segments: layoff.segments)?.path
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
        perf.sourcePath = layoff.sourcePath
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
        mtg.sourcePath = MockAudio.write(segments: mtg.segments)?.path
        let t3 = mtg.segments.map(\.text).joined(separator: "")
        mtg.summary = try? await engine.summarize(transcript: t3, scene: .meeting)
        mtg.facts = []
        out.append(mtg)

        // 一场失败（演示重试）
        out.append(Meeting(title: "季度述职录音",
                           fileName: "20261216_述职.wav",
                           createdAt: Date().addingTimeInterval(-3600 * 2),
                           scene: .performance,
                           status: .failed,
                           progress: 0,
                           stage: "失败",
                           errorMessage: "转写失败：音频超过接口单次上限（500 秒 / 50 MB），请分段后再试。"))

        // 一场排队中
        out.append(Meeting(title: "新员工入职谈话",
                           fileName: "20261216_入职谈话.wav",
                           createdAt: Date().addingTimeInterval(-3600 * 0.5),
                           scene: .probation,
                           status: .queued,
                           progress: 0,
                           stage: "排队中"))

        return out
    }
}
