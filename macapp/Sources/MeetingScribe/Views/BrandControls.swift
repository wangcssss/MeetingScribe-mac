import SwiftUI

/// 腾讯会议风格的控件集。
///
/// 规格全部照抄真机实测：
/// - 大图标按钮 78×78 pt、圆角 12 pt、品牌蓝水平渐变
/// - 纯图标按钮 30×30 pt、hover 浅灰底
/// - 标签块 6 pt 圆角、品牌蓝浅底
/// - 分段控件：浅灰底槽 + 选中项白底

// MARK: - 大图标按钮

/// 首页主动作：78×78 的品牌蓝圆角方块 + 下方文字标签。
///
/// 腾讯会议首页的「加入会议 / 快速会议 / 预定会议 / 共享屏幕」就是这套。
struct BrandTileButton: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.cornerBtn, style: .continuous)
                        .fill(Theme.brand)
                        .opacity(enabled ? (hovering ? 0.88 : 1) : 0.4)
                    Image(systemName: systemImage)
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.white)
                        .opacity(enabled ? 1 : 0.6)
                }
                .frame(width: Theme.bigButton, height: Theme.bigButton)

                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.ink3)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(title)
    }
}

// MARK: - 胶囊按钮

/// 品牌蓝胶囊按钮：顶栏的主操作。
struct BrandCapsuleButton: View {
    let title: String
    var systemImage: String? = nil
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 11, weight: .semibold))
                }
                Text(title).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(Theme.brand).opacity(enabled ? (hovering ? 0.88 : 1) : 0.4)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
    }
}

/// 中性胶囊按钮：次级操作（描边，不抢主操作）。
struct QuietCapsuleButton: View {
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
                Text(title).font(.system(size: 12.5))
            }
            .foregroundStyle(Theme.ink2)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(hovering ? Theme.subtleFill : Color.clear)
            )
            .overlay(
                Capsule().strokeBorder(Theme.cardStroke, lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
    }
}

/// 复制到剪贴板的胶囊按钮。
///
/// **不要用 `QuietCapsuleButton` 代替它** —— 那个的 action 是 `() -> Void`，
/// 把 `text()` 的返回值丢掉了，点了不会复制任何东西。
/// （这个坑我踩过一次：把复盘页的 `CopyButton` 换成胶囊按钮后，复制功能静默失效。）
struct CopyCapsuleButton: View {
    let title: String
    var systemImage: String = "doc.on.doc"
    let text: () -> String

    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        Button {
            let value = text()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(copied ? "已复制" : title).font(.system(size: 12.5))
            }
            .foregroundStyle(copied ? Theme.dynamic(light: 0x1F7A45, dark: 0x8FDDB2) : Theme.ink2)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(hovering ? Theme.subtleFill : Color.clear)
            )
            .overlay(
                Capsule().strokeBorder(Theme.cardStroke, lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("复制到剪贴板")
    }
}

// MARK: - 纯图标按钮

/// 30×30 的纯图标圆钮：顶栏次操作与卡片右上角的图标组。
///
/// 用来替代原来「图标 + chevron.down」的 Menu —— 一个按钮挂两个下拉信号
/// （图标本身已是「向下导出」，再加指示器）纯视觉噪音。
struct IconCircleButton: View {
    let systemImage: String
    var help: String = ""
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? Theme.ink2 : Theme.ink3.opacity(0.5))
                .frame(width: 30, height: 30)
                .background(Circle().fill(hovering && enabled ? Theme.subtleFill : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: - 标签块

/// 腾讯会议式标签块：浅蓝底 + 深蓝字。
///
/// 用来标字段名（解除方式 / 补偿方案 / 离职日期）——
/// 现在这些是「标签 + 值」平铺，加上色块后一眼能扫。
struct TagChip: View {
    let text: String
    var tint: Color = Theme.brandInk
    var fill: Color = Theme.brandSoft

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// 实色小徽标：风险等级用。
///
/// 腾讯会议系产品的高危提示一律用**实色块 + 白字**，不用描边淡底 ——
/// 扫视时实色块的定位速度明显更快。
struct SolidBadge: View {
    let label: String
    let color: Color

    var body: some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - 分段控件

/// 腾讯会议式分段控件：不是系统的 `Picker(.segmented)`，
/// 而是「文字标签 + 选中项浅蓝底」的一排按钮。
struct SegmentBar<T: Hashable>: View {
    struct Item: Identifiable {
        let id: T
        let title: String
    }

    let items: [Item]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                Button {
                    selection = item.id
                } label: {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: selection == item.id ? .semibold : .regular))
                        .foregroundStyle(selection == item.id ? Theme.brandInk : Theme.ink2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selection == item.id ? Theme.brandSoft : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 搜索胶囊

/// 底部居中的搜索胶囊（腾讯会议首页底部那一排）。
struct SearchPill: View {
    @Binding var text: String
    var placeholder: String = "搜索会议或转写内容"
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink3)
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.ink3)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .onSubmit(onSubmit)
            Button(action: onSubmit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Theme.brand))
            }
            .buttonStyle(.plain)
            .help("搜索")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(
            Capsule().fill(Theme.card)
        )
        .overlay(
            Capsule().strokeBorder(focused ? Theme.brandStart.opacity(0.6) : Theme.cardStroke, lineWidth: 0.5)
        )
    }
}
