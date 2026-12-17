import SwiftUI
import AppKit

/// 设计 token —— 视觉体系的唯一来源。
///
/// 规矩（写死在代码里，不给例外）：
/// - **颜色**：语义色，深浅色**成对定义**（底色 + 字色必须一起翻）。
///   只翻底色会出现「白字配浅底」，浅色模式下看不出来。
/// - **字号**：只有 5 级 —— 11 / 12.5 / 13.5 / 15 / 17。不随手写数字。
/// - **间距**：只有 4 的倍数 —— 4 / 8 / 12 / 16 / 20 / 24。
/// - **圆角**：只有 4 档 —— 10（卡片）/ 8（行与控件）/ 6（小标签）/ 胶囊。
/// - **不用阴影分层**。用「底色 + 发丝线」区分层次。阴影在深色下几乎看不见，
///   叠多了在浅色下发脏。
enum T {
    // MARK: 颜色

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }

    // 品牌（唯一主色）
    static let brand = dynamic(0x3B5BA5, 0x8AA3DC)
    static let brandSoft = dynamic(0xEDF1F9, 0x1E2434)
    static let brandInk = dynamic(0x2E4A87, 0x9CB4E6)

    // 中性
    static let canvas = dynamic(0xFAF9F7, 0x15151A)
    static let card = dynamic(0xFFFFFF, 0x1C1C22)
    static let subtle = dynamic(0xF1EFEA, 0x232329)
    static let hairline = dynamic(0xE9E7E2, 0x2A2A32)
    static let ink = dynamic(0x1A1A18, 0xF0EFEC)
    static let ink2 = dynamic(0x55534E, 0xA8A6A0)
    static let ink3 = dynamic(0x8E8C86, 0x6F6D68)

    // 风险（实色，深浅一致 —— 白字在两种主题下都读得清）
    static let riskHigh = Color(hex: 0xB4342A)
    static let riskMedium = Color(hex: 0xB9791F)
    static let riskLow = Color(hex: 0x5C7A3C)
    static let riskInfo = Color(hex: 0x8E8C86)

    // 双视角底色
    static let companyFill = dynamic(0xEDF1F9, 0x1E2434)
    static let companyInk = dynamic(0x2E4A87, 0x9CB4E6)
    static let staffFill = dynamic(0xFAF1E3, 0x2C2317)
    static let staffInk = dynamic(0x8A5A12, 0xE0B473)

    // MARK: 字号（只有 5 级）

    static let f11 = Font.system(size: 11)
    static let f12 = Font.system(size: 12.5)
    static let f13 = Font.system(size: 13.5)
    static let f15 = Font.system(size: 15, weight: .semibold)
    static let f17 = Font.system(size: 17, weight: .semibold)

    // MARK: 间距（只有 4 的倍数）

    static let s4: CGFloat = 4
    static let s8: CGFloat = 8
    static let s12: CGFloat = 12
    static let s16: CGFloat = 16
    static let s20: CGFloat = 20
    static let s24: CGFloat = 24

    // MARK: 圆角（只有 4 档）

    static let rCard: CGFloat = 10
    static let rRow: CGFloat = 8
    static let rChip: CGFloat = 6
    static let rPill: CGFloat = 999
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

// MARK: - 基础组件

/// 卡片：白底 + 发丝线，**无阴影**。
struct Card<Content: View>: View {
    var padding: CGFloat = T.s16
    var radius: CGFloat = T.rCard
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(T.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(T.hairline, lineWidth: 0.5)
            )
    }
}

/// 章节标题。
struct SectionTitle<Trailing: View>: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = T.ink
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String,
         systemImage: String? = nil,
         tint: Color = T.ink,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: T.s8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(T.f13.weight(.semibold))
                .foregroundStyle(T.ink)
            Spacer(minLength: T.s4)
            trailing()
        }
    }
}

/// 标签块：字段名。
struct TagChip: View {
    let text: String
    var tint: Color = T.brandInk
    var fill: Color = T.brandSoft

    var body: some View {
        Text(text)
            .font(T.f11)
            .foregroundStyle(tint)
            .padding(.horizontal, T.s8)
            .padding(.vertical, 3)
            .background(fill, in: RoundedRectangle(cornerRadius: T.rChip, style: .continuous))
    }
}

/// 实色徽标：风险等级。
struct SolidBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color, in: RoundedRectangle(cornerRadius: T.rChip, style: .continuous))
    }
}

/// 说话人头像：实色底 + 白字。颜色跟着说话人编号固定。
struct SpeakerAvatar: View {
    let name: String
    let color: Color
    var size: CGFloat = 20

    private var initial: String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let f = t.first else { return "?" }
        if f.isASCII, f.isLetter { return String(f).uppercased() }
        return String(f)
    }

    var body: some View {
        ZStack {
            Circle().fill(color)
            Text(initial)
                .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 状态胶囊。
struct StatusPill: View {
    let text: String
    var color: Color = T.ink3

    var body: some View {
        Text(text)
            .font(T.f11)
            .foregroundStyle(color)
            .padding(.horizontal, T.s8)
            .padding(.vertical, 3)
            .background(T.subtle, in: Capsule())
    }
}

/// 圆角按钮（纯图标）。**必须有 accessibility label** —— 图标按钮对读屏用户是空的。
struct IconButton: View {
    let systemImage: String
    var label: String
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? T.ink2 : T.ink3.opacity(0.5))
                .frame(width: 28, height: 28)
                .background(Circle().fill(hovering && enabled ? T.subtle : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

/// 主按钮（品牌色）。
struct BrandButton: View {
    let title: String
    var systemImage: String? = nil
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 12, weight: .semibold))
                }
                Text(title).font(T.f12.weight(.medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, T.s12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: T.rRow, style: .continuous)
                    .fill(T.brand)
                    .opacity(enabled ? (hovering ? 0.9 : 1) : 0.35)
            )
            .contentShape(RoundedRectangle(cornerRadius: T.rRow, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// 次按钮（描边）。
struct QuietButton: View {
    let title: String
    var systemImage: String? = nil
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 11, weight: .medium))
                }
                Text(title).font(T.f12)
            }
            .foregroundStyle(enabled ? T.ink2 : T.ink3)
            .padding(.horizontal, T.s12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: T.rRow, style: .continuous)
                    .fill(hovering && enabled ? T.subtle : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: T.rRow, style: .continuous)
                    .strokeBorder(T.hairline, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: T.rRow, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// 空态。
struct EmptyState: View {
    let systemImage: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: T.s12) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(T.ink3)
            Text(title)
                .font(T.f13.weight(.medium))
                .foregroundStyle(T.ink2)
            if let message {
                Text(message)
                    .font(T.f12)
                    .foregroundStyle(T.ink3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, T.s24 * 2)
    }
}
