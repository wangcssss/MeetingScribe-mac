import MeetingCore
import MeetingUI
import SwiftUI

@main
struct MeetingScribeApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            AppShell()
                .environmentObject(store)
                .task { await store.load() }
                .frame(minWidth: 1000, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("导入录音…") {
                    NotificationCenter.default.post(name: .importAudio, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .pasteboard) {
                Button("搜索会议") {
                    NotificationCenter.default.post(name: .focusMeetingSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
            }
        }
    }
}
