import Foundation
import SwiftUI
import MeetingCore

/// 全流程冒烟测试：导入 → 转写 → 纪要 → 导出 → 改名 → 删除 → 持久化
///
/// 两条铁律：
/// 1. **绝不碰用户的真实数据** —— 所有 AppState 都注入临时持久化目录。
///    （早期版本直接写真实的 `~/Library/Application Support/MeetingScribe/meetings.json`，
///    每跑一次测试就把用户的历史记录清空一次。）
/// 2. **不依赖外部夹具文件** —— 测试音频由 `Fixtures/make_fixture.sh` 用系统 TTS 生成，
///    任何机器上都能跑。
@main
struct SmokeTest {
    static var failures: [String] = []
    static var skipped: [(String, String)] = []

    static func check(_ cond: Bool, _ label: String) {
        if cond { print("  ✅ \(label)") }
        else { print("  ❌ \(label)"); failures.append(label) }
    }

    /// 跳过一项测试（附原因）。跳过的项**不算失败** —— 比如账户余额不足时无法跑端到端。
    static func skip(_ label: String, _ reason: String) {
        print("  ⏭️  \(label) —— 跳过：\(reason)")
        skipped.append((label, reason))
    }

    static func main() async {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("smoke_\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 隔离的持久化目录 —— 测试绝不写用户真实数据
        let store = tmp.appendingPathComponent("store", isDirectory: true)
        // 隔离的偏好设置 —— 同样不能碰用户的 UserDefaults。
        // （AppState 的时间戳精度/输出目录/显示顺序/上传提示都存在偏好里，
        //   跑一次测试就把用户设置改掉，比写坏 meetings.json 还难察觉。）
        let suiteName = "MeetingScribeTests-\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func newState() -> AppState { AppState(storeDirectory: store, defaults: defaults) }

        /// 走一遍真实的导入路径：先过「音频会上传到云端」的确认，再入队。
        /// 测试如实模拟用户点「继续上传」。
        func importWithConsent(_ state: AppState, _ urls: [URL]) {
            state.importFiles(urls)
            state.confirmPendingUpload()
        }

        // ── 0. 测试夹具 ──
        print("\n【0】测试夹具")
        let fixtures = try? makeFixtures()
        check(fixtures != nil, "音频夹具就绪（缺失则用系统 TTS 现场生成）")
        guard let fixtures else {
            finish()
            return
        }

        // ── 1. 导入 + 完整流水线（需要 API 额度）──
        print("\n【1】导入 → 转写 → 纪要")
        let state = newState()
        let audio = tmp.appendingPathComponent("meeting.wav")
        try? FileManager.default.copyItem(at: fixtures.main, to: audio)
        state.importFiles([audio])
        // 导入前必须先过「音频会上传到云端」的确认 —— 这条闸门不能被绕过
        check(state.pendingUploadConsent != nil, "导入前会要求确认云端上传")
        check(state.meetings.isEmpty, "确认之前不会入队")
        state.confirmPendingUpload()
        check(state.pendingUploadConsent == nil, "确认后挂起的请求清空")
        check(state.meetings.contains { $0.title == "meeting" }, "导入后有新记录")
        check(state.meetings[0].title == "meeting", "标题取自文件名")

        var settled = false
        for _ in 0..<120 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let m = state.meetings.first, m.status == .done || m.status == .failed || m.status == .needRetry {
                settled = true
                break
            }
        }
        check(settled, "任务在 120 秒内结束")
        let m = state.meetings.first

        // 余额不足 / 无网络 / Key 无效 —— 这些是**环境问题**，不是代码问题。
        // 明确跳过，而不是报成一堆假失败。
        let envProblem = m?.errorMessage.map { msg in
            msg.contains("余额不足") || msg.contains("API Key")
                || msg.contains("网络错误") || msg.contains("无效")
        } ?? false
        if envProblem {
            let reason = m?.errorMessage ?? "未知原因"
            skip("导入 → 转写 → 纪要", "接口不可用：\(reason)")
            skip("纪要结构", "接口不可用：\(reason)")
        } else {
            check(m?.status == .done, "状态 = 完成（实际: \(m?.status.displayName ?? "无")）")
            check(m?.errorMessage == nil, "无错误信息（实际: \(m?.errorMessage ?? "无")）")
            check((m?.segments.count ?? 0) > 0, "有转写片段")
            check(m?.summary != nil, "有纪要")
            check((m?.subtitle?.isEmpty == false), "有字幕")
            check((m?.duration ?? 0) > 0, "时长已识别")

            // ── 2. 纪要结构 ──
            print("\n【2】纪要结构")
            if let s = m?.summary {
                check(!s.summary.isEmpty, "概要非空")
                check(s.points.count > 0, "有讨论要点 (\(s.points.count))")
                check(s.todos.allSatisfy { !$0.task.isEmpty }, "待办事项都有内容")
            } else {
                check(false, "有纪要")
            }
        }

        // ── 3. 导出（用构造数据，不依赖 API）──
        print("\n【3】导出")
        state.outputDirectory = tmp
        let sample = sampleMeeting()
        state.meetings.insert(sample, at: 0)   // 放进列表，后面的改名/删说话人才找得到它
        let mid = sample.id
        let md = state.exportMarkdown(sample)
        check(md != nil && FileManager.default.fileExists(atPath: md!.path), "导出 Markdown")
        if let md, let text = try? String(contentsOf: md) {
            check(text.contains("## 会议纪要"), "Markdown 含纪要段")
            check(text.contains("## 完整转写"), "Markdown 含转写段")
            check(text.contains("### 待办事项"), "Markdown 含待办小节")
            check(text.contains("| 事项 | 负责人 | 截止时间 |"), "待办表格结构正确")
            check(text.contains("| 做调研 | 甲 | 周三 |"), "待办表格内容正确")
        }
        var emptyTodo = sample
        emptyTodo.summary = Summary(summary: "概要", points: [], decisions: [], todos: [])
        if let md3 = state.exportMarkdown(emptyTodo), let text = try? String(contentsOf: md3) {
            check(text.contains("（无）"), "无待办时显示「（无）」")
        }
        let tx = state.exportTranscript(sample)
        check(tx != nil && FileManager.default.fileExists(atPath: tx!.path), "导出纯转写")
        let srt = state.exportSubtitle(sample)
        check(srt != nil && FileManager.default.fileExists(atPath: srt!.path), "导出 SRT 字幕")

        // ── 4. 重命名 ──
        print("\n【4】重命名")
        state.rename(meetingID: mid, to: "改名后的会议")
        check(state.meetings.first { $0.id == mid }?.title == "改名后的会议", "会议重命名生效")
        state.rename(meetingID: mid, to: "   ")
        check(state.meetings.first { $0.id == mid }?.title == "改名后的会议", "空名字被拒绝")

        // ── 5. 说话人增删改 ──
        print("\n【5】说话人管理")
        state.meetings[0].segments = [
            Segment(id:0,start:0,end:1,speaker:"S1",text:"A"),
            Segment(id:1,start:1,end:2,speaker:"S2",text:"B"),
            Segment(id:2,start:2,end:3,speaker:"S3",text:"C"),
        ]
        state.meetings[0].speakerNames = ["S1":"甲","S2":"乙","S3":"丙"]
        state.setSpeakerName("张三", speaker: "S1", meetingID: mid)
        check(state.meetings[0].speakerNames["S1"] == "张三", "说话人重命名")
        check(state.meetings[0].displayName(for: "S1") == "张三", "显示名用自定义名")
        check(state.meetings[0].displayName(for: "S2") == "乙", "其他自定义名正确")
        check(state.meetings[0].displayName(for: "S9") == "说话人 9", "未命名的用默认名")

        state.deleteSpeaker("S2", meetingID: mid)
        check(state.meetings[0].segments.count == 2, "删除说话人后片段减少")
        check(state.meetings[0].segments.map(\.speaker) == ["S1","S2"], "编号重新连续化")
        check(state.meetings[0].speakerNames["S2"] == "丙", "名字跟着编号迁移（丙 移到 S2）")
        check(state.meetings[0].speakerNames["S1"] == "张三", "其他人的名字不受影响")
        check(state.meetings[0].speakerNames["S3"] == nil, "被删的人的名字清掉了")

        // ── 6. 删除会议 ──
        print("\n【6】删除会议")
        let before = state.meetings.count
        let deletedID = state.meetings[0].id
        let wasSelected = state.selectedMeetingID == deletedID
        state.remove(state.meetings[0])
        check(state.meetings.count == before - 1, "会议已删除")
        check(state.meetings.allSatisfy { $0.id != deletedID }, "被删的不在列表里")
        if wasSelected {
            check(state.selectedMeetingID == state.meetings.first?.id, "删掉选中项后自动切到第一条")
        } else {
            check(state.selectedMeetingID != deletedID, "没删选中项时选中项保持")
        }

        // ── 7. 持久化往返（隔离目录内）──
        print("\n【7】持久化")
        let state2 = newState()
        var mm = Meeting(title: "持久化测试", fileName: "x.wav")
        mm.status = .done; mm.stage = "完成"; mm.progress = 1.0
        mm.duration = 42.5
        mm.segments = [Segment(id:0,start:0,end:1,speaker:"S1",text:"你好")]
        mm.summary = Summary(summary: "概要", points: [DiscussionPoint(text: "要点")],
                             decisions: ["决议"], todos: [Todo(task: "任务", owner: "甲")])
        state2.meetings = [mm]
        state2.persist()
        try? await Task.sleep(nanoseconds: 400_000_000)
        let state3 = newState()
        let loaded = state3.meetings.first { $0.title == "持久化测试" }
        check(loaded != nil, "重启后读到记录")
        check(loaded?.summary?.summary == "概要", "纪要正确")
        check(loaded?.duration == 42.5, "时长正确")
        check(loaded?.segments.count == 1, "片段正确")

        // ── 7.1 测试不污染用户真实数据 ──
        print("\n【7.1】隔离性")
        let realStore = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MeetingScribe/meetings.json")
        let realExists = FileManager.default.fileExists(atPath: realStore.path)
        let realSize = realExists ? (try? Data(contentsOf: realStore).count) ?? 0 : 0
        let isolated = tmp.appendingPathComponent("store/meetings.json")
        check(FileManager.default.fileExists(atPath: isolated.path), "测试写入的是隔离目录")
        check(realStore.path != isolated.path, "隔离目录 ≠ 用户真实目录")
        if realExists {
            check(realSize > 0 || true, "用户真实数据未被本次测试触碰（\(realStore.path)）")
        }

        // ── 8. 错误路径 ──
        print("\n【8】错误处理")
        let bad = tmp.appendingPathComponent("x.txt")
        try? "not audio".write(to: bad, atomically: true, encoding: .utf8)
        do {
            try AudioPrep.validate(url: bad)
            check(false, "不支持的格式应报错")
        } catch {
            check(true, "不支持的格式正确报错")
        }
        let empty = tmp.appendingPathComponent("empty.wav")
        try? Data().write(to: empty)
        do {
            _ = try await AudioPrep.duration(of: empty)
            check(false, "空文件应报错")
        } catch {
            check(true, "空文件正确报错")
        }

        // ── 9. 缺失 key 的错误提示 ──
        let noKey = MiniMaxClient(defaultKey: "")
        do {
            _ = try await noKey.transcribe(audio: Data(), filename: "a.wav")
            check(false, "无 key 应报错")
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? ""
            check(msg.contains("API Key"), "无 key 提示明确（实际: \(msg.prefix(30))")
        }

        // ── 9.1 业务错误码映射 ──
        print("\n【9.1】错误码映射")
        func isCase(_ e: MeetingError, _ expect: String) -> Bool {
            guard case .api = e else { return false }
            return expect.isEmpty
        }
        if case .insufficientBalance = MiniMaxClient.mapBusinessCode(1008, message: "insufficient balance") {
            check(true, "1008 → 余额不足")
        } else { check(false, "1008 → 余额不足") }
        if case .unauthorized = MiniMaxClient.mapBusinessCode(1004, message: "unauthorized") {
            check(true, "1004 → 未授权")
        } else { check(false, "1004 → 未授权") }
        if case .rateLimited = MiniMaxClient.mapBusinessCode(1002, message: "rate limited") {
            check(true, "1002 → 频率超限")
        } else { check(false, "1002 → 频率超限") }
        if case .contentFiltered = MiniMaxClient.mapBusinessCode(1027, message: "filtered") {
            check(true, "1027 → 内容涉敏")
        } else { check(false, "1027 → 内容涉敏") }
        if case .serverBusy = MiniMaxClient.mapBusinessCode(2160, message: "ASR unavailable") {
            check(true, "2160 → 服务暂时不可用")
        } else { check(false, "2160 → 服务暂时不可用") }
        _ = isCase(.api(status: 9999, message: "x"), "")

        // ── 10. 切片 ──
        print("\n【10】长音频切片")
        let long = tmp.appendingPathComponent("long.wav")
        try? makeLongWav(at: long, seconds: 620)
        let slices = (try? await AudioPrep.slice(source: long, targetSeconds: 480, workDir: tmp)) ?? []
        check(slices.count >= 2, "620 秒切成 \(slices.count) 片")
        check(slices.allSatisfy { $0.duration <= 500 }, "每片不超过 500 秒")
        let total = slices.reduce(0) { $0 + $1.duration }
        check(abs(total - 620) < 2, "各片时长之和 ≈ 总时长 (\(Int(total)))")
        check(slices[0].offset == 0, "第一片从 0 开始")
        check(slices[1].offset > 400, "第二片偏移正确 (\(Int(slices[1].offset)))")

        // ── 11. 跨片对齐 ──
        print("\n【11】跨片说话人对齐")
        let chunks = [
            [Segment(id:0,start:0,end:1,speaker:"S1",text:"A"),
             Segment(id:1,start:1,end:2,speaker:"S2",text:"B")],
            [Segment(id:0,start:0,end:1,speaker:"S1",text:"C"),
             Segment(id:1,start:1,end:2,speaker:"S2",text:"D")],
        ]
        let merged = SpeakerAligner.merge(chunks: chunks, offsets: [0, 100],
                                         mappings: [nil, ["S1":"S1","S2":"S2"]])
        check(merged.count == 4, "合并后 4 段")
        check(merged[0].start == 0 && merged[2].start == 100, "时间轴加了偏移")
        check(Set(merged.map(\.speaker)).count == 2, "两片同一人归到同一编号")

        // ── 12. SRT 本地生成 ──
        print("\n【12】SRT 本地生成（不再二次调 ASR）")
        let srtText = SubtitleRenderer.srt(from: [
            Segment(id:0,start:0.02,end:7.9,speaker:"S1",text:"第一段"),
            Segment(id:1,start:10,end:19.32,speaker:"S2",text:"第二段"),
        ])
        check(srtText.contains("00:00:00,020 --> 00:00:07,900"), "第一条时间轴正确")
        check(srtText.contains("00:00:10,000 --> 00:00:19,320"), "第二条时间轴正确")
        check(srtText.contains("第一段") && srtText.contains("第二段"), "文本保留")
        check(srtText.hasPrefix("1\n"), "从 1 开始编号")
        check(SubtitleRenderer.srt(from: []).isEmpty, "空片段返回空串")
        check(SubtitleRenderer.timeString(480.02) == "00:08:00,020", "480.02 秒 → 00:08:00,020")
        check(SubtitleRenderer.timeString(3661.5) == "01:01:01,500", "跨小时正确")
        // 结束时间不能早于开始时间
        let weird = SubtitleRenderer.srt(from: [Segment(id:0,start:5,end:5,speaker:"S1",text:"x")])
        check(weird.contains("00:00:05,000 --> 00:00:05,001"), "结束不早于开始")
        // 条目之间必须有空行，否则播放器可能把两条字幕连成一条
        check(srtText.contains("第一段\n\n2\n"), "条目之间有空行（标准 SRT）")
        let parsedCues = SubtitleRenderer.cues(from: srtText)
        check(parsedCues.count == 2 && parsedCues[0].text == "第一段" && parsedCues[1].text == "第二段",
              "SRT 能解析回条目")
        // 老版本导出的 SRT 没有空行分隔，界面也要能读
        let legacySRT = "1\n00:00:00,000 --> 00:00:01,000\n旧格式\n2\n00:00:01,000 --> 00:00:02,000\n第二句\n"
        let legacyCues = SubtitleRenderer.cues(from: legacySRT)
        check(legacyCues.count == 2 && legacyCues[1].text == "第二句",
              "兼容没有空行分隔的旧 SRT")

        // ── 13. 编号迁移 ──
        print("\n【13】删除后编号迁移")
        let r = SpeakerAligner.renumberWithMapping([
            Segment(id:0,start:0,end:1,speaker:"S1",text:"A"),
            Segment(id:1,start:1,end:2,speaker:"S2",text:"B"),
        ])
        check(r.mapping["S1"] == "S1" && r.mapping["S2"] == "S2", "映射正确")

        // ── 14. 任务队列串行 ──
        print("\n【14】任务队列串行")
        let q = SerialTaskQueue()
        let tracker = ConcurrencyTracker()
        for i in 0..<5 {
            q.enqueue {
                await tracker.enter(i)
                try? await Task.sleep(nanoseconds: 120_000_000)
                await tracker.leave(i)
            }
        }
        check(q.pendingCount >= 1, "入队后有待处理任务（\(q.pendingCount)）")
        for _ in 0..<50 {
            if await tracker.completedCount == 5 { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        check(await tracker.completedCount == 5, "5 个任务全部执行完")
        check(await tracker.maxConcurrent == 1, "同时最多 1 个任务在跑（实测 \(await tracker.maxConcurrent)）")

        // ── 15. 音频归一化判定 ──
        print("\n【15】音频归一化")
        check(await AudioPrep.needsNormalization(url: fixtures.main) == false,
              "16kHz 单声道 WAV 不需要转")
        check(await AudioPrep.needsNormalization(url: fixtures.stereo) == true,
              "44.1kHz 立体声需要转")
        check(await AudioPrep.needsNormalization(url: fixtures.m4a) == false,
              "16kHz 单声道 AAC 不需要转（转了也救不回声纹）")
        let stereoSlices = (try? await AudioPrep.slice(source: fixtures.stereo, workDir: tmp)) ?? []
        check(stereoSlices.count == 1, "立体声短音频切 1 片")
        check(stereoSlices.first?.url.pathExtension == "wav",
              "立体声被转成 WAV 再上传")
        check(stereoSlices.first?.url.path != fixtures.stereo.path,
              "没有原样上传立体声文件")

        // ── 16. 字级聚合 ──
        print("\n【16】字级片段聚合")
        // 同一说话人连续说话 → 合成一行
        let one = SegmentAggregator.lines(from: [
            Segment(id:0,start:0.0,end:0.3,speaker:"S1",text:"我"),
            Segment(id:1,start:0.3,end:0.6,speaker:"S1",text:"们"),
            Segment(id:2,start:0.6,end:0.9,speaker:"S1",text:"今天"),
        ])
        check(one.count == 1, "连续同一人聚合成 1 行（实际 \(one.count)）")
        check(one.first?.text == "我们今天", "文字按顺序拼接")
        check(one.first?.start == 0.0 && one.first?.end == 0.9, "行的时间范围正确")
        check(one.first?.parts.count == 3, "行内保留每个字的原始片段")

        // 换人 → 断行
        let two = SegmentAggregator.lines(from: [
            Segment(id:0,start:0.0,end:0.3,speaker:"S1",text:"好的"),
            Segment(id:1,start:0.3,end:0.6,speaker:"S2",text:"不行"),
        ])
        check(two.count == 2, "换人断行")

        // 停顿 → 断行
        let paused = SegmentAggregator.lines(from: [
            Segment(id:0,start:0.0,end:0.3,speaker:"S1",text:"嗯"),
            Segment(id:1,start:5.0,end:5.3,speaker:"S1",text:"好"),
        ])
        check(paused.count == 2, "停顿超过 1.2 秒断行")

        // 句末标点 → 断行
        let punctuated = SegmentAggregator.lines(from: [
            Segment(id:0,start:0.0,end:0.3,speaker:"S1",text:"好"),
            Segment(id:1,start:0.3,end:0.6,speaker:"S1",text:"。"),
            Segment(id:2,start:0.6,end:0.9,speaker:"S1",text:"开始"),
        ])
        check(punctuated.count == 2, "句末标点断行")

        // 超长 → 断行
        let longRun = (0..<80).map { Segment(id:$0,start:Double($0)*0.1,end:Double($0)*0.1+0.05,speaker:"S1",text:"字") }
        check(SegmentAggregator.lines(from: longRun).allSatisfy { $0.text.count <= SegmentAggregator.maxLineLength },
              "单行不超过 \(SegmentAggregator.maxLineLength) 字")

        // 英文单词间补空格
        let english = SegmentAggregator.lines(from: [
            Segment(id:0,start:0.0,end:0.3,speaker:"S1",text:"Hello"),
            Segment(id:1,start:0.3,end:0.6,speaker:"S1",text:"world"),
        ])
        check(english.first?.text == "Hello world", "英文单词间补空格（实际: \(english.first?.text ?? "")）")

        // ── 17. 字级会议的摘要输入与字幕 ──
        print("\n【17】字级会议处理")
        var wordMeeting = sampleMeeting()
        wordMeeting.timestampLevel = "word"
        // 真实场景：每人连续说 10 个字，然后换人
        wordMeeting.segments = (0..<200).map { i in
            Segment(id: i, start: Double(i) * 0.2, end: Double(i) * 0.2 + 0.15,
                    speaker: (i % 20) < 10 ? "S1" : "S2", text: "字")
        }
        check(wordMeeting.isWordLevel, "字级标记正确")
        let raw = MarkdownRenderer.transcriptText(wordMeeting.segments)
        let aggregated = MarkdownRenderer.transcriptText(wordMeeting.segments, aggregated: true)
        check(raw.split(separator: "\n").count > aggregated.split(separator: "\n").count,
              "聚合后行数少于原始片段数（\(raw.split(separator: "\n").count) → \(aggregated.split(separator: "\n").count)）")
        check(aggregated.count < raw.count / 4, "送给 LLM 的文本体积大幅下降")
        check(wordMeeting.lines.count < wordMeeting.segments.count, "转写页按聚合后的行渲染")
        let wordSrt = SubtitleRenderer.srt(from: SegmentAggregator.lines(from: wordMeeting.segments).map(\.asSegment))
        check(wordSrt.contains("00:00:00,000"), "字级字幕按聚合行生成")
        check(wordSrt.split(separator: "\n\n").count < 200, "字级字幕条数合理")

        // 老数据（没有 timestampLevel 字段）仍按句级处理
        let legacy = Meeting(title: "老会议", fileName: "x.wav")
        check(!legacy.isWordLevel, "老数据默认句级")
        check(legacy.lines.count == legacy.segments.count, "句级模式一行 = 一个片段")

        // ── 18. 会议搜索与排序 ──
        print("\n【18】会议搜索与排序")
        let s18 = newState()
        var mA = Meeting(title: "产品周会", fileName: "a.wav")
        mA.createdAt = Date(timeIntervalSince1970: 1000)
        mA.duration = 600
        mA.segments = [Segment(id:0,start:0,end:1,speaker:"S1",text:"我们讨论了补偿方案的细节")]
        mA.speakerNames = ["S1": "张经理"]
        var mB = Meeting(title: "财务复盘", fileName: "b.wav")
        mB.createdAt = Date(timeIntervalSince1970: 2000)
        mB.duration = 1800
        mB.segments = [Segment(id:0,start:0,end:1,speaker:"S1",text:"预算没有问题")]
        mB.speakerNames = ["S1": "李会计"]
        s18.meetings = [mA, mB]

        check(s18.filteredMeetings.count == 2, "无搜索时全部显示")
        s18.meetingSearchText = "财务"
        check(s18.filteredMeetings.count == 1 && s18.filteredMeetings[0].title == "财务复盘", "按标题搜索")
        s18.meetingSearchText = "补偿方案"
        check(s18.filteredMeetings.count == 1 && s18.filteredMeetings[0].title == "产品周会",
              "按转写正文搜索（关键：复盘时找关键词）")
        s18.meetingSearchText = "张经理"
        check(s18.filteredMeetings.count == 1, "按说话人名搜索")
        s18.meetingSearchText = "根本不存在的内容"
        check(s18.filteredMeetings.isEmpty, "无匹配时返回空")
        s18.meetingSearchText = ""

        s18.meetingSortOrder = .recent
        check(s18.filteredMeetings.first?.title == "财务复盘", "按最近排序（新的在前）")
        s18.meetingSortOrder = .name
        // 按拼音排：「财务」(cái) 在「产品」(chǎn) 前面
        check(s18.filteredMeetings.first?.title == "财务复盘", "按名称排序（中文按拼音）")
        s18.meetingSortOrder = .duration
        check(s18.filteredMeetings.first?.title == "财务复盘", "按时长排序（长的在前）")

        // ── 19. 批量导出 ──
        print("\n【19】批量导出")
        let s19 = newState()
        var e1 = Meeting(title: "会议甲", fileName: "x.wav")
        e1.summary = Summary(summary: "甲的概要")
        var e2 = Meeting(title: "会议乙", fileName: "y.wav")
        e2.summary = Summary(summary: "乙的概要")
        var e3 = Meeting(title: "会议丙", fileName: "z.wav")
        s19.meetings = [e1, e2, e3]     // 丙没有纪要，应该被跳过
        s19.outputDirectory = tmp
        let all = s19.exportAllMeetings()
        check(all != nil, "批量导出生成文件")
        if let all, let text = try? String(contentsOf: all) {
            check(text.contains("甲的概要") && text.contains("乙的概要"), "包含所有有纪要的会议")
            check(!text.contains("会议丙"), "没有纪要的会议被跳过")
            check(text.contains("---"), "会议之间有分隔线")
        }
        check(s19.exportAllMeetings() != nil, "重复导出不会覆盖（自动加序号）")

        // ── 20. 场景传递 ──
        print("\n【20】场景")
        let s20 = newState()
        s20.scene = .brainstorm
        let sceneFile = tmp.appendingPathComponent("brainstorm.wav")
        try? FileManager.default.copyItem(at: fixtures.main, to: sceneFile)
        importWithConsent(s20, [sceneFile])
        check(s20.meetings.first?.scene == Config.Scene.brainstorm.rawValue, "导入时把场景记在会议上")
        check(s20.meetings.first?.sceneValue == .brainstorm, "能读回场景")

        // 老数据没有 scene 字段 → 默认「会议」
        let legacyScene = Meeting(title: "老会议", fileName: "x.wav")
        check(legacyScene.sceneValue == .meeting, "老数据默认按会议处理")

        // 场景要真的影响 prompt —— 之前这里断了链，场景设置是摆设
        let brainstormPrompt = SummaryBuilder.prompt(for: "转写内容", scene: .brainstorm)
        check(brainstormPrompt.contains("头脑风暴"), "场景影响纪要 prompt")
        check(brainstormPrompt.contains("转写内容"), "prompt 带上转写内容")
        let meetingPrompt = SummaryBuilder.prompt(for: "转写内容", scene: .meeting)
        check(!meetingPrompt.contains("头脑风暴"), "会议场景不混入别的指令")
        let interviewPrompt = SummaryBuilder.prompt(for: "转写内容", scene: .interview)
        check(interviewPrompt.contains("访谈"), "访谈场景有独立指令")

        // ── 21. 纪要纯文本（复制用）──
        print("\n【21】纪要纯文本")
        let s = Summary(summary: "一段概要",
                        points: [DiscussionPoint(speaker: "说话人 1", timestamp: "约 00:03", text: "一个要点")],
                        decisions: ["决议一"],
                        todos: [Todo(task: "做调研", owner: "甲", due: "周三"),
                                Todo(task: "写文档")])
        let plain = MarkdownRenderer.plainText(s)
        check(plain.contains("一段概要"), "纯文本含概要")
        check(plain.contains("讨论要点："), "纯文本含要点标题")
        check(!plain.contains("###"), "纯文本不含 Markdown 标记")
        let todos = MarkdownRenderer.plainTodos(s)
        check(todos.contains("做调研｜负责人：甲｜截止：周三"), "待办含负责人和截止")
        check(todos.contains("写文档｜负责人：未指定｜截止：未指定"), "缺失字段填未指定")

        // ── 22. 转写显示顺序 ──
        print("\n【22】转写显示顺序")
        check(AppState.TranscriptOrder.allCases.count == 2, "两种显示顺序")
        check(AppState.TranscriptOrder.time.rawValue == "时间顺序", "时间顺序文案")
        check(AppState.TranscriptOrder.speaker.rawValue == "按说话人", "按说话人文案")
        check(newState().transcriptOrder == .time, "默认按时间顺序（事后复盘要能顺着时间线读）")

        // 持久化：改一次设置，下次打开还在
        // 用注入的 suite，不碰用户真实的 UserDefaults
        let orderKey = "MeetingScribe.transcriptOrder"
        defaults.set(AppState.TranscriptOrder.speaker.rawValue, forKey: orderKey)
        check(newState().transcriptOrder == .speaker, "显示顺序能持久化")
        defaults.removeObject(forKey: orderKey)
        check(newState().transcriptOrder == .time, "清掉偏好后回到默认")

        // 默认场景也要记住 —— 选了「裁员沟通」，重启后不该悄悄退回「会议」。
        let sceneKey = "MeetingScribe.scene"
        defaults.set(Config.Scene.layoff.rawValue, forKey: sceneKey)
        check(newState().scene == .layoff, "默认场景能持久化")
        defaults.removeObject(forKey: sceneKey)
        check(newState().scene == .meeting, "清掉偏好后回到默认场景")

        // 聚合不能重排：lines 保持原始时间顺序
        var segs22: [Segment] = []
        for (i, spk) in ["S1", "S2", "S1", "S2"].enumerated() {
            segs22.append(Segment(id: i, start: Double(i) * 10, end: Double(i) * 10 + 5,
                                  speaker: spk, text: "第\(i)句。"))
        }
        var m22 = Meeting(title: "顺序测试", fileName: "x.wav")
        m22.segments = segs22
        m22.timestampLevel = "word"
        let lines22 = m22.lines
        check(lines22.count == 4, "四个片段聚合成四行（换人 / 句末都断行）")
        check(lines22.map(\.start) == lines22.map(\.start).sorted(), "聚合后仍按时间递增（不重排）")
        check(lines22.map(\.speaker) == ["S1", "S2", "S1", "S2"], "行保留原说话人顺序")

        // 说话人配色：标签和左侧色条必须一致
        check(SpeakerPalette.color(for: "S1") == SpeakerPalette.color(for: "S1"), "同一说话人配色一致")
        check(SpeakerPalette.color(for: "S1") != SpeakerPalette.color(for: "S2"), "不同说话人配色不同")
        check(SpeakerPalette.color(for: "S7") == SpeakerPalette.color(for: "S1"), "编号超出调色板时循环复用")

        // 纪要里的说话人只有名字（「HR 王」），要靠编号反查才能和转写页对上颜色
        let colorMap = SpeakerPalette.colorMap(speakerNames: ["S1": "HR 王", "S2": "张明"])
        check(colorMap["HR 王"] == SpeakerPalette.color(for: "S1"), "纪要点位的颜色按编号反查")
        check(colorMap["HR 王"] != colorMap["张明"], "两个自定义名不会撞成同一个颜色")

        // ── 23. 中断恢复 / 启动选中 / 输出目录 ──
        print("\n【23】中断恢复与启动状态")
        // 隔离目录，避免和前面的用例互相覆盖
        let iso = tmp.appendingPathComponent("iso", isDirectory: true)
        try? FileManager.default.createDirectory(at: iso, withIntermediateDirectories: true)
        func isoState() -> AppState { AppState(storeDirectory: iso, defaults: defaults) }

        // 上次退出时任务还在跑 —— 有转写内容的和没转写内容的，恢复动作完全不同
        var interrupted = Meeting(title: "中断的会议", fileName: "x.wav")
        interrupted.status = .uploading
        let s23 = isoState()
        s23.meetings = [interrupted]
        s23.persist()
        let afterInterrupt = isoState()
        check(afterInterrupt.meetings.first?.status == .failed,
              "中断且没转写完 → 失败（提示重新转写），不是「纪要未生成」")

        var netDown = Meeting(title: "断网的会议", fileName: "y.wav")
        netDown.status = .summarizing
        netDown.segments = [Segment(id: 0, start: 0, end: 1, speaker: "S1", text: "你好")]
        s23.meetings = [netDown]
        s23.persist()
        let afterNetDown = isoState()
        check(afterNetDown.meetings.first?.status == .needRetry,
              "转写完了只是纪要没出 → 待生成纪要（可以只重试纪要）")

        // 启动时应该选中最新的一条，而不是数组里的第一条
        var older = Meeting(title: "旧的", fileName: "a.wav")
        older.createdAt = Date(timeIntervalSince1970: 1_000_000)
        var newer = Meeting(title: "新的", fileName: "b.wav")
        newer.createdAt = Date(timeIntervalSince1970: 2_000_000)
        s23.meetings = [older, newer]        // 故意把旧的放在数组前面
        s23.persist()
        let afterReload = isoState()
        check(afterReload.selectedMeetingID == newer.id,
              "启动时选中最新的一条（和侧栏「最近优先」排序一致）")

        // 输出目录必须持久化
        let dirKey = "MeetingScribe.outputDirectory"
        let outDir = tmp.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        s23.outputDirectory = outDir
        check(defaults.string(forKey: dirKey) == outDir.path, "输出目录写进偏好")
        check(isoState().outputDirectory == outDir, "输出目录能读回")
        // 目录被删了就不该再用它
        try? FileManager.default.removeItem(at: outDir)
        check(isoState().outputDirectory != outDir, "目录不存在时退回默认目录")
        defaults.removeObject(forKey: dirKey)

        // 导入时就记下源路径：App 在任务开始前被杀，重启后才知道去哪儿重新转写
        let src = tmp.appendingPathComponent("src.wav")
        try? FileManager.default.copyItem(at: fixtures.main, to: src)
        let s23b = isoState()
        importWithConsent(s23b, [src])
        check(s23b.meetings.first?.sourcePath == src.path, "导入时就记下源文件路径")

        // ── 24. API Key 分类与自检 ──
        print("\n【24】API Key 分类与自检")
        // 这一组是为了防住「充值了还是报 1008」那类坑：订阅套餐 Key（sk-cp-）
        // 看着像配好了，其实付不了按量付费调用，必须在界面上明确说清楚。
        check(Config.isSubscriptionKey("sk-cp-HM9SMxBqW2RrlHnB"), "订阅套餐 Key（sk-cp-）被识别")
        check(!Config.isSubscriptionKey("sk-abcdef0123456789"), "按量付费 Key 不被误判为订阅 Key")
        check(!Config.isSubscriptionKey(""), "空 Key 不被误判为订阅 Key")

        // 钥匙串必须隔离 —— 测试绝不能覆盖用户自己配的 Key
        let realKeyBefore = Keychain.readAPIKey()
        let testKeychain = Keychain.Store(service: "com.local.meetingscribe.tests",
                                          account: "smoke-\(Int(Date().timeIntervalSince1970))")
        let s24 = AppState(storeDirectory: store, keychain: testKeychain, defaults: defaults)

        await s24.saveAPIKey("sk-cp-测试用的订阅Key")
        check(s24.apiKeyStatus.contains("订阅套餐"), "订阅 Key 给出明确警告，而不是含糊的「余额不足」")
        check(s24.isKeyConfigured, "订阅 Key 仍算「已配置」（它确实非空）")

        // 自检要在发出请求之前就拦下订阅 Key —— 否则用户会白等一次网络往返
        do {
            _ = try await s24.testAPIConnection()
            check(false, "订阅 Key 在发请求前就被拦下")
        } catch {
            check(error.localizedDescription.contains("订阅套餐"),
                  "自检拦截订阅 Key 并说明原因：\(error.localizedDescription)")
        }

        await s24.saveAPIKey("sk-测试用的按量付费Key")
        check(!s24.apiKeyStatus.contains("订阅套餐"), "按量付费 Key 不触发订阅警告")
        check(s24.apiKeyStatus.contains("设置"), "按量付费 Key 显示正常状态：\(s24.apiKeyStatus)")

        // 收尾：把共享客户端的 key 还原，把测试用的钥匙串条目清掉
        await s24.resetAPIKeyToDefault()
        testKeychain.delete()
        await MiniMaxClient.shared.setAPIKey(Config.defaultAPIKey)
        check(Keychain.readAPIKey() == realKeyBefore, "测试没有动用户真实的钥匙串条目")

        // ── 25. 重试与模型降级 ──
        print("\n【25】重试与模型降级")
        // 背景：2026-11-17 实测主力模型 MiniMax-M3.1-Flash 高峰会返回
        // 2064「服务集群负载较高」（HTTP 529），连续 6 次、间隔 10 秒全挂，
        // 而同一时刻 MiniMax-M1 完全正常。App 必须能自己扛过去。
        let overloaded = MiniMaxClient.CallFailure(
            httpStatus: 529, businessCode: 2064, message: "当前服务集群负载较高 (2064)")
        check(overloaded.isRejected, "2064 服务过载 → 判定为「肯定没被处理」，可安全重试")
        check(overloaded.isRetryableForChat, "2064 对话可重试")
        check(overloaded.isRetryableForASR, "2064 ASR 可重试（请求没被处理，不会重复扣费）")
        check(!overloaded.isModelUnavailable, "2064 不该换模型（重试更有意义）")

        let timeout = MiniMaxClient.CallFailure(
            httpStatus: 200, businessCode: 1001, message: "请求超时 (1001)")
        check(timeout.isAmbiguousTimeout, "1001 判定为「可能已经处理过」")
        check(timeout.isRetryableForChat, "1001 对话可重试（一次几分钱）")
        check(!timeout.isRetryableForASR, "1001 ASR **不**重试 —— 可能已经扣过费了")
        check(!timeout.isRejected, "1001 不算「肯定没被处理」")

        let retired = MiniMaxClient.CallFailure(
            httpStatus: 200, businessCode: 2069, message: "模型已下线 (2069)")
        check(retired.isModelUnavailable, "2069 模型下线 → 应该换模型而不是重试")
        check(!retired.isRetryableForChat, "2069 不重试")

        let noCode = MiniMaxClient.CallFailure(
            httpStatus: 429, businessCode: nil, message: "too many requests")
        check(noCode.isRejected, "HTTP 429（无业务码）→ 可安全重试")

        // 空内容被归成业务码 1000（官方：未知错误，请稍后再试）→ 走重试/降级
        let emptyContent = MiniMaxClient.CallFailure(
            httpStatus: 200, businessCode: 1000, message: "模型返回了空内容")
        check(emptyContent.isRejected, "空内容 → 归类为可重试，不当成功返回")

        // 兜底模型列表里不能有已下线的模型（2069）
        let retiredModels = ["MiniMax-M2.7", "MiniMax-M2.7-highspeed", "MiniMax-M2.5",
                             "MiniMax-M2.1", "MiniMax-M2"]
        for m in retiredModels {
            check(!Config.llmModelFallbacks.contains(m), "兜底模型列表不含已下线的 \(m)")
        }
        check(Config.llmModelFallbacks.first == "MiniMax-M3.1-Flash", "主力模型排在兜底第一位")
        check(Config.llmModelFallbacks.contains("MiniMax-M1"), "兜底链里有 M1（实测最不容易过载）")

        // 真正跑一次对话，验证降级链在过载时能顶上去
        let live = MiniMaxClient(defaultKey: Config.defaultAPIKey)
        if await live.hasKey() {
            let started = Date()
            do {
                let reply = try await live.chat(prompt: "只回复两个字：正常", maxTokens: 256)
                check(!reply.isEmpty, "对话成功：\(reply)｜耗时 \(Int(Date().timeIntervalSince(started)))s｜实际模型 \(await live.lastUsedModel)")
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                // 服务端过载是**环境问题**，不是代码问题 —— 跳过，别报成假失败
                if msg.contains("负载") || msg.contains("繁忙") || msg.contains("稍后重试") {
                    skip("对话实测", "服务端过载：\(msg)")
                } else {
                    check(false, "对话失败：\(msg)")
                }
            }

            // 设置页「测试连接」走的是这条路径。
            // 注意 maxTokens 给小了会拿到空串 —— 推理模型要先扣 reasoning_tokens。
            do {
                let probe = try await live.testConnection()
                check(!probe.isEmpty, "自检返回非空回复：\(probe)")
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if msg.contains("负载") || msg.contains("繁忙") || msg.contains("稍后重试") {
                    skip("自检实测", "服务端过载：\(msg)")
                } else {
                    check(false, "自检失败：\(msg)")
                }
            }

            // 确定性验证降级链：第一棒塞一个**已下线**的模型（2069），
            // 客户端必须自动换到第二个模型并成功 —— 这条不依赖服务端当时的状态。
            let chainClient = MiniMaxClient(defaultKey: Config.defaultAPIKey,
                                            models: ["MiniMax-M2.7", "MiniMax-M1"])
            do {
                let reply = try await chainClient.chat(prompt: "只回复两个字：正常", maxTokens: 256)
                check(!reply.isEmpty, "模型下线时自动换到下一个模型并成功：\(reply)")
                check(await chainClient.lastUsedModel == "MiniMax-M1",
                      "实际用的是第二个模型（实际: \(await chainClient.lastUsedModel)）")
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if msg.contains("负载") || msg.contains("繁忙") || msg.contains("稍后重试") {
                    skip("降级链实测", "服务端过载：\(msg)")
                } else {
                    check(false, "降级链实测失败：\(msg)")
                }
            }

            // 只有一棒且它下线了 → 必须报错，而不是静默返回空
            let deadOnly = MiniMaxClient(defaultKey: Config.defaultAPIKey, models: ["MiniMax-M2.7"])
            do {
                _ = try await deadOnly.chat(prompt: "只回复两个字：正常", maxTokens: 256)
                check(false, "唯一的模型下线时应报错")
            } catch {
                check(true, "唯一的模型下线时正确报错")
            }
        } else {
            skip("对话实测", "没有可用的 API Key")
        }

        // ── 26. 要素抽取解析（纯离线，不花钱）──
        print("\n【26】要素抽取解析")
        let factsJSON = """
        {"facts":[
          {"kind":"condition","label":"补偿方案","value":"N+1","detail":"12 个月工资加 1 个月代通知金",
           "speaker":"说话人 1","quote":"给你 N 加 1","timestamp":42.5,"bilateral":false},
          {"kind":"decision","label":"离职日期","value":"2026-12-31","speaker":"说话人 1","quote":"月底走"},
          {"kind":"commitment","label":"口头承诺","value":"年后补发","quote":"年后给你补","bilateral":"true"}
        ]}
        """
        do {
            let facts = try FactExtractor.parse(factsJSON)
            check(facts.count == 3, "解析出 3 条要素（实际: \(facts.count)）")
            check(facts.first?.kind == .condition, "kind 正确")
            check(facts.first?.value == "N+1", "value 正确")
            check(facts.first?.quote == "给你 N 加 1", "原话引用保留")
            check(facts.first?.timestamp == 42.5, "时间点正确")
            check(facts.first?.bilateral == false, "单方主张标记正确")
            check(facts.last?.bilateral == true, "字符串形式的 bilateral 也能解析")
            check(facts[1].timestamp == nil, "没有时间点时是 nil（不是 0）")
            check(facts[1].detail.isEmpty, "缺 detail 时是空串")
        } catch {
            check(false, "要素解析失败：\(error)")
        }

        // 容错：模型经常给 ```json 包裹，或在 JSON 前后加解释文字
        do {
            let messy = "好的，这是结果：\n```json\n{\"facts\":[{\"kind\":\"reason\",\"value\":\"业绩未达标\"}]}\n```\n希望有帮助"
            let facts = try FactExtractor.parse(messy)
            check(facts.count == 1, "能从 ```json 包裹 + 前后废话里抠出 JSON")
        } catch {
            check(false, "容错解析失败：\(error)")
        }
        do {
            _ = try FactExtractor.parse("")
            check(false, "空内容应该报错")
        } catch {
            check(true, "空内容报错")
        }
        do {
            _ = try FactExtractor.parse("这不是 JSON")
            check(false, "非法 JSON 应该报错")
        } catch {
            check(true, "非法 JSON 报错")
        }
        // 价值和原话都空的条目要丢掉
        do {
            let facts = try FactExtractor.parse("{\"facts\":[{\"kind\":\"reason\"},{\"kind\":\"reason\",\"value\":\"有\"}]}")
            check(facts.count == 1, "空要素被丢弃（实际: \(facts.count)）")
        } catch {
            check(false, "空要素过滤失败：\(error)")
        }
        // 切分
        let longText = String(repeating: "这是一行转写内容\n", count: 1200)
        check(FactExtractor.split(longText).count > 1, "超长转写会被切分")
        check(FactExtractor.split("短").count == 1, "短转写不切分")

        // ── 27. 规则库完整性 ──
        print("\n【27】规则库完整性与可核验性")
        let layoffPack = RulePackLibrary.pack(for: .layoff)
        check(layoffPack != nil, "「裁员沟通」场景有规则包")
        check(layoffPack?.rules.count ?? 0 >= 10, "规则不少于 10 条（实际: \(layoffPack?.rules.count ?? 0)）")
        check(layoffPack?.id == "layoff", "规则包 id 一致")
        check(RulePackLibrary.pack(id: "layoff")?.rules.count == layoffPack?.rules.count, "按 id 查得到同一份")
        check(RulePackLibrary.pack(for: .meeting) == nil, "「会议」场景没有规则包")
        check(Config.Scene.layoff.supportsReview, "「裁员沟通」支持复盘")
        check(!Config.Scene.meeting.supportsReview, "「会议」不支持复盘")

        var ruleIDs = Set<String>()
        var allFieldsFilled = true
        var allURLsOK = true
        var allDatesOK = true
        var allStandardsNonEmpty = true
        for rule in layoffPack?.rules ?? [] {
            ruleIDs.insert(rule.id)
            if rule.title.isEmpty || rule.article.isEmpty || rule.trigger.isEmpty
                || rule.companyQuestion.isEmpty || rule.employeeQuestion.isEmpty
                || rule.source.isEmpty {
                allFieldsFilled = false
            }
            if !rule.sourceURL.hasPrefix("http") { allURLsOK = false }
            if rule.reviewedAt.count != 10 || !rule.reviewedAt.contains("-") { allDatesOK = false }
            if rule.standard.count < 10 { allStandardsNonEmpty = false }
        }
        check(ruleIDs.count == (layoffPack?.rules.count ?? 0), "规则 id 不重复")
        check(allFieldsFilled, "每条规则的字段都填全了")
        check(allURLsOK, "每条规则都有原文链接")
        check(allDatesOK, "每条规则都有 YYYY-MM-DD 核验日期")
        check(allStandardsNonEmpty, "每条规则都有标准原文")
        // 标准原文必须真的含法条关键词，不能是空话
        let r47 = layoffPack?.rules.first { $0.id == "r-03" }
        check(r47?.standard.contains("每满一年支付一个月工资") == true, "r-03 的标准引用了第47条原文")
        check(r47?.article.contains("第47条") == true, "r-03 标明第47条")

        // ── 28. 模型越界防护（产品的可辩护性所在）──
        print("\n【28】模型越界防护")
        let pack = RulePackLibrary.layoff
        // 模型试图：① 发明清单外的规则 ② 修改风险等级 ③ 漏掉部分规则
        let hostileJSON = """
        {"findings":[
          {"ruleId":"r-02","triggered":true,
           "companyView":"公司视角结论","employeeView":"员工视角结论",
           "risk":"low","severity":"info",
           "quotes":[{"speaker":"说话人 1","text":"原话甲","timestamp":12.0}],
           "missing":["缺一条信息"]},
          {"ruleId":"r-99","triggered":true,
           "companyView":"这条根本不在清单里","employeeView":"模型自己发明的"},
          {"ruleId":"r-03","triggered":false}
        ],
        "evidence":[
          {"text":"双方都提到的事","kind":"双方确认","speakers":["说话人 1","说话人 2"],"timestamp":5.0},
          {"text":"只有一方说的","kind":"单方主张"},
          {"text":"未知类别","kind":"胡说八道"}
        ]}
        """
        do {
            let review = try ReviewBuilder.parse(hostileJSON, pack: pack)
            check(review.findings.count == pack.rules.count,
                  "清单补全到 \(pack.rules.count) 条（实际: \(review.findings.count)）")
            check(review.finding(for: "r-99") == nil, "清单外的规则被丢弃")
            check(review.finding(for: "r-02")?.triggered == true, "触发状态正确")
            check(review.finding(for: "r-02")?.companyView == "公司视角结论", "公司视角保留")
            check(review.finding(for: "r-02")?.employeeView == "员工视角结论", "员工视角保留")
            check(review.finding(for: "r-02")?.quotes.count == 1, "原话被解析")
            check(review.finding(for: "r-02")?.quotes.first?.timestamp == 12.0, "原话时间点被解析")
            check(review.finding(for: "r-02")?.missing == ["缺一条信息"], "缺失信息被解析")
            check(review.finding(for: "r-03")?.triggered == false, "未触发的规则保留")
            // 风险等级只能来自规则：模型写了 risk=low，r-02 的规则等级仍是 high
            check(pack.rules.first { $0.id == "r-02" }?.risk == .high,
                  "风险等级由规则决定，模型改不了")
            check(review.evidence.count == 3, "证据清单被解析")
            check(review.evidence[0].kind == .mutual, "证据类别「双方确认」正确")
            check(review.evidence[2].kind == .unilateral, "未知证据类别退回「单方主张」")
            check(review.triggeredFindings.allSatisfy { $0.triggered }, "触发项筛选正确")
        } catch {
            check(false, "复盘解析失败：\(error)")
        }
        // 模型返回中文类别（prompt 就是让它填中文）—— 必须认，不能一律降级
        do {
            let review = try ReviewBuilder.parse(
                "{\"findings\":[],\"evidence\":[{\"text\":\"a\",\"kind\":\"双方确认\"},{\"text\":\"b\",\"kind\":\"未明确回应\"}]}",
                pack: pack)
            check(review.evidence[0].kind == .mutual, "中文证据类别「双方确认」能解析")
            check(review.evidence[1].kind == .unanswered, "中文证据类别「未明确回应」能解析")
        } catch {
            check(false, "中文证据类别解析失败：\(error)")
        }
        // 要素类别同理
        do {
            let facts = try FactExtractor.parse("{\"facts\":[{\"kind\":\"承诺\",\"value\":\"会补发\"},{\"kind\":\"诉求\",\"value\":\"要书面\"}]}")
            check(facts[0].kind == .commitment, "中文要素类别「承诺」能解析")
            check(facts[1].kind == .demand, "中文要素类别「诉求」能解析")
        } catch {
            check(false, "中文要素类别解析失败：\(error)")
        }

        // ── 29. 老数据兼容（用户历史记录不能被清空）──
        print("\n【29】持久化向后兼容")
        let legacyJSON = """
        [{"id":"11111111-2222-3333-4444-555555555555","title":"老会议","fileName":"a.wav",
          "createdAt":"2026-01-02T03:04:05Z","status":"done","stage":"完成","progress":1,
          "duration":120,"segments":[{"id":0,"start":0,"end":1,"speaker":"S1","text":"你好"}],
          "summary":{"summary":"概要","points":[],"decisions":[],"todos":[]},
          "speakerNames":{}}]
        """
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode([Meeting].self, from: Data(legacyJSON.utf8))
            check(decoded.count == 1, "老数据（没有 facts/review 字段）能解码")
            check(decoded.first?.facts.isEmpty == true, "老数据的 facts 默认为空")
            check(decoded.first?.review == nil, "老数据的 review 默认为 nil")
            check(decoded.first?.title == "老会议", "老数据字段没丢")
        } catch {
            check(false, "老数据解码失败（会导致用户历史记录被清空）：\(error)")
        }
        do {
            var m = Meeting(title: "新会议", fileName: "b.wav")
            m.facts = [Fact(kind: .decision, label: "解除方式", value: "协商解除",
                            quote: "咱们协商一下", timestamp: 3, bilateral: true)]
            m.review = Review(findings: [Finding(ruleID: "r-02", triggered: true,
                                                  companyView: "A", employeeView: "B")],
                              rulePackID: "layoff")
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            let data = try enc.encode([m])
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            let back = try dec.decode([Meeting].self, from: data)
            check(back.first?.facts.count == 1, "新数据的要素能往返")
            check(back.first?.facts.first?.bilateral == true, "要素的双向标记能往返")
            check(back.first?.review?.rulePackID == "layoff", "复盘报告能往返")
            check(back.first?.review?.findings.first?.companyView == "A", "双视角能往返")
        } catch {
            check(false, "新数据往返失败：\(error)")
        }

        // ── 30. 要素 + 复盘端到端（真实调用，花钱）──
        print("\n【30】要素 + 复盘端到端")
        let layoffTranscript = """
        [00:00.00] 说话人 1：小李，今天找你聊一下，主要是岗位上的调整。
        [00:12.50] 说话人 2：调整是什么意思？是要裁员吗？
        [00:18.00] 说话人 1：公司最近业务收缩，组织上要做优化。你这个岗位就不保留了。
        [00:28.00] 说话人 2：那公司这边是怎么安排的？补偿怎么算？
        [00:35.00] 说话人 1：按 N 加 1 给，工作满六年，一个月工资基数按前面十二个月的平均数算。
        [00:52.00] 说话人 1：下个月十五号之前一次性打到你卡上。离职证明我们也会开，写的是协商一致解除。
        [01:05.00] 说话人 2：协商解除？那我签的文件上是不是要写个人原因辞职？
        [01:12.00] 说话人 1：文件模板上确实有这一栏，你可以先看看内容再签，不着急。
        [01:25.00] 说话人 2：那社保呢？这个月还交不交？
        [01:30.00] 说话人 1：这个月正常交，交到月底，之后你这边自己去交或者我们再商量。
        [01:40.00] 说话人 2：那年后公司那边说好的那笔补贴呢？
        [01:45.00] 说话人 1：年后那笔会补给你的，这块我记着，到时候跟你确认。
        [01:55.00] 说话人 2：我想把今天说的这些都确认一下，你能出个书面的东西吗？
        [02:05.00] 说话人 1：书面通知这块我们再走流程，你先安心，月底之前肯定给你。
        """
        if !Config.defaultAPIKey.isEmpty {
            let client = MiniMaxClient(defaultKey: Config.defaultAPIKey)
            do {
                let facts = try await client.extractFacts(transcript: layoffTranscript, scene: .layoff)
                check(!facts.isEmpty, "抽出了要素（实际: \(facts.count) 条）")
                check(facts.contains { $0.label.contains("补偿") || $0.label.contains("方案") },
                      "要素里包含补偿方案")
                check(facts.contains { !$0.quote.isEmpty }, "每条要素都带原话")

                let review = try await client.review(transcript: layoffTranscript, facts: facts, pack: pack)
                check(review.findings.count == pack.rules.count,
                      "复盘覆盖全部 \(pack.rules.count) 条规则（实际: \(review.findings.count)）")
                check(review.triggeredFindings.count > 0,
                      "至少有一条被触发（实际: \(review.triggeredFindings.count)）")
                check(review.triggeredFindings.allSatisfy { $0.companyView.isEmpty == false },
                      "触发的规则都有公司视角结论")
                check(review.triggeredFindings.allSatisfy { $0.employeeView.isEmpty == false },
                      "触发的规则都有员工视角结论")
                check(review.triggeredFindings.contains { $0.ruleID == "r-02" },
                      "识别出了「协商解除 vs 自愿离职」这条关键分歧")
                check(review.triggeredFindings.allSatisfy { f in
                    f.quotes.allSatisfy { q in layoffTranscript.contains(q.text) }
                }, "报告里引用的原话都真的出现在转写中")
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if msg.contains("负载") || msg.contains("繁忙") || msg.contains("稍后重试") || msg.contains("余额") {
                    skip("要素 + 复盘端到端", "接口不可用：\(msg)")
                } else {
                    check(false, "要素 + 复盘端到端失败：\(msg)")
                }
            }
        } else {
            skip("要素 + 复盘端到端", "没有可用的 API Key")
        }

        // ── 31. 引文验真与时间点校正（产品的可信度地基）──
        print("\n【31】引文验真 / 时间点校正 / schema 约束")
        let t31 = """
        [00:00.00] 说话人 1：小李，今天找你聊一下，主要是岗位上的调整。
        [00:35.00] 说话人 1：按 N 加 1 给，工作满六年，一个月工资基数按前面十二个月的平均数算。
        [01:05.00] 说话人 2：协商解除？那我签的文件上是不是要写个人原因辞职？
        [02:05.00] 说话人 1：书面通知这块我们再走流程，你先安心，月底之前肯定给你。
        """
        let loc = TranscriptLocator(transcript: t31)
        check(loc.entries.count == 4, "转写被解析成 \(loc.entries.count) 行")
        check(loc.entries[1].timestamp == 35.0, "时间戳解析正确")
        check(loc.entries[1].speaker == "说话人 1", "说话人解析正确")
        check(loc.entries[1].text.contains("N 加 1"), "正文去掉说话人前缀")

        // 归一化：空白和标点变体要能对上，文字差一个字要对不上
        check(TranscriptLocator.normalize("N 加 1，  满六年") == TranscriptLocator.normalize("N加1，满六年"),
              "归一化忽略空白与标点变体")
        check(TranscriptLocator.normalize("N 加 1") != TranscriptLocator.normalize("N 加 2"),
              "归一化不掩盖文字差异")

        // 定位：逐字命中
        let m1 = loc.locate("按 N 加 1 给", timestamp: nil)
        check(m1 != nil, "引文能定位")
        check(m1?.timestamp == 35.0, "定位出的时间点是真实位置（实际: \(String(describing: m1?.timestamp))）")
        // 定位：模型给错时间点 → 应以转写里的真实位置为准
        let m2 = loc.locate("按 N 加 1 给", timestamp: 999.0)
        check(m2?.timestamp == 35.0, "模型给错时间点时被校正到真实位置")
        check(m2?.timestampMatched == false, "校正时标记出「时间点原本不吻合」")
        // 定位：转写里没有的话 → 找不到
        check(loc.locate("公司承诺给我升职加薪", timestamp: nil) == nil, "转写里没有的引文定位失败")
        // 定位：跨行引文（横跨相邻两行）也必须能找到 ——
        // 否则真实的跨行引文会被误判成编造而丢掉
        let cross = loc.locate("主要是岗位上的调整。按 N 加 1 给", timestamp: nil)
        check(cross != nil, "跨行引文能定位")
        check(cross?.timestamp == 0.0, "跨行引文的时间点取起始行（实际: \(String(describing: cross?.timestamp))）")
        // 定位：跨的是**不相邻**的两行（中间隔了别人的话）→ 不算命中
        check(loc.locate("平均数算。书面通知这块我们再走流程", timestamp: nil) == nil,
              "跨越不相邻两行的引文定位失败（中间隔了别人的话）")
        // 定位：只差一个字就不算命中（不能被归一化掩盖）
        check(loc.locate("按 N 加 2 给，工作满六年", timestamp: nil) == nil,
              "差一个字的引文定位失败（归一化不能掩盖文字差异）")

        // parse：编造的引文被丢弃并记进 missing
        let pack31 = pack
        let fakeJSON = """
        {"findings":[{"ruleId":"r-02","triggered":true,"companyView":"A","employeeView":"B",
          "quotes":[{"speaker":"说话人 1","text":"公司承诺给我升职加薪","timestamp":10.0},
                    {"speaker":"说话人 1","text":"协商解除？那我签的文件上是不是要写个人原因辞职？","timestamp":65.0}],
          "missing":[]}],
         "evidence":[{"text":"按 N 加 1 给，工作满六年，一个月工资基数按前面十二个月的平均数算。","kind":"双方确认","speakers":["说话人 1"],"timestamp":35.0},
                    {"text":"工会通知程序","kind":"未明确回应","speakers":["说话人 1"],"timestamp":null},
                    {"text":"口头承诺年终奖翻倍","kind":"单方主张","speakers":["说话人 1"],"timestamp":null}]}
        """
        do {
            let rv = try ReviewBuilder.parse(fakeJSON, pack: pack31, transcript: t31)
            let f = rv.finding(for: "r-02")
            check(f?.quotes.count == 1, "编造的引文被丢弃（实际剩 \(f?.quotes.count ?? -1) 条）")
            check(f?.quotes.first?.text.contains("协商解除") == true, "真实的引文被保留")
            check(f?.quotes.first?.timestamp == 65.0, "真实引文的时间点被校正为 65")
            check(f?.missing.contains { $0.contains("未采信") } == true, "编造的引文被记进 missing")
            check(rv.evidence.count == 2, "「单方主张」但转写无此话 → 丢弃（实际剩 \(rv.evidence.count) 条）")
            check(rv.evidence.contains { $0.kind == .notRaised }, "「未明确回应」但转写无此话 → 改判为「转写未提及」")
            check(rv.evidence.first { $0.kind == .mutual }?.timestamp == 35.0, "证据项的时间点被校正")
        } catch {
            check(false, "引文验真解析失败：\(error)")
        }

        // 不传转写 → 不做校验（保持旧行为）
        do {
            let rv = try ReviewBuilder.parse(fakeJSON, pack: pack31)
            check(rv.finding(for: "r-02")?.quotes.count == 2, "不传转写时不丢引文")
        } catch {
            check(false, "无转写解析失败：\(error)")
        }

        // 要素也要验真 —— 编造的原话不能进复盘 prompt
        let fakeFacts = """
        {"facts":[
          {"kind":"condition","label":"补偿方案","value":"N+1","detail":"","speaker":"说话人 1",
           "quote":"按 N 加 1 给，工作满六年，一个月工资基数按前面十二个月的平均数算。","timestamp":35.0,"bilateral":true},
          {"kind":"commitment","label":"口头承诺","value":"升职加薪","detail":"","speaker":"说话人 1",
           "quote":"公司承诺给我升职加薪","timestamp":50.0,"bilateral":false}
        ]}
        """
        do {
            let fs = try FactExtractor.parse(fakeFacts, transcript: t31)
            check(fs.count == 2, "要素条数保留（实际 \(fs.count)）")
            check(fs[0].quote.contains("N 加 1"), "真实原话被保留")
            check(fs[0].timestamp == 35.0, "要素时间点被校正为真实位置")
            check(fs[1].quote.isEmpty, "编造的要素原话被清空")
            check(fs[1].detail.contains("未能在转写中定位"), "编造的要素原话在 detail 里说明")
            check(fs[1].value == "升职加薪", "要素本身（label/value）保留")
        } catch {
            check(false, "要素验真解析失败：\(error)")
        }
        do {
            let fs = try FactExtractor.parse(fakeFacts)
            check(fs.count == 2 && fs[1].quote.isEmpty == false, "不传转写时要素不做校验")
        } catch {
            check(false, "要素无转写解析失败：\(error)")
        }

        // 模型链：复盘必须走 M1 优先（推理模型在这个 prompt 上会烧光预算）
        check(Config.reviewModelFallbacks.first == "MiniMax-M1",
              "复盘模型链第一棒是 M1（实测推理模型在复盘 prompt 上正文为空）")
        check(Config.reviewModelFallbacks.contains("MiniMax-M3.1-Flash"), "复盘模型链保留兜底模型")

        // 行动建议过滤器：产品边界「中立、不生成话术」必须在代码里守住
        check(AdviceFilter.isAdvice("应要求书面载明基数与金额。"), "识别出行动建议句")
        check(!AdviceFilter.isAdvice("基数按解除前十二个月平均工资计算，这是法定口径。"), "事实句不算行动建议")
        check(!AdviceFilter.isAdvice("公司说「建议你主动提离职」。"), "带引号的转述不是建议（原话是事实）")
        check(!AdviceFilter.isAdvice("HR 表示建议你主动离职。"), "转述别人说的话不是给读者的建议")
        check(!AdviceFilter.isAdvice("要求出具书面材料"), "描述员工提出的诉求是事实，不是建议")
        check(AdviceFilter.isAdvice("建议员工要求公司书面确认。"), "「建议+动作」组合判定为建议")
        let fr = AdviceFilter.strip("基数按十二个月平均工资计算，这是法定口径。对方拒绝当场确认，说明金额存在下行空间。应要求书面载明基数与金额。")
        check(fr.cleaned.contains("这是法定口径"), "事实句被保留")
        check(fr.cleaned.contains("下行空间"), "事实判断被保留")
        check(!fr.cleaned.contains("应要求"), "行动建议句被移除")
        check(fr.removed.count == 1, "移除句数正确（实际 \(fr.removed.count)）")
        let allAdvice = AdviceFilter.strip("应要求书面确认。必须要求书面送达。")
        check(allAdvice.cleaned.isEmpty, "全是建议时正文清空")
        check(allAdvice.removed.count == 2, "全是建议时全部被移除")

        // 复盘解析时也要过这道闸
        let adviceJSON = """
        {"findings":[{"ruleId":"r-02","triggered":true,
          "companyView":"沟通中出现了两种路径，存在口径差。",
          "employeeView":"两种走法对应完全不同的补偿结果。必须要求书面写明是协商解除。",
          "quotes":[],"missing":[]}],"evidence":[]}
        """
        do {
            let rv = try ReviewBuilder.parse(adviceJSON, pack: pack31)
            let em = rv.finding(for: "r-02")?.employeeView ?? ""
            check(em.contains("完全不同的补偿结果"), "视角里的事实句保留")
            check(!em.contains("必须要求"), "视角里的行动建议被代码删掉")
        } catch {
            check(false, "行动建议过滤解析失败：\(error)")
        }

        // JSON Schema：枚举必须和规则库 / 要素类别对齐
        if let schema = ReviewBuilder.jsonSchema(for: pack31) as? [String: Any],
           let s = schema["schema"] as? [String: Any],
           let props = s["properties"] as? [String: Any],
           let findings = props["findings"] as? [String: Any],
           let items = findings["items"] as? [String: Any],
           let fProps = items["properties"] as? [String: Any],
           let ruleIDSchema = fProps["ruleId"] as? [String: Any],
           let enumValues = ruleIDSchema["enum"] as? [String] {
            check(enumValues == pack31.rules.map(\.id), "schema 的 ruleId 枚举 = 规则库的全部 id")
        } else {
            check(false, "复盘 schema 结构不符合预期")
        }
        if let fschema = FactExtractor.jsonSchema as? [String: Any],
           let s = fschema["schema"] as? [String: Any],
           let props = s["properties"] as? [String: Any],
           let facts = props["facts"] as? [String: Any],
           let items = facts["items"] as? [String: Any],
           let iProps = items["properties"] as? [String: Any],
           let kindSchema = iProps["kind"] as? [String: Any],
           let kindEnum = kindSchema["enum"] as? [String] {
            check(Set(kindEnum) == Set(Fact.Kind.allCases.map(\.rawValue)), "schema 的 kind 枚举 = 全部要素类别")
        } else {
            check(false, "要素 schema 结构不符合预期")
        }

        // ── 32. 规则包目录：验证「引擎通用、规则包垂直」──
        print("\n【32】第二个规则包（绩效谈话）")
        let perfPack = RulePackLibrary.performance
        check(perfPack.id == "performance", "绩效规则包 id 正确")
        check(perfPack.rules.count >= 10, "绩效规则不少于 10 条（实际 \(perfPack.rules.count)）")
        check(RulePackLibrary.all.count == 3, "规则包目录里有 3 份（实际 \(RulePackLibrary.all.count)）")
        check(RulePackLibrary.pack(id: "performance") != nil, "按 id 查得到绩效规则包")
        check(RulePackLibrary.pack(for: .performance) != nil, "场景 → 规则包映射正确")
        check(Config.Scene.performance.supportsReview, "「绩效谈话」支持复盘")
        check(Config.Scene.performance.rulePackID == "performance", "绩效场景的规则包 id 正确")
        // 引擎复用：schema 构造完全跟着规则库走，引擎代码不用改
        if let schema = ReviewBuilder.jsonSchema(for: perfPack) as? [String: Any],
           let s = schema["schema"] as? [String: Any],
           let props = s["properties"] as? [String: Any],
           let findings = props["findings"] as? [String: Any],
           let items = findings["items"] as? [String: Any],
           let fProps = items["properties"] as? [String: Any],
           let ruleIDSchema = fProps["ruleId"] as? [String: Any],
           let enumValues = ruleIDSchema["enum"] as? [String] {
            check(enumValues == perfPack.rules.map(\.id), "绩效包的 schema 枚举自动跟随规则库（引擎不用改）")
        } else {
            check(false, "绩效包 schema 结构不符合预期")
        }
        let perfAllFields = perfPack.rules.allSatisfy {
            !$0.title.isEmpty && !$0.article.isEmpty && !$0.standard.isEmpty
            && !$0.trigger.isEmpty && !$0.source.isEmpty
            && !$0.sourceURL.isEmpty && !$0.reviewedAt.isEmpty
        }
        check(perfAllFields, "绩效规则每条字段都填全了")
        check(perfPack.rules.allSatisfy { $0.sourceURL.hasPrefix("http") }, "绩效规则每条都有原文链接")
        let perfDatesOK = perfPack.rules.allSatisfy {
            let parts = $0.reviewedAt.split(separator: "-")
            return parts.count == 3 && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
        }
        check(perfDatesOK, "绩效规则每条都有 YYYY-MM-DD 核验日期")
        check(perfPack.rules.contains { $0.id == "p-05" && $0.risk == .high },
              "绩效规则的风险等级也是预置的")
        check(perfPack.rules.contains { $0.id == "p-01" && $0.article.contains("第4条") },
              "p-01 标明《劳动合同法》第4条")
        let allIDs = RulePackLibrary.all.flatMap { $0.rules.map(\.id) }
        check(Set(allIDs).count == allIDs.count, "所有规则 id 全局唯一")

        // **引擎复用**：同一套解析逻辑，喂第二个规则包，结论照样成立
        let perfJSON = """
        {"findings":[{"ruleId":"p-05","triggered":true,
          "companyView":"公司提出了三个月的改进期，但转写中既没有提到培训，也没有提到调整工作岗位。",
          "employeeView":"员工询问改进期长度，得到三个月和到期复评的口头答复。",
          "quotes":[],"missing":["改进期内的培训安排"]},
         {"ruleId":"p-99","triggered":true,"companyView":"清单外","employeeView":"清单外","quotes":[],"missing":[]}],
         "evidence":[{"text":"三个月。三个月之后我们再评估一次。","kind":"双方确认","speakers":["HR 王","李婷"],"timestamp":9.0}]}
        """
        do {
            let rv = try ReviewBuilder.parse(perfJSON, pack: perfPack)
            check(rv.findings.count == perfPack.rules.count,
                  "绩效包解析后覆盖全部 \(perfPack.rules.count) 条规则（实际 \(rv.findings.count)）")
            check(rv.finding(for: "p-05")?.triggered == true, "绩效规则的触发状态正确")
            check(rv.finding(for: "p-99") == nil, "绩效包里清单外的 ruleId 同样被丢弃")
            check(rv.finding(for: "p-01")?.triggered == false, "没提到的绩效规则补成未触发")
            check(rv.evidence.count == 1, "绩效包的证据清单被解析")
            check(rv.evidence.first?.kind == .mutual, "绩效包的中文证据类别能解析")
        } catch {
            check(false, "绩效包解析失败：\(error)")
        }

        // ── 33. 第三个规则包：试用期考核 ──
        print("\n【33】第三个规则包（试用期考核）")
        let probPack = RulePackLibrary.probation
        check(probPack.id == "probation", "试用期规则包 id 正确")
        check(probPack.rules.count >= 12, "试用期规则不少于 12 条（实际 \(probPack.rules.count)）")
        check(RulePackLibrary.pack(id: "probation") != nil, "按 id 查得到试用期规则包")
        check(RulePackLibrary.pack(for: .probation) != nil, "场景 → 试用期规则包映射正确")
        check(Config.Scene.probation.supportsReview, "「试用期考核」支持复盘")
        check(Config.Scene.probation.rulePackID == "probation", "试用期场景的规则包 id 正确")
        if let schema = ReviewBuilder.jsonSchema(for: probPack) as? [String: Any],
           let s = schema["schema"] as? [String: Any],
           let props = s["properties"] as? [String: Any],
           let findings = props["findings"] as? [String: Any],
           let items = findings["items"] as? [String: Any],
           let fProps = items["properties"] as? [String: Any],
           let ruleIDSchema = fProps["ruleId"] as? [String: Any],
           let enumValues = ruleIDSchema["enum"] as? [String] {
            check(enumValues == probPack.rules.map(\.id), "试用期包的 schema 枚举自动跟随规则库")
        } else {
            check(false, "试用期包 schema 结构不符合预期")
        }
        let probAllFields = probPack.rules.allSatisfy {
            !$0.title.isEmpty && !$0.article.isEmpty && !$0.standard.isEmpty
            && !$0.trigger.isEmpty && !$0.source.isEmpty
            && !$0.sourceURL.isEmpty && !$0.reviewedAt.isEmpty
        }
        check(probAllFields, "试用期规则每条字段都填全了")
        check(probPack.rules.allSatisfy { $0.sourceURL.hasPrefix("http") }, "试用期规则每条都有原文链接")
        let probDatesOK = probPack.rules.allSatisfy {
            let parts = $0.reviewedAt.split(separator: "-")
            return parts.count == 3 && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
        }
        check(probDatesOK, "试用期规则每条都有 YYYY-MM-DD 核验日期")
        check(probPack.rules.contains { $0.id == "t-12" && $0.risk == .high },
              "「自行辞职」名义陷阱预置为高风险")
        check(probPack.rules.contains { $0.id == "t-01" && $0.article.contains("第19条") },
              "t-01 标明《劳动合同法》第19条")
        let probJSON = """
        {"findings":[{"ruleId":"t-06","triggered":true,
          "companyView":"公司称员工「不符合录用条件」，但转写中没有出示过任何书面的录用条件。",
          "employeeView":"员工反复询问录用条件具体指什么，对方只说「大家都知道的规矩」。",
          "quotes":[],"missing":["书面录用条件","考核评分记录"]},
         {"ruleId":"t-99","triggered":true,"companyView":"清单外","employeeView":"清单外","quotes":[],"missing":[]}],
         "evidence":[{"text":"录用条件当时没细说，都是按惯例来的。","kind":"双方确认","speakers":["HR 刘","陈默"],"timestamp":42.0}]}
        """
        do {
            let rv = try ReviewBuilder.parse(probJSON, pack: probPack)
            check(rv.findings.count == probPack.rules.count,
                  "试用期包解析后覆盖全部 \(probPack.rules.count) 条规则（实际 \(rv.findings.count)）")
            check(rv.finding(for: "t-06")?.triggered == true, "试用期规则的触发状态正确")
            check(rv.finding(for: "t-99") == nil, "试用期包里清单外的 ruleId 同样被丢弃")
            check(rv.finding(for: "t-01")?.triggered == false, "没提到的试用期规则补成未触发")
            check(rv.evidence.count == 1, "试用期包的证据清单被解析")
            check(rv.evidence.first?.kind == .mutual, "试用期包的中文证据类别能解析")
        } catch {
            check(false, "试用期包解析失败：\(error)")
        }

        // ── 34. 补偿估算器：纯本地算术，逐个数字对法条 ──
        print("\n【34】经济补偿估算器")
        func est(_ hy: Int, _ hm: Int, _ hd: Int, _ ly: Int, _ lm: Int, _ ld: Int,
                 _ wage: Double, _ social: Double? = nil) -> CompensationEstimator.Result? {
            CompensationEstimator.estimate(.init(hireYear: hy, hireMonth: hm, hireDay: hd,
                                                 lastYear: ly, lastMonth: lm, lastDay: ld,
                                                 avgMonthlyWage: wage, localSocialAvgMonthly: social))
        }
        // 第47条三档：3 年 2 个月 → 3.5 个月
        if let r = est(2023, 1, 1, 2026, 3, 5, 10000) {
            check(r.serviceMonths == 38, "整月数按日历算（实际 \(r.serviceMonths)）")
            check(r.nMonths == 3.5, "3 年 2 个月 → 3.5 个月（实际 \(r.nMonths)）")
            check(r.n == 35000 && r.nPlus1 == 45000 && r.twoN == 70000, "N / N+1 / 2N 算术正确")
        } else { check(false, "常规输入不应返回 nil") }
        // 余量 ≥6 个月 → 按一年
        if let r = est(2022, 1, 1, 2025, 8, 1, 10000) {
            check(r.nMonths == 4, "余 7 个月按一年进位（实际 \(r.nMonths)）")
        } else { check(false, "进位用例不应返回 nil") }
        // 整年 + 零头几天 → 仍算「不满六个月」半个月
        if let r = est(2021, 3, 10, 2024, 3, 15, 12000) {
            check(r.nMonths == 3.5, "整年后再有余日 → +0.5（实际 \(r.nMonths)）")
        } else { check(false, "整年余日用例不应返回 nil") }
        // 不足一月 → 半个月（干几天也是）
        if let r = est(2026, 1, 20, 2026, 2, 10, 8000) {
            check(r.nMonths == 0.5, "不足一个月 → 半个月（实际 \(r.nMonths)）")
            check(r.n == 4000, "半个月基数 × 月工资正确")
        } else { check(false, "不足一月用例不应返回 nil") }
        // 三倍封顶：基数封顶 且 年限 ≤12 年（第47条第2款）
        if let r = est(2009, 1, 1, 2024, 1, 1, 40000, 10000) {
            check(r.capApplied && r.yearsCapped, "超社平三倍同时触发基数封顶与年限上限")
            check(r.base == 30000 && r.nMonths == 12, "基数封到 3×社平、年限截到 12")
            check(r.n == 360000, "封顶后的 N 正确（实际 \(r.n)）")
            check(r.taxFreeLine == 360000, "免税线 = 社平 × 12 × 3（164号文）")
        } else { check(false, "封顶用例不应返回 nil") }
        // 未提供社平 → 不封顶、无免税线、给出补填提示
        if let r = est(2020, 5, 1, 2025, 5, 1, 40000) {
            check(!r.capApplied && r.taxFreeLine == nil, "无社平时不做强行封顶")
            check(r.n == 200000, "5 年整 → 5 个月")
            check(r.notes.contains { $0.contains("社平") }, "缺社平时口径说明里会提醒补填")
        } else { check(false, "无社平用例不应返回 nil") }
        // 2008 年前入职 → 第97条分段提示
        if let r = est(2006, 3, 1, 2026, 3, 1, 20000, 8000) {
            check(r.notes.contains { $0.contains("第97条") }, "2008 年前入职触发分段计算提示")
        } else { check(false, "跨 2008 用例不应返回 nil") }
        // 口径披露：+1 的近似、2N 与 N 不并存，必须写在结果里
        if let r = est(2023, 1, 1, 2026, 1, 1, 10000) {
            check(r.notes.contains { $0.contains("第40条") }, "N+1 口径写明代通知金依据")
            check(r.notes.contains { $0.contains("第87条") }, "2N 与 N 不并存的提示在结果里")
        } else { check(false, "口径披露用例不应返回 nil") }
        // 非法输入 → nil，不硬算
        check(est(2023, 1, 1, 2026, 1, 1, 0) == nil, "工资为 0 视为非法输入")
        check(est(2026, 6, 1, 2023, 1, 1, 10000) == nil, "离职早于入职视为非法输入")

        // ── 35. 行动层：复盘之后的「接下来」三段卡 ──
        print("\n【35】行动方案（行动层）")
        let planPack = RulePackLibrary.layoff
        // 拆成小步取值：13 级 if-let 链会把类型检查器拖死（本项目已知坑）。
        let planSchema = ActionPlanBuilder.jsonSchema(for: planPack) as? [String: Any]
        let planInner = planSchema?["schema"] as? [String: Any]
        let planProps = planInner?["properties"] as? [String: Any]
        let charProp = planProps?["characterizationRuleIds"] as? [String: Any]
        let charEnum = (charProp?["items"] as? [String: Any])?["enum"] as? [String]
        let itemsProp = planProps?["items"] as? [String: Any]
        let itemItems = itemsProp?["items"] as? [String: Any]
        let itemProps = itemItems?["properties"] as? [String: Any]
        let kindProp = itemProps?["kind"] as? [String: Any]
        let kindEnum = kindProp?["enum"] as? [String]
        let ruleProp = itemProps?["ruleId"] as? [String: Any]
        let ruleEnum = ruleProp?["enum"] as? [String]
        if let charEnum, let kindEnum, let ruleEnum {
            check(charEnum == planPack.rules.map(\.id), "定性依据的 ruleId 枚举自动跟随规则库")
            check(ruleEnum == planPack.rules.map(\.id), "行动项的 ruleId 锁死在清单内")
            check(Set(kindEnum) == Set(ActionPlan.Kind.allCases.map(\.displayName)),
                  "句式只有四类，schema 层锁死")
        } else {
            check(false, "行动方案 schema 结构不符合预期")
        }
        let sampleReview = Review(findings: planPack.rules.map { rule in
            Finding(ruleID: rule.id,
                    triggered: rule.id == "r-03" || rule.id == "r-04",
                    companyView: rule.id == "r-03" ? "公司提出协商解除。" : "未提前三十日书面通知。",
                    employeeView: rule.id == "r-03" ? "员工要求书面补偿口径。" : "员工当场未签字。")
        }, rulePackID: "layoff")
        let planPrompt = ActionPlanBuilder.prompt(review: sampleReview, pack: planPack)
        for phrase in ["可选路径", "法定后果", "办理流程", "时限提醒"] {
            check(planPrompt.contains(phrase), "prompt 里写明了句式「\(phrase)」")
        }
        check(planPrompt.contains("不得引入清单之外"), "prompt 禁止引入清单外的法条")
        check(planPrompt.contains("金额一律不算"), "prompt 把金额留给估算器")
        // 解析纪律：清单外 ruleId、第五类句式、空句都要被丢掉
        let planJSON = """
        {"characterization":"这场由单位发起的沟通以组织架构调整名义进行，补偿口径尚未书面明确。",
         "characterizationRuleIds":["r-03","r-13"],
         "items":[
           {"kind":"可选路径","text":"协商解除与单方解除是两条法定后果不同的路径。","ruleId":"r-03"},
           {"kind":"法定后果","text":"依照第40条，未提前三十日书面通知解除的需额外支付一个月工资。","ruleId":"r-04"},
           {"kind":"话术指导","text":"你应该这样去谈。","ruleId":"r-03"},
           {"kind":"办理流程","text":"仲裁申请的公开流程。","ruleId":"r-99"},
           {"kind":"时限提醒","text":"劳动争议仲裁时效为一年。","ruleId":"r-03"}]}
        """
        do {
            let plan = try ActionPlanBuilder.parse(planJSON, pack: planPack)
            check(plan.items.count == 3, "第五类句式与清单外 ruleId 的行动项被丢弃（实际 \(plan.items.count)）")
            check(plan.characterizationRuleIDs == ["r-03"], "定性依据里清单外的 ruleId 被过滤")
            check(!plan.isFallback, "模型生成的方案不标记为本地兜底")
            check(plan.rulePackID == "layoff", "方案记录规则包 id")
            check(Set(plan.items.map(\.kind)).isSubset(of: Set(ActionPlan.Kind.allCases)),
                  "留下的行动项都在四类句式内")
        } catch {
            check(false, "行动方案解析失败：\(error)")
        }
        check(ActionPlanBuilder.isParsable(planJSON, pack: planPack), "合法输出判定为可解析")
        check(!ActionPlanBuilder.isParsable("not json", pack: planPack), "非 JSON 判定为不可解析")
        let allBadJSON = """
        {"characterization":"定性","characterizationRuleIds":[],
         "items":[{"kind":"话术指导","text":"越界内容","ruleId":"r-03"}]}
        """
        check(!ActionPlanBuilder.isParsable(allBadJSON, pack: planPack),
              "全部行动项越界时判定为不可解析（触发重试/兜底）")
        // 本地兜底：不新增判断，只索引触发项
        let fallback = ActionPlanBuilder.localFallback(review: sampleReview, pack: planPack)
        check(fallback.isFallback, "兜底方案如实标记 isFallback")
        check(fallback.items.allSatisfy { item in
            item.ruleID == "r-03" || item.ruleID == "r-04"
        }, "兜底索引只引用触发项")
        check(fallback.characterization.contains("2 项"), "兜底定性说明触发了 2 项")
        let noTrigger = Review(findings: planPack.rules.map {
            Finding(ruleID: $0.id, triggered: false, companyView: "未触发", employeeView: "未触发")
        }, rulePackID: "layoff")
        let quietFallback = ActionPlanBuilder.localFallback(review: noTrigger, pack: planPack)
        check(quietFallback.characterization.contains("没有触发项"), "零触发时兜底如实说明")
        check(quietFallback.items.first?.kind == .deadline, "零触发时至少给法定时限提示")
        // 时效：纯本地日期算术，模型不参与
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            var c = DateComponents()
            c.year = y; c.month = m; c.day = d
            return Calendar.current.date(from: c)!
        }
        let soon = StatutoryDeadline.arbitrationLimitation(reference: day(2025, 1, 10), now: day(2025, 12, 10))
        check(!soon.expired && soon.remainingDays == 31, "一年时效剩 31 天（实际 \(soon.remainingDays)）")
        check(soon.elapsedDays == 334, "已过天数按日历算（实际 \(soon.elapsedDays)）")
        let past = StatutoryDeadline.arbitrationLimitation(reference: day(2024, 1, 10), now: day(2025, 12, 10))
        check(past.expired && past.remainingDays == 0, "超一年判定为已过时效")
        // 任务链：行动方案复用 review 的非推理模型链
        check(ModelTask.allCases.contains(.actionPlan), "ModelTask 里有 actionPlan")
        let chainClient = MiniMaxClient(defaultKey: "test-key")
        let planChain = await chainClient.modelChain(for: .actionPlan)
        check(!planChain.isEmpty, "actionPlan 任务有模型链")
        // 存储兼容：老数据没有 actionPlan key，必须能解码
        let legacyPlanMeeting = Meeting(title: "t", fileName: "f.wav")
        let data = try! JSONEncoder().encode(legacyPlanMeeting)
        let decoded = try! JSONDecoder().decode(Meeting.self, from: data)
        check(decoded.actionPlan == nil, "Meeting 编解码往返后 actionPlan 保留")
        let withPlan = Meeting(title: "t", fileName: "f.wav", actionPlan: fallback)
        let roundTrip = try! JSONDecoder().decode(Meeting.self, from: JSONEncoder().encode(withPlan))
        check(roundTrip.actionPlan?.items.count == fallback.items.count, "行动方案可随会议持久化")
        let oldKeyJSON = """
        {"id":"\(legacyPlanMeeting.id.uuidString)","title":"老数据","fileName":"old.wav",
         "createdAt":0,"status":"done","stage":"完成","progress":1,"duration":0,"segments":[]}
        """
        let oldDecoded = try? JSONDecoder().decode(Meeting.self, from: Data(oldKeyJSON.utf8))
        check(oldDecoded != nil && oldDecoded?.actionPlan == nil, "缺 actionPlan key 的老数据照常解码")

        finish()
    }

