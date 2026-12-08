import MeetingCore
import SwiftUI

import AppKit

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var keyInput = ""
    @State private var saved = false
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

    /// 设置页的标签页。
    enum Tab: Hashable {
        case general
        case api
    }

    /// 当前选中的标签页。
    @State private var selection: Tab

    /// `initialTab` 用来指定一进来停在哪一页。
    ///
    /// 存在的理由很实际：**TabView 的 tab 栏在离屏渲染环境里不画出来**，
    /// 截图工具没法靠点击切页，只能从一开始就选好要拍的那一页。
    init(initialTab: Tab = .general) {
        _selection = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selection) {
            generalTab
                .tag(Tab.general)
                .tabItem { Label("通用", systemImage: "gearshape") }
            apiTab
                .tag(Tab.api)
                .tabItem { Label("API", systemImage: "key") }
        }
        .frame(width: 480, height: 440)
    }

    private var generalTab: some View {
        Form {
            Picker("场景", selection: $state.scene) {
                ForEach(Config.Scene.allCases) { scene in
                    Text(scene.rawValue).tag(scene)
                }
            }
            Text("新导入会议的默认场景，会记住你的选择。已导入的会议可以在标题旁的场景标签里单独切换 —— 切换只重跑文本分析，不重新识别音频。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker("时间戳精度", selection: $state.timestampLevel) {
                ForEach(Config.TimestampLevel.allCases) { level in
                    Text(level.displayName).tag(level)
                }
            }
            Text(state.timestampLevel.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("只影响之后新导入或重新转写的音频，已有的会议保持原样。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("输出目录")
                Spacer()
                Text(state.outputDirectory.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("选择…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.directoryURL = state.outputDirectory
                    if panel.runModal() == .OK, let url = panel.url {
                        state.outputDirectory = url
                    }
                }
            }

            Section {
                Toggle("导入前提示云端上传", isOn: $state.showUploadNotice)
                Text("录音内容会发送到 MiniMax 云端接口完成转写和纪要生成，音频会整段上传、识别结束后才丢弃。开启后，每次导入前都会先说明这一点。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }

    private var apiTab: some View {
        Form {
            Section {
                StatusNote(text: state.apiKeyStatus, color: keyStatusColor)
            }

            Section("自定义 API Key") {
                SecureField("MINIMAX_API_KEY", text: $keyInput)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("保存") {
                        Task {
                            await state.saveAPIKey(keyInput.trimmingCharacters(in: .whitespaces))
                            // 保存后清空：留着旧 Key 在框里，下次容易误当成待保存内容
                            keyInput = ""
                            saved = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { saved = false }
                        }
                    }
                    .disabled(keyInput.isEmpty)
                    Button("恢复内置 Key") {
                        Task { await state.resetAPIKeyToDefault() }
                    }
                    Spacer()
                    if saved {
                        StatusBadge(label: "已保存", color: .green)
                    }
                }
            }

            Section("自检") {
                HStack {
                    Button("测试连接") {
                        Task {
                            testing = true
                            testResult = nil
                            do {
                                let reply = try await state.testAPIConnection()
                                testOK = true
                                testResult = "连接正常，服务端回复「\(reply)」"
                            } catch {
                                testOK = false
                                testResult = error.localizedDescription
                            }
                            testing = false
                        }
                    }
                    .disabled(testing || !state.isKeyConfigured)
                    if testing {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                if let testResult {
                    StatusNote(text: testResult, color: testOK ? .green : .red)
                }
                Text("一次极小的请求（几厘钱），用来确认 Key 有效、类型对、余额够。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Text("内置 Key 在构建时从 ~/.meetingscribe/api_key（或 MEETINGSCRIBE_API_KEY 环境变量）注入。在这里覆盖的值存进 macOS 钥匙串，优先级最高。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("注意：订阅套餐 Key（sk-cp- 开头）只能用于 Coding Plan，付不了转写和纪要的费用，调用一律返回 1008。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("ASR 按音频时长计费（2.50 元/小时），纪要按 token 计费。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }

    /// Key 状态语义分级：绿=可用，橙=未配置（警告），红=订阅 Key（调用必报 1008，是错误不是提醒）。
    private var keyStatusColor: Color {
        if state.apiKeyStatus.contains("未配置") { return .orange }
        if state.apiKeyStatus.contains("⚠️") || state.apiKeyStatus.contains("订阅") { return .red }
        return .green
    }
}

/// 语义提示行：状态点 + 可换行文案，和 StatusBadge 同源但允许长文折行。
private struct StatusNote: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .padding(.top, 4)
            Text(text)
                .font(Theme.secondary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
