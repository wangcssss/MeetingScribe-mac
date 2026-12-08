import Foundation
import AVFoundation

/// 音频处理：时长探测、格式校验、长音频切片。
///
/// 官方限制：单次 ASR ≤ 500 秒 / ≤ 50 MB。超限会返回 400 且不截断，
/// 所以必须在客户端切片。
public enum AudioPrep {

    public static let supportedExtensions: Set<String> = [
        "wav", "wave", "aiff", "aif", "flac", "m4a", "m4b", "mp4", "mov",
        "mp3", "aac", "opus", "ogg", "caf",
    ]

    public struct Slice {
        public var url: URL
        /// 相对原始文件的起始秒数
        public var offset: Double
        public var duration: Double
    }

    public enum PrepError: LocalizedError {
        case unsupportedFormat(String)
        case unreadable(String)
        case exportFailed(String)

        public var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let f):
                return "不支持的音频格式：\(f)。支持 m4a / mp3 / wav / aac / aiff / flac / opus / ogg。"
            case .unreadable(let m):
                return "无法读取音频：\(m)"
            case .exportFailed(let m):
                return "音频切片失败：\(m)"
            }
        }
    }

    // MARK: - 基本信息

    public static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "wav", "wave": return "audio/wav"
        case "aiff", "aif": return "audio/aiff"
        case "flac": return "audio/flac"
        case "m4a", "m4b", "mp4", "mov": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "aac": return "audio/aac"
        case "opus": return "audio/opus"
        case "ogg": return "audio/ogg"
        default: return "application/octet-stream"
        }
    }

    public static func validate(url: URL) throws {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw PrepError.unsupportedFormat(ext.isEmpty ? "（无扩展名）" : ext)
        }
    }

    /// 音频时长（秒）。
    public static func duration(of url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        do {
            let d = try await asset.load(.duration)
            return CMTimeGetSeconds(d)
        } catch {
            throw PrepError.unreadable(error.localizedDescription)
        }
    }

    // MARK: - 切片

    /// 长音频切片。短音频（≤ 目标时长）返回单片，不做转码。
    ///
    /// 优先在静音处断开，找不到就按固定长度均分。
    /// 切片一律输出 **16kHz 单声道 16bit WAV**，不做有损再编码。
    ///
    /// 为什么不导出成 m4a：实测同一段三说话人音频，WAV 能分出 3 人，
    /// 22kbps AAC 只分出 2 人。有损压缩损伤了说话人声纹特征。
    public static func slice(source: URL,
                              targetSeconds: Double = Config.sliceSeconds,
                              workDir: URL) async throws -> [Slice] {
        try validate(url: source)
        let total = try await duration(of: source)
        guard total > targetSeconds else {
            // 短音频也要归一化后再上传，原因是**体积和格式**，不是画质：
            //   48kHz 立体声 300 秒就有 57MB，直接撞上接口 50MB 上限（返回 413）。
            //
            // ⚠️ 注意：归一化**救不回**有损压缩已经丢掉的声纹特征。
            //    实测同一段三说话人音频，WAV 能分出 3 人，22kbps AAC 只分出 2 人 ——
            //    信息在压缩时就丢了，转成 WAV 也变不回来。
            //    导入手机录的 m4a 可能少分出一个人，这是**已知限制**，没法在客户端修复；
            //    要准确分离请用 App 内录的 WAV，或提供无损源文件。
            if await needsNormalization(url: source) {
                let asset = AVURLAsset(url: source)
                let out = workDir.appendingPathComponent("full.wav")
                try await exportWAV(asset: asset, from: 0, to: total, to: out)
                return [Slice(url: out, offset: 0, duration: total)]
            }
            return [Slice(url: source, offset: 0, duration: total)]
        }

        let asset = AVURLAsset(url: source)
        let silentPoints = await findSilentPoints(asset: asset, total: total)

        var boundaries: [Double] = [0]
        var cursor = targetSeconds
        while cursor < total {
            // 在目标点附近 ±60 秒内找最近的静音点
            let window = silentPoints.filter { $0 > cursor - 60 && $0 < cursor + 60 }
            let cut = window.min(by: { abs($0 - cursor) < abs($1 - cursor) }) ?? cursor
            boundaries.append(min(cut, total))
            cursor = cut + targetSeconds
        }
        boundaries.append(total)

        var slices: [Slice] = []
        for i in 0..<(boundaries.count - 1) {
            let start = boundaries[i]
            let end = boundaries[i + 1]
            guard end - start > 0.5 else { continue }
            let out = workDir.appendingPathComponent("slice_\(i).wav")
            try await exportWAV(asset: asset, from: start, to: end, to: out)
            slices.append(Slice(url: out, offset: start, duration: end - start))
        }
        return slices
    }

    /// 把指定时间段导出为 16kHz 单声道 16bit PCM WAV（无损）。
    private static func exportWAV(asset: AVURLAsset, from: Double, to: Double, to output: URL) async throws {
        try? FileManager.default.removeItem(at: output)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            throw PrepError.exportFailed("音频轨道不存在")
        }
        guard let reader = try? AVAssetReader(asset: asset) else {
            throw PrepError.exportFailed("无法创建读取会话")
        }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600),
                                       duration: CMTime(seconds: to - from, preferredTimescale: 600))

        let readSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: readSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else {
            throw PrepError.exportFailed("无法添加输出")
        }
        reader.add(trackOutput)

        let writer = try AVAssetWriter(outputURL: output, fileType: .wav)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: readSettings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw PrepError.exportFailed("无法添加写入输入")
        }
        writer.add(input)

        guard reader.startReading(), writer.startWriting() else {
            throw PrepError.exportFailed(reader.error?.localizedDescription
                                         ?? writer.error?.localizedDescription
                                         ?? "启动失败")
        }
        writer.startSession(atSourceTime: .zero)

        let queue = DispatchQueue(label: "wav.export")
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let buffer = trackOutput.copyNextSampleBuffer() {
                        if !input.append(buffer) {
                            input.markAsFinished()
                            cont.resume()
                            return
                        }
                    } else {
                        input.markAsFinished()
                        cont.resume()
                        return
                    }
                }
            }
        }

        if reader.status == .failed {
            throw PrepError.exportFailed(reader.error?.localizedDescription ?? "读取失败")
        }
        await writer.finishWriting()
        if writer.status != .completed {
            throw PrepError.exportFailed(writer.error?.localizedDescription ?? "写入未完成")
        }
    }

    /// ⚠️ 旧实现（保留注释说明为何弃用）：导出成 m4a 会二次有损压缩。
    @available(*, deprecated, message: "改用 exportWAV，避免 AAC 压缩损伤说话人声纹")
    private static func exportM4A(asset: AVURLAsset, from: Double, to: Double, to output: URL) async throws {
        try? FileManager.default.removeItem(at: output)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw PrepError.exportFailed("无法创建导出会话")
        }
        exporter.outputURL = output
        exporter.outputFileType = .m4a
        exporter.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600),
                                         duration: CMTime(seconds: to - from, preferredTimescale: 600))
        await exporter.export()

        switch exporter.status {
        case .completed:
            return
        case .failed, .cancelled:
            throw PrepError.exportFailed(exporter.error?.localizedDescription ?? "未知原因")
        default:
            throw PrepError.exportFailed("导出未完成")
        }
    }

    /// 扫描音频找静音点（用于在句子之间断开）。
    private static func findSilentPoints(asset: AVURLAsset, total: Double) async -> [Double] {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return [] }
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: total, preferredTimescale: 600))

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return [] }

        var silentPoints: [Double] = []
        var sampleRate: Double = 16000
        var currentTime: Double = 0
        var silenceRun: Double = 0
        let silenceThreshold: Float = 0.012
        let minSilence: Double = 0.35

        while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
            if let streamDesc = CMSampleBufferGetFormatDescription(sample) {
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(streamDesc) {
                    sampleRate = Double(asbd.pointee.mSampleRate)
                }
            }
            if let blockBuffer = CMSampleBufferGetDataBuffer(sample) {
                let length = CMBlockBufferGetDataLength(blockBuffer)
                var data = Data(count: length)
                data.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0,
                                                   dataLength: length, destination: base)
                    }
                }
                let secondsPerSample = 1.0 / sampleRate
                let sampleCount = data.count / 2
                data.withUnsafeBytes { raw in
                    let samples = raw.bindMemory(to: Int16.self)
                    var i = 0
                    while i < sampleCount {
                        let v = abs(Double(samples[i])) / 32768.0
                        if v < Double(silenceThreshold) {
                            silenceRun += secondsPerSample
                            if silenceRun >= minSilence {
                                let t = currentTime + Double(i) * secondsPerSample
                                silentPoints.append(t)
                                silenceRun = 0
                            }
                        } else {
                            silenceRun = 0
                        }
                        i += 1
                    }
                }
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            currentTime = CMTimeGetSeconds(pts)
            if currentTime.isNaN { currentTime += 0.1 }
        }
        return silentPoints
    }

    // MARK: - 工具

    /// 音频是否需要归一化为 16kHz 单声道 WAV。
    ///
    /// 判据是**采样率和声道数**：
    /// - 不是 16kHz 单声道 → 转。48kHz 立体声很容易撞上接口 50MB 体积上限。
    /// - 已经是 16kHz 单声道 → 不转（省一次 IO）。
    ///
    /// 编码格式（PCM / AAC / MP3）**不参与判断**：
    /// 有损压缩丢掉的声纹特征转成 WAV 也变不回来，
    /// 为此多跑一遍转码是白费力气（实测见 README「录音存 WAV 不存 m4a」）。
    public static func needsNormalization(url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let desc = try? await track.load(.formatDescriptions).first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc) else {
            // 读不到格式就保守处理 —— 转一遍总没错
            return true
        }
        let rate = asbd.pointee.mSampleRate
        let channels = asbd.pointee.mChannelsPerFrame
        return !(abs(rate - 16000) < 1 && channels == 1)
    }

    /// 读音频时长（同步版，用于不需要 async 的场合）。
    public static func durationSync(of url: URL) -> Double? {
        let asset = AVURLAsset(url: url)
        return asset.duration.seconds
    }

    /// 音频是否超过单次限制。
    public static func needsSlicing(duration: Double) -> Bool {
        duration > Config.maxASRSeconds
    }
}
