import Foundation

/// 在转写里**定位**一段原话。
///
/// 这个工具存在的理由：整个产品的承诺是「每条结论都能点回原话」。
/// 但模型给的引文和��间点都可能不准 ——
/// - 引文可能不是**逐字**的（模型顺手改了个标点、调了下语序）
/// - 时间点可能是**错的**（模型按上下文猜的）
///
/// 如果不校验，一条编造的引文会直接毁掉整份报告的可信度 —— 比没有引文更糟。
/// 所以这里做两件事：
/// 1. **验**：引文必须在转写里找得到（逐字，忽略空白和标点变体）
/// 2. **校**：时间点以**转写里的真实位置**为准，模型给错了就改对
public struct TranscriptLocator {

    /// 转写里的一行。
    public struct Entry {
        /// 这行的开始时间（秒）。
        public var timestamp: Double
        /// 说话人（如「说话人 1」）。
        public var speaker: String?
        /// 这行的正文（不含时间戳前缀和说话人）。
        public var text: String
        /// 归一化后的正文，用于匹配。
        public var normalized: String
    }

    public let entries: [Entry]

    /// 所有行正文**首尾相接**后的归一化串 —— 用于匹配**跨行引文**。
    ///
    /// 为什么需要：一句原话经常跨两行（比如「按 N 加 1 给……」在 [00:35]，
    /// 「下个月十五号之前……」在 [00:52]）。只按单行匹配的话，
    /// 这种**真实**引文会被误判成编造而丢掉 —— 比放过一条假引文更糟。
    private let flat: String
    /// `flat` 里每个字符属于哪一行。用来把命中位置换算成时间点。
    private let flatOwner: [Int]

    /// 时间点容差（秒）。转写的时间戳精度是百分秒，0.75 秒足够宽松又不至于串到别的发言。
    public static let timeTolerance = 0.75

    public init(transcript: String) {
        var result: [Entry] = []
        for rawLine in transcript.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // 行首的 [mm:ss.SS]
            guard line.hasPrefix("[") else { continue }
            guard let close = line.firstIndex(of: "]") else { continue }
            let stampText = String(line[line.index(after: line.startIndex)..<close])
            guard let ts = Self.parseTimestamp(stampText) else { continue }

            var rest = String(line[line.index(after: close)...])
            rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)

            // 说话人：内容 —— 说话人名里也可能带冒号，取**最后一个**冒号前当说话人
            var speaker: String?
            var body = rest
            if let colon = rest.lastIndex(of: "：") ?? rest.lastIndex(of: ":") {
                let head = String(rest[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !head.isEmpty && head.count <= 24 {
                    speaker = head
                    body = String(rest[rest.index(after: colon)...])
                }
            }

            result.append(Entry(timestamp: ts,
                                speaker: speaker,
                                text: body.trimmingCharacters(in: .whitespacesAndNewlines),
                                normalized: Self.normalize(body)))
        }
        self.entries = result

        var flatText = ""
        var owner: [Int] = []
        for (i, entry) in result.enumerated() {
            flatText += entry.normalized
            owner.append(contentsOf: Array(repeating: i, count: entry.normalized.count))
        }
        self.flat = flatText
        self.flatOwner = owner
    }

    /// 定位结果。
    public struct Match {
        /// **校正后**的时间点（模型给错了就以这里的为准）。
        public var timestamp: Double?
        /// 引文是否在转写里逐字找得到。
        public var verbatim: Bool
        /// 模型给的时间点与真实位置是否吻合。
        public var timestampMatched: Bool
    }

    /// 在转写里找一段原话。
    ///
    /// 匹配在**整段扁平正文**上做，所以跨行引文也能找到
    /// （一句原话横跨 [00:35] 和 [00:52] 两行是很常见的）。
    /// 命中位置换算回**起始那一行**的时间点 —— 那才是这段话开始说的时刻。
    ///
    /// - Parameters:
    ///   - quote: 模型给的引文。
    ///   - timestamp: 模型给的时间点（可空）。给了就在**所有命中位置**里
    ///     挑时间点最接近的那个 —— 同一句话在会议里可能被说两遍，
    ///     这时模型的（对的那次）时间点应该被尊重。
    /// - Returns: 匹配结果。找不到返回 `nil`。
    public func locate(_ quote: String, timestamp: Double?) -> Match? {
        let needle = Self.normalize(quote)
        guard !needle.isEmpty else { return nil }

        // 找出所有命中位置
        var hits: [Int] = []
        var searchStart = flat.startIndex
        while let r = flat.range(of: needle, range: searchStart..<flat.endIndex) {
            hits.append(flat.distance(from: flat.startIndex, to: r.lowerBound))
            searchStart = r.lowerBound < flat.endIndex ? flat.index(after: r.lowerBound) : flat.endIndex
            if searchStart >= flat.endIndex { break }
            // 避免无限循环：needle 为空的情况已被上面挡掉
            if hits.count > 500 { break }
        }
        guard !hits.isEmpty else { return nil }

        // 每个命中位置 → 所属行 → 时间点
        let candidates = hits.compactMap { offset -> Double? in
            guard offset < flatOwner.count else { return nil }
            let idx = flatOwner[offset]
            guard idx < entries.count else { return nil }
            return entries[idx].timestamp
        }
        guard !candidates.isEmpty else { return nil }

        // 给了时间点 → 取最接近的那个；没给 → 取最早的那个
        let realTS: Double
        if let timestamp {
            realTS = candidates.min { abs($0 - timestamp) < abs($1 - timestamp) } ?? candidates[0]
        } else {
            realTS = candidates.min() ?? candidates[0]
        }

        var matched = false
        if let timestamp, abs(realTS - timestamp) <= Self.timeTolerance {
            matched = true
        }
        return Match(timestamp: realTS, verbatim: true, timestampMatched: matched)
    }

    /// 归一化：去掉所有空白 + 统一常见标点变体。
    ///
    /// 只对**标点**宽容，不对**文字**宽容 —— 文字差一个字就是编造，必须判出来。
    public static func normalize(_ text: String) -> String {
        var s = text
        // 空白一律去掉（模型常把行内的空格吃掉或多个变一个）
        s = s.components(separatedBy: .whitespacesAndNewlines).joined()

        // 标点变体统一：全角 → 半角
        let table: [Character: Character] = [
            "，": ",", "。": ".", "：": ":", "；": ";", "？": "?", "！": "!",
            "（": "(", "）": ")", "【": "[", "】": "]", "、": ",", "—": "-",
            "～": "~", "“": "\"", "”": "\"", "‘": "'", "’": "'", "％": "%",
        ]
        s = String(s.map { table[$0] ?? $0 })
        return s
    }

    /// 解析 `[mm:ss.SS]` / `[mm:ss]` / `[ss]`。
    static func parseTimestamp(_ text: String) -> Double? {
        let parts = text.split(separator: ":")
        guard !parts.isEmpty else { return nil }
        switch parts.count {
        case 1:
            return Double(parts[0])
        case 2:
            guard let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
            return m * 60 + s
        default:
            guard let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) else { return nil }
            return h * 3600 + m * 60 + s
        }
    }
}
