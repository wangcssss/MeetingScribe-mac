import MeetingCore
import SwiftUI

/// 首页 —— 照抄腾讯会议首页：左侧大图标按钮网格，右侧「今天 + 最近会议」，底部居中搜索胶囊。
///
/// 为什么要有首页：原来 App 的主区只有「侧栏列表 + 详情」，
/// 用户打开 App 面对的是一列会议名，**看不出这个 App 能干什么**。
/// 腾讯会议的做法是：主区正对用户摆四个大按钮，第一眼就知道能做什么。
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @Binding var searchText: String

    let onStartRecording: () -> Void
    let onImport: () -> Void
    let onEstimator: () -> Void
    let onAPI: () -> Void
    let onOpenMeeting: (Meeting) -> Void
    let onShowAll: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                // ── 左：四个主动作 ──
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 24) {
                        HStack(spacing: 28) {
                            BrandTileButton(title: "开始录音",
                                           systemImage: "mic.fill",
                                           subtitle: "现场录一段") {
                                onStartRecording()
                            }
                            BrandTileButton(title: "导入录音",
                                           systemImage: "square.and.arrow.down",
                                           subtitle: "本地音频文件") {
                                onImport()
                            }
                        }
                        HStack(spacing: 28) {
                            BrandTileButton(title: "补偿估算",
                                           systemImage: "banknote",
                                           subtitle: "N / N+1 / 2N") {
                                onEstimator()
                            }
                            BrandTileButton(title: "API 设置",
                                           systemImage: "key.fill",
                                           subtitle: state.isKeyConfigured ? "已配置" : "尚未配置") {
                                onAPI()
                            }
                        }
                    }
                    .padding(.top, 56)
                    .padding(.leading, 48)

                    Spacer(minLength: 0)
                }
                .frame(width: 420, alignment: .leading)

                // ── 右：今天 + 最近会议 ──
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Self.dateTitle)
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                            Text(Self.dateSubtitle)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.ink3)
                        }
                        Spacer()
                        QuietCapsuleButton(title: "全部会议", systemImage: "chevron.right") {
                            onShowAll()
                        }
                    }
                    .padding(.horizontal, Theme.pageMargin)
                    .padding(.top, 48)
                    .padding(.bottom, 16)

                    Rectangle().fill(Theme.cardStroke).frame(height: 0.5)

                    recentList
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.canvasBg)
    }

    @ViewBuilder
    private var recentList: some View {
        let recent = state.meetings
            .filter { m in
                searchText.isEmpty
                    || m.title.localizedCaseInsensitiveContains(searchText)
                    || m.fileName.localizedCaseInsensitiveContains(searchText)
            }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(8)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if recent.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform")
                            .font(.system(size: 40))
                            .foregroundStyle(Theme.brandStart.opacity(0.35))
                        Text(searchText.isEmpty ? "暂无会议" : "没有匹配的会议")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.ink2)
                        Text(searchText.isEmpty
                             ? "导入一段录音，它会出现在这里。"
                             : "换个词试试，或者去「全部会议」里找。")
                            .font(Theme.secondary)
                            .foregroundStyle(Theme.ink3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 70)
                } else {
                    ForEach(recent) { meeting in
                        MeetingListRow(meeting: meeting,
                                       isSelected: state.selectedMeetingID == meeting.id)
                        .onTapGesture { onOpenMeeting(meeting) }
                    }
                }
            }
            .padding(.horizontal, Theme.pageMargin - 12)
            .padding(.vertical, 12)
        }
    }

    private static var dateTitle: String {
        let f = DateFormatter()
        f.dateFormat = "M 月 d 日"
        return f.string(from: Date())
    }

    private static var dateSubtitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEEE"
        let week = f.string(from: Date())
        let cal = Calendar.current
        let day = cal.component(.day, from: Date())
        return "\(week) · 本月第 \(day) 天"
    }
}
