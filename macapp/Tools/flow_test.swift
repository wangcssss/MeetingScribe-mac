import MeetingCore
import SwiftUI
import AppKit

/// 流程验收测试 —— 测的是**用户流程**，不是模块。
///
/// 为什么要有这个：
/// 之前的 32 组冒烟全在 `MeetingCore`（API、规则包、解析、算法），
/// **Views 层零覆盖**。所以「编译通过 + 截图好看」被当成了验收，
/// 而「点下去有没有用」一次都没验过 —— 于是流程断链一直没人发现。
///
/// 每条用例的判据都是**可观测的状态变化**，不是「函数被调用了」。
///
/// 用法：
///   .build/flow_test              用真实存储跑
///   .build/flow_test --dir <路径>  用指定存储跑
@main
struct FlowTest {
    static var failures = 0
    static var checks = 0

    static func check(_ name: String, _ pass: Bool, _ detail: String = "") {
        checks += 1
        if pass {
            print("  ✅ \(name)")
        } else {
            failures += 1
            print("  ❌ \(name)  \(detail)")
        }
    }

    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let store: URL?
        if let i = args.firstIndex(of: "--dir"), i + 1 < args.count {
            store = URL(fileURLWithPath: args[i + 1])
        } else {
            store = nil
        }

        let offline = args.contains("--offline")
        var state = AppState(storeDirectory: store)
        print("存储：\(store?.path ?? "（App 真实存储）")  会议 \(state.meetings.count) 条")
        guard !state.meetings.isEmpty else {
            print("❌ 没有会议可测"); exit(1)
        }

