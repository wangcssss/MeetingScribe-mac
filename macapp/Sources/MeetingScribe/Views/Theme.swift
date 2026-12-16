import SwiftUI
import AppKit

/// 设计 token 与通用组件 —— 视觉体系的唯一来源。
///
/// 方向：**腾讯会议风格**（品牌蓝渐变 + 大留白 + 圆角矩形色块）。
/// 色值与尺寸全部从本机 `/Applications/TencentMeeting.app` 真机截图逐像素采样量出，
/// 不是目测估的：
///
/// | 参照 | 实测值 |
/// |---|---|
/// | 品牌蓝 | `#316FF6` → `#3B7AF6`（水平渐变，左深右浅）|
/// | 大图标按钮 | 78 × 78 pt，圆角 ≈12 pt |
/// | 左侧图标栏 | 63 pt 宽，底色 `#F3F3F4` |
/// | 主区底色 | `#FFFFFF` 纯白 |
/// | 浅蓝标签块 | `#DDE9FD` / `#EDF2FE` |
///
/// 纪律：
/// - 颜色一律用语义色，浅色深色自动适配。**不要写死色值** —— 深色模式对比度靠语义色保证。
/// - 说话人配色统一走 `SpeakerPalette`，头像和色条必须同色。
/// - 圆角、间距在这里定常量，不要每个视图各写一套。
enum Theme {

    // MARK: - 颜色

    /// 深浅色自动切换的颜色。
    ///
    /// 腾讯会议没有深色版，所以深色下的明度是我们自己定的：
    /// **结构照抄，明度反转**；品牌蓝两个主题都不变（品牌色不随主题翻转是这类产品的通例）。
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }

    // 品牌
    static let brandStart = dynamic(light: 0x316FF6, dark: 0x2F63E8)
    static let brandEnd = dynamic(light: 0x3B7AF6, dark: 0x3B7AF6)
    /// 品牌蓝水平渐变（腾讯会议大按钮就是这个）。
    static let brand = LinearGradient(colors: [brandStart, brandEnd],
                                      startPoint: .leading, endPoint: .trailing)
    /// 标签块底（腾讯会议「会议主题 / 发言人」那一类）。
    static let brandSoft = dynamic(light: 0xE8F0FD, dark: 0x1B2740)
    /// 标签块上的字。
    static let brandInk = dynamic(light: 0x2A5BD7, dark: 0x8FB4FF)

    /// 双视角 · 公司方（蓝）。
    ///
    /// **必须成对定义** —— 浅色模式是「浅蓝底 + 深蓝字」，
    /// 深色模式要翻成「暗蓝底 + 亮蓝字」。只翻底色不翻字色，
    /// 深色下就是白字配浅底，直接看不见。
    static let companyFill = dynamic(light: 0xE8F0FD, dark: 0x1B2740)
    static let companyInk  = dynamic(light: 0x2A5BD7, dark: 0x8FB4FF)

    /// 双视角 · 员工方（琥珀）。
    static let staffFill = dynamic(light: 0xFDF0DC, dark: 0x33270F)
    static let staffInk  = dynamic(light: 0xB45309, dark: 0xF0B95C)

    // 中性
    /// 左侧图标栏底。
    static let railBg = dynamic(light: 0xF3F3F4, dark: 0x1E1E20)
    /// 主区底（纯白 / 近黑）。
    static let canvasBg = dynamic(light: 0xFFFFFF, dark: 0x141416)
    /// 卡片底。
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1C1C1F)
    /// 更轻的填充：hover 底色、占位块、内嵌小节、胶囊。
    static let subtleFill = dynamic(light: 0xF2F3F5, dark: 0x252529)
    /// 分隔发丝线。
    static let cardStroke = dynamic(light: 0xECECEE, dark: 0x2C2C30)
    /// 分隔竖点（元信息行用）。
    static let metaDot = dynamic(light: 0xB9B9BE, dark: 0x6F6D66)

    /// 正文色（标题级）。
    static let ink = dynamic(light: 0x1A1A1A, dark: 0xF2F2F4)
    /// 次级正文。
    static let ink2 = dynamic(light: 0x3D3D3D, dark: 0xB9B9BE)
    /// 三级文字（时间戳、计数、文件名）。
    static let ink3 = dynamic(light: 0x8A8A8E, dark: 0x7A7A80)

    // MARK: - 字阶

    /// 区块标题（章节级）。
    static let sectionTitle = Font.system(size: 13, weight: .semibold)
    /// 标题（页面级）。
    static let pageTitle = Font.system(size: 15, weight: .semibold)
    /// 正文。比默认 body 略小一号，长文阅读密度更好。
    static let body = Font.system(size: 13.5)
    /// 次级正文（引用、说明）。
    static let secondary = Font.system(size: 12.5)
    /// 元信息（时间戳、计数、文件名）。
    static let meta = Font.system(size: 11.5)

    // MARK: - 形状

    /// 大卡片（首页面板、详情页浮卡）。
    static let cornerCard: CGFloat = 16
    /// 列表行 / 胶囊。
    static let cornerRow: CGFloat = 12
    /// 大图标按钮（实测 12）。
    static let cornerBtn: CGFloat = 12
    /// 内层小卡（密集内容区用小圆角，不然显松垮）。
    static let cornerInner: CGFloat = 8
    /// 胶囊 / 输入框。
    static let cornerField: CGFloat = 999

    /// 卡片内边距。
    static let cardPadding: CGFloat = 14
    /// 兼容旧调用点。
    static let corner: CGFloat = 12

    // MARK: - 尺寸

    /// 左侧图标栏宽度（实测 63）。
    static let railWidth: CGFloat = 63
    /// 大图标按钮边长（实测 78）。
    static let bigButton: CGFloat = 78
    /// 大按钮网格间距。
    static let gapGrid: CGFloat = 22
    /// 页面留白。
    static let pageMargin: CGFloat = 24
}

