import Foundation

/// 串行任务队列：保证同一时刻只有一个任务在执行。
///
/// **为什么需要**：MiniMax ASR 的并发上限是 2。批量导入 5 个文件时，
/// 如果每个文件各自起一个 Task，就会变成 5 个并发请求打过去 ——
/// 轻则被限流，重则整批任务失败。
///
/// 任务在入队时排好队，逐个执行；新任务进来时如果队列正在消费，
/// 就排在队尾，不会插队也不会并发。
public final class SerialTaskQueue {

    /// 队列里等待的任务。
    public typealias Work = () async -> Void

    private let lock = DispatchQueue(label: "com.local.meetingscribe.serial-queue")
    private var pending: [Work] = []
    private var isDraining = false

    public init() {}

    /// 还在排队、没开始执行的任务数（不含正在执行的那个）。
    public var pendingCount: Int {
        lock.sync { pending.count }
    }

    /// 把任务放进队列。
    public func enqueue(_ work: @escaping Work) {
        // 入队 + 判断要不要启动消费循环，必须在同一个临界区里。
        // 分成两步会有竞态：「刚判空就来了新任务」→ 新任务永远排不上队。
        let startNow = lock.sync { () -> Bool in
            pending.append(work)
            if isDraining { return false }
            isDraining = true
            return true
        }
        if startNow {
            Task { [weak self] in
                await self?.drain()
            }
        }
    }

    /// 依次执行队列里的任务。
    private func drain() async {
        while let work = next() {
            await work()
        }
    }

    /// 取下一个任务；队列空时在同一个临界区里把 `isDraining` 复位，
    /// 这样新任务到来时能正确地重新启动消费循环。
    private func next() -> Work? {
        lock.sync {
            if pending.isEmpty {
                isDraining = false
                return nil
            }
            return pending.removeFirst()
        }
    }
}
