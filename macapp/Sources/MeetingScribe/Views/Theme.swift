import SwiftUI

/// 设计 token 与通用组件 —— 视觉体系的唯一来源。
///
/// 方向是**原生精修**（Apple HIG）：不改信息架构，改视觉层级。
/// 材质分层、字阶、说话人头像、卡片化、骨架屏。
///
/// 纪律：
/// - 颜色一律用语义色（`NSColor` / 系统材质 / `.primary.opacity`），
///   浅色深色自动适配。**不要写死色值** —— 深色模式对比度靠语义色保证。
/// - 说话人配色统一走 `SpeakerPalette`，头像和色条必须同色。
/// - 圆角、间距在这里定常量，不要每个视图各写一套。
enum Theme {

    // MARK: - 分层

    /// 卡片背景：浅色近白、深色微微抬起。
    static let card = Color(nsColor: .controlBackgroundColor)
    /// 卡片描边（1pt）。
    static let cardStroke = Color(nsColor: .separatorColor)
    /// 更轻的填充：hover 底色、占位块、内嵌小节。
    static let subtleFill = Color.primary.opacity(0.045)
    /// 分隔竖点（元信息行用）。
    static let metaDot = Color.secondary.opacity(0.6)

    // MARK: - 字阶

    /// 区块标题（原「蓝色竖条 + 粗体」的替代）。
    static let sectionTitle = Font.system(size: 13, weight: .semibold)
    /// 正文。比默认 body 略小一号，长文阅读密度更好。
    static let body = Font.system(size: 13.5)
    /// 次级正文（引用、说明）。
    static let secondary = Font.system(size: 12.5)
    /// 元信息（时间戳、计数、文件名）。
    static let meta = Font.system(size: 11.5)

    // MARK: - 形状

    static let corner: CGFloat = 10
    static let cardPadding: CGFloat = 14
}

// MARK: - 组件

/// 区块标题：彩色小图标 + 标题 + 右侧内容。
///
/// 替代之前满屏的「蓝色竖条 + 粗体字」—— 竖条没有任何信息量，
/// 图标既能表意（概要/要点/决议/待办各不相同），颜色也帮扫读定位。
struct SectionHeader<Trailing: View>: View {
    let title: String
    let systemImage: String
    var iconColor: Color = .accentColor
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String,
         systemImage: String,
         iconColor: Color = .accentColor,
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
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// 卡片容器：统一圆角、底色、描边、内边距。
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.cardPadding
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 1)
            )
    }
}

/// 说话人头像：色底 + 首字。
///
/// 替代「说话人 1」文字 chip —— 竞品（听悟/Otter/妙记）全部用头像/色块，
/// 圆形色点在密集行里比胶囊文字扫读快得多，颜色还和转写页左侧色条同源。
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
            Circle().fill(color.opacity(0.16))
            Text(initial)
                .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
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
            Text(label).font(Theme.meta).foregroundStyle(.secondary)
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
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
            if let message {
                Text(message)
                    .font(Theme.secondary)
                    .foregroundStyle(.secondary)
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
            .fill(Color.secondary.opacity(0.14))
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
