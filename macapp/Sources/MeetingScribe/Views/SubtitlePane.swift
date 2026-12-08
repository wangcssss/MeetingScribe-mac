import MeetingCore
import SwiftUI


struct SubtitlePane: View {
    let meeting: Meeting
    /// 列表是默认视图；SRT 原文留给需要核对格式的人。
    @State private var showRaw = false
    /// SRT 解析是纯字符串活。原来做成计算属性，body 里每访问一次
    /// 就把整个 SRT 重新解析一遍；改成缓存，只在字幕内容变化时重算。
    @State private var cues: [SubtitleRenderer.Cue] = []

    /// 首帧兜底：onAppear 晚于 body 求值，缓存为空时现解析一次，
    /// 免得列表先闪成原始 SRT 再跳回来。
    private var displayCues: [SubtitleRenderer.Cue] {
        if !cues.isEmpty { return cues }
        return Self.parse(meeting.subtitle)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 工具条：字幕也是文本，用户要粘走的时候不该再去导出一个文件。
            // 没有字幕时整行不渲染，避免只剩一条灰底空带。
            if let srt = meeting.subtitle, !srt.isEmpty {
                HStack(spacing: 12) {
                    CopyButton(title: "复制字幕") { srt }
                    Spacer()
                    if !displayCues.isEmpty {
                        Text("\(displayCues.count) 条")
                            .font(Theme.meta)
                            .foregroundStyle(.secondary)
                        Picker("", selection: $showRaw) {
                            Text("列表").tag(false)
                            Text("原始 SRT").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 148)
                        .help("列表适合阅读；原始 SRT 适合核对导出格式")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.35))

                Divider()
            }

            ScrollView {
                if let srt = meeting.subtitle, !srt.isEmpty {
                    if showRaw || displayCues.isEmpty {
                        Text(srt)
                            .font(.body.monospaced())
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: 860, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(displayCues) { cue in
                                SubtitleCueRow(cue: cue)
                            }
                        }
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                } else {
                    EmptyStateView(systemImage: "captions.bubble",
                                   title: "暂无字幕",
                                   message: "字幕由转写内容本地生成（SRT 格式），不额外调用识别接口。")
                }
            }
        }
        .onAppear { reparse() }
        // 切换会议时本视图身份不变、@State 会留着，必须跟着字幕内容重算。
        .onChange(of: meeting.subtitle) { _ in reparse() }
    }

    private func reparse() {
        cues = Self.parse(meeting.subtitle)
    }

    private static func parse(_ srt: String?) -> [SubtitleRenderer.Cue] {
        guard let srt = srt, !srt.isEmpty else { return [] }
        return SubtitleRenderer.cues(from: srt)
    }
}

/// 一条字幕：序号、时间范围、正文。
///
/// 行用 hover 底色而不是分隔线：列表密的时候一条贴一条，
/// 悬停高亮才说得出「鼠标停在哪一行」，也顺带暗示可以选中复制。
private struct SubtitleCueRow: View {
    let cue: SubtitleRenderer.Cue
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(String(cue.id))
                .font(Theme.meta.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 28, alignment: .trailing)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(cue.timeLabel)
                    .font(Theme.meta.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(cue.text)
                    .font(Theme.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(hovering ? Theme.subtleFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering = $0 }
    }
}