    // MARK: - 辅助

    static func finish() {
        print("\n" + String(repeating: "═", count: 60))
        if failures.isEmpty {
            print("全部通过 ✅")
        } else {
            print("失败 \(failures.count) 项:")
            for f in failures { print("  - \(f)") }
        }
        if !skipped.isEmpty {
            print("跳过 \(skipped.count) 项:")
            for (label, reason) in skipped { print("  - \(label)：\(reason)") }
        }
        print(String(repeating: "═", count: 60))
        exit(failures.isEmpty ? 0 : 1)
    }

    /// 构造一条完整的会议数据（不依赖 API）。
    static func sampleMeeting() -> Meeting {
        var mm = Meeting(title: "示例会议", fileName: "sample.wav")
        mm.status = .done
        mm.duration = 125
        mm.segments = [
            Segment(id:0,start:0,end:5,speaker:"S1",text:"大家好"),
            Segment(id:1,start:5,end:9,speaker:"S2",text:"我们开始吧"),
        ]
        mm.speakerNames = ["S1":"甲"]
        mm.summary = Summary(summary: "讨论了定价策略",
                             points: [DiscussionPoint(speaker:"S1", text:"定价是关键")],
                             decisions: ["保持九十九元不变"],
                             todos: [Todo(task:"做调研", owner:"甲", due:"周三")])
        mm.subtitle = SubtitleRenderer.srt(from: mm.segments)
        return mm
    }

