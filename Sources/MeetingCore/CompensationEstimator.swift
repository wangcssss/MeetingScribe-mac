import Foundation

/// 经济补偿估算器
///
/// （2026-12-17 从归档版本 `archive/pre-rewrite-20261217` 移植到新架构；
///   算法与法条依据一字未改，只换了文件位置与命名空间。） —— 「离职行动包」里的②算钱。
///
/// 为什么是纯本地算术：补偿数额的争议从来不在算法（法条把算法写死了），
/// 而在**口径输入**（基数取哪个月、年限怎么断）。所以这里零模型调用、
/// 零网络 —— 每个数字都能点开看它出自哪一条，这是本产品一贯的可辩护纪律。
///
/// 法条依据（2026-12-07 逐字核对自官方页面，出处同规则包）：
/// - N：《劳动合同法》第47条 —— 每满一年一个月；六个月以上不满一年按一年；
///   不满六个月半个月；月工资超当地社平三倍的，基数按三倍封顶**且年限最高十二年**。
/// - +1：第40条代通知金 —— 额外支付一个月工资（口径按解除前月工资，见 notes）。
/// - 2N：第87条赔偿金 —— 第47条标准的二倍（与继续履行互为救济，与 N 不并存）。
/// - 个税：财税〔2018〕164号 —— 不超过当地上年职工平均工资三倍的部分免征个税。
/// - 2008 年前工龄：第97条过渡条款（分段计算，提示咨询律师）。
public enum CompensationEstimator {

    public struct Input: Equatable {
        /// 入职日（用工之日起算，不是合同签订日）。
        public var hireYear: Int
        public var hireMonth: Int
        public var hireDay: Int
        /// 最后工作日（解除/终止之日）。
        public var lastYear: Int
        public var lastMonth: Int
        public var lastDay: Int
        /// 前十二个月平均应发工资（税前，含奖金津贴 —— 第47条第3款口径）。
        public var avgMonthlyWage: Double
        /// 当地上年职工月平均工资（社平）。nil = 未提供 → 不算三倍封顶和免税线。
        public var localSocialAvgMonthly: Double?

        public init(hireYear: Int, hireMonth: Int, hireDay: Int,
                    lastYear: Int, lastMonth: Int, lastDay: Int,
                    avgMonthlyWage: Double,
                    localSocialAvgMonthly: Double? = nil) {
            self.hireYear = hireYear
            self.hireMonth = hireMonth
            self.hireDay = hireDay
            self.lastYear = lastYear
            self.lastMonth = lastMonth
            self.lastDay = lastDay
            self.avgMonthlyWage = avgMonthlyWage
            self.localSocialAvgMonthly = localSocialAvgMonthly
        }
    }

    public struct Result: Equatable {
        /// 按整月计的在职时长（第47条的分档用它）。
        public var serviceMonths: Int
        /// 折算后的补偿月数 N（如 3.5、12）。
        public var nMonths: Double
        /// 封顶判断后实际使用的月工资基数。
        public var base: Double
        /// 是否触发了「三倍社平封顶基数」。
        public var capApplied: Bool
        /// 是否因三倍封顶触发了「十二年上限」。
        public var yearsCapped: Bool
        /// N（经济补偿）。
        public var n: Double
        /// N+1（经济补偿 + 一个月代通知金）。
        public var nPlus1: Double
        /// 2N（违法解除赔偿金）。
        public var twoN: Double
        /// 免税线（当地上年社平 × 12 × 3）。未提供社平为 nil。
        public var taxFreeLine: Double?
        /// 需要让用户知道的口径与限制，逐条对应法条。
        public var notes: [String]

        public init(serviceMonths: Int, nMonths: Double, base: Double,
                    capApplied: Bool, yearsCapped: Bool,
                    n: Double, nPlus1: Double, twoN: Double,
                    taxFreeLine: Double?, notes: [String]) {
            self.serviceMonths = serviceMonths
            self.nMonths = nMonths
            self.base = base
            self.capApplied = capApplied
            self.yearsCapped = yearsCapped
            self.n = n
            self.nPlus1 = nPlus1
            self.twoN = twoN
            self.taxFreeLine = taxFreeLine
            self.notes = notes
        }
    }

