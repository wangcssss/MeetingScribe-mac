import MeetingCore
import SwiftUI
import AVFoundation

/// 录音面板：按钮 + 电平表 + 计时。
struct RecorderSheet: View {
    @ObservedObject var recorder: RecorderService
    let onFinish: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        VStack(spacing: 18) {
            Text("录音")
                .font(.headline)

            ZStack {
                Circle()
                    .fill(recorder.isRecording ? Color.red.opacity(0.15) : Color.secondary.opacity(0.12))
                    .frame(width: 96, height: 96)
                Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(recorder.isRecording ? Color.red : Color.accentColor)
            }
            .contentShape(Circle())
            .onTapGesture {
                if recorder.isRecording { finish() } else { start() }
            }

            // 电平表：轨道用弱填充、柱体用主色（accent），比整根变红更安静；
            // 最短保留一点圆头，静音时是个「活着」的刻度而不是消失。
            VStack(spacing: 7) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.subtleFill)
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(8, geo.size.width * CGFloat(recorder.level)))
                    }
                }
                .frame(height: 8)
                .animation(.easeOut(duration: 0.1), value: recorder.level)

                HStack(spacing: 8) {
                    Text(recorder.isRecording ? "正在录音…" : "点击开始录音")
                        .font(Theme.meta)
                        .foregroundStyle(.secondary)
                    Spacer()
                    // 计时大一号 + 等宽数字：跳动时宽度不抖，远距离也能读
                    Text(recorder.formattedElapsed)
                        .font(.system(size: 15, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(recorder.isRecording ? Color.primary : Color.secondary)
                }
            }

            Text("录音为 16kHz 单声道 WAV（无损，保证说话人分离准确），停止后自动上传转写并生成纪要。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let error = recorder.errorMessage {
                // 权限被拒是「待处理的状态」而不是失败红字，用空态样式交代下一步去哪设置；
                // 其它错误（如设备占用）仍保持轻量一行提示，不抢按钮区。
                if error.contains("权限") {
                    EmptyStateView(systemImage: "mic.slash",
                                   title: "无法使用麦克风",
                                   message: error)
                        .padding(.vertical, 4)
                } else {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.secondary)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Button(recorder.isRecording ? "停止并处理" : "开始录音") {
                    if recorder.isRecording { finish() } else { start() }
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("recorder.toggle")

                Button("取消") {
                    requestCancel()
                }
                .accessibilityIdentifier("recorder.cancel")
            }
        }
        .padding(24)
        .frame(width: 440)
        // 录音中不允许点窗外 / 按 Esc 直接关掉 —— 关掉会走到 onDisappear 删文件。
        // 要退出必须走「取消」的二次确认。
        .interactiveDismissDisabled(recorder.isRecording)
        .confirmationDialog(
            "放弃这段录音？",
            isPresented: $confirmDiscard,
            titleVisibility: .visible
        ) {
            Button("放弃录音", role: .destructive) {
                recorder.cancel()
                dismiss()
            }
            Button("继续录音", role: .cancel) {}
        } message: {
            Text("已经录制 \(recorder.formattedElapsed)。放弃后音频文件会被删除，无法恢复。")
        }
        .onDisappear {
            // 兜底：如果录音还没停就被关掉（例如窗口被系统强制关闭），
            // 不要把文件删了 —— 停止并交给导入流程，至少录音还在。
            if recorder.isRecording, let (url, _) = recorder.stop() {
                onFinish(url)
            }
        }
    }

    /// 取消：录音中先确认，避免误触 Esc / 关闭把整段录音删掉。
    private func requestCancel() {
        if recorder.isRecording {
            confirmDiscard = true
        } else {
            recorder.cancel()
            dismiss()
        }
    }

    private func start() {
        // 先申请麦克风权限：未授权时 AVAudioRecorder 会直接失败，
        // 用户看不到系统弹窗就不知道发生了什么。
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginRecording()
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                if granted {
                    beginRecording()
                } else {
                    recorder.errorMessage = "没有麦克风权限。请到「系统设置 → 隐私与安全性 → 麦克风」里允许 MeetingScribe。"
                }
            }
        case .denied, .restricted:
            recorder.errorMessage = "没有麦克风权限。请到「系统设置 → 隐私与安全性 → 麦克风」里允许 MeetingScribe。"
        @unknown default:
            recorder.errorMessage = "无法确定麦克风权限状态。"
        }
    }

    private func beginRecording() {
        do {
            _ = try recorder.start()
        } catch {
            recorder.errorMessage = "无法开始录音：\(error.localizedDescription)"
        }
    }

    private func finish() {
        guard let (url, _) = recorder.stop() else { return }
        onFinish(url)
        dismiss()
    }
}