// MARK: - 颜色工具

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    /// 0xRRGGBB 十六进制色值。
    ///
    /// 深色模式下要换色的地方请用 `Theme.dynamic(light:dark:)`，
    /// 不要用这个 —— 这个是**固定色**（品牌色、风险等级色这类语义色用）。
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

// MARK: - 组件

/// 区块标题：彩色小图标 + 标题 + 右侧内容。
///
/// 替代之前满屏的「蓝色竖条 + 粗体字」—— 竖条没有任何信息量，
/// 图标既能表意（概要/要点/决议/待办各不相同），颜色也帮扫读定位。
struct SectionHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    var iconColor: Color = Theme.brandInk
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String,
         systemImage: String,
         iconColor: Color = Theme.brandInk,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.iconColor = iconColor
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 16)
            Text(title)
                .font(Theme.sectionTitle)
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// 卡片容器：统一圆角、底色、描边、内边距。
///
/// **不画阴影** —— 腾讯会议靠「留白 + 色块」分层，不靠阴影；
/// 阴影叠多了会显得脏，而且深色模式下几乎看不见。
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.cardPadding
    var radius: CGFloat = Theme.cornerInner
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 0.5)
            )
    }
}

/// 说话人头像：实色圆底 + 白字。
///
/// 竞品（听悟/Otter/妙记）全部用头像/色块，圆形色点在密集行里比胶囊文字扫读快得多，
/// 颜色还和转写页左侧色条同源。
struct SpeakerAvatar: View {
    let name: String
    let color: Color
    var size: CGFloat = 22

    /// 取首字：中文名取姓，英文名取首字母，兜底取编号数字。
    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        if first.isASCII, first.isLetter { return String(first).uppercased() }
        return String(first)
    }

    var body: some View {
        ZStack {
            Circle().fill(color)
            Text(initial)
                .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 状态圆点 + 文案（会议状态徽标）。
struct StatusBadge: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(Theme.meta).foregroundStyle(Theme.ink2)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Theme.subtleFill, in: Capsule())
    }
}

/// 元信息行里的「·」分隔点，统一样式。
struct MetaDot: View {
    var body: some View {
        Text("·")
            .font(Theme.meta)
            .foregroundStyle(Theme.metaDot)
            .accessibilityHidden(true)
    }
}

/// 空态：图标 + 标题 + 说明 + 可选操作。
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    var message: String? = nil
    var action: (() -> Void)? = nil
    var actionTitle: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34))
                .foregroundStyle(Theme.ink3)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.ink)
            if let message {
                Text(message)
                    .font(Theme.secondary)
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
            }
            if let action, let actionTitle {
                Button(actionTitle, action: action)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

/// 骨架屏横条：加载态占位。
///
/// 之前加载态是「文字 + 转圈」，界面一片空白；骨架条能提前把
/// 版式交代清楚，等待感知短得多。动画只用透明度呼吸，
/// 不引第三方库，也不做渐变扫光（macOS 上容易掉帧）。
struct SkeletonLine: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12

    @State private var pulsing = false

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Theme.ink3.opacity(0.16))
            .frame(width: width, height: height)
            .opacity(pulsing ? 0.45 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

/// 纪要页的骨架屏：标题条 + 三行正文，重复 n 组。
struct SkeletonBlock: View {
    var groups: Int = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(0..<groups, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonLine(width: 96, height: 13)
                    SkeletonLine()
                    SkeletonLine().padding(.trailing, 40)
                    SkeletonLine().padding(.trailing, 110)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}
