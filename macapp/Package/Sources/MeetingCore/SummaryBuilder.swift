import Foundation

/// 纪要 prompt 构造 + 返回解析。
///
/// 实测：MiniMax 用 `response_format={"type":"json_object"}` 能稳定输出可解析的 JSON，
/// 比从 Markdown 里抠表格稳健得多。
public enum SummaryBuilder {

    /// 单次送入模型的转写字符上限，超过则分段。
    public static let chunkLimit = 8000

    public static func prompt(for transcript: String, scene: Config.Scene = .meeting) -> String {
        """
        以下是会议录音的转写内容（带时间戳和说话人编号）：

        \(transcript)

        请生成会议纪要。\(scene.extraInstruction)

        只输出 JSON，格式为：
        {
          "summary": "两三句话概括会议核心内容",
          "points": [{"speaker": "说话人 1", "timestamp": "约 00:03", "text": "要点内容"}],
          "decisions": ["明确决定的事项，没有就写空数组"],
          "todos": [{"task": "事项", "owner": "负责人", "due": "截止时间"}]
        }

        严格要求：
        - 只使用转写内容中出现的信息，绝对不要推测、补充或编造转写里没有的内容
        - 转写含混不清的地方，直接在 text 里写「转写不清需核实」，不要猜测原话
        - 录音里没有明确说的负责人或截止时间，一律填「未指定」
        - 如果转写内容与会议无关（如只是闲聊），在 summary 里如实说明，todos 和 decisions 给空数组
        """
    }

    public static func mergePrompt(drafts: [String]) -> String {
        """
        以下是同一场会议分段整理出的纪要草稿（JSON）：

        \(drafts.joined(separator: "\n\n"))

        请合并成一份完整的纪要，去掉重复，保留全部有效信息。只输出 JSON，格式为：
        {
          "summary": "两三句话概括会议核心内容",
          "points": [{"speaker": "说话人 1", "timestamp": "约 00:03", "text": "要点内容"}],
          "decisions": ["明确决定的事项"],
          "todos": [{"task": "事项", "owner": "负责人", "due": "截止时间"}]
        }
        不要编造草稿中没有的信息。
        """
    }

    /// 解析模型返回的 JSON。容忍字段缺失和类型差异。
    public static func parse(_ raw: String) throws -> Summary {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw MeetingError.decoding("模型返回了空内容")
        }
        // 去掉可能的 ```json 包裹
        var text = cleaned
        if text.hasPrefix("```") {
            text = text.components(separatedBy: "```").dropFirst().joined(separator: "\n")
            if text.hasPrefix("json") { text = String(text.dropFirst(4)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MeetingError.decoding("返回内容不是合法 JSON：\(cleaned.prefix(150))")
        }

        var summary = Summary()
        summary.summary = (root["summary"] as? String) ?? ""

        if let points = root["points"] as? [Any] {
            summary.points = points.compactMap { item in
                if let s = item as? String {
                    return DiscussionPoint(text: s)
                }
                if let d = item as? [String: Any] {
                    let text = (d["text"] as? String) ?? (d["content"] as? String) ?? ""
                    guard !text.isEmpty else { return nil }
                    return DiscussionPoint(speaker: d["speaker"] as? String,
                                           timestamp: d["timestamp"] as? String,
                                           text: text)
                }
                return nil
            }
        }
        if let decisions = root["decisions"] as? [Any] {
            summary.decisions = decisions.compactMap { item in
                if let s = item as? String { return s }
                if let d = item as? [String: Any] {
                    return (d["text"] as? String) ?? (d["decision"] as? String) ?? (d["item"] as? String)
                }
                return nil
            }
        }
        if let todos = root["todos"] as? [Any] {
            summary.todos = todos.compactMap { item in
                if let s = item as? String { return Todo(task: s) }
                if let d = item as? [String: Any] {
                    let task = (d["task"] as? String) ?? (d["item"] as? String) ?? (d["text"] as? String) ?? ""
                    guard !task.isEmpty else { return nil }
                    return Todo(task: task,
                                owner: d["owner"] as? String,
                                due: d["due"] as? String ?? d["deadline"] as? String)
                }
                return nil
            }
        }
        return summary
    }

    /// 按字符数切分转写，尽量在句子边界断开。
    public static func split(_ transcript: String) -> [String] {
        guard transcript.count > chunkLimit else { return [transcript] }
        let sentences = transcript.split(separator: "\n", omittingEmptySubsequences: false)
        var chunks: [String] = []
        var current = ""
        for line in sentences {
            if current.count + line.count > chunkLimit && !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            current += line + "\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(current)
        }
        return chunks
    }
}
