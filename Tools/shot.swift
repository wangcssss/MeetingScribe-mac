import MeetingCore
import MeetingUI
import SwiftUI
import AppKit

/// 离屏渲染界面快照，存成 PNG。
///
/// 为什么不用 `ImageRenderer`：它不建窗口，`ScrollView` / `LazyVStack` / `TextField`
/// 这些依赖真实布局的控件会渲染成空白或占位色（转写页正文整片空白就是这么来的）。
/// 放进离屏 `NSWindow` 里走的是和 App 完全一样的布局与绘制路径。
///
/// 用法：
///   .build/debug/shot <输出目录>            用内置演示数据
///   .build/debug/shot <输出目录> --dark     深色模式
@main
struct Shot {
    @MainActor static var appearanceName: NSAppearance.Name = .aqua

    @MainActor
    static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = Array(CommandLine.arguments.dropFirst())
        appearanceName = args.contains("--dark") ? .darkAqua : .aqua
        app.appearance = NSAppearance(named: appearanceName)

        let outDir = URL(fileURLWithPath: args.first(where: { !$0.hasPrefix("--") })
                         ?? "/tmp/ms_shots")
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let store = AppStore()
        await store.load()

        var failures = 0

        // 首页
        failures += await shoot(
            HomeView(search: .constant(""), onOpen: { _ in }, onShowAll: {},
                     onImport: { _ in }, onSettings: {}, onEstimator: {}),
            env: store,
            to: outDir.appendingPathComponent("home.png"), w: 1180, h: 780)

        // 会议列表
        failures += await shoot(
            MeetingListView(search: .constant(""), onlyWithReview: false, onOpen: { _ in }),
            env: store,
            to: outDir.appendingPathComponent("list.png"), w: 1180, h: 780)

        // 复盘主线（带规则包的场景）
        if let m = store.meetings.first(where: { $0.review != nil }) {
            store.select(m.id)
            failures += await shoot(
                DetailView(meeting: m),
                env: store,
                to: outDir.appendingPathComponent("review.png"), w: 1180, h: 860)
        }

        // 纪要主线（没有规则包的场景）
        if let m = store.meetings.first(where: { !$0.scene.isReviewable }) {
            store.select(m.id)
            failures += await shoot(
                DetailView(meeting: m),
                env: store,
                to: outDir.appendingPathComponent("summary.png"), w: 1180, h: 780)
        }

        if failures == 0 { print("快照已输出到 \(outDir.path)") }
        else { print("⚠️ 有 \(failures) 张渲染失败") }
    }

    @MainActor
    static func shoot<V: View>(_ view: V, env: AppStore, to url: URL,
                               w: CGFloat, h: CGFloat) async -> Int {
        let controller = NSHostingController(rootView: AnyView(view.environmentObject(env)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearanceName)
        window.backgroundColor = NSColor.windowBackgroundColor
        window.isOpaque = true
        window.contentViewController = controller
        window.setContentSize(NSSize(width: w, height: h))
        window.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 700_000_000)
        controller.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(nanoseconds: 300_000_000)

        let host = controller.view
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("  ❌ 渲染失败：\(url.lastPathComponent)")
            window.orderOut(nil)
            return 1
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            window.orderOut(nil)
            return 1
        }
        try? png.write(to: url)
        window.orderOut(nil)
        print("  ✅ \(url.lastPathComponent)  \(Int(w))×\(Int(h))")
        return 0
    }
}
