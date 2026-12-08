import Foundation

/// 行动建议过滤器：守住「中立的事实与风险梳理」这条产品边界。
///
/// **为什么必须在代码里做**：prompt 里写「不要写行动建议」是**软约束**，
/// 模型偶尔会越界 —— 而且实测种子数据（人手写的演示内容）里就已经有
/// 「可以据此要求公司在书面通知中写明…」「必须要求书面写明是协商解除」。
/// 自己写的内容都守不住，就别指望模型每次都守住。
///
/// 这条边界的性质和「风险等级」一样：**产品的可辩护性靠代码保证，不靠自律**。
/// 风险等级由规则库决定（模型改不了），行动建议由过滤器删除（模型也带不出来）。
///
/// **粒度是「句」而不是「段」**：一句里可能前半句是事实、后半句是建议
/// （「基数按十二个月平均工资计算，这是法定口径。…应要求书面载明基数与金额。」），
/// 整段丢会连事实一起丢。所以按句切，只丢命中的那一句。
public enum AdviceFilter {

    /// 命中即判定为「行动建议」的标记。
    ///
    /// 全部是**明确指向读者该怎么做**的词，
    /// 不含「需要核实」「存在风险」这类纯事实表述。
    ///
    /// 注意**没有**裸的「建议」—— 「公司建议年后再确认」是转写里的事实，
    /// 不是给读者的建议。带宾语的「建议 + 动作」组合才判定为建议。
    public static let markers: [String] = [
        "可以据此", "据此要求",
        "必须要求", "应当要求", "应要求", "需要求",
        "建议你", "你应该", "你应", "应由你", "应由员工", "应由劳动者",
        "教你", "话术", "可以主张", "可主张", "如何主张", "教你如何",
        "务必", "一定要", "记得要", "别忘了",
        "需要公司", "需要书面", "需要留痕", "需要向", "需要你", "需要员工",
        "必须书面", "必须让", "应当向",
        "建议您", "建议员工", "建议劳动者", "建议由", "建议在", "建议把",
        "建议将", "建议采用", "建议以", "建议按", "建议通过", "建议贵司",
    ]

    /// **转述豁免**：句子里出现这些词，说明是在**转述别人说过的话**，
    /// 而不是在给读者下指令。
    ///
    /// 「HR 表示建议你主动离职」是转写里的**事实**（这句话真的被说出来了），
    /// 必须留着 —— 它正是复盘要呈现的东西。
    ///
    /// 注意挑的都是**不会被更长词包含**的（「说」会命中「说明」，
    /// 「问」会命中「问题」，「提出」会命中「提出的」—— 都不能用）。
    private static let attributionCues = ["表示", "告诉", "口头", "原话", "说过",
                                           "答复", "回应", "承诺", "答应", "提议",
                                           "提出要求", "原话"]

    /// 结果。
    public struct Result {
        /// 过滤后的文本（句子全被丢弃时为空串）。
        public var cleaned: String
        /// 被移除的句子。
        public var removed: [String]
        /// 是否触发了过滤。
        public var didFilter: Bool { !removed.isEmpty }
    }

    /// 过滤掉文本里的行动建议句。
    ///
    /// - Parameter text: 待过滤的文本（通常是某个视角的结论）。
    /// - Returns: 过滤结果。
    public static func strip(_ text: String) -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Result(cleaned: "", removed: []) }

        let sentences = splitSentences(trimmed)
        var kept: [String] = []
        var removed: [String] = []

        for sentence in sentences {
            if isAdvice(sentence) {
                removed.append(sentence)
            } else {
                kept.append(sentence)
            }
        }

        return Result(cleaned: kept.joined(), removed: removed)
    }

    /// 判断一句是不是行动建议。
    public static func isAdvice(_ sentence: String) -> Bool {
        guard !sentence.isEmpty else { return false }
        // **转述里出现这些词不是建议**：比如公司原话就是「建议你主动提离职」，
        // 那是转写里的事实，必须留着（所以带引号的一律放过）。
        if sentence.contains("「") || sentence.contains("」")
            || sentence.contains("\"") || sentence.contains("“") {
            return false
        }
        // 句子在**转述别人说过的话** → 是事实，不是给读者的指令
        if attributionCues.contains(where: { sentence.contains($0) }) {
            return false
        }
        return markers.contains { sentence.contains($0) }
    }

    /// 按中文句读切句，保留句末标点。
    static func splitSentences(_ text: String) -> [String] {
        let terminators: Set<Character> = ["。", "！", "？", "；", "\n"]
        var result: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if terminators.contains(ch) {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { result.append(piece) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { result.append(rest) }
        return result
    }
}
