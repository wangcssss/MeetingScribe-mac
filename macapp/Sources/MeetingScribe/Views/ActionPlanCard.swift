import MeetingCore
import SwiftUI

/// 行动层「接下来」三段卡：定性一句话 → 行动清单 → 时效倒计时。
///
/// 放在复盘正文最上面，理由和补偿估算器一样：用户看完 12 条核对结果，
/// 真正带走的是「这对我意味着什么、下一步做什么、还剩多少时间」。
/// 这一层是 AdviceFilter 刻意留出的**唯一**允许写行动内容的版面 ——
/// 代价是每条都必须挂清单内出处，chip 能点回复盘对应条目。
struct ActionPlanCard: View {
    @EnvironmentObject private var state: AppState
    let plan: ActionPlan
    let meeting: Meeting
    let pack: RulePack
    /// 点出处 → 滚到复盘里对应的核对结论。
    let onJump: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("接下来", systemImage: "list.clipboard") {
                // 之前行动方案**只能生成一次**（AppState 里 guard 了 actionPlan == nil），
                // 复盘重跑之后这里就再也刷新不了，两边口径会打架。
                // 现在给一个显式的「重新生成」入口。
                if !state.generatingPlanMeetingIDs.contains(meeting.id) {
                    IconCircleButton(systemImage: "arrow.clockwise",
                                     help: "重新生成行动方案") {
                        state.generateActionPlan(meetingID: meeting.id)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            characterizationCard
            checklistCard
            deadlineCard
            if plan.isFallback {
                Text("行动清单为本地按检查清单整理的索引（模型整理这一步未成功），没有新增任何判断。")
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - ① 定性一句话

    private var characterizationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("一句话定性")
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
                Text(plan.characterization)
                    .font(Theme.body)
                    .fontWeight(.medium)
                if !plan.characterizationRuleIDs.isEmpty {
                    ruleChips(plan.characterizationRuleIDs, prefix: "定性依据：")
                }
            }
        }
    }

    // MARK: - ② 行动清单

    private var checklistCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("行动清单")
                        .font(Theme.meta)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("列路径与法定后果，不替你选")
                        .font(Theme.meta)
                        .foregroundStyle(Theme.metaDot)
                }
                ForEach(plan.items) { item in
                    ActionItemRow(item: item, pack: pack, onJump: onJump)
                    if item.id != plan.items.last?.id {
                        Divider()
                    }
                }
            }
        }
    }

    // MARK: - ③ 时效倒计时（纯本地算术，不信模型算日期）

    private var deadlineCard: some View {
        let status = StatutoryDeadline.arbitrationLimitation(reference: meeting.createdAt)
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("时效倒计时")
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(status.expired ? "已过" : "剩 \(status.remainingDays) 天")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(status.expired ? Color.red : Color.orange)
                    Text("劳动仲裁时效一年（《劳动争议调解仲裁法》第27条）")
                        .font(Theme.body)
                }
                if status.expired {
                    Text("按会议日期推算已超过一年。时效存在中断、中止的法定情形，这个结论可能不准 —— 尽快向劳动仲裁委或执业律师当面核实起算点。")
                        .font(Theme.secondary)
                        .foregroundStyle(.secondary)
                }
                Text("口径：起算点按这场会议的日期 \(Self.dateFormatter.string(from: meeting.createdAt)) 近似；法律上的起算点是「知道或应当知道权利被侵害之日」，通常以实际解除/争议发生日为准。")
                    .font(Theme.meta)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 出处 chips

    private func ruleChips(_ ruleIDs: [String], prefix: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(prefix)
                .font(Theme.meta)
                .foregroundStyle(.secondary)
            FlowChips(ruleIDs: ruleIDs, pack: pack, onJump: onJump)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()
}

/// 一条行动：类别 chip + 正文 + 出处（可点回复盘）。
private struct ActionItemRow: View {
    let item: ActionPlan.Item
    let pack: RulePack
    let onJump: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(item.kind.displayName)
                .font(Theme.meta)
                .foregroundStyle(kindColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(kindColor.opacity(0.12), in: Capsule())
                .frame(width: 68, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.text)
                    .font(Theme.body)
                    .fixedSize(horizontal: false, vertical: true)
                if let rule = pack.rules.first(where: { $0.id == item.ruleID }) {
                    Button {
                        onJump(item.ruleID)
                    } label: {
                        Text("出处：\(rule.title) · \(rule.article)")
                            .font(Theme.meta)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }

    /// 四类句式各给一个稳定颜色，扫读时能分清「这是路径还是后果」。
    private var kindColor: Color {
        switch item.kind {
        case .option: return .blue
        case .consequence: return .purple
        case .process: return .green
        case .deadline: return .orange
        }
    }
}

/// 出处 chip 的横向排布（数量少，Wrap 用 HStack 足够，超宽时截断不炸布局）。
private struct FlowChips: View {
    let ruleIDs: [String]
    let pack: RulePack
    let onJump: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ruleIDs.prefix(4), id: \.self) { id in
                if let rule = pack.rules.first(where: { $0.id == id }) {
                    Button {
                        onJump(id)
                    } label: {
                        Text(rule.title)
                    }
                    .buttonStyle(.link)
                    .font(Theme.meta)
                }
            }
        }
    }
}
