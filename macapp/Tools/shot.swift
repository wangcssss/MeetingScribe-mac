import MeetingCore
import SwiftUI
import AppKit
import AVFoundation

/// 离屏渲染界面快照，存成 PNG。
///
/// 用途：不依赖屏幕是否亮着 / 窗口是否在前台，就能验证界面渲染结果。
/// 之前靠 `screencapture -l <窗口ID>` 截图，遇到锁屏或窗口不在当前空间就失败。
///
/// 为什么用 NSWindow + NSHostingController 而不是 ImageRenderer：
/// ImageRenderer 不建窗口，ScrollView / LazyVStack / TextField 这些
/// 依赖真实布局的控件会渲染成空白或占位色（实测转写页正文整片空白）。
/// 放进一个离屏的 NSWindow 里，走的是和 App 完全一样的布局与绘制路径。
///
/// 用法：
///   .build/shot <输出目录>           用内置演示数据
///   .build/shot <输出目录> --real    读 App 的真实存储（看真实数据长什么样）
@main
struct Shot {
    /// 截图用的外观。`--dark` 切深色，用来核对深色模式下的对比度。
    @MainActor static var appearanceName: NSAppearance.Name = .aqua

    @MainActor
    static func main() async {
        // command-line 工具默认没有 App 身份，NSWindow 需要一个 NSApplication。
        // 用 .accessory：不抢焦点、不进 Dock。
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = Array(CommandLine.arguments.dropFirst())
        appearanceName = args.contains("--dark") ? .darkAqua : .aqua
        // 明确指定外观。
        //
        // 之前没设，离屏进程里 `NSColor.selectedContentBackgroundColor`
        // 解析不出来 → 选中行画成纯黑，文字也跟着看不见。
        // 真实 App 跑在正常的桌面会话里，外观是能解析的。
        app.appearance = NSAppearance(named: appearanceName)

        let outDir = URL(fileURLWithPath: args.first(where: { !$0.hasPrefix("--") })
                         ?? "/tmp/ms_shots")
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let useReal = args.contains("--real")
        let state: AppState
        if let idx = args.firstIndex(of: "--dir"), idx + 1 < args.count {
            // 读指定存储目录（配合 seed --dir 造的演示库，看要素/复盘有内容的样子）
            state = AppState(storeDirectory: URL(fileURLWithPath: args[idx + 1]))
            print("读取存储：\(args[idx + 1])，\(state.meetings.count) 条")
        } else if useReal {
            state = AppState()          // 默认就是 App 的真实存储目录
            print("读取真实存储：\(state.meetings.count) 条")
        } else {
            let store = outDir.appendingPathComponent("store", isDirectory: true)
            try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
            state = AppState(storeDirectory: store)
            state.meetings = [demoMeeting()]
        }

        // 默认取第一条已完成会议；`--scene <场景>` 可以指定渲染哪个场景，
        // 用来核对「引擎通用、规则包垂直」在第二个规则包下同样成立。
        var picked: Meeting?
        if let idx = args.firstIndex(of: "--scene"), idx + 1 < args.count {
            let want = args[idx + 1]
            picked = state.meetings.first { $0.scene == want && $0.status == .done }
                ?? state.meetings.first { $0.scene == want }
            if picked == nil { print("!! 没找到场景为 \(want) 的会议") }
        }
        guard let meeting = picked
                ?? state.meetings.first(where: { $0.status == .done })
                ?? state.meetings.first else {
            print("没有可渲染的会议")
            return
        }
        state.selectedMeetingID = meeting.id
        // 诊断用：不选中任何会议。
        // 用来区分「选中的行渲染不出来」和「整行都渲染不出来」——
        // 前者多半是 List 选中态在离屏窗口里的绘制问题，不是内容问题。
        if args.contains("--no-select") { state.selectedMeetingID = nil }

        // 先把 Key 状态初始化好，否则状态栏和设置页拍出来都是「未配置 Key」。
        // 只读操作：读钥匙串 + 读构建期内置 Key，不会写任何东西。
        await state.initializeAPIKey()

        let makeKey = args.contains("--key")
        var failures = 0

        // 整窗（图标栏 + 主区 + 底部搜索胶囊）。
        // 不用 NavigationSplitView：它在离屏环境不实例化侧栏列，
        // 这里手工拼一个 HStack，视觉上等价。
        failures += await shootWindow(
            HStack(spacing: 0) {
                IconRail(mode: .constant(.home))
                HomeView(searchText: .constant(""),
                         onStartRecording: {}, onImport: {}, onEstimator: {}, onAPI: {},
                         onOpenMeeting: { _ in }, onShowAll: {})
                    .frame(maxWidth: .infinity)
            }
            .overlay(alignment: .bottom) {
                SearchPill(text: .constant(""))
                    .frame(width: 420)
                    .padding(.bottom, 26)
            }
            .environmentObject(state),
            to: outDir.appendingPathComponent("window.png"), width: 1180, height: 760, makeKey: makeKey)

        // 首页单独一张（大按钮网格 + 最近会议），看排版细节用
        failures += await shootWindow(
            HomeView(searchText: .constant(""),
                     onStartRecording: {}, onImport: {}, onEstimator: {}, onAPI: {},
                     onOpenMeeting: { _ in }, onShowAll: {})
                .environmentObject(state),
            to: outDir.appendingPathComponent("home.png"), width: 1117, height: 760, makeKey: makeKey)

        // 图标栏单独一张
        failures += await shootWindow(IconRail(mode: .constant(.home)),
                                      to: outDir.appendingPathComponent("rail.png"),
                                      width: 63, height: 760, makeKey: makeKey)

        // 会议列表单独一张
        failures += await shootWindow(
            MeetingListView(searchText: .constant(""), onlyWithReview: false, onOpen: { _ in })
                .environmentObject(state),
            to: outDir.appendingPathComponent("list.png"), width: 900, height: 760, makeKey: makeKey)

        // 侧栏
        failures += await shootWindow(SidebarView().environmentObject(state),
                                      to: outDir.appendingPathComponent("sidebar.png"),
                                      width: 240, height: 760, makeKey: makeKey)
        // 纪要页
        failures += await shootWindow(SummaryPane(meeting: meeting).environmentObject(state),
                                      to: outDir.appendingPathComponent("summary.png"),
                                      width: 860, height: 700, makeKey: makeKey)
        // 转写页
        failures += await shootWindow(TranscriptPane(meeting: meeting).environmentObject(state),
                                      to: outDir.appendingPathComponent("transcript.png"),
                                      width: 860, height: 700, makeKey: makeKey)
        // 转写页 + 搜索词（看命中高亮和当前命中的深黄底色）
        failures += await shootWindow(TranscriptPane(meeting: meeting, initialQuery: "补偿")
                                        .environmentObject(state),
                                      to: outDir.appendingPathComponent("transcript-search.png"),
                                      width: 860, height: 700, makeKey: makeKey)
        // 字幕页
        failures += await shootWindow(SubtitlePane(meeting: meeting),
                                      to: outDir.appendingPathComponent("subtitle.png"),
                                      width: 860, height: 700, makeKey: makeKey)
        // 要素页（所有场景都有）
        failures += await shootWindow(FactsPane(meeting: meeting).environmentObject(state),
                                      to: outDir.appendingPathComponent("facts.png"),
                                      width: 860, height: 700, makeKey: makeKey)
        // 复盘页（只有带规则包的场景才有）。
        // 单独挑一条**真的生成了复盘**的会议 —— 默认选中的那条可能没有复盘，
        // 那样这张图根本拍不出来，改版前后就无从对比。
        if let reviewMeeting = state.meetings.first(where: { $0.review != nil }) {
            failures += await shootWindow(ReviewPane(meeting: reviewMeeting).environmentObject(state),
                                          to: outDir.appendingPathComponent("review.png"),
                                          width: 860, height: 700, makeKey: makeKey)
        } else {
            print("  ⚠️ 没有带复盘的会议，跳过 review.png")
        }
        // 底部状态栏
        failures += await shootWindow(StatusBar(meeting: meeting).environmentObject(state),
                                      to: outDir.appendingPathComponent("statusbar.png"),
                                      width: 1000, height: 28, makeKey: makeKey)
        // 播放条（单独一张，看按钮/滑杆/时间排布）
        failures += await shootWindow(PlayerBar(meeting: meeting).environmentObject(state),
                                      to: outDir.appendingPathComponent("playerbar.png"),
                                      width: 860, height: 46, makeKey: makeKey)

        // 各种状态：挑出不同 status 的会议分别渲染纪要页
        for (label, status) in [("needretry", MeetingStatus.needRetry),
                                ("failed", MeetingStatus.failed),
                                ("queued", MeetingStatus.queued)] {
            guard let m = state.meetings.first(where: { $0.status == status }) else { continue }
            failures += await shootWindow(SummaryPane(meeting: m).environmentObject(state),
                                          to: outDir.appendingPathComponent("state-\(label).png"),
                                          width: 860, height: 460, makeKey: makeKey)
        }

        // 空态：没有会议时的引导（导入 / 录音 / 拖放说明）
        let emptyStore = outDir.appendingPathComponent("empty-store-\(UUID().uuidString)",
                                                       isDirectory: true)
        try? FileManager.default.createDirectory(at: emptyStore, withIntermediateDirectories: true)
        let emptyState = AppState(storeDirectory: emptyStore)
        failures += await shootWindow(DetailView().environmentObject(emptyState),
                                      to: outDir.appendingPathComponent("state-empty.png"),
                                      width: 860, height: 520, makeKey: makeKey)

        // 设置页（TabView 的 tab 栏离屏不渲染，所以两张分别指定初始页来拍）
        failures += await shootWindow(SettingsView(initialTab: .general).environmentObject(state),
                                      to: outDir.appendingPathComponent("settings.png"),
                                      width: 480, height: 320, makeKey: makeKey)
        failures += await shootWindow(SettingsView(initialTab: .api).environmentObject(state),
                                      to: outDir.appendingPathComponent("settings-api.png"),
                                      width: 480, height: 560, makeKey: makeKey)

        if failures == 0 {
            print("快照已输出到 \(outDir.path)")
        } else {
            print("⚠️ 有 \(failures) 张渲染失败")
        }
    }

