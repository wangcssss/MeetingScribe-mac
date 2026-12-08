import MeetingCore
import SwiftUI
import AppKit

/// 补偿估算器 —— 行动包「②算钱」的界面。
///
/// 纯本地计算（`CompensationEstimator`），不发任何请求、不碰 API：
/// 金额面板上每个数字都能展开到法条出处，这是这个产品对「可辩护」的坚持。
///
/// 抽成独立视图文件是项目惯例：ContentView 里内联大视图会让
/// Swift 类型检查器超时（见 ContentView 的注释）。
struct EstimatorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var hireDate = Calendar.current.date(from: DateComponents(year: 2022, month: 3, day: 1)) ?? Date()
    @State private var lastDate = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31)) ?? Date()
    @State private var wageText = ""
    @State private var socialText = ""

    private var result: CompensationEstimator.Result? {
        let cal = Calendar.current
        guard let wage = Double(wageText.replacingOccurrences(of: ",", with: "")), wage > 0 else { return nil }
        let h = cal.dateComponents([.year, .month, .day], from: hireDate)
        let l = cal.dateComponents([.year, .month, .day], from: lastDate)
        guard let hy = h.year, let hm = h.month, let hd = h.day,
              let ly = l.year, let lm = l.month, let ld = l.day else { return nil }
        // 社平留空 = 主动不算封顶（估算器给出 notes 提醒），不当非法输入
        let social = Double(socialText.replacingOccurrences(of: ",", with: ""))
        return CompensationEstimator.estimate(CompensationEstimator.Input(
            hireYear: hy, hireMonth: hm, hireDay: hd,
            lastYear: ly, lastMonth: lm, lastDay: ld,
            avgMonthlyWage: wage,
            localSocialAvgMonthly: social))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("补偿估算", systemImage: "banknote")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Theme.cardPadding)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    inputCard
                    if let result {
                        amountsCard(result)
                        basisCard(result)
                        if !result.notes.isEmpty { notesCard(result) }
                    } else {
                        emptyHint
                    }
                    disclaimer
                }
                .padding(Theme.cardPadding)
            }
        }
        .frame(minWidth: 480, idealWidth: 520, minHeight: 480, idealHeight: 620)
    }

    // MARK: - 输入

    private var inputCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("输入", systemImage: "square.and.pencil")
                DatePicker("入职日期（用工之日）", selection: $hireDate,
                           displayedComponents: .date)
                DatePicker("最后工作日", selection: $lastDate,
                           displayedComponents: .date)
                LabeledContent("前 12 个月平均月薪（税前）") {
                    TextField("如 18000", text: $wageText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("当地上年社平月工资（选填）") {
                    TextField("如 12000", text: $socialText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                        .multilineTextAlignment(.trailing)
                }
                Text("社平用于第47条三倍封顶和个税免税线判断；可在当地人社局官网查「全口径城镇单位就业人员平均工资」，或按社保缴费基数上限 ÷ 3。不填也能算 N，只是不核封顶。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 结果

    private func amountsCard(_ r: CompensationEstimator.Result) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("三种情形，三个数", systemImage: "sum")
                HStack(spacing: 12) {
                    amountTile(title: "N",
                               caption: "协商解除/到期不续",
                               value: r.n,
                               emphasis: false)
                    amountTile(title: "N+1",
                               caption: "无提前30天通知",
                               value: r.nPlus1,
                               emphasis: false)
                    amountTile(title: "2N",
                               caption: "违法解除赔偿金",
                               value: r.twoN,
                               emphasis: true)
                }
                Text("2N 与 N 不互得：主张赔偿金就不再重复主张经济补偿（第87条）。哪个数能用上，取决于复盘里这场对话被定成什么性质。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func amountTile(title: String, caption: String, value: Double, emphasis: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .foregroundStyle(emphasis ? Color.accentColor : Color.secondary)
            Text(Self.yuan(value))
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(emphasis ? Color.accentColor.opacity(0.08) : Theme.subtleFill,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func basisCard(_ r: CompensationEstimator.Result) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader("怎么算出来的", systemImage: "list.bullet", iconColor: .secondary)
                basisLine("工龄", Self.durationText(r.serviceMonths))
                basisLine("补偿月数 N", r.nMonths == r.nMonths.rounded()
                          ? "\(Int(r.nMonths)) 个月"
                          : "\(String(format: "%.1f", r.nMonths)) 个月")
                basisLine("计算基数", Self.yuan(r.base)
                          + (r.capApplied ? "（社平三倍封顶）" : "（本人平均月工资）"))
                if let line = r.taxFreeLine {
                    basisLine("个税免税线", Self.yuan(line) + "（社平×12×3）")
                }
                Button {
                    copySummary(r)
                } label: {
                    Label("复制测算摘要", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
    }

    private func basisLine(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }

    private func notesCard(_ r: CompensationEstimator.Result) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("口径与提醒", systemImage: "exclamationmark.arrow.triangle.2.circlepath", iconColor: .orange)
                ForEach(Array(r.notes.enumerated()), id: \.offset) { _, note in
                    HStack(alignment: .top, spacing: 6) {
                        Text("·").bold()
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(0.85))
                }
            }
        }
    }

    private var emptyHint: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label("先填「前 12 个月平均月薪」", systemImage: "hand.point.up.left")
                    .font(.callout)
                Text("税前应发口径：把最近 12 个月的工资、奖金、津贴加起来 ÷ 12（第47条第3款）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var disclaimer: some View {
        Text("本测算按通用规则的一般口径进行，用于帮你把数额的量级摆到桌面上，不构成法律意见；个案（提成口径、年终奖分摊、旧规工龄）请咨询执业律师。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 辅助

    static func yuan(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return "¥" + (f.string(from: NSNumber(value: v)) ?? String(format: "%.0f", v))
    }

    static func durationText(_ months: Int) -> String {
        let y = months / 12, m = months % 12
        if y == 0 { return "\(m) 个月" }
        if m == 0 { return "\(y) 年" }
        return "\(y) 年 \(m) 个月"
    }

    /// 摘要里带上法条出处 —— 截图发出去也站得住。
    private func copySummary(_ r: CompensationEstimator.Result) {
        var lines = [
            "补偿测算（MeetingScribe）",
            "工龄：\(Self.durationText(r.serviceMonths))｜补偿月数 N = \(String(format: "%.1f", r.nMonths))｜基数 \(Self.yuan(r.base))",
            "N = \(Self.yuan(r.n))",
            "N+1 = \(Self.yuan(r.nPlus1))",
            "2N = \(Self.yuan(r.twoN))",
        ]
        if let line = r.taxFreeLine {
            lines.append("个税免税线 ≈ \(Self.yuan(line))")
        }
        lines.append("依据：《劳动合同法》第40/47/87条（测算不构成法律意见）")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
    }
}
