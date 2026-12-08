import Foundation
import AVFoundation

// MeetingCore 源文件随编译一并引入（单模块模式）
// 调用方式：PipelineTest <音频路径> <key>

@main
struct PipelineTest {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("用法: PipelineTest <音频路径> <APIKEY>")
            exit(2)
        }
        let path = args[1]
        let key = args[2]
        let url = URL(fileURLWithPath: path)

        Config.defaultAPIKey = key

        print("== 1. 校验与时长 ==")
        do {
            try AudioPrep.validate(url: url)
            let duration = try await AudioPrep.duration(of: url)
            print(String(format: "   格式 OK，时长 %.1f 秒", duration))

            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("pipe_\(Int(Date().timeIntervalSince1970))", isDirectory: true)
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: workDir) }

            print("== 2. 切片 ==")
            let slices = try await AudioPrep.slice(source: url, workDir: workDir)
            print("   \(slices.count) 片:", slices.map { String(format: "%.0fs@%.0f", $0.duration, $0.offset) }.joined(separator: ", "))

            let client = MiniMaxClient(defaultKey: key)

            print("== 3. 转写 ==")
            var chunks: [[Segment]] = []
            var offsets: [Double] = []
            var mappings: [[String: String]?] = []
            for (i, slice) in slices.enumerated() {
                let data = try Data(contentsOf: slice.url)
                let resp = try await client.transcribe(audio: data,
                                                       filename: slice.url.lastPathComponent,
                                                       mimeType: AudioPrep.mimeType(for: slice.url))
                let segs = resp.segments ?? []
                print(String(format: "   片%d: %d 段, %d 人, %.1fs", i, segs.count, resp.n_speakers ?? 0, resp.duration))
                chunks.append(segs)
                offsets.append(slice.offset)
                if i == 0 {
                    mappings.append(nil)
                } else {
                    let baseline = SpeakerAligner.profiles(from: chunks[0])
                    let current = SpeakerAligner.profiles(from: segs)
                    let mapping = try await client.alignSpeakers(baseline: baseline, chunk: current)
                    print("      对齐:", mapping.map { "\($0.key)→\($0.value)" }.sorted().joined(separator: " "))
                    mappings.append(mapping)
                }
            }

            print("== 4. 合并 ==")
            let merged = SpeakerAligner.merge(chunks: chunks, offsets: offsets, mappings: mappings)
            let speakers = Array(Set(merged.map(\.speaker))).sorted()
            print("   合并后 \(merged.count) 段, 说话人: \(speakers.joined(separator: ","))")
            if let first = merged.first, let last = merged.last {
                print(String(format: "   时间轴 %.1f – %.1f 秒", first.start, last.end))
            }

            print("== 5. 纪要 ==")
            let transcript = MarkdownRenderer.transcriptText(merged)
            let summary = try await client.summarizeLong(transcript: transcript)
            print("   概要:", summary.summary.prefix(60))
            print("   要点 \(summary.points.count) 条 / 决议 \(summary.decisions.count) 条 / 待办 \(summary.todos.count) 条")

            print("== 6. 导出 ==")
            let md = MarkdownRenderer.document(title: "流水线测试",
                                               fileName: url.lastPathComponent,
                                               duration: merged.last?.end ?? 0,
                                               segments: merged,
                                               summary: summary)
            let out = URL(fileURLWithPath: "/tmp/pipeline_test.md")
            try md.write(to: out, atomically: true, encoding: .utf8)
            print("   Markdown 已写出: \(out.path) (\(md.count) 字符)")

            print("PIPELINE_OK")
        } catch {
            print("FAILED:", error)
            exit(1)
        }
    }
}
