import Foundation

/// 把字级片段聚合成「句级」的行。
///
/// （2026-12-17 从归档版本 `archive/pre-rewrite-20261217` 移植到新架构。）
///
/// **为什么需要**：字级模式下中文按字返回，1 小时中文会议约 1.5 万个片段。
/// - 直接喂给 LLM：prompt 体积翻十几倍，token 成本跟着涨，还容易超上下文
/// - 直接显示：满屏单字，根本没法读
///
/// 聚合后既有可读的句子行，又保留了每个字/词自己的时间点（行内可展开查看）。
public enum SegmentAggregator {

    /// 一行 = 同一说话人的连续若干片段。
    public struct Line: Identifiable, Hashable {
        public var id: Int
        public var start: Double
        public var end: Double
        public var speaker: String
        public var text: String
        /// 组成这行的原始片段。字级时通常多于一个，句级时正好一个。
        public var parts: [Segment]

        /// 显式 public 初始化器 ——
        /// 合成成员初始化器在 public 结构体里只有 internal 级别，跨模块用不了。
        public init(id: Int, start: Double, end: Double,
                    speaker: String, text: String, parts: [Segment]) {
            self.id = id
            self.start = start
            self.end = end
            self.speaker = speaker
            self.text = text
            self.parts = parts
        }

        /// 转成普通片段，方便复用现有的渲染/导出代码。
        public var asSegment: Segment {
            Segment(id: id, start: start, end: end, speaker: speaker, text: text)
        }

        /// 时间标签 mm:ss.SS
        public var timeLabel: String {
            String(format: "%02d:%05.2f", Int(start) / 60, start.truncatingRemainder(dividingBy: 60))
        }
    }

    /// 单行最大字数，超过就断开（防止一行太长不好读）。
    public static let maxLineLength = 60
    /// 停顿超过这个秒数视为换了一句。
    public static let pauseThreshold: Double = 1.2

    /// 句子结束标点 —— 出现就断行。
    private static let sentenceEnders: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "…", "."]

    /// 把片段聚合成行。
    ///
    /// 断行规则（命中任意一条就断）：
    /// 1. 换人说话
    /// 2. 停顿超过 `pauseThreshold` 秒
    /// 3. 上一个片段以句子结束标点结尾
    /// 4. 累计长度超过 `maxLineLength`
    public static func lines(from segments: [Segment]) -> [Line] {
        var result: [Line] = []
        var current: [Segment] = []
        var currentLength = 0

        func flush() {
            guard !current.isEmpty else { return }
            result.append(makeLine(id: result.count, parts: current))
            current.removeAll(keepingCapacity: true)
            currentLength = 0
        }

        for seg in segments {
            let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            if let last = current.last {
                let speakerChanged = last.speaker != seg.speaker
                let paused = seg.start - last.end > pauseThreshold
                let ended = endsSentence(last.text)
                let tooLong = currentLength + text.count > maxLineLength
                if speakerChanged || paused || ended || tooLong {
                    flush()
                }
            }
            current.append(seg)
            currentLength += text.count
        }
        flush()
        return result
    }

    /// 句子结束标点？
    public static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return sentenceEnders.contains(last)
    }

    private static func makeLine(id: Int, parts: [Segment]) -> Line {
        var text = ""
        for part in parts {
            let t = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            text = text.isEmpty ? t : join(text, t)
        }
        return Line(id: id,
                    start: parts.first?.start ?? 0,
                    end: parts.last?.end ?? 0,
                    speaker: parts.first?.speaker ?? "S1",
                    text: text,
                    parts: parts)
    }

    /// 拼接两段文字。
    ///
    /// 中文直接接上；英文单词之间补空格 —— 接口给的英文词元不带空格，
    /// 不补的话会拼成 "Helloworld"。已经是 ASCII 字母接 ASCII 字母时才补，
    /// 避免把中文搞出多余空格。
    ///
    /// **前提**：接口在字级模式下是「中文按字、英文按词」返回的
    /// （MiniMax 的 `timestamp_level=word` 就是这个行为）。
    /// 如果英文被拆成字母返回，这段规则会把它拼成 "H R B P" ——
    /// 单词被拆成字母后已经没法区分「词内」和「词间」了。
    ///
    /// 另外注意：界面上的「N 加 1」里那点空隙**不是这里加的**，
    /// 是 CoreText 的中西文混排自动间距（实测 `join` 产出的是 "N加1"）。
    private static func join(_ a: String, _ b: String) -> String {
        guard let last = a.last, let first = b.first else { return a + b }
        if last.isASCII, first.isASCII, last.isLetter, first.isLetter {
            return a + " " + b
        }
        return a + b
    }
}
