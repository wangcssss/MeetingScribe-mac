import MeetingCore
import SwiftUI

/// 底部状态栏：连接状态、使用的模型、当前会议统计。
///
/// 这块是设计稿里一开始就有的（§3 架构图最下面一行），
/// 但一直没实现 —— macOS 原生 App 没有状态栏会显得很没完工。
struct StatusBar: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting?

    var body: some View {
        HStack(spacing: 7) {
            // 连接状态：点 + 字，颜色语义与 StatusBadge 一致
            HStack(spacing: 5) {
                Circle()
                    .fill(state.isKeyConfigured ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(state.isKeyConfigured ? "已连接" : "未配置 Key")
                    .foregroundStyle(state.isKeyConfigured ? Color.secondary : Color.orange)
            }
            .help(state.apiKeyStatus)

            MetaDot()
            Text("asr-1.0").foregroundStyle(.secondary)
            MetaDot()
            // 显示**实际用的**模型：主力过载时会自动降级，写死主力模型就是骗人
            Text(state.llmModelInUse)
                .foregroundStyle(state.llmModelInUse == Config.llmModel ? Color.secondary : Color.orange)
                .help(state.llmModelInUse == Config.llmModel
                      ? "纪要模型"
                      : "主力模型 \(Config.llmModel) 当前不可用，已自动降级到 \(state.llmModelInUse)")

            Spacer(minLength: 12)

            // 队列状态：没任务时不占位
            if state.pendingJobCount > 0 {
                Text("队列中 \(state.pendingJobCount) 个任务")
                    .foregroundStyle(.orange)
                MetaDot()
            }

            // 当前会议统计
            if let meeting, !meeting.segments.isEmpty {
                Text(meeting.durationLabel)
                MetaDot()
                Text("\(Set(meeting.segments.map(\.speaker)).count) 位说话人")
                if meeting.isWordLevel {
                    MetaDot()
                    Text("字级时间戳").foregroundStyle(.orange)
                }
                if meeting.sceneValue != .meeting {
                    MetaDot()
                    Text(meeting.sceneValue.rawValue).foregroundStyle(.secondary)
                }
                if meeting.review != nil {
                    MetaDot()
                    Text("复盘已生成").foregroundStyle(.secondary)
                }
            } else {
                Text("\(state.meetings.count) 场会议")
            }
        }
        .font(Theme.meta)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.cardStroke).frame(height: 0.5)
        }
    }
}
