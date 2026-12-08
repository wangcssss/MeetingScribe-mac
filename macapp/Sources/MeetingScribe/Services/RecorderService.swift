import MeetingCore
import Foundation
import AVFoundation
import SwiftUI

/// 原生录音。16kHz 单声道 16bit WAV（无损），**可直接上传无需转码**。
public final class RecorderService: NSObject, ObservableObject {
    @Published public var isRecording = false
    @Published public var elapsed: TimeInterval = 0
    @Published public var level: Float = 0
    @Published public var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var levelTimer: Timer?
    private var outputURL: URL?

    public override init() {
        super.init()
    }

    /// 开始录音。返回输出文件 URL。
    ///
    /// 录成 **16kHz 单声道 16bit WAV**，不压缩成 AAC。
    /// 原因（实测）：同一段三说话人音频，WAV 能正确分出 3 人，
    /// 22kbps 的 AAC 只分出 2 人 —— 有损压缩损伤了说话人声纹特征。
    /// 代价是体积：约 110 MB/小时；480 秒切片约 14.6 MB，仍在接口 50MB 限制内。
    @discardableResult
    public func start() throws -> URL {
        // macOS 上不需要 AVAudioSession（那是 iOS 专有的 API）
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording_\(Int(Date().timeIntervalSince1970)).wav")

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]

        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            errorMessage = "无法开始录音"
            return url
        }
        self.recorder = recorder
        self.outputURL = url
        self.elapsed = 0
        self.level = 0
        self.isRecording = true

        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, let r = self.recorder, r.isRecording else { return }
            r.updateMeters()
            self.elapsed = r.currentTime
            // 归一化到 0...1，-50dB 为底
            let db = r.averagePower(forChannel: 0)
            let normalized = max(0, min(1, (db + 50) / 50))
            DispatchQueue.main.async { self.level = normalized }
        }
        return url
    }

    /// 停止录音，返回文件 URL 与时长。
    public func stop() -> (url: URL, duration: TimeInterval)? {
        guard let recorder, let url = outputURL else { return nil }
        let duration = recorder.currentTime
        recorder.stop()
        timer?.invalidate(); timer = nil
        isRecording = false
        level = 0
        self.recorder = nil
        return (url, duration)
    }

    /// 取消录音并删除文件。
    public func cancel() {
        guard let recorder, let url = outputURL else { return }
        recorder.stop()
        timer?.invalidate(); timer = nil
        isRecording = false
        try? FileManager.default.removeItem(at: url)
        self.recorder = nil
    }

    public var formattedElapsed: String {
        let total = Int(elapsed)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
