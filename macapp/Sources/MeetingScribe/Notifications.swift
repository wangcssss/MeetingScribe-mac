import Foundation

/// 菜单项 / 快捷键与界面之间的通知名。
///
/// 单独一个文件（而不是放在 App.swift 里）：这样离屏渲染工具
/// 也能只编译视图 + 核心，不用把整个 App 的入口一起拖进来。
extension Notification.Name {
    static let importAudio = Notification.Name("com.local.meetingscribe.importAudio")
    static let startRecording = Notification.Name("com.local.meetingscribe.startRecording")
    static let regenerateSummary = Notification.Name("com.local.meetingscribe.regenerateSummary")
    static let exportMarkdown = Notification.Name("com.local.meetingscribe.exportMarkdown")
    static let renameMeeting = Notification.Name("com.local.meetingscribe.renameMeeting")
    static let focusMeetingSearch = Notification.Name("com.local.meetingscribe.focusMeetingSearch")
    static let focusTranscriptSearch = Notification.Name("com.local.meetingscribe.focusTranscriptSearch")
    static let retryTranscribe = Notification.Name("com.local.meetingscribe.retryTranscribe")
    static let exportMeetingMarkdown = Notification.Name("com.local.meetingscribe.exportMeetingMarkdown")
    static let exportReviewReport = Notification.Name("com.local.meetingscribe.exportReviewReport")
    static let exportAllMeetings = Notification.Name("com.local.meetingscribe.exportAllMeetings")
    /// 只导出当前搜索/排序下看到的那批会议。
    static let exportFilteredMeetings = Notification.Name("com.local.meetingscribe.exportFilteredMeetings")
    static let deleteMeeting = Notification.Name("com.local.meetingscribe.deleteMeeting")
}
