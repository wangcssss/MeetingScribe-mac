import MeetingCore
import SwiftUI

/// 会议列表行 —— 腾讯会议「全部会议」那种行结构：
/// 时间在左、标题加粗、元信息一行灰字、右侧留操作位。
///
/// 行间用 0.5 pt 发丝线分隔，不用卡片边框 —— 列表密的时候边框会变成噪点。
struct MeetingListRow: View {
    let meeting: Meeting
    var isSelected: Bool = false
    var showsSceneTag: Bool = true
    var trailing: AnyView? = nil

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(timeLabel)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.ink3)
                .frame(width: 42, alignment: .leading)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                Text(meeting.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)

                HStack(spacing: 7) {
                    if showsSceneTag {
                        // **只有带规则包的场景上品牌蓝** ——
                        // 蓝色 = 这场能出复盘报告。列表扫一眼就知道哪几场值得复盘。
                        let isReviewable = meeting.sceneValue.supportsReview
                        TagChip(text: meeting.sceneValue.rawValue,
                                tint: isReviewable ? Theme.brandInk : Theme.ink2,
                                fill: isReviewable ? Theme.brandSoft : Theme.subtleFill)
                    }
                    if !meeting.segments.isEmpty {
                        Text("\(Set(meeting.segments.map(\.speaker)).count) 人")
                        MetaDot()
                        Text(meeting.durationLabel)
                    }
                    if meeting.status != .done {
                        MetaDot()
                        StatusBadge(label: meeting.status.displayName, color: statusColor)
                    }
                }
                .font(Theme.meta)
                .foregroundStyle(Theme.ink3)
            }

            Spacer(minLength: 8)

            if let trailing {
                trailing
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerInner, style: .continuous)
                .fill(isSelected ? Theme.subtleFill : (hovering ? Theme.subtleFill.opacity(0.6) : Color.clear))
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.cardStroke)
                .frame(height: 0.5)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var timeLabel: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: meeting.createdAt)
    }

    private var statusColor: Color {
        switch meeting.status {
        case .failed: return .red
        case .needRetry: return .orange
        default: return Theme.brandInk
        }
    }
}

/// 会议列表面板（左侧图标栏「会议」进入）。
struct MeetingListView: View {
    @EnvironmentObject private var state: AppState
    @Binding var searchText: String
    let onlyWithReview: Bool
    let onOpen: (Meeting) -> Void

    /// 按日期分组（腾讯会议「全部会议」按天分组）。
    private var groups: [(title: String, items: [Meeting])] {
        let source = onlyWithReview
            ? state.meetings.filter { $0.review != nil }
            : state.meetings
        let filtered = source.filter { m in
            searchText.isEmpty
                || m.title.localizedCaseInsensitiveContains(searchText)
                || m.fileName.localizedCaseInsensitiveContains(searchText)
        }
        let cal = Calendar.current
        let buckets = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.createdAt) }
        return buckets.keys.sorted(by: >).map { day in
            let items = (buckets[day] ?? []).sorted { $0.createdAt > $1.createdAt }
            return (Self.dayTitle(day), items)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(onlyWithReview ? "回顾" : "全部会议")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(onlyWithReview ? "已生成复盘报告的会议" : "全部 \(state.meetings.count) 场")
                    .font(Theme.secondary)
                    .foregroundStyle(Theme.ink3)
                Spacer()
            }
            .padding(.horizontal, Theme.pageMargin)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Rectangle().fill(Theme.cardStroke).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if groups.isEmpty {
                        EmptyStateView(systemImage: onlyWithReview ? "clock.arrow.circlepath" : "waveform",
                                       title: onlyWithReview ? "还没有复盘报告" : "还没有会议",
                                       message: onlyWithReview
                                           ? "裁员沟通、绩效谈话、试用期考核这三类场景会产出复盘报告。"
                                           : "导入或录制一段录音，这里就会出现列表。")
                        .padding(.top, 40)
                    } else {
                        ForEach(groups, id: \.title) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.ink3)
                                    .padding(.horizontal, 12)
                                ForEach(group.items) { meeting in
                                    MeetingListRow(meeting: meeting,
                                                   isSelected: state.selectedMeetingID == meeting.id)
                                    .onTapGesture { onOpen(meeting) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.pageMargin - 12)
                .padding(.vertical, 14)
            }
        }
        .background(Theme.canvasBg)
    }

    private static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "今天" }
        if cal.isDateInYesterday(day) { return "昨天" }
        let f = DateFormatter()
        f.dateFormat = "M 月 d 日"
        return f.string(from: day)
    }
}
