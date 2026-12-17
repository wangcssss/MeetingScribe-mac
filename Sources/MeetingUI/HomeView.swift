import MeetingCore
import SwiftUI

/// 首页。
///
/// 第一眼要回答两个问题：**这 App 能干什么**、**我上次那场在哪**。
/// 所以上半区是价值主张 + 四个主动作，下半区是最近会议。
public struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @Binding public var search: String
    let onOpen: (Meeting) -> Void
    let onShowAll: () -> Void
    /// 新建一场会议（外层负责「音频会上传」的确认）。
    let onImport: (String) -> Void
    let onSettings: () -> Void
    let onEstimator: () -> Void

    public init(search: Binding<String>,
                onOpen: @escaping (Meeting) -> Void,
                onShowAll: @escaping () -> Void,
                onImport: @escaping (String) -> Void,
                onSettings: @escaping () -> Void,
                onEstimator: @escaping () -> Void) {
        _search = search
        self.onOpen = onOpen
        self.onShowAll = onShowAll
        self.onImport = onImport
        self.onSettings = onSettings
        self.onEstimator = onEstimator
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T.s24) {
                hero
                actions
                recent
            }
            .padding(.horizontal, T.s24 * 2)
            .padding(.top, T.s24 * 2)
            .padding(.bottom, T.s24 * 3)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: 价值主张

    private var hero: some View {
        VStack(alignment: .leading, spacing: T.s8) {
            Text("一场对话，一份可核验的报告")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(T.ink)
            Text("转写 → 事实要素 → 逐条核对 → 公司与员工双视角结论。每条结论都能点回原话，每条规则都有法条出处。")
                .font(T.f13)
                .foregroundStyle(T.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 四个主动作

    private var actions: some View {
        HStack(spacing: T.s8) {
            action("开始录音", "mic.fill", "现场录一段") {
                onImport("录音 " + Self.timeLabel())
            }
            action("导入音频", "square.and.arrow.down", "本地音频文件") {
                onImport("导入的录音 " + Self.timeLabel())
            }
            action("补偿估算", "banknote", "N / N+1 / 2N") {
                onEstimator()
            }
            action("API 设置", "key.fill", store.defaultScene == .layoff ? "默认场景：裁员沟通" : "默认场景：\(store.defaultScene.rawValue)") {
                onSettings()
            }
        }
    }

    private func action(_ title: String, _ icon: String, _ subtitle: String,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(alignment: .leading, spacing: T.s8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(T.brand)
                Text(title)
                    .font(T.f13.weight(.medium))
                    .foregroundStyle(T.ink)
                Text(subtitle)
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(T.s12)
            .background(T.card, in: RoundedRectangle(cornerRadius: T.rCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T.rCard, style: .continuous)
                    .strokeBorder(T.hairline, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: 最近会议

    private var recent: some View {
        VStack(alignment: .leading, spacing: T.s12) {
            SectionTitle("最近") {
                Button(action: onShowAll) {
                    HStack(spacing: 4) {
                        Text("全部会议").font(T.f12)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(T.ink3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看全部会议")
            }

            let list = store.meetings
                .filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(6)

            if list.isEmpty {
                EmptyState(systemImage: "waveform",
                           title: search.isEmpty ? "还没有会议" : "没有匹配的会议",
                           message: search.isEmpty
                           ? "导入一段录音，它会出现在这里。"
                           : "换个词试试。")
            } else {
                VStack(spacing: 0) {
                    ForEach(list) { m in
                        MeetingRow(meeting: m)
                            .onTapGesture { onOpen(m) }
                    }
                }
                .background(T.card, in: RoundedRectangle(cornerRadius: T.rCard, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T.rCard, style: .continuous)
                        .strokeBorder(T.hairline, lineWidth: 0.5)
                )
            }
        }
    }

    private static func timeLabel() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }
}

/// 一行会议。行内用发丝线分隔，不用卡片边框 —— 密的时候边框会变成噪点。
public struct MeetingRow: View {
    let meeting: Meeting

    public init(meeting: Meeting) { self.meeting = meeting }

    public var body: some View {
        HStack(alignment: .top, spacing: T.s12) {
            VStack(alignment: .leading, spacing: T.s4) {
                Text(meeting.title)
                    .font(T.f13.weight(.medium))
                    .foregroundStyle(T.ink)
                    .lineLimit(1)
                HStack(spacing: T.s8) {
                    TagChip(text: meeting.scene.rawValue,
                            tint: meeting.scene.isReviewable ? T.brandInk : T.ink3,
                            fill: meeting.scene.isReviewable ? T.brandSoft : T.subtle)
                    if !meeting.segments.isEmpty {
                        Text("\(meeting.speakerCount) 人")
                        Text(meeting.durationLabel)
                    }
                    if meeting.status != .done {
                        StatusPill(text: meeting.status.rawValue,
                                   color: meeting.status == .failed ? T.riskHigh : T.ink3)
                    }
                }
                .font(T.f11)
                .foregroundStyle(T.ink3)
            }
            Spacer(minLength: T.s8)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(T.ink3)
                .padding(.top, 3)
        }
        .padding(.horizontal, T.s12)
        .padding(.vertical, T.s12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(T.hairline).frame(height: 0.5)
        }
        .contentShape(Rectangle())
    }
}
