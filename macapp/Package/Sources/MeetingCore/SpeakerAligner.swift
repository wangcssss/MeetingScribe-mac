import Foundation

/// 跨片说话人对齐。
///
/// 为什么需要：长录音切成多片后，**每片的说话人编号是各自独立的**，
/// 片1 的 S1 和片2 的 S1 可能不是同一人。
///
/// 实测三种方案：
/// - 纯按出现顺序重编号 → 同一人被分到不同编号 ❌
/// - 文本相似度（difflib）→ 相似度只有 0.10–0.37，区分度不足，S1 会混入他人内容 ❌
/// - **LLM 语义判断 → 完全正确** ✅
public enum SpeakerAligner {

    public static func prompt(baseline: [SpeakerProfile], chunk: [SpeakerProfile]) -> String {
        """
        同一场会议被切成多段，每段内部的说话人编号（S1/S2...）是各自独立的。

        【第1段】
        \(format(baseline))

        【第2段】
        \(format(chunk))

        第2段的每个说话人分别对应第1段的哪个说话人？也可能是全新的人。
        只输出 JSON：{"mapping":{"S1":"第1段S1","S2":"第1段S2"}}，
        值写对应的第1段编号，无法对应的写"新"。
        """
    }

    public static func parse(_ raw: String) -> [String: String] {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = cleaned
        if text.hasPrefix("```") {
            text = text.components(separatedBy: "```").dropFirst().joined(separator: "\n")
            if text.hasPrefix("json") { text = String(text.dropFirst(4)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let mapping = root["mapping"] as? [String: String] else {
            return [:]
        }
        var result: [String: String] = [:]
        for (key, value) in mapping {
            // 归一化成 "S3" 形式：模型可能返回 "第1段S3" 或 "S3"
            var normalized = value
            if let range = normalized.range(of: "S", options: .backwards) {
                normalized = String(normalized[range.lowerBound...])
            }
            if normalized.hasSuffix("S") { normalized += "1" }
            result[key] = normalized
        }
        return result
    }

    private static func format(_ profiles: [SpeakerProfile]) -> String {
        profiles.map { "\($0.localID): \($0.text)" }.joined(separator: "\n")
    }

    /// 把一个说话人在某片里的发言合并成一段文本。
    public static func profile(localID: String, segments: [Segment]) -> SpeakerProfile {
        let text = segments
            .filter { $0.speaker == localID }
            .map(\.text)
            .joined()
        return SpeakerProfile(localID: localID, text: text)
    }

    /// 从一组片段里提取各说话人的画像。
    public static func profiles(from segments: [Segment]) -> [SpeakerProfile] {
        var order: [String] = []
        var buckets: [String: [Segment]] = [:]
        for seg in segments {
            if buckets[seg.speaker] == nil { order.append(seg.speaker) }
            buckets[seg.speaker, default: []].append(seg)
        }
        return order.map { profile(localID: $0, segments: buckets[$0] ?? []) }
    }

    /// 把说话人编号重新连续化：按首次出现顺序编成 S1、S2、S3…
    /// 删除某个说话人后调用，避免出现 S1、S3 这种断号。
    ///
    /// 同时返回「旧编号 → 新编号」的映射，调用方需要同步迁移自定义名字，
    /// 否则删除一个人后，别人的名字会错位。
    public static func renumber(_ segments: [Segment]) -> [Segment] {
        renumberWithMapping(segments).segments
    }

    /// 同 `renumber`，但额外返回编号映射。
    public static func renumberWithMapping(_ segments: [Segment]) -> (segments: [Segment], mapping: [String: String]) {
        var mapping: [String: String] = [:]
        var result: [Segment] = []
        var next = 1

        for var seg in segments {
            if mapping[seg.speaker] == nil {
                let newID = "S\(next)"
                next += 1
                mapping[seg.speaker] = newID
            }
            seg.speaker = mapping[seg.speaker]!
            result.append(seg)
        }
        return (result, mapping)
    }

    /// 合并多片结果：按 LLM 给的映射重编全局说话人编号，并把时间轴对齐到全局。
    ///
    /// - Parameters:
    ///   - chunks: 每片的片段（每片内部时间轴从 0 开始）
    ///   - offsets: 每片相对全局的起始秒数
    ///   - mappings: 第 i 片（i ≥ 1）的 localID → 基准片 localID 映射；第 0 片为 nil
    public static func merge(chunks: [[Segment]],
                             offsets: [Double],
                             mappings: [[String: String]?]) -> [Segment] {
        var merged: [Segment] = []
        var globalIndex = 0
        /// 基准片的 localID → 全局编号。只由基准片填充，不被后续片污染。
        var baselineToGlobal: [String: String] = [:]
        var nextGlobal = 1

        for (index, chunk) in chunks.enumerated() {
            let offset = index < offsets.count ? offsets[index] : 0
            var localMap: [String: String] = [:]

            if index == 0 {
                // 基准片：保持原顺序分配全局编号
                for seg in chunk where localMap[seg.speaker] == nil {
                    let g = "S\(nextGlobal)"
                    nextGlobal += 1
                    localMap[seg.speaker] = g
                    baselineToGlobal[seg.speaker] = g
                }
            } else {
                let mapping = index < mappings.count ? (mappings[index] ?? [:]) : [:]
                for seg in chunk where localMap[seg.speaker] == nil {
                    let local = seg.speaker
                    let target = mapping[local] ?? "新"
                    // 只有映射到基准片里真实存在的人，才复用其全局编号；
                    // 映射目标不在基准片 → 当作新说话人。
                    let g: String
                    if target != "新", let existing = baselineToGlobal[target] {
                        g = existing
                    } else {
                        g = "S\(nextGlobal)"
                        nextGlobal += 1
                    }
                    localMap[local] = g
                }
            }

            for seg in chunk {
                merged.append(Segment(id: globalIndex,
                                      start: seg.start + offset,
                                      end: seg.end + offset,
                                      speaker: localMap[seg.speaker] ?? seg.speaker,
                                      text: seg.text))
                globalIndex += 1
            }
        }
        return merged
    }
}
