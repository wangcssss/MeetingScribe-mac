import MeetingCore
import SwiftUI
import AppKit

/// 说话人配色。
///
/// 为什么集中在一处：同一个说话人在转写页左色条、说话人标签、纪要点位里
/// 必须是同一个颜色，否则用户会以为是两个人。早期版本标签按显示名取色，
/// 一旦用户把 S1 改成「张三」，标签就退回默认蓝，和旁边 S2 的蓝撞了。
enum SpeakerPalette {
    static let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal]

    /// 按说话人编号取色（S1 → blue，S2 → green …）。
    static func color(for speakerID: String) -> Color {
        let n = Int(speakerID.replacingOccurrences(of: "S", with: "")) ?? 0
        return colors[max(0, n - 1) % colors.count]
    }

    /// 按**显示名**建立 名字 → 颜色 的映射。
    ///
    /// 纪要的讨论要点里只有说话人的名字（「HR 王」），
    /// 没有编号，光按名字猜的话所有自定义名都会落到默认蓝 ——
    /// 两个人在纪要里看起来是同一个人。这里用编号反查，
    /// 保证纪要里的颜色和转写页的颜色条是同一套。
    static func colorMap(speakerNames: [String: String]) -> [String: Color] {
        var map: [String: Color] = [:]
        for (id, name) in speakerNames {
            map[name] = color(for: id)
        }
        return map
    }
}

/// 复制到剪贴板的小按钮。
///
/// 为什么要有：复盘时最常见的动作不是「导出成文件」，
/// 而是「把这一段结论粘到微信 / 邮件 / 飞书里」——
/// 导出成文件还得再打开一次，复制一次到位。
struct CopyButton: View {
    let title: String
    /// 返回要复制的文本。做成闭包而不是字符串，避免每次渲染都拼一遍大文本。
    let text: () -> String
    @State private var copied = false

    var body: some View {
        Button {
            let value = text()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            Label(copied ? "已复制" : title,
                  systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption)
                .foregroundStyle(copied ? Color.green : Color.secondary)
        }
        .buttonStyle(.plain)
        .help("复制到剪贴板")
    }
}
