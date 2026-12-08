import AVFoundation
import Combine
import SwiftUI

/// 音频回放服务。
///
/// 为什么需要：这个 App 的核心动线是「复盘结论 → 点回原话」，
/// 但跳过去只能**读**到原话、听不到原声 —— 语气、停顿、迟疑这些
/// 恰恰是裁员/绩效沟通里最关键的信息。所有竞品（听悟 / 妙记 / Otter）
/// 都有「点句子跳到时间点」，这是本轮体验打磨里最大的一块缺口。
///
/// 用 `AVPlayer` 而不是 `AVAudioPlayer`：导入格式五花八门
/// （m4a / mp3 / ogg / opus），AVAudioPlayer 只认一部分，
/// AVPlayer 走系统解码，全部能播。
///
/// 不加 @MainActor：AppState 本体是非隔离类（换会议、删会议时都要碰它），
/// 隔离会把一串无辜的报错引到状态层。线程纪律靠约定保证 ——
/// 所有公开方法只在主线程（UI 事件 / 主队列回调）里调用，
/// 时间观察者的队列也显式挂在 .main。
final class PlaybackService: ObservableObject {

    /// 当前在播的会议。换会议 / 删除会议时必须先 stop，
    /// 否则进度条会指着上一场的时间。
    @Published private(set) var meetingID: UUID?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0

    private var player: AVPlayer?
    private var observer: Any?
    /// 音频文件被系统中断（如设备拔出）后不许假装还能播。
    private var failureObserver: Any?

    var available: Bool { player != nil }

    /// 载入并播放某场会议的音频。同一场重复调用 = 切换播放/暂停。
    func toggle(meetingID: UUID, url: URL) {
        if self.meetingID == meetingID, player != nil {
            isPlaying ? pause() : resume()
            return
        }
        load(url: url, meetingID: meetingID)
        resume()
    }

    func load(url: URL, meetingID: UUID) {
        stop()
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.actionAtItemEnd = .pause
        self.player = p
        self.meetingID = meetingID
        self.currentTime = 0
        // 时长要等 item 加载出来 —— 直接取是 0，先挂观察者。
        if let d = item.asset.duration.seconds as Double?, d.isFinite, d > 0 {
            duration = d
        } else {
            duration = 0
        }
        installObservers(for: item)
    }

    /// 时长可能在 load 后才解析出来，用 KVO 兜一次。
    private func installObservers(for item: AVPlayerItem) {
        failureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item, queue: .main) { [weak self] _ in
                self?.pause()
            }
    }

    func resume() {
        guard let player else { return }
        // 0.2 秒一跳：够跟手，又不至于让转写页每秒重建十次。
        if observer == nil {
            observer = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
                queue: .main) { [weak self] time in
                    guard let self else { return }
                    let t = CMTimeGetSeconds(time)
                    if t.isFinite { self.currentTime = t }
                    let d = CMTimeGetSeconds(self.player?.currentItem?.duration ?? .zero)
                    if d.isFinite, d > 0, d != self.duration { self.duration = d }
                }
        }
        player.play()
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    /// 跳到秒并继续播。转写行点击走这里。
    func seek(to seconds: Double, play: Bool = true) {
        guard let player else { return }
        let t = max(0, min(seconds, duration > 0 ? duration : seconds))
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600)) { _ in
            // seek 完成后的 currentTime 由周期观察者刷新，这里不抢。
        }
        currentTime = t
        if play { resume() }
    }

    /// 拖动进度条：先暂停跟手，松手再恢复。
    func scrub(to seconds: Double) {
        guard player != nil else { return }
        seek(to: seconds, play: isPlaying)
    }

    /// 停止并释放。换会议、删会议、关闭时调用。
    func stop() {
        removeObservers()
        player?.pause()
        player = nil
        meetingID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    private func removeObservers() {
        if let observer {
            player?.removeTimeObserver(observer)
            self.observer = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
    }
}
