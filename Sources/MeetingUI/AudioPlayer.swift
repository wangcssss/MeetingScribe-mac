import AVFoundation
import Foundation
import MeetingCore

/// 生成一段**假的但有结构**的音频，用来验证回放链路。
///
/// 两个说话人用不同频率的音（220Hz / 330Hz），
/// 所以点「听这一句」能听出说话人变了 —— 回放机制（定位、播放、暂停）是真的，
/// 音频内容是假的。
public enum MockAudio {
    /// 按转写生成一个 WAV 文件，返回路径。
    public static func write(segments: [Segment], sampleRate: Double = 16_000) -> URL? {
        guard !segments.isEmpty else { return nil }
        let duration = max(segments.last?.end ?? 0, 1)
        let total = Int(duration * sampleRate)
        var samples = [Int16](repeating: 0, count: total)

        for seg in segments {
            let freq: Double = seg.speaker == "S2" ? 330 : 220
            let start = Int(seg.start * sampleRate)
            let end = min(Int(seg.end * sampleRate), total)
            guard start < end else { continue }
            for i in start..<end {
                let t = Double(i - start) / sampleRate
                // 轻微的起音衰减，避免咔哒声
                let envelope = min(1.0, t * 12) * min(1.0, (Double(end - i) / sampleRate) * 12)
                let v = sin(2 * .pi * freq * t) * 0.16 * envelope
                samples[i] = Int16(max(-1, min(1, v)) * 32_000)
            }
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ms_mock_\(UUID().uuidString.prefix(8)).wav")
        var data = Data()
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bits / 8)
        let blockAlign = channels * bits / 8
        let dataSize = UInt32(total * Int(blockAlign))

        func append<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
        append("RIFF".data(using: .ascii)!); append(UInt32(36) + dataSize)
        append("WAVE".data(using: .ascii)!); append("fmt ".data(using: .ascii)!)
        append(UInt32(16)); append(UInt16(1)); append(channels)
        append(UInt32(sampleRate)); append(byteRate); append(blockAlign); append(bits)
        append("data".data(using: .ascii)!); append(dataSize)
        for s in samples { append(s) }

        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}

/// 播放器。
///
/// 只做一件事：**从某个时间点开始播**。
/// 复盘里点「依据原话」要能听到那句话 —— 这是产品最核心的交互之一。
@MainActor
public final class AudioPlayer: ObservableObject {
    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0

    private var player: AVPlayer

    public init() {
        // **播放器必须在这里创建** ——
        // 之前 player 是可空的、而且从来没被赋过值，
        // 于是 load / play 里的 `guard let player else { return }` 永远提前返回，
        // 结果就是「点原话一点声音都没有」。
        player = AVPlayer()
        player.actionAtItemEnd = .pause
    }

    public func load(url: URL) {
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        currentTime = 0
        isPlaying = false
        // 时长要异步读 —— 刚 replace 完那一刻 asset 的 duration 还没准备好，
        // 同步读会拿到 0，播放条就不出现。
        let asset = AVURLAsset(url: url)
        Task { @MainActor in
            if let d = try? await asset.load(.duration).seconds, d.isFinite, d > 0 {
                self.duration = d
            }
        }
    }

    public func play() {
        player.play()
        isPlaying = true
    }

    public func pause() {
        player.pause()
        isPlaying = false
    }

    public func toggle() {
        isPlaying ? pause() : play()
    }

    /// 从指定时间点播（复盘跳原话用）。
    public func play(from time: Double) {
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600))
        player.play()
        isPlaying = true
    }

    public func seek(to time: Double) {
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600))
        currentTime = time
    }
}