    static func demoMeeting() -> Meeting {
        var meeting = Meeting(title: "裁员沟通复盘", fileName: "layoff_2026-11.wav")
        meeting.status = .done
        meeting.duration = 1043
        meeting.timestampLevel = "word"
        meeting.scene = Config.Scene.interview.rawValue
        meeting.speakerNames = ["S1": "产品经理", "S2": "技术负责人"]
        // 指向一段 4 秒静音 WAV：让 PlayerBar 进入渲染路径，截图能验收播放条样式。
        // 真实时长和 meeting.duration 不一致没关系 —— bar 未载入时用会议时长画范围。
        meeting.sourcePath = demoAudioURL().path
        meeting.segments = demoSegments()
        meeting.summary = Summary(
            summary: "本次会议确认了补偿方案的计算口径，明确由 HR 在两周内出具书面方案。",
            points: [DiscussionPoint(speaker: "说话人 1", timestamp: "约 00:03",
                                    text: "补偿方案按 N+1 计算，需确认社保缴纳截止日")],
            decisions: ["补偿方案暂定 N+1，两周内出书面方案"],
            todos: [Todo(task: "出具书面补偿方案", owner: "HR 王", due: "两周内")])
        return meeting
    }

    /// 生成（或复用）一段 4 秒静音 WAV，给演示会议当源音频。
    static func demoAudioURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ms_demo_audio.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        if let file = try? AVAudioFile(forWriting: url, settings: fmt.settings) {
            let frames = AVAudioFrameCount(fmt.sampleRate * 4)
            if let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) {
                buf.frameLength = frames   // 全零 = 静音
                try? file.write(from: buf)
            }
        }
        return url
    }

    static func demoSegments() -> [Segment] {
        let lines = ["我们今天谈一下岗位调整的事情。", "公司希望你主动提出离职。",
                     "补偿方案是N加1，十五个月工资。", "如果签了协议，社保断缴也没有影响。"]
        var segs: [Segment] = []
        var t = 0.0
        var id = 0
        for (i, line) in lines.enumerated() {
            let spk = i.isMultiple(of: 2) ? "S1" : "S2"
            for ch in line {
                segs.append(Segment(id: id, start: t, end: t + 0.28, speaker: spk, text: String(ch)))
                id += 1
                t += 0.28
            }
            t += 0.35
        }
        return segs
    }

    /// 把视图放进一个离屏窗口，布局完成后抓图存 PNG。返回失败数（0 = 成功）。
    ///
    /// - Parameter makeKey: 把窗口设为 key 窗口。
    ///   离屏窗口默认不是 key 的，SwiftUI 的 `List` 会以为窗口处于「非活跃」状态，
    ///   选中行会画成纯黑且文字不合成（实测：侧栏选中的那条标题整个消失）。
    ///   真实 App 的窗口是 key 的，所以这属于离屏渲染的假象，不是界面 bug ——
    ///   但要确认这一点，就得让离屏窗口也变成 key 再拍一张对比。
    @MainActor
    static func shootWindow<V: View>(_ view: V, to url: URL,
                                     width: CGFloat, height: CGFloat,
                                     toolbar: Bool = false,
                                     makeKey: Bool = false) async -> Int {
        let controller = NSHostingController(rootView: AnyView(view))
        let frame = NSRect(x: 0, y: 0, width: width, height: height)

        let window = NSWindow(contentRect: frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        if toolbar {
            window.toolbar = NSToolbar(identifier: "shot.toolbar")
        }
        window.contentViewController = controller
        // cacheDisplay 不会画窗口自己的背景，透明区域在 PNG 里会变成纯黑，
        // 深色文字直接消失（实测整张图黑底黑字）。这里补一层窗口底色。
        window.appearance = NSAppearance(named: appearanceName)
        window.backgroundColor = NSColor.windowBackgroundColor
        window.isOpaque = true
        window.setContentSize(NSSize(width: width, height: height))
        window.orderFrontRegardless()
        if makeKey {
            NSApplication.shared.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }

        // 等 SwiftUI 完成首轮布局与绘制
        try? await Task.sleep(nanoseconds: 900_000_000)
        controller.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(nanoseconds: 400_000_000)

        let hostView = controller.view
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        guard let rep = hostView.bitmapImageRepForCachingDisplay(in: hostView.bounds) else {
            print("  ❌ 渲染失败（无法创建位图）: \(url.lastPathComponent)")
            window.orderOut(nil)
            return 1
        }
        hostView.cacheDisplay(in: hostView.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            print("  ❌ 渲染失败（无法编码 PNG）: \(url.lastPathComponent)")
            window.orderOut(nil)
            return 1
        }
        try? png.write(to: url)
        window.orderOut(nil)
        print("  ✅ \(url.lastPathComponent)  \(Int(width))×\(Int(height))")
        return 0
    }
}
