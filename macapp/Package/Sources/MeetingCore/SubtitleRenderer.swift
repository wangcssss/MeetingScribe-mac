import Foundation

/// SRT 字幕生成。
///
/// **为什么不调接口拿字幕**：转写接口（`verbose_json`）已经返回了句级时间戳，
/// 字幕可以直接从这些片段本地拼出来。如果再调一次 `response_format=srt`，
/// 等于把同一段音频重新识别一遍 —— ASR 费用直接翻倍
/// （1 小时会议从 ¥2.5 变成 ¥5），而且耗时也翻倍。
///
/// 副作用是**字幕和转写永远一致**：以前字幕来自另一次识别，
/// 偶发会跟正文对不上（同一句话两种写法）。
public enum SubtitleRenderer {

    /// 一条字幕。SRT 是导出格式；界面用它渲染成可读列表。
    public struct Cue: Identifiable, Equatable {
        public var id: Int
        public var start: Double
        public var end: Double
        public var text: String

        public init(id: Int, start: Double, end: Double, text: String) {
            self.id = id
            self.start = start
            self.end = end
            self.text = text
        }

        /// 列表里显示的时间范围，精确到 0.1 秒。
        public var timeLabel: String {
            "\(SubtitleRenderer.shortTimeString(start)) → \(SubtitleRenderer.shortTimeString(end))"
        }
    }

    /// 由转写片段生成 SRT 文本。
    public static func srt(from segments: [Segment]) -> String {
        var cues: [String] = []
        for seg in segments {
            let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            // 结束时间不能早于开始时间，否则播放器会拒绝这条字幕
            let end = max(seg.end, seg.start + 0.001)
            cues.append("""
            \(cues.count + 1)
            \(timeString(seg.start)) --> \(timeString(end))
            \(text)
            """)
        }
        guard !cues.isEmpty else { return "" }
        return cues.joined(separator: "\n\n") + "\n"
    }

    /// 秒 → `HH:MM:SS,mmm`。
    ///
    /// 毫秒用四舍五入而不是截断：截断会让 3.9996 秒变成 3.999，
    /// 连续多条字幕的时间轴会越缩越短。
    public static func timeString(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let ms = Int((total * 1000).rounded())
        let h = ms / 3_600_000
        let m = (ms % 3_600_000) / 60_000
        let s = (ms % 60_000) / 1000
        let milli = ms % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, milli)
    }

    /// 秒 → 列表用的短时间：`mm:ss.S`，超过一小时才带小时。
    public static func shortTimeString(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let h = Int(total) / 3600
        let m = (Int(total) % 3600) / 60
        let s = total - Double(h * 3600 + m * 60)
        if h > 0 {
            return String(format: "%02d:%02d:%04.1f", h, m, s)
        }
        return String(format: "%02d:%04.1f", m, s)
    }

    /// 把已生成的 SRT 解析回条目，给界面渲染成可读列表。
    ///
    /// 不重新解析转写片段，是因为 `meeting.subtitle` 才是最终导出的那份 —
    /// 列表必须和用户拿到手的 SRT 完全一致。
    public static func cues(from srt: String) -> [Cue] {
        let lines = srt
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var result: [Cue] = []
        var index = 0

        while index < lines.count {
            // 跳过空行和无法识别的行
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }

            // 序号行（可选 —— 老版本的导出没有空行分隔，但序号一直都在）
            var id = result.count + 1
            if let parsed = Int(trimmed) {
                id = parsed
                index += 1
            }
            guard index < lines.count, lines[index].contains("-->") else {
                index += 1
                continue
            }

            let parts = lines[index].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = seconds(fromSRT: parts[0]),
                  let end = seconds(fromSRT: parts[1]) else {
                index += 1
                continue
            }
            index += 1

            // 正文直到空行，或者「序号 + 时间轴」的下一段开头。
            var textLines: [String] = []
            while index < lines.count {
                let line = lines[index]
                let candidate = line.trimmingCharacters(in: .whitespaces)
                if candidate.isEmpty { break }
                if Int(candidate) != nil,
                   index + 1 < lines.count,
                   lines[index + 1].contains("-->") {
                    break
                }
                textLines.append(line)
                index += 1
            }

            let text = textLines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            result.append(Cue(id: id, start: start, end: max(end, start + 0.001), text: text))
        }
        return result
    }

    /// `HH:MM:SS,mmm` → 秒。
    public static func seconds(fromSRT raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else { return nil }
        return h * 3600 + m * 60 + s
    }
}
