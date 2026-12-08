import MeetingCore
import SwiftUI

/// 音频播放条：钉在详情页头部与 tab 之间，切 tab 不消失。
///
/// 这是「点句子跳时间点」动线的载体：转写行点击 → 这里 seek；
/// 反之外层（纪要/复盘的原话链接）跳过来时，用户能直接听到原声。
/// 音频不可用时整个 bar 隐藏（导入的源文件被移走/删掉就是这种情况）。
struct PlayerBar: View {
    let meeting: Meeting
    @EnvironmentObject private var state: AppState
    /// 未载入时的拖拽暂存位置：松手那一刻才 load + seek，
    /// 避免拖动过程中每帧重建 AVPlayer。
    @State private var barTarget: Double = 0

    private var playback: PlaybackService { state.playback }
    private var isThisMeeting: Bool { playback.meetingID == meeting.id }
    private var isPlaying: Bool { isThisMeeting && playback.isPlaying }

    var body: some View {
        if let url = state.audioURL(for: meeting) {
            HStack(spacing: 10) {
                playButton(url: url)

                Button { skip(-15) } label: {
                    Image(systemName: "gobackward.15")
                }
                .disabled(!isThisMeeting)
                .help("后退 15 秒")
                Button { skip(15) } label: {
                    Image(systemName: "goforward.15")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(!isThisMeeting)
                .help("前进 15 秒")

                Text(Self.fmt(isThisMeeting ? playback.currentTime : barTarget))
                    .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .trailing)

                Slider(value: Binding(
                    get: { isThisMeeting ? min(playback.currentTime, totalDuration) : barTarget },
                    set: { newValue in
                        barTarget = newValue
                        if isThisMeeting { playback.scrub(to: newValue) }
                    }),
                    in: 0...max(totalDuration, 1),
                    onEditingChanged: { ended in
                        if ended, !isThisMeeting {
                            playback.load(url: url, meetingID: meeting.id)
                            playback.seek(to: barTarget, play: false)
                        }
                    })
                .controlSize(.small)
                .disabled(totalDuration <= 0)

                Text(Self.fmt(totalDuration))
                    .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
            .background(Theme.subtleFill)
        }
    }

    private func playButton(url: URL) -> some View {
        Button {
            playback.toggle(meetingID: meeting.id, url: url)
        } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.accentColor))
        }
        .help(isPlaying ? "暂停" : "回放原声")
    }

    private func skip(_ seconds: Double) {
        guard isThisMeeting else { return }
        playback.seek(to: playback.currentTime + seconds, play: playback.isPlaying)
    }

    /// 未载入时退回转写阶段记下的会议时长，进度条至少范围是对的。
    private var totalDuration: Double {
        if isThisMeeting, playback.duration > 0 { return playback.duration }
        return meeting.duration
    }

    static func fmt(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