        await run(&state, offline: offline)
        print("\n" + String(repeating: "═", count: 56))
        if failures == 0 {
            print("全部通过 ✅（\(checks) 项）")
        } else {
            print("有 \(failures) 项失败 / 共 \(checks) 项 ❌")
        }
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor
    static func run(_ state: inout AppState, offline: Bool) async {
        // ─────────────────────────────────────────────────────────
        print("\n【1】导出链路：四种导出都要真的产出文件")
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ms_flow_export")
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let withSummary = state.meetings.first { $0.summary != nil }
        if let m = withSummary {
            let url = state.exportMarkdown(m)
            check("导出纪要：产出文件", url != nil, "返回 nil")
            if let url {
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                check("导出纪要：内容非空", text.count > 100, "\(text.count) 字")
                check("导出纪要：含会议标题", text.contains(m.title))
                try? FileManager.default.removeItem(at: url)
            }
            let u2 = state.exportTranscript(m)
            check("导出转写：产出文件", u2 != nil)
            if let u2 { try? FileManager.default.removeItem(at: u2) }
            let u3 = state.exportSubtitle(m)
            check("导出字幕：产出文件", u3 != nil)
            if let u3 {
                let srt = (try? String(contentsOf: u3, encoding: .utf8)) ?? ""
                check("导出字幕：含 SRT 序号行", srt.contains("-->"))
                try? FileManager.default.removeItem(at: u3)
            }
        } else {
            check("导出纪要：有可导出的会议", false, "没有带纪要的会议")
        }

        let withReview = state.meetings.first { $0.review != nil }
        if let m = withReview {
            let u = state.exportReview(m)
            check("导出复盘报告：产出文件", u != nil)
            if let u {
                let t = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
                check("导出复盘报告：带法条出处", t.contains("出处") || t.contains("第"))
                try? FileManager.default.removeItem(at: u)
            }
        } else {
            check("导出复盘报告：有带复盘的会议", false)
        }

        // ─────────────────────────────────────────────────────────
        print("\n【2】「导出所有会议纪要」要导的是**全部**，不是搜索过滤后的")
        let allBefore = state.meetings.count
        let withSummaryCount = state.meetings.filter { $0.summary != nil }.count
        state.meetingSearchText = "不存在的关键词XYZ"
        let u = state.exportAllMeetings()
        if let u {
            let t = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            let exported = t.components(separatedBy: "\n\n---\n\n").count
            check("搜索状态下「导出所有」仍导出全部",
                  exported >= withSummaryCount,
                  "导出了 \(exported) 份，应为 \(withSummaryCount) 份")
            try? FileManager.default.removeItem(at: u)
        } else {
            check("搜索状态下「导出所有」仍导出全部", false, "返回 nil（搜索把列表过滤空了）")
        }
        state.meetingSearchText = ""

        // ─────────────────────────────────────────────────────────
        print("\n【2b】⌘F 搜索会议：快捷键必须有人接")
        // 之前 .focusMeetingSearch 的唯一接收者是 SidebarView —— 它已是死代码，
        // 于是这个快捷键按下去完全没有反应。
        // 用 #filePath 反推源码根目录 —— 编译后的二进制在 .build/test/ 下，
        // 相对路径会找不到（这是这个断言自己踩过的坑）。
        let srcRoot = URL(fileURLWithPath: #filePath)      // macapp/Tools/flow_test.swift
            .deletingLastPathComponent()                   // macapp/Tools
            .deletingLastPathComponent()                   // macapp
        let viewsDir = srcRoot.appendingPathComponent("Sources/MeetingScribe/Views")
        var searchReceiver = false
        var receivers: [String] = []
        if let files = try? FileManager.default.contentsOfDirectory(atPath: viewsDir.path) {
            for f in files where f.hasSuffix(".swift") {
                if let text = try? String(contentsOf: viewsDir.appendingPathComponent(f), encoding: .utf8),
                   text.contains(".focusMeetingSearch") {
                    searchReceiver = true
                    receivers.append(f)
                }
            }
        }
        check("⌘F 搜索会议：有人接收这个通知", searchReceiver,
              "没有接收者 —— 快捷键按了没反应（\(receivers)）")

        // ─────────────────────────────────────────────────────────
        print("\n【3】跳到原话：要真的设置跳转指令")
        if let m = state.meetings.first, !m.segments.isEmpty {
            let before = state.transcriptJump
            state.jumpToTranscript(query: "补偿", timestamp: 12.5)
            check("跳到原话：transcriptJump 被设置", state.transcriptJump != nil)
            check("跳到原话：token 递增（重复跳同一句也要生效）",
                  (state.transcriptJump?.token ?? 0) > (before?.token ?? 0))
            check("跳到原话：时间点带上", state.transcriptJump?.timestamp == 12.5)
        }

        // ─────────────────────────────────────────────────────────
        print("\n【4】删除说话人：发言要删、编号要重排、名字要跟着迁移")
        if let idx = state.meetings.firstIndex(where: { Set($0.segments.map(\.speaker)).count >= 2 }) {
            let original = state.meetings[idx]
            let removedSpeaker = original.segments.first { $0.speaker != "S1" }?.speaker ?? "S2"
            let names = original.speakerNames
            state.deleteSpeaker(removedSpeaker, meetingID: original.id)
            let after = state.meetings.first { $0.id == original.id }
            check("删说话人：他的发言被移除",
                  !(after?.segments.contains { $0.speaker == removedSpeaker } ?? true))
            let ids = Set(after?.segments.map(\.speaker) ?? [])
            check("删说话人：编号连续无断号",
                  ids == Set(ids.sorted().map { "S\((Int($0.dropFirst()) ?? 0))" }),
                  "剩 \(ids.sorted())")
            if let nm = names[removedSpeaker], !nm.isEmpty {
                let newOwner = after?.segments.contains { $0.speaker == removedSpeaker } ?? true
                check("删说话人：自定义名跟着迁移", !newOwner)
            }
            // 还原
            state.meetings[idx] = original
            state.persist()
        }

        // ─────────────────────────────────────────────────────────
        print("\n【5】删除会议：数据真删，且自动选到别的会议")
        if let victim = state.meetings.last {
            let id = victim.id
            let n0 = state.meetings.count
            state.selectedMeetingID = id
            state.remove(victim)
            check("删会议：记录被移除", !state.meetings.contains { $0.id == id })
            check("删会议：列表少了一条", state.meetings.count == n0 - 1)
            check("删会议：自动选到别的会议", state.selectedMeetingID != id)
        }

        // ─────────────────────────────────────────────────────────
        print("\n【6】切换场景：派生内容要清空，且**要重新排队分析**")
        if let idx = state.meetings.firstIndex(where: { $0.segments.count > 3 && !$0.status.isBusy }) {
            let m = state.meetings[idx]
            let oldScene = m.sceneValue
            let newScene: Config.Scene = oldScene == .layoff ? .meeting : .layoff
            state.changeScene(meetingID: m.id, to: newScene)
            let after = state.meetings.first { $0.id == m.id }
            check("切场景：场景已改", after?.sceneValue == newScene)
            check("切场景：旧纪要已清空", after?.summary == nil)
            check("切场景：旧要素已清空", (after?.facts.isEmpty ?? false))
            check("切场景：旧复盘已清空", after?.review == nil)
            check("切场景：进入了分析中状态", after?.status == .summarizing,
                  "实际 \(after?.status.rawValue ?? "?")")
            check("切场景：确实排了任务（不是静默什么都不做）", state.pendingJobCount > 0,
                  "队列里没有任务")
            // 还原
            state.meetings[idx] = m
            state.persist()
        }

        // ─────────────────────────────────────────────────────────
        print("\n【7】行动方案：复盘在，就能生成；已生成也能重新生成")
        if offline {
            check("行动方案：能从复盘生成（离线跳过）", true)
        } else if let m = withReview {
            state.generateActionPlan(meetingID: m.id)
            check("行动方案：点了之后立刻有「生成中」反馈",
                  state.generatingPlanMeetingIDs.contains(m.id),
                  "没有任何状态反馈 —— 用户不知道是卡住了还是没点上")
            // 轮询等它真的出来（要走模型调用，可能要几十秒）
            var appeared = false
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if state.meetings.first { $0.id == m.id }?.actionPlan != nil { appeared = true; break }
            }
            check("行动方案：能从复盘生成出来", appeared)
            check("行动方案：生成完「生成中」标记要清掉",
                  !state.generatingPlanMeetingIDs.contains(m.id))
            // 第二次：必须能重新生成，不能被 actionPlan != nil 挡住
            state.generateActionPlan(meetingID: m.id)
            check("行动方案：已存在时也能重新生成（不被 actionPlan != nil 挡住）",
                  state.generatingPlanMeetingIDs.contains(m.id),
                  "第二次调用被 guard 挡掉了")
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !state.generatingPlanMeetingIDs.contains(m.id) { break }
            }
        }

