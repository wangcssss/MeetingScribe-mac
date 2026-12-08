import Foundation

/// 把转写 + 纪要渲染成 Markdown 文本（用于导出）。
public enum MarkdownRenderer {

    /// 完整纪要文档（含元信息、纪要、完整转写）。
    public static func document(title: String,
                                fileName: String,
                                duration: Double,
                                segments: [Segment],
                                summary: Summary,
                                speakerNames: [String: String] = [:],
                                aggregated: Bool = false) -> String {
        var lines: [String] = []
        lines.append("# \(title)")
        lines.append("")
        lines.append("- 时长：\(minutesLabel(duration))")
        lines.append("- 源文件：\(fileName)")
        lines.append("- 说话人数：\(Set(segments.map(\.speaker)).count)")
        lines.append("")
        lines.append("---")
        lines.append("")
        lines.append("## 会议纪要")
        lines.append("")
        lines.append(contentsOf: summarySections(summary))
        lines.append("")
        lines.append("---")
        lines.append("")
        lines.append("## 完整转写")
        lines.append("")
        let source = aggregated
            ? SegmentAggregator.lines(from: segments).map(\.asSegment)
            : segments
        lines.append(contentsOf: transcriptLines(source, speakerNames: speakerNames))
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// 纪要四段（概要 / 要点 / 决议 / 待办）。
    public static func summarySections(_ summary: Summary) -> [String] {
        var lines: [String] = []

        lines.append("### 一句话概要")
        lines.append("")
        lines.append(summary.summary.isEmpty ? "（无内容）" : summary.summary)
        lines.append("")

        lines.append("### 讨论要点")
        lines.append("")
        if summary.points.isEmpty {
            lines.append("（无）")
        } else {
            for p in summary.points {
                var prefix = ""
                if let s = p.speaker, !s.isEmpty { prefix += "\(s)｜" }
                if let t = p.timestamp, !t.isEmpty { prefix += "\(t)｜" }
                lines.append("- \(prefix)\(p.text)")
            }
        }
        lines.append("")

        lines.append("### 决议事项")
        lines.append("")
        if summary.decisions.isEmpty {
            lines.append("（本次会议未形成明确决议）")
        } else {
            for d in summary.decisions { lines.append("- \(d)") }
        }
        lines.append("")

        lines.append("### 待办事项")
        lines.append("")
        if summary.todos.isEmpty {
            lines.append("（无）")
        } else {
            lines.append("| 事项 | 负责人 | 截止时间 |")
            lines.append("|---|---|---|")
            for t in summary.todos {
                lines.append("| \(escapeCell(t.task)) | \(escapeCell(t.owner ?? "未指定")) | \(escapeCell(t.due ?? "未指定")) |")
            }
        }
        return lines
    }

    /// 纪要的纯文本版（复制到剪贴板用）。
    ///
    /// 和 Markdown 版分开：复制出来是要粘到微信/邮件里的，
    /// 不该带 `###` 这种标题符号。
    public static func plainText(_ summary: Summary) -> String {
        var lines: [String] = []
        if !summary.summary.isEmpty {
            lines.append(summary.summary)
            lines.append("")
        }
        if !summary.points.isEmpty {
            lines.append("讨论要点：")
            for p in summary.points {
                var prefix = ""
                if let s = p.speaker, !s.isEmpty { prefix += "\(s)｜" }
                if let t = p.timestamp, !t.isEmpty { prefix += "\(t)｜" }
                lines.append("- \(prefix)\(p.text)")
            }
            lines.append("")
        }
        if !summary.decisions.isEmpty {
            lines.append("决议事项：")
            for d in summary.decisions { lines.append("- \(d)") }
            lines.append("")
        }
        if !summary.todos.isEmpty {
            lines.append("待办事项：")
            for t in summary.todos {
                lines.append("- \(t.task)（负责人：\(t.owner ?? "未指定")，截止：\(t.due ?? "未指定")）")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 待办事项的纯文本版（一行一条，方便贴进任务清单）。
    public static func plainTodos(_ summary: Summary) -> String {
        summary.todos
            .map { "\($0.task)｜负责人：\($0.owner ?? "未指定")｜截止：\($0.due ?? "未指定")" }
            .joined(separator: "\n")
    }

    // MARK: - 要素与复盘

    /// 要素清单的纯文本版。
    public static func plainFacts(_ facts: [Fact]) -> String {
        facts.map { fact in
            var line = "【\(fact.kind.displayName)】\(fact.label)：\(fact.value)"
            if !fact.bilateral { line += "（单方主张）" }
            if let t = fact.timeLabel { line += "  @\(t)" }
            if !fact.quote.isEmpty { line += "\n    「\(fact.quote)」" }
            return line
        }.joined(separator: "\n")
    }

    /// 复盘报告的纯文本版（复制到聊天窗口用）。
    ///
    /// 和 Markdown 版分开：复制出来是给人看的，长篇法条原文会淹没结论，
    /// 这里只给依据和出处链接。
    public static func plainReview(_ review: Review, pack: RulePack?,
                                  plan: ActionPlan? = nil,
                                  deadlineReference: Date? = nil) -> String {
        var lines: [String] = []
        if let pack {
            lines.append("【\(pack.name)】\(pack.summary)")
            lines.append(pack.disclaimer)
            lines.append("")
        }
        // 行动层跟在定性位置之前导出：复制出去给人看的，往往就是这一段。
        if let plan {
            lines.append("■ 接下来")
            lines.append("一句话定性：\(plan.characterization)")
            for item in plan.items {
                lines.append("  [\(item.kind.displayName)] \(item.text)（出处 \(item.ruleID)）")
            }
            if let deadlineReference {
                let s = StatutoryDeadline.arbitrationLimitation(reference: deadlineReference)
                lines.append(s.expired
                    ? "  时效：按会议日期推算已超一年（起算点口径见第27条，需当面核实）"
                    : "  时效：仲裁时效一年，按会议日期推算剩 \(s.remainingDays) 天")
            }
            lines.append("")
        }
        for finding in review.findings {
            guard let rule = pack?.rules.first(where: { $0.id == finding.ruleID }),
                  finding.triggered else { continue }
            lines.append("■ \(rule.title)（\(rule.risk.displayName)）")
            lines.append("依据：\(rule.article)")
            lines.append("公司视角：\(finding.companyView)")
            lines.append("员工视角：\(finding.employeeView)")
            for q in finding.quotes {
                let t = q.timeLabel.map { " @\($0)" } ?? ""
                lines.append("  原话：\(q.text)\(t)")
            }
            for m in finding.missing {
                lines.append("  缺：\(m)")
            }
            lines.append("")
        }
        if !review.evidence.isEmpty {
            lines.append("■ 证据清单")
            for item in review.evidence {
                lines.append("  [\(item.kind.displayName)] \(item.text)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 复盘报告的 Markdown 文档（导出用）。
    ///
    /// 导出这一版会带上**法条原文和出处** —— 报告要能被第三方独立核对，
    /// 这是「可核验」的落地形式。
    public static func reviewDocument(title: String,
                                      review: Review,
                                      pack: RulePack?,
                                      facts: [Fact]) -> String {
        var lines: [String] = []
        lines.append("# \(title) · 复盘报告")
        lines.append("")
        if let pack {
            lines.append("- 规则包：\(pack.name)（\(pack.rules.count) 条检查项）")
            lines.append("- 生成时间：\(isoTime(review.generatedAt))")
            lines.append("")
            lines.append("> \(pack.disclaimer)")
            lines.append("")
        }

        if !facts.isEmpty {
            lines.append("## 事实要素")
            lines.append("")
            for fact in facts {
                var head = "- **\(fact.label)**：\(fact.value)"
                if !fact.bilateral { head += "　`单方主张`" }
                if let t = fact.timeLabel { head += "　`@\(t)`" }
                lines.append(head)
                if !fact.detail.isEmpty { lines.append("  - \(fact.detail)") }
                if !fact.quote.isEmpty { lines.append("  - 原话：「\(fact.quote)」") }
            }
            lines.append("")
        }

        lines.append("## 逐条核对")
        lines.append("")
        for finding in review.findings {
            guard let rule = pack?.rules.first(where: { $0.id == finding.ruleID }) else { continue }
            let mark = finding.triggered ? "⚠️ \(rule.risk.displayName)" : "— 未触发"
            lines.append("### \(rule.title)　\(mark)")
            lines.append("")
            lines.append("- 法律依据：\(rule.article)")
            lines.append("- 触发条件：\(rule.trigger)")
            lines.append("")
            if finding.triggered {
                lines.append("| 视角 | 结论 |")
                lines.append("|---|---|")
                lines.append("| 公司视角 | \(escapeCell(finding.companyView)) |")
                lines.append("| 员工视角 | \(escapeCell(finding.employeeView)) |")
                lines.append("")
                if !finding.quotes.isEmpty {
                    lines.append("依据原话：")
                    lines.append("")
                    for q in finding.quotes {
                        let t = q.timeLabel.map { " @\($0)" } ?? ""
                        let who = q.speaker.map { "（\($0)）" } ?? ""
                        lines.append("- 「\(q.text)」\(who)\(t)")
                    }
                    lines.append("")
                }
                if !finding.missing.isEmpty {
                    lines.append("还缺这些信息：")
                    for m in finding.missing { lines.append("- \(m)") }
                    lines.append("")
                }
            } else {
                lines.append("未触发。")
                lines.append("")
            }

            lines.append("<details><summary>标准原文与出处</summary>")
            lines.append("")
            lines.append("> \(rule.standard)")
            lines.append("")
            lines.append("- 出处：\(rule.source)")
            lines.append("- 核验日期：\(rule.reviewedAt)")
            lines.append("- 原文：\(rule.sourceURL)")
            lines.append("")
            lines.append("</details>")
            lines.append("")
        }

        if !review.evidence.isEmpty {
            lines.append("## 证据清单")
            lines.append("")
            for item in review.evidence {
                let t = item.timeLabel.map { " @\($0)" } ?? ""
                lines.append("- **\(item.kind.displayName)**：\(item.text)\(t)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private static func isoTime(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// 纯转写文本。
    ///
    /// - Parameter aggregated: 先把片段聚合成可读的行再输出。
    ///   字级转写有上万个单字片段，直接输出一行一个字的转写没人看得下去；
    ///   喂给 LLM 同样会撑爆 prompt。聚合成句级行后再用。
    public static func transcriptText(_ segments: [Segment],
                                      speakerNames: [String: String] = [:],
                                      aggregated: Bool = false) -> String {
        let source = aggregated
            ? SegmentAggregator.lines(from: segments).map(\.asSegment)
            : segments
        return transcriptLines(source, speakerNames: speakerNames).joined(separator: "\n")
    }

    private static func transcriptLines(_ segments: [Segment],
                                         speakerNames: [String: String]) -> [String] {
        segments.map { seg in
            let name = speakerNames[seg.speaker] ?? "说话人 \(numberSuffix(seg.speaker))"
            return String(format: "[%02d:%05.2f] %@：%@",
                          Int(seg.start) / 60,
                          seg.start.truncatingRemainder(dividingBy: 60),
                          name,
                          seg.text)
        }
    }

    private static func numberSuffix(_ speaker: String) -> String {
        let digits = speaker.replacingOccurrences(of: "S", with: "")
        return Int(digits).map(String.init) ?? speaker
    }

    private static func minutesLabel(_ duration: Double) -> String {
        "\(Int(duration) / 60) 分 \(Int(duration) % 60) 秒"
    }

    /// 表格单元格里的竖线要转义，否则表格会散架。
    private static func escapeCell(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
