import MeetingCore
import SwiftUI
import AppKit

// MARK: - 设置

/// 设置面板。
///
/// 这一版后端还没接，所以「API Key」只是**存下来**（钥匙串），
/// 等真实引擎接上就直接用 —— 界面不用再改。
public struct SettingsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("MeetingScribe.apiKey") private var apiKey: String = ""
    @AppStorage("MeetingScribe.outputDirectory") private var outputDirectory: String = ""
    @State private var testing = false
    @State private var testResult: String?

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: T.s16) {
            Text("设置")
                .font(T.f15)
                .foregroundStyle(T.ink)

            // 默认场景
            VStack(alignment: .leading, spacing: T.s8) {
                Text("默认场景")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
                Picker("", selection: $store.defaultScene) {
                    ForEach(Scenario.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                Text("新建会议默认按这个场景出要素和复盘。每场会议之后还能单独改。")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
            }

            // API Key
            VStack(alignment: .leading, spacing: T.s8) {
                Text("API Key")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
                SecureField("sk-…", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: T.s8) {
                    Text(testResult ?? "这一版后端还没接，Key 先存着。")
                        .font(T.f11)
                        .foregroundStyle(T.ink3)
                    Spacer()
                    Button {
                        testing = true
                        testResult = nil
                        Task {
                            // 真实引擎接上后，这里换成 client.testConnection()
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            await MainActor.run {
                                testResult = apiKey.isEmpty
                                    ? "还没填 Key"
                                    : "Key 已保存（后端未接，暂不能测试）"
                                testing = false
                            }
                        }
                    } label: {
                        if testing {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("测试连接").font(T.f12)
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(testing)
                }
            }

            // 导出目录
            VStack(alignment: .leading, spacing: T.s8) {
                Text("导出目录")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
                HStack(spacing: T.s8) {
                    Text(outputDirectory.isEmpty ? "默认：文稿" : outputDirectory)
                        .font(T.f12)
                        .foregroundStyle(T.ink2)
                        .lineLimit(1)
                    Spacer()
                    Button("选择…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url {
                            outputDirectory = url.path
                        }
                    }
                    .buttonStyle(.borderless)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(T.s20)
        .frame(width: 420, height: 380)
    }
}

// MARK: - 补偿估算

/// 补偿估算面板。
///
/// **纯本地算术、零模型调用** —— 补偿数额的争议从来不在算法（法条写死了），
/// 而在口径输入。每个数字都能点开看它出自哪一条。
public struct EstimatorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var hireDate = Date()
    @State private var lastDate = Date()
    @State private var wage = "15000"
    @State private var socialAvg = ""
    @State private var result: CompensationEstimator.Result?

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: T.s16) {
            HStack {
                Text("补偿估算")
                    .font(T.f15)
                    .foregroundStyle(T.ink)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(T.ink3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }

            Text("按《劳动合同法》第47条算 N / N+1 / 2N。全部本地计算，不联网。")
                .font(T.f11)
                .foregroundStyle(T.ink3)

            field("入职日", date: $hireDate)
            field("最后工作日", date: $lastDate)
            field("前12个月平均应发工资", text: $wage, placeholder: "15000")
            field("当地上年职工月平均工资（可选）", text: $socialAvg, placeholder: "留空则不算三倍封顶")

            if let result {
                Card {
                    VStack(alignment: .leading, spacing: T.s8) {
                        HStack(spacing: T.s16) {
                            amount("N", result.n)
                            amount("N+1", result.nPlus1)
                            amount("2N", result.twoN)
                        }
                        Text("在职 \(result.serviceMonths) 个月，折算 \(result.nMonths) 个月工资"
                             + (result.capApplied ? "，基数已按三倍社平封顶" : "")
                             + (result.yearsCapped ? "，年限已按十二年封顶" : ""))
                            .font(T.f11)
                            .foregroundStyle(T.ink3)
                            .fixedSize(horizontal: false, vertical: true)
                        if let line = result.taxFreeLine {
                            Text("个税免征线：\(Int(line)) 元")
                                .font(T.f11)
                                .foregroundStyle(T.ink3)
                        }
                        ForEach(result.notes, id: \.self) { note in
                            Text("· " + note)
                                .font(T.f11)
                                .foregroundStyle(T.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else if result == nil, !wage.isEmpty {
                Text("输入完整后自动计算")
                    .font(T.f11)
                    .foregroundStyle(T.ink3)
            }

            Spacer(minLength: 0)

            Text("协商解除、单方解除、违法解除适用不同情形，本工具不替你判断适用哪一条 —— 具体案件请咨询执业律师。")
                .font(T.f11)
                .foregroundStyle(T.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(T.s20)
        .frame(width: 480, height: 560)
        .onChange(of: hireDate) { _ in recompute() }
        .onChange(of: lastDate) { _ in recompute() }
        .onChange(of: wage) { _ in recompute() }
        .onChange(of: socialAvg) { _ in recompute() }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String = "") -> some View {
        VStack(alignment: .leading, spacing: T.s4) {
            Text(label).font(T.f11).foregroundStyle(T.ink3)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(T.f12)
        }
    }

    private func field(_ label: String, date: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: T.s4) {
            Text(label).font(T.f11).foregroundStyle(T.ink3)
            DatePicker("", selection: date, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
        }
    }

    private func amount(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(T.f11).foregroundStyle(T.ink3)
            Text("¥\(Int(value))")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(T.ink)
        }
    }

    private func recompute() {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: hireDate)
        let l = cal.dateComponents([.year, .month, .day], from: lastDate)
        guard let wageValue = Double(wage), wageValue > 0 else { result = nil; return }
        let social = Double(socialAvg).flatMap { $0 > 0 ? $0 : nil }
        let input = CompensationEstimator.Input(
            hireYear: c.year ?? 2020, hireMonth: c.month ?? 1, hireDay: c.day ?? 1,
            lastYear: l.year ?? 2026, lastMonth: l.month ?? 1, lastDay: l.day ?? 1,
            avgMonthlyWage: wageValue,
            localSocialAvgMonthly: social)
        result = CompensationEstimator.estimate(input)
    }
}