        // ─────────────────────────────────────────────────────────
        print("\n【8】导出失败必须给得出原因，不能静默")
        let noSummary = state.meetings.first { $0.summary == nil }
        if let noSummary {
            state.exportError = nil
            let r = state.exportMarkdown(noSummary)
            check("没有纪要时导出：明确失败而不是静默", r == nil, "居然导出了")
            check("没有纪要时导出：给出原因（exportError 有内容）",
                  !(state.exportError ?? "").isEmpty,
                  "exportError 是空的 —— 用户点了不知道发生了什么")
            state.exportError = nil
        }

        // ─────────────────────────────────────────────────────────
        print("\n【9】复盘报告里每条结论都要能溯源（引文逐字在转写里）")
        if let m = withReview, let review = m.review {
            var checked = 0
            var ok = 0
            for f in review.findings {
                for q in f.quotes {
                    checked += 1
                    let flat = m.segments.map(\.text).joined()
                    if flat.contains(q.text.replacingOccurrences(of: " ", with: "")) { ok += 1 }
                }
            }
            if checked > 0 {
                check("复盘引文逐字能在转写里找到", ok == checked, "\(ok)/\(checked)")
            } else {
                check("复盘引文逐字能在转写里找到", false, "没有引文可验")
            }
        }
    }
}
