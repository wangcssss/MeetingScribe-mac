import MeetingCore
import Combine
import Foundation
import SwiftUI


/// App 全局状态。
public final class AppState: ObservableObject {
    /// 偏好设置存储。**可注入** —— 测试必须用独立的 suite，
    /// 否则跑一次测试就把用户真实的偏好改了（和持久化目录、钥匙串同一原则）。
    private let defaults: UserDefaults

    @Published public var meetings: [Meeting] = []
    @Published public var selectedMeetingID: UUID? {
        // 换会议先停播放 —— 否则进度条和「当前行高亮」指着的是上一场的时间轴。
        didSet {
            if let playing = playback.meetingID, playing != selectedMeetingID {
                playback.stop()
            }
        }
    }
    @Published public var apiKeyStatus: String = ""
    /// 导入新录音时的默认场景。
    ///
    /// 必须持久化：用户在设置里选了「裁员沟通」，重启后不该悄悄退回「会议」——
    /// 那会让下一次导入的会议丢掉复盘 tab，而且事后没有入口补救。
    @Published public var scene: Config.Scene = .meeting {
        didSet { self.defaults.set(scene.rawValue, forKey: Self.sceneKey) }
    }
    private static let sceneKey = "MeetingScribe.scene"
    /// 时间戳精度。决定**之后新导入/重新转写**的音频用句级还是字级。
    @Published public var timestampLevel: Config.TimestampLevel = .sentence {
        didSet { self.defaults.set(timestampLevel.rawValue, forKey: Self.timestampLevelKey) }
    }
    private static let timestampLevelKey = "MeetingScribe.timestampLevel"
    @Published public var outputDirectory: URL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory()) {
        // 输出目录必须持久化 —— 用户在设置里挑好目录，期望下次打开还在。
        // 之前没存，重启就回到「文稿」，导出的文件全跑到别处去了。
        didSet { self.defaults.set(outputDirectory.path, forKey: Self.outputDirectoryKey) }
    }
    private static let outputDirectoryKey = "MeetingScribe.outputDirectory"
    /// 读取历史记录时的错误（会显示在界面上）
    @Published public var loadError: String?
    /// 侧栏搜索词。匹配标题、文件名、说话人名和**转写正文**。
    @Published public var meetingSearchText: String = ""
    /// 侧栏排序方式。
    @Published public var meetingSortOrder: MeetingSortOrder = .recent
    /// 转写页显示顺序。
    @Published public var transcriptOrder: TranscriptOrder = .time {
        didSet { self.defaults.set(transcriptOrder.rawValue, forKey: Self.transcriptOrderKey) }
    }
    private static let transcriptOrderKey = "MeetingScribe.transcriptOrder"
    /// 是否已配置 API Key（底部状态栏用）。
    @Published public var isKeyConfigured: Bool = false
    /// 本次实际使用的纪要模型。主力模型过载时会自动降级到 M3 / M1，
    /// 状态栏显示的是这个真实值，而不是写死的主力模型。
    @Published public var llmModelInUse: String = Config.llmModel

    /// 待处理的「跳到原话」请求。
    ///
    /// 复盘报告里的每条结论都挂着原话 —— 点一下要能定位到转写里那一句。
    /// 这是产品跟竞品最不一样的地方：竞品没有对话输入，自然也没有这个交互。
    @Published public var transcriptJump: TranscriptJump?

    /// 跳转请求。用 token 区分「同一条引文点了两次」，否则第二次点不会触发。
    public struct TranscriptJump: Equatable {
        public var query: String
        public var timestamp: Double?
        public var token: Int

        public init(query: String, timestamp: Double?, token: Int) {
            self.query = query
            self.timestamp = timestamp
            self.token = token
        }
    }

    private var jumpToken = 0

    /// 让转写页滚到某句原话。
    public func jumpToTranscript(query: String, timestamp: Double? = nil) {
        jumpToken += 1
        transcriptJump = TranscriptJump(query: query, timestamp: timestamp, token: jumpToken)
    }

    /// 等待用户确认「音频会上传到云端」的导入请求。
    @Published public var pendingUploadConsent: [URL]?

    /// 导入前是否弹「会上传到云端」的提示。默认开，用户可以在设置里关掉。
    @Published public var showUploadNotice: Bool = true {
        didSet { self.defaults.set(showUploadNotice, forKey: Self.showUploadNoticeKey) }
    }
    private static let showUploadNoticeKey = "MeetingScribe.showUploadNotice"

    /// 最近一次导入的提示语（界面显示成 toast）。
    @Published public var importNotice: String?

    /// 业务层只认协议，不认具体供应商（见 MeetingCore/ModelProviders.swift）。
    /// 目前唯一实现是 MiniMax；通义/豆包 adapter 接进来后在这里换装配点。
    private let client: any ModelProviding = MiniMaxClient.shared

    /// 音频回放。视图经 `state.playback` 读状态；
    /// 它的变更由 objectWillChange 转发进 AppState，@EnvironmentObject 刷新链路不变。
    let playback = PlaybackService()
    private var playbackCancellable: AnyCancellable?

    /// 任务队列。MiniMax ASR 的并发上限是 2，批量导入时必须排队，
    /// 否则一次导入 5 个文件就是 5 个并发请求打过去，容易被限流。
    private let jobQueue = SerialTaskQueue()

    /// 持久化文件位置。测试可以注入临时目录，避免写坏用户真实数据。
    private let storeURL: URL
    /// 存储目录（meetings.json 所在处）。App 内录的音频成功后归档到它下面的 audio/，
    /// 回放依赖这份归档 —— 之前「成功后删临时录音」等于把原声扔了。
    private let storeDirectory: URL

    /// 钥匙串条目位置。测试可以注入，避免覆盖用户自己配的 Key。
    private let keychain: Keychain.Store

    public init(storeDirectory: URL? = nil,
                keychain: Keychain.Store = .default,
                defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let dir: URL
        if let storeDirectory {
            dir = storeDirectory
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("MeetingScribe", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storeURL = dir.appendingPathComponent("meetings.json")
        self.storeDirectory = dir
        self.keychain = keychain
        playbackCancellable = playback.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if let raw = self.defaults.string(forKey: Self.timestampLevelKey),
           let level = Config.TimestampLevel(rawValue: raw) {
            self.timestampLevel = level
        }
        if let raw = self.defaults.string(forKey: Self.sceneKey),
           let saved = Config.Scene(rawValue: raw) {
            self.scene = saved
        }
        if let raw = self.defaults.string(forKey: Self.transcriptOrderKey),
           let order = TranscriptOrder(rawValue: raw) {
            self.transcriptOrder = order
        }
        if let path = self.defaults.string(forKey: Self.outputDirectoryKey),
           FileManager.default.fileExists(atPath: path) {
            // 目录可能已经被删了 —— 存着但不可用等于没存，这种情况下退回默认目录
            self.outputDirectory = URL(fileURLWithPath: path)
        }
        // 上传提示默认开；只有用户明确关掉过才记为关。
        // （`bool(forKey:)` 在 key 不存在时返回 false，直接用会把「从没设置过」当成「已关闭」。）
        if self.defaults.object(forKey: Self.showUploadNoticeKey) != nil {
            self.showUploadNotice = self.defaults.bool(forKey: Self.showUploadNoticeKey)
        }
        loadPersisted()
    }

    // MARK: - 会议访问

    /// 队列中还没开始的任务数（状态栏显示）。
    public var pendingJobCount: Int { jobQueue.pendingCount }

    /// 侧栏排序方式。
    public enum MeetingSortOrder: String, CaseIterable, Identifiable {
        case recent = "最近优先"
        case name = "名称"
        case duration = "时长"
        public var id: String { rawValue }
    }

    /// 转写页的显示顺序。
    ///
    /// 默认按时间线读 —— 这个 App 的主场景是「谈判结束后的事后复盘」，
    /// 复盘要能顺着「谁在第几分钟说了什么」往下读。按说话人分组会把
    /// 时间打乱（A 的第 8 分钟排在 B 的第 4 分钟前面），所以只作为可选项。
    public enum TranscriptOrder: String, CaseIterable, Identifiable {
        case time = "时间顺序"
        case speaker = "按说话人"
        public var id: String { rawValue }
    }

    /// 过滤 + 排序后的会议列表（侧栏显示用）。
    ///
    /// 搜索会扫**转写正文** —— 只搜标题不够用：
    /// 复盘时最常见的动作是「哪次会议里提到了补偿方案」。
    public var filteredMeetings: [Meeting] {
        let query = meetingSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = meetings

        if !query.isEmpty {
            list = list.filter { meeting in
                if meeting.title.localizedCaseInsensitiveContains(query) { return true }
                if meeting.fileName.localizedCaseInsensitiveContains(query) { return true }
                if meeting.speakerNames.values.contains(where: { $0.localizedCaseInsensitiveContains(query) }) {
                    return true
                }
                if meeting.summary?.summary.localizedCaseInsensitiveContains(query) == true { return true }
                return meeting.segments.contains { $0.text.localizedCaseInsensitiveContains(query) }
            }
        }

        switch meetingSortOrder {
        case .recent:
            list.sort { $0.createdAt > $1.createdAt }
        case .name:
            list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .duration:
            list.sort { $0.duration > $1.duration }
        }
        return list
    }

    public var selectedMeeting: Meeting? {
        guard let id = selectedMeetingID else { return nil }
        return meetings.first { $0.id == id }
    }

    /// 按 id 找会议。
    ///
    /// 单独抽出来是因为在视图里直接写 `state.meetings.first(where: { $0.id == id })`
    /// 会让 Swift 的类型检查器超时（`@Published` 数组 + 泛型链 + 闭包叠在一起）。
    public func meeting(withID id: UUID) -> Meeting? {
        meetings.first { $0.id == id }
    }

    public func update(_ meeting: Meeting) {
        guard let index = meetings.firstIndex(where: { $0.id == meeting.id }) else { return }
        meetings[index] = meeting
    }

    // MARK: - API Key

    public func initializeAPIKey() async {
        // 优先用 Keychain 里用户覆盖的值，其次用构建期内置的默认值
        if let saved = keychain.read(), !saved.isEmpty {
            await client.setAPIKey(saved)
            apiKeyStatus = keyStatus(for: saved, normal: "已使用你在设置中保存的 Key")
        } else {
            await client.setAPIKey(Config.defaultAPIKey)
            apiKeyStatus = keyStatus(for: Config.defaultAPIKey, normal: "已使用内置 Key")
        }
        isKeyConfigured = await client.hasKey()
    }

    /// 根据 key 的类型生成状态文案。
    ///
    /// 订阅套餐 Key（`sk-cp-`）必须单独提示：它看着「配好了」，但付不了
    /// ASR / 纪要的调用费，表现是每发一次请求就报一次 1008。
    /// 不说清楚的话，用户会以为余额不足或者程序有 bug。
    private func keyStatus(for key: String, normal: String) -> String {
        if key.isEmpty { return "未配置 API Key，请到设置中填写" }
        if Config.isSubscriptionKey(key) {
            return "⚠️ 这是订阅套餐 Key，不能用于转写和纪要调用（会返回 1008）。请换成按量付费 API Key。"
        }
        return normal
    }

    public func saveAPIKey(_ key: String) async {
        keychain.save(key)
        await client.setAPIKey(key)
        isKeyConfigured = await client.hasKey()
        apiKeyStatus = keyStatus(for: key, normal: key.isEmpty ? "未配置 API Key" : "已使用你在设置中保存的 Key")
    }

    public func resetAPIKeyToDefault() async {
        keychain.delete()
        await client.setAPIKey(Config.defaultAPIKey)
        isKeyConfigured = await client.hasKey()
        apiKeyStatus = keyStatus(for: Config.defaultAPIKey, normal: "已使用内置 Key")
    }

    public func hasKey() async -> Bool {
        await client.hasKey()
    }

    /// 测试当前 Key 是否可用。成功返回服务端的回复，失败抛错（错误文案已做过分类）。
    @discardableResult
    public func testAPIConnection() async throws -> String {
        try await client.testConnection()
    }

    // MARK: - 导入

    public func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // 上传前明确告知：音频会**整段**发到 MiniMax 云端做识别。
        //
        // 闸门放在 `importFiles` 里（而不是各个界面入口），是为了让**所有**导入路径
        // 都拦得住 —— 文件选择器、拖放、App 内录音，三个入口最终都走这里。
        // 裁员、绩效这类对话含薪资、社保、个人处境，用户有权在上传前知道它要离开本机。
        if showUploadNotice {
            pendingUploadConsent = urls
            return
        }
        performImport(urls)
    }

    /// 用户确认「继续上传」后执行挂起的导入。
    public func confirmPendingUpload() {
        let urls = pendingUploadConsent ?? []
        pendingUploadConsent = nil
        guard !urls.isEmpty else { return }
        performImport(urls)
    }

    /// 用户取消挂起的导入。
    public func cancelPendingUpload() {
        pendingUploadConsent = nil
    }

    private func performImport(_ urls: [URL]) {
        // 场景在导入时就固定下来：这场会议是什么场景，以后重新生成纪要也按这个场景来
        let scene = self.scene
        for url in urls {
            var meeting = Meeting(title: url.deletingPathExtension().lastPathComponent,
                                  fileName: url.lastPathComponent,
                                  scene: scene.rawValue)
            // 源路径**在入队时就存**：App 在任务开始前被杀，
            // 重启后才知道该去哪个文件重新转写。
            // （放在 process() 里存就晚了 —— 那是队列真正跑起来之后的事。）
            meeting.sourcePath = url.path
            meetings.insert(meeting, at: 0)
            selectedMeetingID = meeting.id
            enqueue(meetingID: meeting.id, sourceURL: url)
        }
        importNotice = urls.count == 1
            ? "已加入队列：\(urls[0].lastPathComponent)"
            : "已加入队列：\(urls.count) 个文件"
        persist()
    }

    /// 处理已存在的录音文件（重新生成纪要等）。
    public func enqueue(meetingID: UUID, sourceURL: URL) {
        // 在入队时就固定精度：任务排队期间用户改了设置，也不影响已排队的这次
        let level = timestampLevel
        jobQueue.enqueue { [weak self] in
            await self?.process(meetingID: meetingID, sourceURL: sourceURL, timestampLevel: level)
        }
    }

    /// 只重跑纪要（转写已存在），用于断网后补生成。
    public func regenerateSummary(meetingID: UUID) {
        // 快捷键/菜单可能绕过按钮的禁用态；重复入队会并发调用模型、重复扣费。
        guard let meeting = meetings.first(where: { $0.id == meetingID }),
              !meeting.status.isBusy,
              !meeting.segments.isEmpty else { return }
        Task { [weak self] in
            await self?.summarizeOnly(meetingID: meetingID)
        }
    }

    /// 改这场会议的场景，并用已有转写重新分析。
    ///
    /// 为什么要有：场景决定要素口径和规则包，但导入时选错就没有复盘 tab，
    /// 事后也没有入口补救 —— 这是核心路径上最大的坑。
    /// 这里**不重新识别音频**，只重跑文本模型：成本是几分钱，不是 ASR 的钱。
    public func changeScene(meetingID: UUID, to scene: Config.Scene) {
        guard let index = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        guard meetings[index].sceneValue != scene else { return }
        guard !meetings[index].status.isBusy else { return }
        guard !meetings[index].segments.isEmpty else {
            updateStatus(meetingID,
                         errorMessage: "这场会议还没有转写内容，暂时不能切换场景。")
            return
        }

        // 旧纪要是按旧场景的口径生成的，不能继续挂在新场景下面。
        // 先清空再跑；如果新的一轮失败，界面显示「待生成」，而不是旧结论。
        meetings[index].scene = scene.rawValue
        meetings[index].summary = nil
        meetings[index].facts = []
        meetings[index].review = nil
        meetings[index].actionPlan = nil
        meetings[index].errorMessage = nil
        meetings[index].status = .summarizing
        meetings[index].stage = "按「\(scene.rawValue)」重新分析"
        meetings[index].progress = 0.8
        persist()

        jobQueue.enqueue { [weak self] in
            await self?.summarizeOnly(meetingID: meetingID)
        }
    }

    // MARK: - 处理流水线

    private func process(meetingID: UUID,
                         sourceURL: URL,
                         timestampLevel: Config.TimestampLevel) async {
        updateStatus(meetingID, status: .uploading, stage: "转写中", progress: 0.05)

        // 源路径存下来：转写失败时还能重试
        updateStatus(meetingID, sourcePath: sourceURL.path)

        var succeeded = false
        do {
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("mrec_\(meetingID.uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: workDir) }

            // 导入的 URL 需要沙盒授权才能读
            let scoped = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if scoped { sourceURL.stopAccessingSecurityScopedResource() }
                // 本 App 录的临时文件：成功后归档进 audio/（回放要用原声），
                // 失败要留在原地让用户重试；用户自己导入的文件不动。
                if succeeded, sourceURL.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
                    archiveRecording(meetingID: meetingID, from: sourceURL)
                }
            }

            let duration = (try? await AudioPrep.duration(of: sourceURL)) ?? 0
            updateStatus(meetingID, duration: duration)

            let slices = try await AudioPrep.slice(source: sourceURL, workDir: workDir)
            updateStatus(meetingID, stage: "转写中（\(slices.count) 段）")

            var chunkSegments: [[Segment]] = []
            var offsets: [Double] = []
            var mappings: [[String: String]?] = []

            for (index, slice) in slices.enumerated() {
                updateStatus(meetingID,
                             stage: "转写中（第 \(index + 1)/\(slices.count) 段）",
                             progress: 0.1 + 0.6 * Double(index) / Double(slices.count))

                let data = try Data(contentsOf: slice.url)
                let mime = AudioPrep.mimeType(for: slice.url)
                let response = try await client.transcribe(audio: data,
                                                           filename: slice.url.lastPathComponent,
                                                           mimeType: mime,
                                                           timestampLevel: timestampLevel.rawValue)
                chunkSegments.append(response.segments ?? [])
                offsets.append(slice.offset)

                if index == 0 {
                    mappings.append(nil)
                } else {
                    let baseline = SpeakerAligner.profiles(from: chunkSegments[0])
                    let current = SpeakerAligner.profiles(from: response.segments ?? [])
                    let mapping = (try? await client.alignSpeakers(baseline: baseline, chunk: current)) ?? [:]
                    mappings.append(mapping)
                }
            }

            let merged = SpeakerAligner.merge(chunks: chunkSegments, offsets: offsets, mappings: mappings)
            // 转写完成就落盘：中途退出/App 被杀也不丢已识别的内容
            updateStatus(meetingID, progress: 0.75, segments: merged, duration: duration,
                         timestampLevel: timestampLevel.rawValue, persistNow: true)
            // 转写已成功，源文件不再需要（失败时保留以便重试）
            succeeded = true

            // 字幕：直接用转写片段在本地生成 SRT。
            // 以前是再调一次 ASR（response_format=srt）把同一段音频重新识别一遍，
            // 等于把 ASR 费用翻倍（1 小时会议 ¥2.5 → ¥5），而且字幕偶尔会和正文对不上。
            // 字级模式下按聚合后的句子行生成 —— 一字一条的字幕没法看。
            let srtSegments = timestampLevel == .word
                ? SegmentAggregator.lines(from: merged).map(\.asSegment)
                : merged
            let srt = SubtitleRenderer.srt(from: srtSegments)
            if !srt.isEmpty {
                updateStatus(meetingID, subtitle: srt)
            }

            // 纪要
            await summarizeOnly(meetingID: meetingID,
                                segmentsOverride: merged,
                                wordLevel: timestampLevel == .word)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            updateStatus(meetingID, status: .failed, stage: "失败", errorMessage: message)
        }
    }

    private func summarizeOnly(meetingID: UUID,
                               segmentsOverride: [Segment]? = nil,
                               wordLevel: Bool? = nil) async {
        guard let meeting = meetings.first(where: { $0.id == meetingID }) else { return }
        let segments = segmentsOverride ?? meeting.segments
        guard !segments.isEmpty else {
            updateStatus(meetingID, status: .failed, stage: "失败", errorMessage: "没有转写内容，无法生成纪要")
            return
        }
        // 字级模式下，喂给 LLM 的是聚合后的句子行：
        // 一万多个单字片段直接进 prompt，体积和 token 成本都会翻十几倍。
        let useWordLevel = wordLevel ?? meeting.isWordLevel
        updateStatus(meetingID, status: .summarizing, stage: "生成纪要中", progress: 0.85)

        let transcript = MarkdownRenderer.transcriptText(segments, aggregated: useWordLevel)
        do {
            // 用**这场会议自己的场景**，不是当前全局设置 ——
            // 否则改一次设置，之前所有会议的纪要风格都跟着变。
            let summary = try await client.summarizeLong(transcript: transcript, scene: meeting.sceneValue)
            // 主力模型过载时会自动降级，状态栏要如实显示这次实际用的哪个模型
            llmModelInUse = await client.lastUsedChatModel()
            // 纪要必须通过 updateStatus 写入：它切到主线程，@Published 才会刷新界面
            updateStatus(meetingID,
                         status: .done,
                         stage: "完成",
                         progress: 1.0,
                         summary: summary,
                         persistNow: true)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // 转写已完成，只是纪要失败 —— 保留转写，标记为可重试
            updateStatus(meetingID,
                         status: .needRetry,
                         stage: "纪要未生成",
                         progress: 0.75,
                         errorMessage: message,
                         persistNow: true)
            return
        }

        // 纪要成功之后才走要素 + 复盘。
        // 这两条链跟纪要**各自独立失败**：要素抽不出来，纪要照样能用。
        await extractFactsOnly(meetingID: meetingID, transcript: transcript)
    }

    /// 抽取事实要素（失败不影响已经生成的纪要）。
    private func extractFactsOnly(meetingID: UUID, transcript: String) async {
        guard let meeting = meetings.first(where: { $0.id == meetingID }) else { return }
        updateStatus(meetingID, stage: "提取事实要素中", progress: 0.9)
        do {
            let facts = try await client.extractFacts(transcript: transcript, scene: meeting.sceneValue)
            llmModelInUse = await client.lastUsedChatModel()
            updateStatus(meetingID, progress: 0.95, facts: facts, persistNow: true)
        } catch {
            // 要素失败不致命：纪要已经在手上了，界面照常可用
            print("[MeetingScribe] 要素抽取失败：\(error.localizedDescription)")
        }

        // 只有场景带规则包时才出复盘报告（裁员 / 绩效两个场景）
        guard let pack = RulePackLibrary.pack(for: meeting.sceneValue) else { return }
        await reviewOnly(meetingID: meetingID, transcript: transcript, pack: pack)
    }

    /// 生成复盘报告。
    ///
    /// 单独暴露一个公开入口，是为了让「复盘没生成出来」时能只重跑这一步，
    /// 不必把纪要和要素一起重做一遍（那要多花钱）。
    public func regenerateReview(meetingID: UUID) {
        guard let meeting = meetings.first(where: { $0.id == meetingID }),
              meeting.sceneValue.supportsReview,
              !meeting.status.isBusy,
              !meeting.segments.isEmpty else { return }
        Task { [weak self] in
            await self?.reviewOnly(meetingID: meetingID)
        }
    }

    private func reviewOnly(meetingID: UUID,
                            transcript: String? = nil,
                            pack: RulePack? = nil) async {
        guard let meeting = meetings.first(where: { $0.id == meetingID }) else { return }
        let scene = meeting.sceneValue
        guard let pack = pack ?? RulePackLibrary.pack(for: scene) else { return }
        let text = transcript
            ?? MarkdownRenderer.transcriptText(meeting.segments, aggregated: meeting.isWordLevel)

        updateStatus(meetingID, stage: "生成复盘报告中", progress: 0.97)
        do {
            let review = try await client.review(transcript: text, facts: meeting.facts, pack: pack)
            llmModelInUse = await client.lastUsedChatModel()
            // 行动方案是复盘的下游：用户看完报告要的是「接下来」。
            // 这一步失败**不报错** —— 本地兜底按清单生成索引，卡片永远不空，
            // 且 isFallback 会在界面上如实标注「模型未参与」。
            updateStatus(meetingID, stage: "整理行动方案中", progress: 0.99)
            let plan: ActionPlan
            if let generated = try? await client.makeActionPlan(review: review, pack: pack) {
                plan = generated
            } else {
                plan = ActionPlanBuilder.localFallback(review: review, pack: pack)
            }
            updateStatus(meetingID, stage: "完成", progress: 1.0,
                         review: review, actionPlan: plan, persistNow: true)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // 复盘失败也不致命：纪要和要素都还在
            updateStatus(meetingID, stage: "完成", progress: 1.0,
                         errorMessage: "复盘报告未生成：\(message)", persistNow: true)
        }
    }

    /// 正在生成行动方案的会议。
    ///
    /// 生成要走一次模型调用（几十秒到几分钟），界面上必须有反馈 ——
    /// 之前点了按钮卡片一直空着，用户不知道是卡住了还是根本没点上。
    @Published public var generatingPlanMeetingIDs: Set<UUID> = []

    /// 为**已有复盘**生成（或重新生成）行动方案。
    ///
    /// 之前 guard 里带 `meeting.actionPlan == nil`，意思是**只能生成一次**：
    /// 复盘重跑之后行动方案就再也刷新不了，两边口径会打架。
    public func generateActionPlan(meetingID: UUID) {
        guard let meeting = meetings.first(where: { $0.id == meetingID }),
              let review = meeting.review,
              !meeting.status.isBusy else { return }
        guard let pack = RulePackLibrary.pack(id: review.rulePackID) else { return }
        guard !generatingPlanMeetingIDs.contains(meetingID) else { return }
        generatingPlanMeetingIDs.insert(meetingID)
        // 走串行队列：这也是一次模型调用，不能和队列里的转写并发。
        jobQueue.enqueue { [weak self] in
            guard let self else { return }
            defer { self.generatingPlanMeetingIDs.remove(meetingID) }
            let plan: ActionPlan
            if let generated = try? await self.client.makeActionPlan(review: review, pack: pack) {
                plan = generated
            } else {
                plan = ActionPlanBuilder.localFallback(review: review, pack: pack)
            }
            self.updateStatus(meetingID, actionPlan: plan, persistNow: true)
        }
    }

    // MARK: - 状态更新

    /// 更新会议状态。**必须在主线程调用**（`@Published` 只在主线程变更才触发 UI 刷新）。
    ///
    /// - Parameters:
    ///   - summary: 纪要内容。必须走这里 —— 直接改 `meetings[index].summary` 不会刷新界面。
    ///   - persistNow: 是否立刻落盘。落盘要在主线程做，否则读到的是还没更新的数组。
    private func updateStatus(_ id: UUID,
                              status: MeetingStatus? = nil,
                              stage: String? = nil,
                              progress: Double? = nil,
                              errorMessage: String? = nil,
                              segments: [Segment]? = nil,
                              duration: Double? = nil,
                              subtitle: String? = nil,
                              summary: Summary? = nil,
                              sourcePath: String? = nil,
                              timestampLevel: String? = nil,
                              facts: [Fact]? = nil,
                              review: Review? = nil,
                              actionPlan: ActionPlan? = nil,
                              persistNow: Bool = false) {
        if Thread.isMainThread {
            applyUpdate(id: id, status: status, stage: stage, progress: progress,
                        errorMessage: errorMessage, segments: segments, duration: duration,
                        subtitle: subtitle, summary: summary, sourcePath: sourcePath,
                        timestampLevel: timestampLevel, facts: facts, review: review,
                        actionPlan: actionPlan, persistNow: persistNow)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.applyUpdate(id: id, status: status, stage: stage, progress: progress,
                                  errorMessage: errorMessage, segments: segments, duration: duration,
                                  subtitle: subtitle, summary: summary, sourcePath: sourcePath,
                                  timestampLevel: timestampLevel, facts: facts, review: review,
                                  actionPlan: actionPlan, persistNow: persistNow)
            }
        }
    }

    private func applyUpdate(id: UUID,
                             status: MeetingStatus?,
                             stage: String?,
                             progress: Double?,
                             errorMessage: String?,
                             segments: [Segment]?,
                             duration: Double?,
                             subtitle: String?,
                             summary: Summary?,
                             sourcePath: String?,
                             timestampLevel: String?,
                             facts: [Fact]?,
                             review: Review?,
                             actionPlan: ActionPlan?,
                             persistNow: Bool) {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return }
        if let status { meetings[index].status = status }
        if let stage { meetings[index].stage = stage }
        if let progress { meetings[index].progress = progress }
        if let errorMessage {
            meetings[index].errorMessage = errorMessage
        } else if status == .done {
            // 成功了就清掉上一轮的报错 —— 否则重试成功后旧错误还留着
            meetings[index].errorMessage = nil
        }
        if let segments { meetings[index].segments = segments }
        if let duration { meetings[index].duration = duration }
        if let subtitle { meetings[index].subtitle = subtitle }
        if let summary { meetings[index].summary = summary }
        if let sourcePath { meetings[index].sourcePath = sourcePath }
        if let timestampLevel { meetings[index].timestampLevel = timestampLevel }
        if let facts { meetings[index].facts = facts }
        if let review { meetings[index].review = review }
        if let actionPlan { meetings[index].actionPlan = actionPlan }
        if persistNow { persist() }
    }

    /// 重试转写（转写失败时用；源文件仍在则可重试）。
    public func retryTranscribe(meetingID: UUID) {
        guard let meeting = meetings.first(where: { $0.id == meetingID }) else { return }
        guard !meeting.status.isBusy else { return }
        guard let path = meeting.sourcePath,
              FileManager.default.fileExists(atPath: path) else {
            updateStatus(meetingID, status: .failed, stage: "失败",
                         errorMessage: "源文件已不在，无法重新转写。请重新导入音频。")
            return
        }
        enqueue(meetingID: meetingID, sourceURL: URL(fileURLWithPath: path))
    }

    // MARK: - 音频归档 / 回放

    /// 本 App 录的音，转写成功后从临时目录移进 存储目录/audio/，并把 sourcePath 指过去。
    ///
    /// 之前是「成功即删」—— 纪要看着对但想回听原话时，音频已经没了。
    /// WAV 大约 110MB/小时，归档会占空间，但回放是复盘场景的硬需求。
    private func archiveRecording(meetingID: UUID, from sourceURL: URL) {
        let audioDir = storeDirectory.appendingPathComponent("audio", isDirectory: true)
        let dest = audioDir
            .appendingPathComponent(meetingID.uuidString)
            .appendingPathExtension(sourceURL.pathExtension)
        do {
            try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
            // 同一场会议重新转写成功后会再归档一次，先清掉旧文件
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: sourceURL, to: dest)
            updateStatus(meetingID, sourcePath: dest.path, persistNow: true)
        } catch {
            // 归档失败退回旧行为：删临时文件，别让大 WAV 淤在系统临时目录
            try? FileManager.default.removeItem(at: sourceURL)
        }
    }

    /// 这场会议有没有可回放的原始音频（播放条据此决定显示或隐藏）。
    ///
    /// 导入的文件只记路径、不复制 —— 用户把源文件移走或删掉后这里返回 nil，
    /// 界面上表现为播放条消失，而不是点了没反应。
    public func audioURL(for meeting: Meeting) -> URL? {
        guard let path = meeting.sourcePath, !path.isEmpty else { return nil }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// 停止播放并删除该会议的音频归档（用户导入的原文件不动）。
    private func deleteAudioArchive(for meeting: Meeting) {
        guard let path = meeting.sourcePath else { return }
        let audioDir = storeDirectory.appendingPathComponent("audio", isDirectory: true)
        let url = URL(fileURLWithPath: path)
        guard url.deletingLastPathComponent().path == audioDir.path else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - 说话人命名

    public func setSpeakerName(_ name: String, speaker: String, meetingID: UUID) {
        guard let index = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        if name.isEmpty {
            meetings[index].speakerNames.removeValue(forKey: speaker)
        } else {
            meetings[index].speakerNames[speaker] = name
        }
        persist()
    }

    /// 删除一个说话人：清掉他的自定义名字，并把他的所有发言从转写里移除。
    /// 删完后剩余说话人的编号会重新连续化，避免出现 S1、S3 这种断号；
    /// 自定义名字跟着编号一起迁移，否则会错位到别人头上。
    public func deleteSpeaker(_ speaker: String, meetingID: UUID) {
        guard let index = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        meetings[index].speakerNames.removeValue(forKey: speaker)
        meetings[index].segments.removeAll { $0.speaker == speaker }

        let (renumbered, mapping) = SpeakerAligner.renumberWithMapping(meetings[index].segments)
        meetings[index].segments = renumbered

        // 名字跟着新编号迁移：旧 S3 → 新 S2，就把 names["S3"] 挪到 names["S2"]
        var newNames: [String: String] = [:]
        for (oldID, newID) in mapping {
            if let name = meetings[index].speakerNames[oldID] {
                newNames[newID] = name
            }
        }
        meetings[index].speakerNames = newNames
        persist()
    }

    // MARK: - 重命名 / 删除会议

    /// 重命名会议。
    public func rename(meetingID: UUID, to newTitle: String) {
        guard let index = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        meetings[index].title = trimmed
        persist()
    }

    /// 删除会议，同时清掉它的导出文件和音频归档。
    public func remove(_ meeting: Meeting) {
        // 先停播放：PlayerBar 还持有这个会议的 AVPlayerItem，
        // 后删归档会让播放器对着已消失的文件报错。
        if playback.meetingID == meeting.id { playback.stop() }
        meetings.removeAll { $0.id == meeting.id }
        if selectedMeetingID == meeting.id {
            selectedMeetingID = meetings.first?.id
        }
        deleteAudioArchive(for: meeting)
        persist()
    }

    /// 让 AI 根据发言内容推测说话人的角色。
    public func inferSpeakerNames(meetingID: UUID) async {
        guard let meeting = meetings.first(where: { $0.id == meetingID }),
              !meeting.segments.isEmpty else { return }
        let transcript = MarkdownRenderer.transcriptText(meeting.segments)
        let prompt = """
        下面是一段会议转写，发言人是匿名的 S1/S2/S3。
        请根据每个人的发言内容，推测他们在这场会议里的角色或身份。

        \(transcript)

        只输出 JSON：{"names":{"S1":"产品经理","S2":"客户"}}
        推测不出来的就留空字符串。角色名用中文，不超过 6 个字。
        """
        do {
            let content = try await client.chat(prompt: prompt, jsonMode: true, maxTokens: 500)
            let cleaned = content.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            guard let data = cleaned.data(using: String.Encoding.utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let names = root["names"] as? [String: String] else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let index = self.meetings.firstIndex(where: { $0.id == meetingID }) else { return }
                for (speaker, name) in names where !name.isEmpty {
                    self.meetings[index].speakerNames[speaker] = name
                }
                self.persist()
            }
        } catch {
            // 命名失败不打扰用户，静默忽略
        }
    }

    // MARK: - 导出

    /// 导出失败的原因。
    ///
    /// 之前 5 个导出方法全是 `catch { return nil }` —— 磁盘满、目录没了、
    /// 没权限，用户点了**什么都没发生**，也不知道为什么。
    /// 现在失败会把原因写到这里，界面弹一次 toast。
    @Published public var exportError: String?

    /// 写文件并把失败原因记下来。
    private func write(_ text: String, base: String, ext: String) -> URL? {
        let url = uniqueURL(base: base, ext: ext)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            exportError = "导出失败：\(error.localizedDescription)"
            print("[MeetingScribe] 导出失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// 导出复盘报告（Markdown，带法条出处）。
    public func exportReview(_ meeting: Meeting) -> URL? {
        guard let review = meeting.review else {
            exportError = "这场会议还没有复盘报告可导出。"
            return nil
        }
        let pack = RulePackLibrary.pack(id: review.rulePackID)
        let text = MarkdownRenderer.reviewDocument(title: meeting.title,
                                                   review: review,
                                                   pack: pack,
                                                   facts: meeting.facts)
        return write(text, base: "\(meeting.title)-复盘", ext: "md")
    }

    public func exportMarkdown(_ meeting: Meeting) -> URL? {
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
                                            aggregated: meeting.isWordLevel)
        return write(text, base: meeting.title, ext: "md")
    }

    public func exportTranscript(_ meeting: Meeting) -> URL? {
        let text = MarkdownRenderer.transcriptText(meeting.segments,
                                                  speakerNames: meeting.speakerNames,
                                                  aggregated: meeting.isWordLevel)
        return write(text, base: meeting.title + "-转写", ext: "txt")
    }

    public func exportSubtitle(_ meeting: Meeting) -> URL? {
        guard let srt = meeting.subtitle else {
            exportError = "这场会议还没有生成字幕。"
            return nil
        }
        return write(srt, base: meeting.title, ext: "srt")
    }

    /// 把会议合并导出成一个 Markdown 文件。
    ///
    /// 合并而不是导出几十个文件 —— 复盘时常要横向对比多场会议的纪要，
    /// 一个文件里翻起来方便得多。
    ///
    /// - Parameter scope: `.all` 导**全部**会议；`.filtered` 只导当前搜索/排序下看到的那批。
    ///
    /// 之前这个方法固定用 `filteredMeetings` —— 于是菜单写着「导出列表中所有会议纪要」，
    /// 用户只要在搜索框里打一个字，导出结果就变成**搜索过滤后的那几场**，
    /// 甚至搜不到东西时直接返回 nil（点了完全没反应）。名字和行为对不上。
    public enum ExportScope {
        case all
        case filtered
    }

    public func exportAllMeetings(scope: ExportScope = .all) -> URL? {
        let source = scope == .all ? meetings : filteredMeetings
        let list = source.filter { $0.summary != nil }
        guard !list.isEmpty else {
            exportError = scope == .all
                ? "还没有任何带纪要的会议可以导出。"
                : "当前筛选结果里没有带纪要的会议。"
            return nil
        }
        let documents = list.map { meeting -> String in
            guard let summary = meeting.summary else { return "" }
            return MarkdownRenderer.document(title: meeting.title,
                                             fileName: meeting.fileName,
                                             duration: meeting.duration,
                                             segments: meeting.segments,
                                             summary: summary,
                                             speakerNames: meeting.speakerNames,
                                             aggregated: meeting.isWordLevel)
        }
        let text = documents.joined(separator: "\n\n---\n\n")
        let name = scope == .all ? "全部会议纪要" : "筛选结果纪要"
        return write(text, base: name, ext: "md")
    }

    private func uniqueURL(base: String, ext: String) -> URL {
        var url = outputDirectory.appendingPathComponent("\(base).\(ext)")
        var counter = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = outputDirectory.appendingPathComponent("\(base)_\(counter).\(ext)")
            counter += 1
        }
        return url
    }

    // MARK: - 持久化

    /// 持久化用的编解码器。日期用 ISO8601 —— 默认的 deferredToDate 期望数字，
    /// 换机器/手改文件时很容易出错，且整个数组解码失败会静默丢数据。
    private static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return e
    }

    private func loadPersisted() {
        guard let data = try? Data(contentsOf: storeURL) else {
            return
        }
        do {
            let decoded = try Self.makeDecoder().decode([Meeting].self, from: data)
            meetings = decoded.map { m in
                var m = m
                if m.status.isBusy {
                    // 上次退出时任务还在跑 —— 现在要区分「转写完了纪要没出」
                    // 和「压根没转写完」，两者的恢复动作完全不同：
                    // 前者该提示「重试生成纪要」，后者只能「重新转写」。
                    // 之前一律标成 needRetry，界面会引导用户去重试纪要，
                    // 而它根本没有转写内容 —— 点下去只会得到一句
                    // 「没有转写内容，无法生成纪要」。
                    if m.segments.isEmpty {
                        m.status = .failed
                        m.stage = "失败"
                        // 短句：侧栏只显示前 18 个字，长了会被截断成「…」。
                        // 完整说明在详情页和悬停提示里。
                        m.errorMessage = "处理被中断，转写未完成"
                    } else {
                        m.status = .needRetry
                        m.stage = "待生成纪要"
                    }
                }
                return m
            }
            // 启动后自动选中**最新的一条**，右侧才有内容可看。
            // 用 createdAt 排序而不是数组顺序 —— 数组顺序取决于当初怎么插入的，
            // 和侧栏默认的「最近优先」排序对不上，会出现「选中的那条不在列表最上面」。
            if selectedMeetingID == nil {
                selectedMeetingID = meetings.max(by: { $0.createdAt < $1.createdAt })?.id
            }
        } catch {
            // 解码失败不要静默丢数据：备份坏文件，让用户知道出了什么事
            let backup = storeURL.deletingPathExtension().appendingPathExtension("corrupt.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: storeURL, to: backup)
            loadError = "读取历史记录失败，已将损坏文件备份到 \(backup.lastPathComponent)"
        }
    }

    /// 落盘。**必须在主线程调用** —— 后台线程读到的 `meetings` 可能还没被
    /// `updateStatus` 的异步主线程更新覆盖，会存下过期的状态。
    public func persist() {
        if Thread.isMainThread {
            writeStore()
        } else {
            DispatchQueue.main.async { [weak self] in self?.writeStore() }
        }
    }

    private func writeStore() {
        guard let data = try? Self.makeEncoder().encode(meetings) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
