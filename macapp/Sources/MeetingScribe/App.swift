import MeetingCore
import SwiftUI


@main
struct MeetingScribeApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .task {
                    await state.initializeAPIKey()
                }
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1180, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("导入录音…") {
                    NotificationCenter.default.post(name: .importAudio, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            // 把 ⌘F 从「查找」抢过来做会议搜索 —— 这个 App 里唯一的「找」就是找会议
            CommandGroup(after: .pasteboard) {
                Button("搜索会议") {
                    NotificationCenter.default.post(name: .focusMeetingSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
                Button("在转写中搜索") {
                    NotificationCenter.default.post(name: .focusTranscriptSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            CommandMenu("会议") {
                Button("重新生成纪要") {
                    NotificationCenter.default.post(name: .regenerateSummary, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button("重新转写") {
                    NotificationCenter.default.post(name: .retryTranscribe, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .option])

                Divider()

                Button("导出当前纪要…") {
                    NotificationCenter.default.post(name: .exportMeetingMarkdown, object: nil)
                }
                .keyboardShortcut("e", modifiers: .command)

                // 复盘报告是这个产品**最核心的交付物**，
                // 必须能从 macOS 原生的菜单栏导出来 ——
                // 之前只在窗口右上角的工具栏菜单里有，等于原生入口上不可达。
                Button("导出复盘报告…") {
                    NotificationCenter.default.post(name: .exportReviewReport, object: nil)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Button("导出列表中所有会议纪要…") {
                    NotificationCenter.default.post(name: .exportAllMeetings, object: nil)
                }

                Divider()

                Button("删除当前会议…") {
                    NotificationCenter.default.post(name: .deleteMeeting, object: nil)
                }
                .keyboardShortcut(.delete, modifiers: .command)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(state)
        }
    }
}
