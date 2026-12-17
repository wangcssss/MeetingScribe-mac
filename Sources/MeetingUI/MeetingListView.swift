import MeetingCore
import SwiftUI

/// 会议列表。按天分组 + 搜索。
public struct MeetingListView: View {
    @EnvironmentObject private var store: AppStore
    @Binding public var search: String
    let onlyWithReview: Bool
    let onOpen: (Meeting) -> Void

    @FocusState private var searchFocused: Bool

    private var source: [Meeting] {
        (onlyWithReview ? store.meetings.filter { $0.review != nil } : store.meetings)
            .filter {
                search.isEmpty
                    || $0.title.localizedCaseInsensitiveContains(search)
                    || $0.speakerNames.values.contains { $0.localizedCaseInsensitiveContains(search) }
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var groups: [(String, [Meeting])] {
        let cal = Calendar.current
        let buckets = Dictionary(grouping: source) { cal.startOfDay(for: $0.createdAt) }
        return buckets.keys.sorted(by: >).map { day in
            (Self.dayTitle(day), (buckets[day] ?? []).sorted { $0.createdAt > $1.createdAt })
        }
    }

    public init(search: Binding<String>,
                onlyWithReview: Bool,
                onOpen: @escaping (Meeting) -> Void) {
        _search = search
        self.onlyWithReview = onlyWithReview
        self.onOpen = onOpen
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: T.s12) {
                Text(onlyWithReview ? "回顾" : "全部会议")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(T.ink)
                searchField
            }
            .padding(.horizontal, T.s24)
            .padding(.top, T.s20)
            .padding(.bottom, T.s12)

            Rectangle().fill(T.hairline).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: T.s20) {
                    if source.isEmpty {
                        EmptyState(systemImage: onlyWithReview ? "checkmark.seal" : "waveform",
                                   title: onlyWithReview ? "还没有复盘报告" : "还没有会议",
                                   message: onlyWithReview
                                   ? "裁员沟通、绩效谈话、试用期不通过这三类场景会产出复盘报告。"
                                   : "导入一段录音，这里就会出现列表。")
                    } else {
                        ForEach(groups, id: \.0) { day, items in
                            VStack(alignment: .leading, spacing: T.s8) {
                                Text(day)
                                    .font(T.f11)
                                    .foregroundStyle(T.ink3)
                                    .padding(.horizontal, T.s12)
                                VStack(spacing: 0) {
                                    ForEach(items) { m in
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
                }
                .padding(.horizontal, T.s24)
                .padding(.vertical, T.s16)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusMeetingSearch)) { _ in
            searchFocused = true
        }
        .onAppear {
            // ⌘F 是从别的页面切过来的：通知发的时候这一页还没挂载，
            // onReceive 不会触发 —— 所以这里补一次。
            if store.pendingSearchFocus {
                store.pendingSearchFocus = false
                searchFocused = true
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: T.s8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(T.ink3)
            TextField("搜索会议、说话人或转写内容", text: $search)
                .textFieldStyle(.plain)
                .font(T.f13)
                .foregroundStyle(T.ink)
                .focused($searchFocused)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(T.ink3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, T.s12)
        .padding(.vertical, 7)
        .background(T.card, in: Capsule())
        .overlay(Capsule().strokeBorder(searchFocused ? T.brand.opacity(0.5) : T.hairline, lineWidth: 0.5))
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
