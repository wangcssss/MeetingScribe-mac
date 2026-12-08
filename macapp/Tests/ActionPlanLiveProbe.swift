import Foundation
import MeetingCore

// 一次性验证脚本：真实模型对「四种句式 + 清单内出处」约束的遵守情况。
// 用法：swiftc 编译时挂 libMeetingCore，直接跑。

let pack = RulePackLibrary.layoff
let sampleReview = Review(findings: pack.rules.map { rule in
    Finding(ruleID: rule.id,
            triggered: rule.id == "r-03" || rule.id == "r-04" || rule.id == "r-05",
            companyView: rule.id == "r-03" ? "公司提出协商解除，希望员工本周内答复。"
                : (rule.id == "r-04" ? "公司计划月底解除，未提前三十日书面通知。" : "补偿基数口径公司称由 HRBP 书面确认。"),
            employeeView: rule.id == "r-03" ? "员工未当场签字，要求书面材料。"
                : (rule.id == "r-04" ? "员工指出通知时间不足一个月。" : "员工追问基数是否含年终奖，未有答复。"))
}, rulePackID: "layoff")

let client = MiniMaxClient(defaultKey: Config.defaultAPIKey)

Task {
    do {
        let plan = try await client.makeActionPlan(review: sampleReview, pack: pack)
        print("== 定性 ==")
        print(plan.characterization)
        print("依据: \(plan.characterizationRuleIDs.joined(separator: ","))")
        print("== 行动项 \(plan.items.count) 条 ==")
        for item in plan.items {
            print("[\(item.kind.displayName)] (\(item.ruleID)) \(item.text)")
        }
        print("isFallback=\(plan.isFallback) model=\(await client.lastUsedChatModel())")
    } catch {
        print("模型这一步失败：\(error)")
        let fb = ActionPlanBuilder.localFallback(review: sampleReview, pack: pack)
        print("兜底定性：\(fb.characterization)")
        for item in fb.items { print("[\(item.kind.displayName)] (\(item.ruleID)) \(item.text)") }
    }
    exit(0)
}

RunLoop.main.run()
