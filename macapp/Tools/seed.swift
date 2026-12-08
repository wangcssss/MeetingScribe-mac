import MeetingCore
import SwiftUI
import AppKit

/// 造演示数据，写进 App 的真实存储。
///
/// **为什么用 AppState 来写**：自己手写 JSON 容易踩格式坑
/// （`createdAt` 必须是 `%Y-%m-%dT%H:%M:%SZ`，写错 App 会报「读取历史记录失败」
/// 并把文件备份成 `meetings.corrupt.json`）。这里直接复用 App 自己的
/// `JSONEncoder`（`.iso8601`），生成的格式和 App 写入的**完全一致**。
///
/// **安全**：写入前先把原文件备份成 `meetings.backup.json`，
/// `--clear` 可以随时清空恢复。
///
/// 用法：
///   .build/seed              造数据并写入
///   .build/seed --clear      清空（只留一个空数组）
///   .build/seed --dir <path> 写到指定目录（默认是 App 的真实存储目录）
@main
struct Seed {
    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let clear = args.contains("--clear")

        var dir = realStoreDirectory()
        if let idx = args.firstIndex(of: "--dir"), idx + 1 < args.count {
            dir = URL(fileURLWithPath: args[idx + 1])
        }

        let storeURL = dir.appendingPathComponent("meetings.json")

        if clear {
            let state = AppState(storeDirectory: dir)
            state.meetings = []
            state.persist()
            print("已清空：\(storeURL.path)")
            return
        }

        // 备份原文件
        if FileManager.default.fileExists(atPath: storeURL.path) {
            let backup = dir.appendingPathComponent("meetings.backup.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: storeURL, to: backup)
            print("已备份原数据到：\(backup.path)")
        }

        let state = AppState(storeDirectory: dir)
        let meetings = demoMeetings()
        state.meetings = meetings
        state.selectedMeetingID = meetings.first?.id
        state.persist()

        // 回读验证：确认 App 自己能读回来（格式必须和 App 写入的一致）
        let verify = AppState(storeDirectory: dir)
        let ok = verify.meetings.count == meetings.count
        print(ok ? "✅ 回读校验通过（\(meetings.count) 条）" : "❌ 回读校验失败：写进去 \(meetings.count) 条，读出来 \(verify.meetings.count) 条")
        if !ok { exit(1) }
        for m in verify.meetings {
            print("  · \(m.title)  [\(m.status.displayName)]  \(m.durationLabel)  \(m.segments.count) 段")
        }
        print("\n数据已写入：\(storeURL.path)")
    }