    /// 两个日期之间的**整月数**与**是否还有余日**。
    ///
    /// 第47条的分档只看「不满六个月 / 六个月以上」，
    /// 所以零头天数的唯一作用是：整月为零但有余日时，仍算「不满六个月 → 半个月」。
    static func monthsAndExtraDays(hire: Input, last: Input) -> (months: Int, extraDays: Bool)? {
        let start = (y: hire.hireYear, m: hire.hireMonth, d: hire.hireDay)
        let end = (y: last.lastYear, m: last.lastMonth, d: last.lastDay)
        var months = (end.y - start.y) * 12 + (end.m - start.m)
        if end.d < start.d { months -= 1 }
        guard months >= 0 else { return nil }
        // 余日：同月内直接相减；跨月借上一个月的天数
        var extra: Int
        if end.d >= start.d {
            extra = end.d - start.d
        } else {
            // end.m 的上一个月天数（1 月的前一月按 lastYear 的 12 月）
            let py = end.m == 1 ? end.y - 1 : end.y
            let pm = end.m == 1 ? 12 : end.m - 1
            extra = dayCount(year: py, month: pm) - start.d + end.d
        }
        return (months, extra > 0)
    }

    static func dayCount(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        default: return 30
        }
    }

    /// 估算。**输入非法返回 nil**（UI 层负责把非法输入挡在按钮之外，
    /// 而不是弹一串法条让用户对着空结果猜）。
    public static func estimate(_ input: Input) -> Result? {
        guard input.avgMonthlyWage > 0 else { return nil }
        guard let (months, extraDays) = monthsAndExtraDays(hire: input, last: input) else {
            return nil
        }

        // 第47条第1款三档：整年 → 1 个月/年；余量 ≥6 个月 → 按一年；<6 个月 → 半个月。
        // months == 0 也要给半个月 ——「不满六个月」不看是否满一个月，干了一天也是。
        let fullYears = months / 12
        let remainder = months % 12
        var nMonths = Double(fullYears)
        if remainder >= 6 {
            nMonths += 1
        } else if remainder > 0 || extraDays || months == 0 {
            nMonths += 0.5
        }

        var notes: [String] = []
        var base = input.avgMonthlyWage
        var capApplied = false
        var yearsCapped = false

        if let social = input.localSocialAvgMonthly, social > 0 {
            let capLine = social * 3
            if input.avgMonthlyWage > capLine {
                // 三倍封顶：基数封顶**并且**年限最多十二年（第47条第2款）。
                base = capLine
                capApplied = true
                if nMonths > 12 {
                    nMonths = 12
                    yearsCapped = true
                }
                notes.append("月工资高于当地社平三倍，按《劳动合同法》第47条第2款：基数封顶为社平三倍，且支付年限最高不超过十二年。")
            }
        } else {
            notes.append("未提供当地上年社平月工资：三倍封顶与个税免税线未纳入测算。查询当地人社局「全口径城镇单位就业人员平均工资」后补填可复算。")
        }

        let n = nMonths * base
        // 代通知金（第40条）按「额外支付一个月工资」，实务主流口径是解除前上月工资；
        // 原型用十二个月均值近似，差额通常极小，但要把口径写在明面上。
        let nPlus1 = n + input.avgMonthlyWage
        let twoN = 2 * n
        notes.append("N+1 中的一项按解除前十二个月平均工资近似（第40条口径为额外支付一个月工资，实务多以解除前上月正常工资为准）。")
        notes.append("2N 是违法解除赔偿金（第87条），与 N 不并存：主张赔偿金就不再重复主张经济补偿。")

        var taxFreeLine: Double?
        if let social = input.localSocialAvgMonthly, social > 0 {
            taxFreeLine = social * 12 * 3
            notes.append("一次性补偿收入不超过当地上年职工平均工资三倍的部分免征个税（财税〔2018〕164号），超出部分单独计税。")
        }

        // 第97条过渡条款：2008-01-01 法施行前的工龄按当时规定执行，
        // 不同解除情形（如协商解除）在旧规下可能不产生补偿 —— 老员工必须分段。
        let hireSerial = input.hireYear * 10000 + input.hireMonth * 100 + input.hireDay
        if hireSerial < 20080101 {
            notes.append("入职在 2008-01-01《劳动合同法》施行之前：经济补偿年限原则上自施行日起算，施行前的工龄按当时规定执行（第97条），建议分段咨询执业律师。")
        }

        return Result(serviceMonths: months, nMonths: nMonths, base: base,
                      capApplied: capApplied, yearsCapped: yearsCapped,
                      n: n, nPlus1: nPlus1, twoN: twoN,
                      taxFreeLine: taxFreeLine, notes: notes)
    }
}