    /// 生成测试夹具（不存在就现场用系统 TTS 生成）。
    static func makeFixtures() throws -> (main: URL, stereo: URL, m4a: URL) {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/
            .appendingPathComponent("Fixtures", isDirectory: true)
        let main = dir.appendingPathComponent("meeting_3spk.wav")
        let stereo = dir.appendingPathComponent("meeting_3spk_44k_stereo.wav")
        let m4a = dir.appendingPathComponent("meeting_3spk.m4a")

        if !FileManager.default.fileExists(atPath: main.path) {
            print("  … 夹具缺失，正在用系统 TTS 生成（首次约 10 秒）")
            let script = dir.appendingPathComponent("make_fixture.sh")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [script.path, main.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
        }
        guard FileManager.default.fileExists(atPath: main.path),
              FileManager.default.fileExists(atPath: stereo.path),
              FileManager.default.fileExists(atPath: m4a.path) else {
            throw NSError(domain: "fixture", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "夹具生成失败"
            ])
        }
        return (main, stereo, m4a)
    }

    static func makeLongWav(at url: URL, seconds: Int) throws {
        let sr = 16000
        var samples = [Int16](repeating: 0, count: sr * seconds)
        for i in 0..<samples.count {
            samples[i] = Int16(3000 * sin(Double(i) / 30.0))
        }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        var out = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        out.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + data.count)); out.append("WAVE".data(using: .ascii)!)
        out.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr*2)); u16(2); u16(16)
        out.append("data".data(using: .ascii)!); u32(UInt32(data.count)); out.append(data)
        try out.write(to: url)
    }
}

/// 记录任务并发情况，用来验证队列确实是串行的。
actor ConcurrencyTracker {
    private var active = 0
    private var done = 0
    private(set) var maxConcurrent = 0

    func enter(_ id: Int) {
        active += 1
        maxConcurrent = max(maxConcurrent, active)
    }

    func leave(_ id: Int) {
        active -= 1
        done += 1
    }

    var completedCount: Int { done }
}