    static func realStoreDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MeetingScribe", isDirectory: true)
    }

    // MARK: - 演示数据

    static func demoMeetings() -> [Meeting] {
        var list: [Meeting] = []
        list.append(layoffMeeting())
        list.append(performanceMeeting())
        list.append(reviewMeeting())
        list.append(interviewMeeting())
        list.append(failedMeeting())
        list.append(queuedMeeting())
        return list
    }

    /// 裁员沟通复盘 —— 产品的核心场景。
    /// 字级时间戳，双人。
    static func layoffMeeting() -> Meeting {
        let script: [(String, String)] = [
            ("S1", "今天想跟你聊聊岗位调整的事，公司这边有一些变化想先跟你通个气。"),
            ("S2", "上周就听到风声了，能不能说具体一点，是哪个环节出了问题？"),
            ("S1", "先说清楚，不是绩效问题。整体业务方向调整，你负责的这条产品线要收缩。"),
            ("S2", "如果我自己不提离职呢，走的是什么流程？"),
            ("S1", "那就走公司流程，N加1，补偿标准和公司制度里写的一样。"),
            ("S2", "N加1的基数具体怎么算，是按过去十二个月的基本工资，还是包含年终奖？"),
            ("S1", "这个计算口径我这边不能给你拍板，得让HRBP出一份书面的给你，里面会写清楚。"),
            ("S2", "还有社保和公积金。如果断缴，我下一家公司的连续性可能受影响。"),
            ("S1", "你走之后有一个月过渡期，这期间在职，社保公积金正常缴纳，公积金账户也能封存转移。"),
            ("S2", "那我手上有客户资料和代码仓库，这些我能带走吗？"),
            ("S1", "交接清单里会列清楚哪些能带走、哪些要留档。客户名单可以带走，但报价底价要留在公司。"),
            ("S2", "如果签了协议，会不会影响我拿到离职证明？"),
            ("S1", "离职证明会正常开具，和流程走完是一样的。"),
            ("S2", "还有竞业。公司对这块是怎么看的？"),
            ("S1", "竞业协议要不要签，得看你的岗位和业务范围，这个也要HRBP单独跟你谈。"),
            ("S2", "年假还没休完，能不能折现？"),
            ("S1", "未休年假按公司规定折算，这个我在系统里能查到余额，到时候一起写进交接单。"),
            ("S2", "好，那我先想想，一周之内答复你。"),
            ("S1", "好。有任何问题随时找我，或者直接联系HRBP。")
        ]

        var m = Meeting(title: "与张明的岗位调整沟通",
                        fileName: "20261115_岗位调整沟通.wav",
                        status: .done,
                        stage: "已完成",
                        progress: 1,
                        duration: 0,
                        speakerNames: ["S1": "HR 王", "S2": "张明"],
                        timestampLevel: "word",
                        scene: Config.Scene.layoff.rawValue)
        m.createdAt = daysAgo(0, hour: 10, minute: 30)

        let segs = wordSegments(script)
        m.segments = segs
        m.duration = segs.last?.end ?? 0
        m.subtitle = SubtitleRenderer.srt(from: SegmentAggregator.lines(from: segs).map(\.asSegment))
        m.summary = Summary(
            summary: "HR 王说明岗位调整源于业务线收缩而非绩效问题，公司倾向张明主动离职，未主动则走 N+1 流程。张明重点追问了补偿计算基数、社保公积金连续性、可带走的客户资料、离职证明、竞业协议和年假折现，其中补偿口径与竞业范围两项 HR 未当场给出结论，约定由 HRBP 出具书面材料。张明表示一周内答复。",
            points: [
                DiscussionPoint(speaker: "HR 王", timestamp: "约 00:05",
                                text: "不是绩效问题，业务方向调整，你负责的这条产品线要收缩"),
                DiscussionPoint(speaker: "张明", timestamp: "约 00:30",
                                text: "N加1的基数是按过去十二个月基本工资，还是包含年终奖？"),
                DiscussionPoint(speaker: "HR 王", timestamp: "约 00:36",
                                text: "计算口径我不能拍板，得让HRBP出一份书面的给你"),
                DiscussionPoint(speaker: "张明", timestamp: "约 01:05",
                                text: "客户资料和代码仓库，这些我能带走吗？"),
                DiscussionPoint(speaker: "HR 王", timestamp: "约 01:40",
                                text: "竞业协议要不要签，要HRBP单独跟你谈")
            ],
            decisions: [
                "张明一周内答复是否接受岗位调整方案",
                "HRBP 出具书面材料，说明补偿计算基数与竞业适用范围"
            ],
            todos: [
                Todo(task: "出具书面补偿方案，写清计算基数是否含年终", owner: "HRBP", due: "一周内"),
                Todo(task: "准备交接清单，标注客户资料与代码的留存边界", owner: "HR 王", due: "答复前"),
                Todo(task: "查询并折算剩余年假余额", owner: "HR 王", due: "答复前")
            ])

        m.facts = layoffFacts(segs)
        m.review = layoffReview(segs)
        return m
    }

    /// 绩效谈话复盘 —— **第二个带规则包的场景**。
    ///
    /// 它存在的意义是证明「引擎通用、规则包垂直」不是口号：
    /// 这一条演示数据用的是**同一套引擎**（要素抽取 / 规则校验 / 双视角 / 引文溯源），
    /// 只是挂了另一份规则包（`performance`）。
    ///
    /// 场景刻意做成「程序做了一半」的样子：
    /// 谈了制度、给了改进期、允许申诉（做对的），
    /// 但考核依据没摆事实、制度是否公示没说清、结论只有口头（没做对的）。
    static func performanceMeeting() -> Meeting {
        let script: [(String, String)] = [
            ("S1", "今天约你过来，是想把上个季度的绩效结果跟你同步一下。"),
            ("S2", "好，请说。"),
            ("S1", "你的季度考核结果是 C，公司绩效管理制度里 C 对应的是待改进。"),
            ("S2", "C 是待改进？我上个季度交付的三个需求延期了两个，这个我知道，但延期是因为依赖方那边一直没给接口。"),
            ("S1", "考核是按结果导向看的，过程可以申诉，但你得拿得出证据。"),
            ("S2", "我想申诉一下。我问过依赖方三次，都在群里，有记录。"),
            ("S1", "记录我看到了。领导这边的意见是，这个季度你确实没达标，接下来会有一次改进期。"),
            ("S2", "改进期多久？另外我入职才三个月，还在试用期。"),
            ("S1", "三个月。三个月之后我们再评估一次。"),
            ("S2", "我还想确认一下，公司的绩效制度是什么时候开始执行的？我入职的时候没签过任何文件说按这个考核。"),
            ("S1", "制度是公司统一发的，去年更新过一次，在系统里能找到。"),
            ("S2", "我能拿到一份吗？"),
            ("S1", "回头让HRBP发你。"),
            ("S2", "如果三个月之后还是没有改善，会怎么样？"),
            ("S1", "那就要看整体情况了，公司会综合评估岗位和人的匹配。"),
            ("S2", "能不能说得具体一点，是会调岗还是别的安排？"),
            ("S1", "这个我现在没法给你承诺，看后续评估结果。")
        ]

        var m = Meeting(title: "李婷的 Q3 绩效反馈面谈",
                        fileName: "20261110_绩效反馈面谈.wav",
                        status: .done,
                        stage: "已完成",
                        progress: 1,
                        duration: 0,
                        speakerNames: ["S1": "HR 王", "S2": "李婷"],
                        timestampLevel: "word",
                        scene: Config.Scene.performance.rawValue)
        m.createdAt = daysAgo(1, hour: 15, minute: 0)

        let segs = wordSegments(script)
        m.segments = segs
        m.duration = segs.last?.end ?? 0
        m.subtitle = SubtitleRenderer.srt(from: SegmentAggregator.lines(from: segs).map(\.asSegment))
        m.summary = Summary(
            summary: "HR 王同步李婷季度考核结果为 C（公司绩效管理制度对应待改进），以结果导向为由说明考核口径。李婷提出三项需求延期源于依赖方未提供接口，并要求申诉、主张入职时未被告知制度内容，同时说明自己仍在试用期。HR 王确认记录可见、口头给出三个月改进期，称制度为去年统一更新且可在系统内查到，书面材料答应由 HRBP 后续发送；对于改进期后的处理与是否调岗，未给出具体结论。",
            points: [
                DiscussionPoint(speaker: "HR 王", timestamp: "约 00:20",
                                text: "你的季度考核结果是 C，公司绩效管理制度里 C 对应的是待改进"),
                DiscussionPoint(speaker: "李婷", timestamp: "约 00:40",
                                text: "延期是因为依赖方那边一直没给接口"),
                DiscussionPoint(speaker: "李婷", timestamp: "约 01:00",
                                text: "我想申诉一下。我问过依赖方三次，都在群里，有记录"),
                DiscussionPoint(speaker: "HR 王", timestamp: "约 01:20",
                                text: "接下来会有一次改进期"),
                DiscussionPoint(speaker: "李婷", timestamp: "约 01:50",
                                text: "我入职的时候没签过任何文件说按这个考核")
            ],
            decisions: [
                "本季度考核结果定为 C（待改进）",
                "进入三个月改进期，三个月后复评一次",
                "李婷的申诉记录由 HR 记录在案"
            ],
            todos: [
                Todo(task: "把绩效管理制度发送给李婷", owner: "HRBP", due: "本周内"),
                Todo(task: "整理李婷申诉的三次依赖方沟通记录", owner: "李婷", due: "本周内"),
                Todo(task: "明确改进期的评价标准与复核时间", owner: "HR 王", due: "改进期开始前")
            ])

        m.facts = performanceFacts(segs)
        m.review = performanceReview(segs)
        return m
    }

    /// 绩效场景抽出来的要素。
    static func performanceFacts(_ segs: [Segment]) -> [Fact] {
        [
            Fact(kind: .decision, label: "考核结论", value: "C（待改进）",
                 detail: "按公司绩效管理制度对应等级",
                 speaker: "HR 王", quote: "你的季度考核结果是 C，公司绩效管理制度里 C 对应的是待改进。",
                 timestamp: timestamp(of: "你的季度考核结果是 C", in: segs), bilateral: false),

            Fact(kind: .reason, label: "考核理由", value: "结果导向，未达标",
                 detail: "未摆具体指标与数据",
                 speaker: "HR 王", quote: "考核是按结果导向看的，过程可以申诉，但你得拿得出证据。",
                 timestamp: timestamp(of: "考核是按结果导向看的", in: segs), bilateral: false),

            Fact(kind: .objection, label: "员工异议", value: "延期责任在依赖方未提供接口",
                 detail: "主张已三次在群内沟通",
                 speaker: "李婷", quote: "我上个季度交付的三个需求延期了两个，这个我知道，但延期是因为依赖方那边一直没给接口。",
                 timestamp: timestamp(of: "延期是因为依赖方那边", in: segs), bilateral: false),

            Fact(kind: .demand, label: "员工诉求", value: "要求申诉并调取沟通记录",
                 detail: "员工称群内有记录",
                 speaker: "李婷", quote: "我想申诉一下。我问过依赖方三次，都在群里，有记录。",
                 timestamp: timestamp(of: "我想申诉一下", in: segs), bilateral: false),

            Fact(kind: .condition, label: "改进期长度", value: "三个月",
                 detail: "到期复评一次",
                 speaker: "HR 王", quote: "三个月。三个月之后我们再评估一次。",
                 timestamp: timestamp(of: "三个月。三个月之后", in: segs), bilateral: true),

            Fact(kind: .objection, label: "员工异议", value: "入职时未被告知制度内容",
                 detail: "员工称入职未签署相关文件",
                 speaker: "李婷", quote: "我入职的时候没签过任何文件说按这个考核。",
                 timestamp: timestamp(of: "我入职的时候没签过", in: segs), bilateral: false),

            Fact(kind: .commitment, label: "承诺提供制度文本", value: "由 HRBP 发送",
                 detail: "口头承诺，无书面送达",
                 speaker: "HR 王", quote: "回头让HRBP发你。",
                 timestamp: timestamp(of: "回头让HRBP发你", in: segs), bilateral: false),

            Fact(kind: .arrangement, label: "改进期后处理", value: "未明确",
                 detail: "公司称综合评估岗位与人的匹配，未给出调岗或解除的具体结论",
                 speaker: "HR 王", quote: "那就要看整体情况了，公司会综合评估岗位和人的匹配。",
                 timestamp: timestamp(of: "那就要看整体情况了", in: segs), bilateral: false)
        ]
    }

    /// 绩效场景的复盘报告。
    static func performanceReview(_ segs: [Segment]) -> Review {
        func ts(_ s: String) -> Double? { timestamp(of: s, in: segs) }
        var findings: [Finding] = []

        func add(_ ruleID: String, _ triggered: Bool,
                 company: String, employee: String,
                 quotes: [(String, String, Double?)] = [],
                 missing: [String] = []) {
            // 与裁员场景同一道闸：演示数据也不可能违反产品承诺。
            let c = AdviceFilter.strip(company).cleaned
            let e = AdviceFilter.strip(employee).cleaned
            findings.append(Finding(
                ruleID: ruleID,
                triggered: triggered,
                companyView: c.isEmpty ? company : c,
                employeeView: e.isEmpty ? employee : e,
                quotes: quotes.map { Quote(speaker: $0.0, text: $0.1, timestamp: $0.2) },
                missing: missing))
        }

        add("p-01", true,
            company: "沟通中确认了制度的存在与版本（公司统一发布、去年更新过一次、可在系统内查到），但没有涉及该制度经职工代表大会或者全体职工讨论、与工会或者职工代表平等协商确定的过程，也没有说明是否公示或者告知过劳动者。",
            employee: "员工当场指出入职时没有签过任何按此考核的文件，制度在何时生效、经何程序制定、本人是否被告知，均未在这次沟通中出现明确结论。",
            quotes: [("HR 王", "制度是公司统一发的，去年更新过一次，在系统里能找到。", ts("制度是公司统一发的")),
                     ("李婷", "我入职的时候没签过任何文件说按这个考核。", ts("我入职的时候没签过"))],
            missing: ["制度经职工代表大会或者全体职工讨论的记录",
                      "与工会或者职工代表平等协商确定的记录",
                      "制度公示或者告知劳动者的方式与时间"])

        add("p-02", true,
            company: "考核结论为 C，口径表述为结果导向，但转写中没有出现具体指标、目标值、评分过程或数据依据。",
            employee: "员工主张三项需求延期源于依赖方未提供接口，并称已在群内三次沟通。转写中公司方确认记录可见，但没有就这些事实是否计入考核作出说明。",
            quotes: [("HR 王", "考核是按结果导向看的，过程可以申诉，但你得拿得出证据。", ts("考核是按结果导向看的")),
                     ("李婷", "我想申诉一下。我问过依赖方三次，都在群里，有记录。", ts("我想申诉一下"))],
            missing: ["考核指标与目标值的具体口径",
                      "C 档的评分过程与数据来源",
                      "延期事实是否计入本次考核的说明"])

        add("p-03", true,
            company: "本次结论以口头方式当面宣布，沟通中仅承诺由 HRBP 后续发送制度文本，考核结果本身的书面送达与员工申辩安排未在转写中出现。",
            employee: "员工以「我入职的时候没签过任何文件」表达了制度告知方面的疑问，当场未获得书面的考核结果或送达时间。",
            quotes: [("HR 王", "回头让HRBP发你。", ts("回头让HRBP发你"))],
            missing: ["书面的考核结论及送达时间",
                      "员工陈述与申辩的时间安排"])

        add("p-04", false, company: "未触发", employee: "未触发")

        add("p-05", true,
            company: "公司提出了三个月的改进期并约定到期复评，但转写中既没有提到对李婷进行培训，也没有提到调整工作岗位。",
            employee: "员工询问改进期长度，得到三个月和到期复评的口头答复，当场未涉及改进期的评价标准，也未涉及培训或岗位调整的安排。",
            quotes: [("李婷", "改进期多久？另外我入职才三个月，还在试用期。", ts("改进期多久")),
                     ("HR 王", "三个月。三个月之后我们再评估一次。", ts("三个月。三个月之后"))],
            missing: ["改进期内的培训安排",
                      "是否调整工作岗位及其方案",
                      "改进期的评价标准"])

        add("p-06", false, company: "未触发", employee: "未触发")

        add("p-07", false, company: "未触发", employee: "未触发")

        add("p-08", false, company: "未触发", employee: "未触发")

        add("p-09", true,
            company: "员工在沟通中明确自己仍处于试用期，公司方未就试用期内解除应当向劳动者说明理由这一要求作出任何说明，也未提及录用条件是否事先告知并有考核记录。",
            employee: "员工主动说明自己入职仅三个月、仍在试用期，但转写中公司方既未说明考核所依据的录用条件，也没有就被认定不符合录用条件时的说明理由作出安排。",
            quotes: [("李婷", "改进期多久？另外我入职才三个月，还在试用期。", ts("改进期多久"))],
            missing: ["录用条件的具体内容及告知方式",
                      "考核结论与录用条件之间的对应关系",
                      "试用期内的说明理由安排"])

        add("p-10", true,
            company: "转写中没有出现任何关于工会通知的表述，公司也未提及本次考核处理是否涉及单方解除。",
            employee: "本次沟通未涉及工会程序，相关信息在本次沟通中完全缺失。",
            missing: ["本次考核处理是否涉及单方解除",
                      "通知工会的记录"])

        add("p-11", true,
            company: "本次沟通中考核结论与改进期安排均以口头方式作出，改进期后的处理明确表示无法承诺，公司方未提及任何书面通知形式。",
            employee: "员工多次以「有没有签过文件」「能不能拿到一份」追问书面材料，说明其对书面凭据的缺失有明确意识。",
            quotes: [("HR 王", "这个我现在没法给你承诺，看后续评估结果。", ts("这个我现在没法给你承诺")),
                     ("李婷", "我能拿到一份吗？", ts("我能拿到一份吗"))],
            missing: ["书面通知的形式与送达时间",
                      "沟通材料的留存"])

        add("p-12", true,
            company: "本次沟通中双方在延期原因上各执一词：员工主张延期源于依赖方未提供接口，公司以结果导向回应但未就这一事实作出认定。",
            employee: "转写中「延期是因为依赖方那边一直没给接口」只由员工一方提出，公司方仅表示记录可见，未对该事实是否成立作出结论。",
            quotes: [("李婷", "我上个季度交付的三个需求延期了两个，这个我知道，但延期是因为依赖方那边一直没给接口。", ts("延期是因为依赖方那边")),
                     ("HR 王", "记录我看到了。领导这边的意见是，这个季度你确实没达标，接下来会有一次改进期。", ts("记录我看到了"))],
            missing: ["群内三次沟通记录的调取与认定",
                      "考核过程记录的完整归档"])

        return Review(findings: findings,
                      evidence: [
                        EvidenceItem(text: "你的季度考核结果是 C，公司绩效管理制度里 C 对应的是待改进。",
                                     kind: .mutual, speakers: ["HR 王", "李婷"], timestamp: ts("你的季度考核结果是 C")),
                        EvidenceItem(text: "考核是按结果导向看的，过程可以申诉，但你得拿得出证据。",
                                     kind: .unilateral, speakers: ["HR 王"], timestamp: ts("考核是按结果导向看的")),
                        EvidenceItem(text: "我上个季度交付的三个需求延期了两个，这个我知道，但延期是因为依赖方那边一直没给接口。",
                                     kind: .unanswered, speakers: ["李婷"], timestamp: ts("延期是因为依赖方那边")),
                        EvidenceItem(text: "三个月。三个月之后我们再评估一次。",
                                     kind: .mutual, speakers: ["HR 王", "李婷"], timestamp: ts("三个月。三个月之后")),
                        EvidenceItem(text: "回头让HRBP发你。",
                                     kind: .unilateral, speakers: ["HR 王"], timestamp: ts("回头让HRBP发你")),
                        EvidenceItem(text: "改进期的评价标准",
                                     kind: .notRaised, speakers: [], timestamp: nil)
                      ],
                      rulePackID: "performance")
    }
    /// 裁员场景抽出来的要素（模拟模型输出，但内容与上面的转写对得上）。
    static func layoffFacts(_ segs: [Segment]) -> [Fact] {
        [
            Fact(kind: .reason, label: "解除理由", value: "业务线收缩，非绩效问题",
                 detail: "明确否认绩效问题",
                 speaker: "HR 王", quote: "先说清楚，不是绩效问题。整体业务方向调整，你负责的这条产品线要收缩。",
                 timestamp: timestamp(of: "先说清楚，不是绩效问题", in: segs), bilateral: true),
            Fact(kind: .condition, label: "补偿方案", value: "N+1",
                 detail: "补偿标准与公司制度一致；计算基数未当场确认",
                 speaker: "HR 王", quote: "那就走公司流程，N加1，补偿标准和公司制度里写的一样。",
                 timestamp: timestamp(of: "那就走公司流程", in: segs), bilateral: true),
            Fact(kind: .demand, label: "员工诉求", value: "明确补偿计算口径是否含年终奖",
                 detail: "要求出具书面材料",
                 speaker: "张明", quote: "N加1的基数具体怎么算，是按过去十二个月的基本工资，还是包含年终奖？",
                 timestamp: timestamp(of: "N加1的基数具体怎么算", in: segs), bilateral: true),
            Fact(kind: .commitment, label: "口头承诺", value: "由HRBP出具书面补偿方案",
                 detail: "口头承诺，未见书面文件",
                 speaker: "HR 王", quote: "这个计算口径我这边不能给你拍板，得让HRBP出一份书面的给你，里面会写清楚。",
                 timestamp: timestamp(of: "这个计算口径我这边不能给你拍板", in: segs), bilateral: false),
            Fact(kind: .arrangement, label: "社保公积金安排", value: "一个月过渡期，在职期间正常缴纳",
                 detail: "公积金账户可封存转移",
                 speaker: "HR 王", quote: "你走之后有一个月过渡期，这期间在职，社保公积金正常缴纳，公积金账户也能封存转移。",
                 timestamp: timestamp(of: "你走之后有一个月过渡期", in: segs), bilateral: true),
            Fact(kind: .demand, label: "员工诉求", value: "交接清单需说明客户资料与代码的留存边界",
                 speaker: "张明", quote: "那我手上有客户资料和代码仓库，这些我能带走吗？",
                 timestamp: timestamp(of: "那我手上有客户资料", in: segs), bilateral: true),
            Fact(kind: .commitment, label: "口头承诺", value: "离职证明正常开具",
                 speaker: "HR 王", quote: "离职证明会正常开具，和流程走完是一样的。",
                 timestamp: timestamp(of: "离职证明会正常开具", in: segs), bilateral: false),
            Fact(kind: .objection, label: "未谈拢的点", value: "竞业限制范围未明确",
                 detail: "约定由HRBP单独谈",
                 speaker: "张明", quote: "还有竞业。公司对这块是怎么看的？",
                 timestamp: timestamp(of: "还有竞业", in: segs), bilateral: true)
        ]
    }

    /// 裁员复盘报告（模拟模型按规则包核对后的结果）。
    static func layoffReview(_ segs: [Segment]) -> Review {
        func ts(_ s: String) -> Double? { timestamp(of: s, in: segs) }
        var findings: [Finding] = []

        func add(_ ruleID: String, _ triggered: Bool,
                 company: String, employee: String,
                 quotes: [(String, String, Double?)] = [],
                 missing: [String] = []) {
            // 演示数据也走**同一套**边界过滤器 ——
            // 种子是手写的，最容易不自觉地写出「应要求书面载明…」这类行动建议。
            // 让它和生产走同一个闸门，演示数据就不可能违反产品承诺。
            let c = AdviceFilter.strip(company).cleaned
            let e = AdviceFilter.strip(employee).cleaned
            findings.append(Finding(
                ruleID: ruleID,
                triggered: triggered,
                companyView: c.isEmpty ? company : c,
                employeeView: e.isEmpty ? employee : e,
                quotes: quotes.map { Quote(speaker: $0.0, text: $0.1, timestamp: $0.2) },
                missing: missing))
        }

        add("r-01", true,
            company: "公司说明了是业务线收缩而非绩效问题，事实理由的方向是清楚的。但整套沟通里没有出现过「符合第三十九条还是第四十条」这类法定情形的表述，也没有说明适用哪一条。",
            employee: "解除理由讲了，但依据哪一条没有讲。书面通知中尚未出现法定依据与事实理由的表述。",
            quotes: [("HR 王", "先说清楚，不是绩效问题。整体业务方向调整，你负责的这条产品线要收缩。", ts("先说清楚，不是绩效问题"))])

        add("r-02", true,
            company: "沟通中出现了「如果我自己不提离职」和「走公司流程」两种路径，说明公司在事实上倾向于让员工写成个人原因辞职。这与后面口头承诺的 N+1 存在口径差：如果最终签的是个人原因辞职，通常不产生经济补偿。",
            employee: "公司口头说给 N+1，但同一次沟通里又说可以自己提离职。两种走法对应完全不同的补偿结果，沟通结束时双方没有形成一致口径。",
            quotes: [("张明", "如果我自己不提离职呢，走的是什么流程？", ts("如果我自己不提离职")),
                     ("HR 王", "那就走公司流程，N加1，补偿标准和公司制度里写的一样。", ts("那就走公司流程"))],
            missing: ["转写里没有出现任何书面解除协议或签署环节"])

        add("r-03", true,
            company: "N+1 的口径被口头确认，但计算基数没有当场说清 —— 员工明确问了是否包含年终奖，公司回答「不能拍板」。这意味着补偿金额在本次沟通结束时仍未确定。",
            employee: "基数按解除前十二个月平均工资（含年终奖）计算，这是法定口径。对方拒绝当场确认，说明金额存在下行空间，补偿总额在本次沟通结束时仍未确定。",
            quotes: [("张明", "N加1的基数具体怎么算，是按过去十二个月的基本工资，还是包含年终奖？", ts("N加1的基数具体怎么算")),
                     ("HR 王", "这个计算口径我这边不能给你拍板，得让HRBP出一份书面的给你，里面会写清楚。", ts("这个计算口径我这边不能给你拍板"))],
            missing: ["补偿总额", "月工资基数的确切口径", "工作年限的起算日"])

        add("r-04", true,
            company: "沟通中未出现提前三十日书面通知，也未提及额外支付一个月工资。若最终按无过失性解除处理，通知期这一项在本次沟通中没有落实。",
            employee: "既有「一个月过渡期，在职」的安排，也有月底走人的说法，两者是否重叠不清。过渡期与通知期、代通知金之间的关系在本次沟通中未说明。",
            quotes: [("HR 王", "你走之后有一个月过渡期，这期间在职，社保公积金正常缴纳，公积金账户也能封存转移。", ts("你走之后有一个月过渡期"))],
            missing: ["解除通知是否书面送达", "过渡期与通知期的关系"])

        add("r-07", true,
            company: "整个沟通过程全部是口头，没有任何书面文件出现。公司承诺由 HRBP 出具书面材料，但截至沟通结束，书面通知尚未提供。",
            employee: "口头承诺不等于送达。本次沟通结束时书面材料尚未出具，证据上目前只有这次录音本身。",
            quotes: [("HR 王", "得让HRBP出一份书面的给你，里面会写清楚。", ts("这个计算口径我这边不能给你拍板"))],
            missing: ["书面解除通知的送达时间与方式"])

        add("r-09", false, company: "未触发", employee: "未触发")
        add("r-10", false, company: "未触发", employee: "未触发")
        add("r-11", true,
            company: "明确说明有过渡期且在职期间正常缴纳，社保这一项在本次沟通中是有交代的。但只覆盖到离职当月，之后的衔接方式仍是「再商量」。",
            employee: "社保是否断缴直接影响下一家的连续性。离职次月起的缴纳主体在本次沟通中仍是「再商量」，未形成结论。",
            quotes: [("HR 王", "你走之后有一个月过渡期，这期间在职，社保公积金正常缴纳，公积金账户也能封存转移。", ts("你走之后有一个月过渡期"))],
            missing: ["离职后社保由谁缴纳的具体安排"])

        add("r-12", true,
            company: "过渡期在职、离职证明正常开具，这两项是双方都认可的口径；竞业范围和补偿基数则只有一方提出、另一方未当场给出结论，属于沟通后仍未闭合的事项。",
            employee: "关键事实仍缺书面：补偿基数、竞业范围、书面通知三项都停留在口头。离职证明与交接清单的具体内容也未见于本次沟通。",
            quotes: [("HR 王", "离职证明会正常开具，和流程走完是一样的。", ts("离职证明会正常开具"))],
            missing: ["交接清单内容", "竞业限制的具体范围"])

        return Review(findings: findings,
                      evidence: [
                        // 证据项的 text 必须是**逐字原话** —— 生产管线会逐条核对，
                        // 核对不上的会被丢掉（标「未明确回应」的改判为「转写未提及」）。
                        // 演示数据必须遵守生产规则，否则就是在教用户看「假的样子」。
                        EvidenceItem(text: "先说清楚，不是绩效问题。整体业务方向调整，你负责的这条产品线要收缩。",
                                     kind: .mutual, speakers: ["HR 王", "张明"], timestamp: ts("先说清楚，不是绩效问题")),
                        EvidenceItem(text: "那就走公司流程，N加1，补偿标准和公司制度里写的一样。",
                                     kind: .mutual, speakers: ["HR 王", "张明"], timestamp: ts("那就走公司流程")),
                        EvidenceItem(text: "N加1的基数具体怎么算，是按过去十二个月的基本工资，还是包含年终奖？",
                                     kind: .unanswered, speakers: ["张明"], timestamp: ts("N加1的基数具体怎么算")),
                        EvidenceItem(text: "这个计算口径我这边不能给你拍板，得让HRBP出一份书面的给你，里面会写清楚。",
                                     kind: .unilateral, speakers: ["HR 王"], timestamp: ts("这个计算口径我这边不能给你拍板")),
                        EvidenceItem(text: "竞业协议要不要签，得看你的岗位和业务范围，这个也要HRBP单独跟你谈。",
                                     kind: .unilateral, speakers: ["HR 王"], timestamp: ts("竞业协议要不要签")),
                        // 这一条在转写里**压根没出现**（工会程序全场没提）
                        // —— 生产管线会把这类标成「未明确回应」的条目改判成这一类
                        EvidenceItem(text: "工会通知程序",
                                     kind: .notRaised, speakers: [], timestamp: nil)
                      ],
                      rulePackID: "layoff")
    }

    /// 在转写片段里找到某段话的开始时间（秒）。
    ///
    /// 字级转写是一堆单字片段，needle 往往跨多个片段，
    /// 所以先把片段文本顺次拼起来，找到 needle 落在哪个片段上。
    static func timestamp(of needle: String, in segs: [Segment]) -> Double? {
        var acc = ""
        var hitIndex = -1
        for (i, seg) in segs.enumerated() {
            acc += seg.text
            if acc.contains(needle) { hitIndex = i; break }
        }
        guard hitIndex >= 0 else { return nil }
        // 从命中处往前找 needle 的起始字符落在哪个片段
        var prefix = ""
        for seg in segs[0...hitIndex] {
            let combined = prefix + seg.text
            if combined.count >= needle.count {
                let start = combined.index(combined.startIndex, offsetBy: combined.count - needle.count)
                if combined[start...].hasPrefix(needle) { return seg.start }
            }
            prefix = combined
        }
        return segs[hitIndex].start
    }

    /// 普通评审会 —— 句级时间戳，三人。
    static func reviewMeeting() -> Meeting {
        let script: [(String, String)] = [
            ("S1", "开始吧，今天主要过一下 V2.4 的功能范围。"),
            ("S2", "先说结论，批量导出和多语言这两项我建议往后放一放。"),
            ("S3", "多语言为什么放？海外那边邮件里已经问过三次了。"),
            ("S2", "不是不想做，是本地化文案的审核流程我们还没跑通，现在发出去大概率要返工。"),
            ("S1", "那批量导出呢？上个季度的客户调研里，它是需求排第一的。"),
            ("S3", "批量导出的底层逻辑和单条导出不是一套，要重写，还要加任务队列。"),
            ("S1", "重写大概要多久？"),
            ("S3", "按现在的人力，两周左右。"),
            ("S2", "那发版节奏是不是要往后推一周？"),
            ("S1", "先砍这两个，发版日期不变。导出格式自定义这个保留。"),
            ("S3", "行，那我这周把技术方案写出来，下周一评审。")
        ]

        var m = Meeting(title: "V2.4 版本评审",
                        fileName: "20261114_V2.4评审.wav",
                        status: .done,
                        stage: "已完成",
                        progress: 1,
                        duration: 0,
                        speakerNames: ["S1": "产品经理", "S2": "技术负责人", "S3": "设计师"],
                        timestampLevel: "sentence",
                        scene: Config.Scene.meeting.rawValue)
        m.createdAt = daysAgo(3, hour: 15, minute: 0)

        let segs = sentenceSegments(script)
        m.segments = segs
        m.duration = segs.last?.end ?? 0
        m.subtitle = SubtitleRenderer.srt(from: segs)
        m.summary = Summary(
            summary: "V2.4 范围评审决定砍掉批量导出和多语言两项，发版日期不变，保留导出格式自定义。批量导出底层逻辑需重写并加任务队列，预计两周。",
            points: [
                DiscussionPoint(speaker: "技术负责人", timestamp: "约 00:20",
                                text: "批量导出的底层逻辑和单条导出不是一套，要重写，还要加任务队列"),
                DiscussionPoint(speaker: "产品经理", timestamp: "约 00:35",
                                text: "先砍这两个，发版日期不变。导出格式自定义这个保留")
            ],
            decisions: [
                "V2.4 不做批量导出与多语言，发版日期不变",
                "保留导出格式自定义"
            ],
            todos: [
                Todo(task: "输出批量导出的技术方案", owner: "技术负责人", due: "下周一评审"),
                Todo(task: "同步海外客户多语言需求的答复口径", owner: "产品经理", due: "本周内")
            ])
        return m
    }

    /// 转写完成但纪要没生成（断网）—— 验证「重试生成纪要」路径。
    static func interviewMeeting() -> Meeting {
        let script: [(String, String)] = [
            ("S1", "我们在华东区，主要是做线下门店的，现在想把转写接进来。"),
            ("S2", "你们门店有多少个？"),
            ("S1", "大概三十多个，主要问题是店长要自己整理会议纪要，经常拖延。"),
            ("S2", "一次店长会议大概多长？"),
            ("S1", "半小时到一小时不等，取决于讨论的深度。"),
            ("S2", "那你们希望纪要出来以后是什么形式？"),
            ("S1", "最好是能直接发到企业微信群里的，店长最烦再手工排版。")
        ]

        var m = Meeting(title: "客户访谈 - 华东连锁零售",
                        fileName: "20261113_华东客户访谈.wav",
                        status: .needRetry,
                        stage: "待生成纪要",
                        progress: 0.75,
                        duration: 0,
                        speakerNames: ["S1": "客户 王总", "S2": "售前 李"],
                        timestampLevel: "sentence",
                        scene: Config.Scene.interview.rawValue)
        m.createdAt = daysAgo(4, hour: 11, minute: 0)

        let segs = sentenceSegments(script)
        m.segments = segs
        m.duration = segs.last?.end ?? 0
        m.subtitle = SubtitleRenderer.srt(from: segs)
        return m
    }

    /// 转写失败 —— 验证失败态和错误提示。
    static func failedMeeting() -> Meeting {
        var m = Meeting(title: "季度述职录音",
                        fileName: "20261112_季度述职.wav",
                        status: .failed,
                        stage: "失败",
                        progress: 0.3,
                        errorMessage: "MiniMax 账户余额不足，请充值后再试（1008）",
                        duration: 0,
                        timestampLevel: "sentence")
        m.createdAt = daysAgo(5, hour: 9, minute: 30)
        return m
    }

    /// 排队中。
    ///
    /// 注意：持久化后再启动，`.queued` 会被 `loadPersisted` 转成「转写没完成」的失败态
    /// —— 因为排队中的任务在 App 重启后确实没人接手了，把它标成「纪要未生成」是错的
    /// （它压根没有转写内容）。所以这里直接写成那个失败态，顺带演示新的恢复提示。
    static func queuedMeeting() -> Meeting {
        var m = Meeting(title: "新员工入职谈话",
                        fileName: "20261117_入职谈话.m4a",
                        status: .failed,
                        stage: "失败",
                        progress: 0,
                        errorMessage: "处理被中断，转写未完成",
                        duration: 0,
                        timestampLevel: "sentence")
        m.createdAt = daysAgo(1, hour: 14, minute: 0)
        m.sourcePath = "/Users/Apple_501/Desktop/录音识别总结/macapp/Tests/Fixtures/meeting_3spk.m4a"
        return m
    }

    // MARK: - 片段构造

    /// 字级：每个字一个片段（模拟 ASR 的 `timestamp_level=word`）。
    ///
    /// **切词规则要跟接口一致**：MiniMax 的 word 级是「中文按字、英文按词」。
    /// 如果把英文也逐字母拆开，聚合器会按「ASCII 字母接 ASCII 字母补空格」
    /// 的规则拼成 "H R B P"（HRBP 的字母之间全被塞进空格）。
    static func wordSegments(_ script: [(String, String)]) -> [Segment] {
        var segs: [Segment] = []
        var t = 0.0
        var id = 0
        var lastSpeaker = ""
        for (speaker, text) in script {
            if !lastSpeaker.isEmpty { t += 0.45 }   // 换人停顿
            lastSpeaker = speaker
            for token in tokenize(text) {
                // 英文词整体算一个片段，时间按长度摊
                let dur = token.count > 1 ? 0.3 * Double(token.count) : 0.3
                segs.append(Segment(id: id, start: t, end: t + dur, speaker: speaker, text: token))
                id += 1
                t += dur
            }
            t += 0.25
        }
        return segs
    }

    /// 中文逐字、英文和数字按连续串成词。
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var buffer = ""
        for ch in text {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                buffer.append(ch)
            } else {
                if !buffer.isEmpty { tokens.append(buffer); buffer = "" }
                tokens.append(String(ch))
            }
        }
        if !buffer.isEmpty { tokens.append(buffer) }
        return tokens
    }

    /// 句级：一句话一个片段。
    static func sentenceSegments(_ script: [(String, String)]) -> [Segment] {
        var segs: [Segment] = []
        var t = 0.0
        for (i, pair) in script.enumerated() {
            let dur = 3.0 + Double(pair.1.count) * 0.22
            segs.append(Segment(id: i, start: t, end: t + dur, speaker: pair.0, text: pair.1))
            t += dur + 0.4
        }
        return segs
    }

    static func daysAgo(_ days: Int, hour: Int, minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 11
        comps.day = 17 - days
        comps.hour = hour
        comps.minute = minute
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal.date(from: comps) ?? Date()
    }
}
