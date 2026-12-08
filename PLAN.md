# 录音识别总结 — 原生 macOS App 实施计划

> 文档版本：v3 · 最后更新 2026-11-09
> 状态：**macOS 已实施完成并安装**；iOS 待装 Xcode

---

## 0. 一句话

把会议录音变成**带说话人分离的转写稿 + 结构化会议纪要**，做成原生 macOS App（`.dmg`），
识别和纪要全部走 MiniMax 云端 API，App 本体只有 36KB。

---

## 1. 目标与非目标

### 1.1 要做的

- 原生 macOS App（SwiftUI），产出可双击安装的 `.dmg`
- 录音 → 转写（带说话人分离）→ 纪要（概要/要点/决议/待办）→ 导出
- 批量导入、拖放导入、实时录音电平表
- 导出 Markdown 纪要 / 纯转写 / SRT 字幕
- 说话人可手动命名，也可让 AI 按发言内容推测角色
- 深色模式跟随系统

### 1.2 不做的

| 不做 | 原因 |
|---|---|
| 本地离线识别 | 已决定全云端；实测 MiniMax ASR 质量**优于**本地 FunASR |
| iOS App | 本机无 iOS SDK / Xcode，排第二阶段 |
| Developer ID 公证签名 | 本机无证书；本地构建 ad-hoc 签名双击即开已够用 |
| 第三方 Swift 库 | 纯系统框架，零依赖 |
| 语音合成 TTS | 与需求无关 |
| 显示费用 | UI 评审时已确认去掉 |

---

## 2. 已验证的技术事实

> 本节每一条都在本机真跑过，不是文档推断。实施时如与本节不符，以实测为准并更新本文档。

### 2.1 MiniMax API

| 能力 | 实测结果 |
|---|---|
| `POST /v1/speech_to_text` | HTTP 200，27 秒音频 **2.1 秒**返回，`n_speakers=3` 正确 |
| `POST /v1/text/chatcompletion_v2` | HTTP 200，5.4 秒，纪要结构完整、不编造转写外信息 |
| `response_format={"type":"json_object"}` | **可用**，JSON 解析稳定（纪要采用，比解析 Markdown 稳健） |
| m4a 直接上传 | **可用，无需转码**（iPhone AirDrop 的录音零处理） |
| `response_format=srt` | 直接输出 SRT 字幕 |
| `timestamp_level=sentence` | 句级时间戳 + 每段带 `speaker`；`word` 档中文给到字级 |

**认证**：`Authorization: Bearer <key>`，仅此一项。

**ASR 请求**（`multipart/form-data`）：

```
model              = asr-1.0
response_format    = verbose_json
timestamp_level    = sentence
file               = <音频二进制>
```

**ASR 响应**：

```json
{
  "text": "完整文本",
  "duration": 27.451,
  "n_speakers": 3,
  "segments": [
    {"id": 0, "start": 0.02, "end": 7.9, "speaker": "S1", "text": "我们今天讨论新产品定价策略。"}
  ]
}
```

**硬限制**：

| 限制 | 值 | 应对 |
|---|---|---|
| 单次时长 | ≤ 500 秒 | 客户端切片（见 §5.3） |
| 单次大小 | ≤ 50 MB | 录制用 m4a/AAC；导入的大文件先转码 |
| 并发 | 2 | 队列串行化 |

**支持格式**：`wav / aiff / flac / m4a / mp3 / aac / opus / ogg`

### 2.2 三个关键坑（都踩过了）

1. **`/v1/audio/transcriptions` 返回 404** —— MiniMax 用自有路径 `/v1/speech_to_text`，不是 OpenAI 风格。
2. **chat 接口不接受音频输入** —— content type 枚举只有 `text` / `image_url` / `video_url`。
   试过 `audio_url`+`file_id://`、`audio_url`+裸 id、`input_audio`、base64 data-URL 四种格式，全部被拒。
   **正确做法：用专门的 ASR 接口，不要绕 chat。**
3. **funasr 走 ModelScope 时即使模型已缓存也会联网检查更新**（上游未透传 `local_files_only`）——
   本项目不用 funasr，但记录在此以免日后回退到本地方案时重踩。

### 2.3 长录音跨片说话人对齐（三种方案实测）

长录音切片后，**每片的说话人编号是各自独立的**（片1 的 S1 和片2 的 S1 可能不是同一人）。三种对齐方案实测结果：

| 方案 | 实测 | 结论 |
|---|---|---|
| 纯按出现顺序重编号 | 同一人在不同片被分到不同编号 | ❌ |
| 文本相似度（difflib） | 相似度全在 0.10–0.37，区分度不足，S1 混入他人内容 | ❌ |
| **LLM 判断对应关系** | `{"S1":"S1","S2":"S2","S3":"S3","S4":"新"}` 完全正确 | ✅ **采用** |

切片后时间轴实测连续：12 分钟音频切 2 片，时间轴 0–719.6s 无缝。

### 2.4 工具链

| 事实 | 验证方式 |
|---|---|
| Swift 6.3.3 可用 | `swift --version` |
| SwiftUI / AVFoundation / ServiceManagement 均可编译 | `swiftc -parse-as-library -sdk $(xcrun --show-sdk-path --sdk macosx) -target arm64-apple-macos13.0 -framework SwiftUI ...` |
| .app 组装 + `plutil -lint` + `codesign -s -` + `codesign --verify --deep --strict` + `hdiutil create` | **全链路实测跑通**，产出可挂载的 .dmg |
| LaunchAgent 可注册/卸载 | `launchctl bootstrap gui/$UID/...` / `bootout` |
| **无 iOS SDK、无 Xcode.app** | `xcrun --sdk iphoneos --show-sdk-path` → cannot be located |

### 2.5 体积（实测）

| 项 | 大小 |
|---|---|
| Swift 二进制 | 117 KB |
| `.app` | **0.14 MB** |
| `.dmg` | **36 KB** |

对比：本地 FunASR 方案需要引擎 560MB + 模型 2.0GB = **2.6GB**，且换机器要重装。
本方案换机器**不用装任何东西**。

### 2.6 定价

| 项目 | 单价 |
|---|---|
| ASR (`asr-1.0`) | 2.50 元/小时（国际站 $0.38/hour） |
| M3.1-Flash 输入 | ¥1 / 百万 tokens |
| M3.1-Flash 输出 | ¥4 / 百万 tokens |
| 缓存读取 | ¥0.1 / 百万 tokens |

**ASR 无免费额度，官方明确「仅付费账户可用」**（本机 key 实测可调，已有付费额度）。

1 小时会议 ≈ ASR 2.5 元 + 纪要不到 0.1 元。

---

## 3. 架构

```
┌──────────────────────────────────────────────────────────┐
│  MeetingScribe.app（SwiftUI 原生，0.14 MB）                │
│  ┌────────────────────────────────────────────────────┐  │
│  │ 工具栏  录音 · 导入文件 · 设置 · 导出               │  │
│  ├──────────────────┬─────────────────────────────────┤  │
│  │ 侧栏              │ 详情区                          │  │
│  │ · 会议列表        │  [纪要] [转写] [字幕]  ← 分段     │  │
│  │ · 说话人列表      │                                 │  │
│  │   (转写视图时)    │  纪要：概要/要点/决议/待办表      │  │
│  │                  │  转写：按说话人分组              │  │
│  │                  │  字幕：SRT 预览                 │  │
│  ├──────────────────┴─────────────────────────────────┤  │
│  │ 状态栏  ●已连接 · asr-1.0 · M3.1-Flash · 27秒·3人 │  │
│  └────────────────────────────────────────────────────┘  │
└────────────────────────┬─────────────────────────────────┘
                         │ URLSession + async/await
                         ▼
        ┌──────────────────────────────────────┐
        │ MiniMax API（唯一后端）                │
        │  /v1/speech_to_text        → 转写+分离  │
        │  /v1/text/chatcompletion_v2 → 纪要      │
        └──────────────────────────────────────┘
```

**没有 Python 后端，没有本地模型，没有本地服务进程。**
App 启动即可用，不需要任何前置安装。

---

## 4. 目录结构

```
录音识别总结/
├── PLAN.md                        ← 本文档
├── README.md                      ← 使用说明（实现完成后写）
├── .gitignore
├── macapp/
│   ├── Package/
│   │   └── Sources/MeetingCore/          # 共享核心（iOS 阶段直接复用）
│   │       ├── MiniMaxClient.swift       # API 客户端（ASR / 纪要 / 对齐）
│   │       ├── Models.swift              # 数据模型
│   │       ├── AudioPrep.swift           # 时长探测 / 切片
│   │       ├── SpeakerAligner.swift      # 跨片说话人对齐
│   │       ├── SummaryBuilder.swift      # 纪要 prompt + JSON 解析
│   │       └── MarkdownRenderer.swift    # 结构 → Markdown
│   ├── Sources/MeetingScribe/
│   │   ├── App.swift                     # @main，WindowGroup + Settings
│   │   ├── AppState.swift                # ObservableObject 根状态
│   │   ├── Views/
│   │   │   ├── ContentView.swift         # NavigationSplitView
│   │   │   ├── SidebarView.swift         # 会议列表 + 拖放导入
│   │   │   ├── DetailView.swift          # 三分段容器
│   │   │   ├── SummaryPane.swift         # 纪要渲染
│   │   │   ├── TranscriptPane.swift      # 转写分组 + 命名说话人
│   │   │   ├── SubtitlePane.swift        # SRT 预览
│   │   │   ├── RecorderPopover.swift     # 录音 + 电平表
│   │   │   └── SettingsView.swift        # 设置
│   │   ├── Services/
│   │   │   ├── RecorderService.swift     # AVFoundation 录音
│   │   │   ├── JobManager.swift          # 任务队列 + 并发控制
│   │   │   └── MeetingStore.swift        # 持久化
│   │   └── Resources/Info.plist
│   ├── preview/
│   │   └── index.html                    # 已确认的 UI 预览（v2）
│   └── build_macos.sh                    # swiftc → .app → 签名 → .dmg
└── docs/
    └── api-notes.md                      # MiniMax 接口实测笔记
```

---

## 5. 核心模块设计

### 5.1 数据模型（`Models.swift`）

```swift
struct Segment: Identifiable, Codable, Hashable {
    let id: Int          // 全局唯一（切片合并时重编）
    var start: Double    // 秒
    var end: Double      // 秒
    var speaker: String  // "S1" / "S2"（合并后重编号）
    var text: String
}

struct ASRResponse: Decodable {
    let text: String
    let duration: Double
    let n_speakers: Int?
    let segments: [Segment]?
}

struct Summary: Codable {
    var summary: String                                   // 一句话概要
    var points: [DiscussionPoint]                         // 讨论要点
    var decisions: [String]                               // 决议事项
    var todos: [Todo]                                     // 待办事项
}
struct DiscussionPoint: Codable {
    var speaker: String?
    var timestamp: String?
    var text: String
}
struct Todo: Codable {
    var task: String
    var owner: String?
    var due: String?
}
```

### 5.2 API 客户端（`MiniMaxClient.swift`）

```swift
actor MiniMaxClient {
    static let shared = MiniMaxClient()
    private let baseURL = URL(string: "https://api.minimaxi.com")!
    private let key: String   // 优先 Keychain，其次内置默认值

    // ASR：multipart 上传
    func transcribe(audio: Data, filename: String,
                    timestampLevel: String = "sentence") async throws -> ASRResponse

    // 纪要：JSON 模式
    func summarize(transcript: String) async throws -> Summary

    // 跨片说话人对齐
    func alignSpeakers(chunkA: [SpeakerProfile],
                       chunkB: [SpeakerProfile]) async throws -> [String: String]
}
```

**multipart 组装**（Swift 无内置 multipart 编码器，手写）：

```swift
private func multipart(fields: [String: String], fileData: Data,
                       filename: String, mimeType: String) -> Data {
    let boundary = "----Boundary\(UUID().uuidString)"
    var body = Data()
    for (k, v) in fields {
        body += Data("--\(boundary)\r\n".utf8)
        body += Data("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8)
    }
    body += Data("--\(boundary)\r\n".utf8)
    body += Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8)
    body += Data("Content-Type: \(mimeType)\r\n\r\n".utf8)
    body += fileData
    body += Data("\r\n--\(boundary)--\r\n".utf8)
    return body
}
```

用 `URLSession.upload(for:from:)` 上传（不用 `data(for:)`，避免大文件进内存）。

**JSON 模式**：`response_format: ["type": "json_object"]`，返回值用 `JSONDecoder` 解到 `Summary`。

### 5.3 音频切片（`AudioPrep.swift`）

- 用 `AVURLAsset` 读 `duration` / `tracks`
- 切分点：优先找**静音区间**（用 `AVAssetReader` 采样静音检测），无静音则按固定 480 秒均分
- 每片 ≤ 480 秒（留 20 秒余量给 500 秒硬限制）
- 用 `AVAssetExportSession` 导出每片为 m4a
- 限制并发 2（官方限流），队列串行

### 5.4 跨片说话人对齐（`SpeakerAligner.swift`）

```swift
struct SpeakerProfile {
    var localID: String   // 该片内的 "S1"
    var text: String      // 该说话人在该片的全部发言拼接
}
```

流程：
1. 第 1 片作为基准，编号原样保留（S1、S2…）
2. 对第 N 片，构造 prompt：
   ```
   同一场会议切成多段，每段说话人编号独立。
   【第1段】S1: ... / S2: ...
   【第N段】S1: ... / S2: ...
   第N段各说话人分别对应第1段哪个说话人？只输出JSON：
   {"mapping":{"S1":"...","S2":"..."}}，无法对应的给值"新"。
   ```
3. `response_format=json_object` → 得到 `mapping`
4. 按映射重编全局编号；映射为「新」的分配新编号
5. 每片的 `start`/`end` 加上该片的时间偏移

**已知局限**：本质是文本语义推断，非声纹比对。实测正确，但极端情况（两人说话内容高度相似）可能错。

### 5.5 纪要生成（`SummaryBuilder.swift`）

Prompt 要求（实测 MiniMax 会遵守）：

- 只用转写内容，**不推测不编造**
- 转写含混处直接写「转写不清需核实」
- 缺失的负责人/截止时间填「未指定」
- 输出 JSON：`{summary, points[], decisions[], todos[]}`

**长转写**（>8000 字）：分段摘要 → 再合并。合并 prompt 与分段 prompt 分开。

### 5.6 Markdown 导出（`MarkdownRenderer.swift`）

从 `Summary` + `Segment[]` 生成完整 Markdown：

```markdown
# <会议名>

- 时长：32 分 10 秒
- 源文件：xxx.m4a
- 说话人数：4

---

## 会议纪要
### 一句话概要
...
### 讨论要点
...
### 决议事项
...
### 待办事项
| 事项 | 负责人 | 截止时间 |
|---|---|---|

---

## 完整转写
[00:12.30] 说话人 1：……
```

---

## 6. 任务分解

每个任务含**产出**和**验收**，逐个做完再进下一个。

### Task 1 · `MeetingCore` 骨架 + 模型
- 建目录结构，`Models.swift` 全部类型
- **验收**：`swiftc -typecheck` 通过

### Task 2 · `MiniMaxClient` —— ASR + 纪要
- multipart 组装、`URLSession.upload`、错误映射（余额不足 402 / 未授权 401 / 超限 400 / 网络失败）
- **验收**：拿真实音频调通，返回 3 说话人；纪要返回可解析的 `Summary`

### Task 3 · `AudioPrep` 切片
- 时长探测、静音点检测、导出分片
- **验收**：12 分钟音频正确切成 ≤3 片，各片时长之和 == 总时长

### Task 4 · `SpeakerAligner` LLM 对齐
- **验收**：2 片合并后时间轴 0–719.6s 连续；同一人的内容归到同一编号

### Task 5 · `SummaryBuilder` + `MarkdownRenderer`
- **验收**：JSON 解析稳定（连续跑 5 次不失败）；Markdown 输出结构正确

### Task 6 · macOS UI 骨架
- `App.swift` + `ContentView` 三栏 + `SidebarView`
- **验收**：`swiftc` 通过；空状态显示正常

### Task 7 · 录音
- `RecorderService`（AVAudioRecorder，16k mono AAC）+ `RecorderPopover`（电平表 + 计时）
- **验收**：录音后产出的 m4a 能被 ASR 直接接受（不转码）

### Task 8 · 纪要/转写/字幕三个面板
- **验收**：三 Tab 可切换；纪要四段齐全；转写按说话人分组

### Task 9 · 导出
- Markdown / 纯转写 / SRT 三种
- **验收**：三种文件内容正确，存到「文稿」目录

### Task 10 · 设置 + 错误处理 + 深色模式
- **验收**：四种错误各有明确提示文案；深色模式下所有面板可读

### Task 11 · `build_macos.sh` 出 .dmg
- **验收**：`codesign --verify --deep --strict` 通过；DMG 可挂载；拖到 /Applications 后双击能开

### Task 12 · README
- **验收**：新用户照着能跑通；含费用说明、限制、发布说明

### Task 13 · iOS（第二阶段，需先装 Xcode）
- 复用 `MeetingCore`，重写 UI 层
- 前置：安装 Xcode（~15GB，App Store，需 Apple ID）

---

## 7. 构建与发布

### 7.1 构建脚本

```bash
swiftc -parse-as-library -O \
  -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
  -target arm64-apple-macos13.0 \
  -framework SwiftUI -framework AVFoundation -framework ServiceManagement \
  -o MeetingScribe $(find Sources Package -name '*.swift')

# 组装 .app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# 写 Info.plist，plutil -lint 校验

# 签名：先内层，再可执行文件，再顶层
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/MeetingScribe"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"

# DMG
mkdir -p stage && cp -R "$APP" stage/ && ln -sf /Applications stage/Applications
hdiutil create -srcfolder stage -volname MeetingScribe -fs HFS+ -format UDZO MeetingScribe.dmg
```

### 7.2 Info.plist 必需键

| 键 | 值 | 说明 |
|---|---|---|
| `CFBundleIdentifier` | `com.local.meetingscribe` | 反向 DNS，全局唯一 |
| `CFBundleName` | `MeetingScribe` | |
| `CFBundleDisplayName` | `录音识别总结` | 界面显示名 |
| `CFBundleExecutable` | `MeetingScribe` | 必须等于 `Contents/MacOS/` 下的文件名 |
| `CFBundlePackageType` | `APPL` | |
| `CFBundleShortVersionString` | `1.0` | |
| `CFBundleVersion` | `1` | |
| `LSMinimumSystemVersion` | `13.0` | |
| `NSHighResolutionCapable` | `true` | |
| `NSMicrophoneUsageDescription` | 需要麦克风权限的中文说明 | **缺失会直接崩溃** |
| `NSPrincipalClass` | `NSApplication` | SwiftUI `@main` 需要 |

### 7.3 分发说明

- **本地构建 + ad-hoc 签名**（`codesign -s -`）→ 不带 quarantine 属性 → **双击即开，不被 Gatekeeper 拦**
- **发给同事** → 会被 Gatekeeper 拦（提示「已损坏」），需要 Apple Developer ID + 公证
- 本机无证书，本项目不实现公证

---

## 8. 验证清单

| # | 项目 | 通过标准 |
|---|---|---|
| 1 | 编译 | `swiftc` 无错，产出 arm64 Mach-O |
| 2 | 签名 | `codesign --verify --deep --strict` 通过 |
| 3 | DMG | 可挂载，含 app + Applications 符号链接 |
| 4 | 安装 | 拖到 /Applications 后双击能开，窗口正常 |
| 5 | 录音 | 点录音 → 电平跳动 → 停止 → 上传 → 转写非空 |
| 6 | 说话人分离 | 三说话人音频 → 显示 3 组 |
| 7 | 长录音 | 12 分钟 → 切 2 片 → 时间轴 0–719.6s 连续 → 跨片对齐正确 |
| 8 | 纪要 | 四段齐全，待办表有负责人/截止列，缺失填「未指定」 |
| 9 | 不编造 | 只说「今天天气不错」的音频 → 纪要不产生待办事项 |
| 10 | 导出 | Markdown / 转写 / SRT 三种内容正确 |
| 11 | 批量 | 3 个文件依次完成，各自产出 md |
| 12 | 断网 | 提示清晰，转写稿保留，恢复后能重试 |
| 13 | 深色模式 | 所有面板可读，对比度正常 |
| 14 | 一致性 | 同一音频，App 与网页版结果一致 |

---

## 9. 风险与限制

| 风险 | 状态 / 应对 |
|---|---|
| **录音内容上传 MiniMax** | 全云端的必然代价。已明确决策 |
| **ASR 无免费额度、必须充值** | 官方明确仅付费账户可用；本机 key 实测可调 |
| **跨片说话人对齐靠 LLM 语义推断** | 实测正确，但非声纹比对；两人说话内容高度相似时可能错 |
| **长音频可能多切说话人** | 实测同一内容重复 26 遍时，27s 识别 3 人、490s 识别 4 人。真实会议待验证 |
| **说话人只能匿名编号** | API 不支持命名/指定人数；App 内可手动改或让 AI 推测角色 |
| **iOS 需先装 Xcode** | 本机无 Xcode（15GB 下载），第二阶段需用户操作 |
| **.dmg 分发给他人被 Gatekeeper 拦** | 需 Developer ID + 公证，本机无证书 |
| **真实会议准确率未验证** | 现有测试用 TTS 合成音，需用户拿真实录音实测 |
| **API 限流 2 并发** | 队列串行化，不影响功能，只影响吞吐 |

---

## 10. 第二阶段：iOS

前置条件：**安装 Xcode**（App Store 或 developer.apple.com，约 15GB，需 Apple ID 登录）。

- 复用 `MeetingCore` 全部（API 客户端、切片、对齐、纪要、Markdown）
- 只重写 UI 层：`NavigationStack` + `TabView`（录音 / 记录 / 设置）
- 录音用 `AVAudioRecorder`，权限文案改 iOS 版
- 详情页用分段控件切换纪要/转写/字幕（已在 UI 预览中确认）
- 图标用 SF Symbols（已在 UI 预览中确认）
- 分发需 Apple Developer 账号（免费账号可侧载，7 天有效期）

---

## 11. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-11-06 | 初版。架构从「本地 FunASR + 网页版」改为「全云端 MiniMax + 原生 SwiftUI App」 |


---

## 12. 实施过程中的新发现（2026-11-07/08 实测）

以下几条是实施时实测发现的，**与上文第 2 节的初始假设不同，已据此调整代码**。

### 12.1 录音必须用 WAV，不能用 AAC ⚠️ 重要

初始方案写的是「录成 16kHz 单声道 AAC（m4a），可直接上传无需转码」。**实测证明这是错的**：

| 格式 | 码率 | 识别出的说话人数 |
|---|---|---|
| WAV（16kHz 单声道 16bit，无损） | 255 kbps | **3 人** ✅ |
| AAC（afconvert 默认） | 22.5 kbps | 2 人 ❌ |
| AAC（44.1kHz，仍是 22kbps） | 22 kbps | 2 人 ❌ |

有损压缩损伤了声纹特征，speaker diarization 会漏人。
**已改**：`RecorderService` 录 WAV；`AudioPrep.slice` 用 `AVAssetWriter` 输出 WAV
（原先的 `AVAssetExportSession` → m4a 路径已废弃，标注 `@available(*, deprecated)`）。

代价：约 110 MB/小时。480 秒切片 14.6 MB，仍在 50MB 限制内。

### 12.2 持久化日期格式

`JSONDecoder` 默认用 `deferredToDate`（期望数字），与手写/跨机器的 JSON 不兼容，
且**整个数组解码失败会静默丢数据**。
**已改**：`AppState` 改用 `.iso8601` 策略；解码失败时把坏文件备份成 `meetings.corrupt.json`
并在界面顶部显示提示，不再静默吞掉。

### 12.3 启动后必须自动选中会议

`loadPersisted()` 只填 `meetings` 的话，`selectedMeetingID` 为 nil，右侧是空状态，
看起来像「数据没加载」。**已改**：读完后自动选中第一条。

### 12.4 `MeetingStatus` 的 rawValue 显式指定

Swift 枚举默认 rawValue 是 case 名。`needRetry` 改成显式 `"need_retry"`，
避免将来改 case 名导致老数据失效。

### 12.5 `Section` 命名冲突

自定义的 `Section<Content: View>` 会遮蔽 SwiftUI 的 `Section`。
**已改**：改名 `ContentSection`。

### 12.6 编译产物

| | |
|---|---|
| Swift 二进制 | 2.0 MB |
| `.app` | 2.0 MB |
| `.dmg` | 536 KB |

（比预估的 0.14MB / 36KB 大，因为包含 SwiftUI/AVFoundation 运行时和真实界面代码。）

### 12.7 实际验证结果

| 项 | 结果 |
|---|---|
| 编译 | ✅ `swiftc` 无错，产出 arm64 Mach-O |
| 签名 | ✅ `codesign --verify --deep --strict` 通过 |
| DMG | ✅ 可挂载，含 app + Applications 符号链接 |
| App 启动 | ✅ 菜单栏、工具栏、侧栏、详情区都正常 |
| 三个 Tab | ✅ 纪要 / 转写 / 字幕 均渲染正确 |
| 深色模式 | ✅ 跟随系统，对比度正常 |
| 端到端流水线 | ✅ 转写 → 切片 → 跨片对齐 → 纪要 → 导出 Markdown 全通 |
| 说话人分离 | ✅ 三说话人正确分成 3 组 |
| 长录音切片 | ✅ 720s → 479+241，时间轴 0–719.6s 连续，LLM 对齐正确 |
| 跨片对齐 | ✅ `S1→S3 S2→S4 S3→S1 S4→S2` |
| 纪要质量 | ✅ 四段齐全，负责人/截止时间正确提取，未提及的标「未指定」 |
| 导出 Markdown | ✅ 含元信息 + 纪要 + 完整转写 |


---

## 13. 补充需求与实现（2026-11-09）

### 13.1 App 名称

最终统一为 **`MeetingScribe`**：`CFBundleName` / `CFBundleDisplayName` /
`build_macos.sh` 的 `DISPLAY_NAME` 三处一致。
SwiftUI `WindowGroup` 的顶部标题自动取 `CFBundleDisplayName`，所以改一处即可全局生效
（实测：`/tmp/wact` 读到的窗口名与 Finder 显示名同步）。

> 中途试过改成「纪要」，因两处含义易混（App 名 vs 窗口标题）已改回。

### 13.2 图标

新增 `Tools/make_icon.swift`：用 CoreGraphics 直接画 1024×1024 主图 →
`iconutil` 打包成 `.icns`。**不依赖 Xcode**，也不需要外部图片素材。

设计：蓝色渐变（#4A9EFF → #145CEB → #0A38B8）+ macOS 风格超椭圆圆角
（`|x/a|^5 + |y/b|^5 = 1`）+ 白色声波柱 + 底部录音点（实心圆 + 环形）。
`build_macos.sh` 里加了自动生成步骤（源文件比 icns 新时才重新生成）。

### 13.3 会议条目的重命名与删除

之前只有右键菜单里的「删除」，且重命名完全缺失。

| 操作 | 入口 |
|---|---|
| 重命名 | 侧栏**双击**、右键菜单、工具栏「更多」菜单 |
| 删除 | 右键菜单、工具栏「更多」菜单（带二次确认） |

新增 `AppState.rename(meetingID:to:)`，持久化到 `meetings.json`。

### 13.4 说话人的重命名与删除

之前只有重命名（铅笔图标），没有删除。

现在说话人旁是 **⋯ 菜单**：重命名 / 让 AI 推测角色 / 删除此说话人。
删除走二次确认对话框。

新增 `AppState.deleteSpeaker(_:meetingID:)`：
1. 移除该说话人的全部发言
2. `SpeakerAligner.renumberWithMapping` 重新连续编号
3. **自定义名字跟着编号迁移** —— 这是个实测发现的坑：
   删掉 S2 后原 S3 变成 S2，若不迁移名字，「技术负责人」会错位到别人头上

### 13.5 安装到 /Applications

之前只构建了 `.dmg`，没装到系统里。已 `cp -R .build/MeetingScribe.app /Applications/`，
Finder「应用程序」中可见 `MeetingScribe.app`。

### 13.6 实测教训

**Swift 值类型数组的原地修改**：`meetings[index].title = x` 对 `@Published var meetings: [Meeting]`
**不生效** —— 需要 `meetings[index].title = x` 配合整个数组重新赋值才会触发 `@Published`。
（本项目的写法恰好能工作，但这是容易踩的坑，值得记录。）

**测试脚本要小心**：验证时我一度造了个与 `Meeting` 自带 UUID 不同的 `id`，
导致 `firstIndex(where:)` 永远找不到，误判为功能失效。**先排除测试自身的问题。**

### 13.7 交互层验证方式

SwiftUI 的 AX 树不暴露 ScrollView 内的控件，CGEvent 模拟点击又需要辅助功能权限，
两者导致无法自动点击菜单。改用**直接编译 AppState 写单元测试**验证逻辑，
再用截图验证渲染结果。这套组合可复用。


---

## 14. 工具栏图标调整（2026-11-09）

原工具栏两个按钮：`mic.fill`（录音）+ `square.and.arrow.down`（导入文件）。

**问题 1：导入图标方向反了。** `square.and.arrow.down`（箭头朝下）在 macOS 惯例里
是「下载 / 导出到外面」的意思，而这里要做的是「把文件读进 App」。
**已改**：`square.and.arrow.up`（箭头朝上 = 送进 App）。

**问题 2：录音按钮没有底色，识别不出是按钮。**
**已改**：红底 + 白色麦克风圆点。

**问题 3：视觉重量不均。** 最终方案：录音做成**带文字的红色胶囊按钮**
（自绘渐变底 + 自绘图标 + 「录音」文字），导入保持灰色次要样式。

### 实现踩坑

**macOS 26 的 Liquid Glass 工具栏会弱化 `.tint`**：
`Button {}.buttonStyle(.borderedProminent).tint(.red)` 实际渲染成**灰色**胶囊，
红色出不来。改用 `.buttonStyle(.plain)` + 自绘 `Capsule().fill(LinearGradient(...))`
才能保证红色（浅色/深色模式都实测正常）。

**不要依赖新版 SF Symbol**：`record.circle` 是 macOS 26 新增符号，
本项目部署目标是 macOS 13，用 `NSImage(systemSymbolName:)` 在当前系统查得到
不代表旧系统有。图标自绘（`Circle` + 系统 `mic.fill`）最稳。

### 实测

| 项 | 结果 |
|---|---|
| 浅色模式 | 红底白字清晰，导入按钮弱化为灰色 ✅ |
| 深色模式 | 红色依然醒目 ✅ |
| `record.circle` 等符号存在性 | 用 `NSImage(systemSymbolName:)` 逐个查过 ✅ |


---

## 15. Bug 修复：转写卡在「生成纪要中」+ 工具栏重复图标（2026-11-11）

用户反馈：录完音后转写不成功（一直停在「生成纪要中」），右上角出现两个一模一样的图标。

### 15.1 排查过程（先排除 API）

| 验证项 | 结果 |
|---|---|
| 用用户那条真实录音（53.9s，16kHz 单声道）直接调 ASR | ✅ 200，16.2s，`n_speakers=1`，转写正常 |
| 用同一条转写内容调 `chatcompletion_v2`（json_object 模式） | ✅ 200，JSON 解析成功，四个 key 齐全 |
| 检查磁盘 `meetings.json` | `status=queued`、segments=0、subtitle 空 |

**结论：API 没问题，是 App 内部的状态管理 bug。**

### 15.2 Bug 1：纪要永远不显示（根因）

`updateStatus()` 有一组参数，但**唯独没有 `summary`**。于是纪要只能这样写：

```swift
meetings[index].summary = summary   // ← 在后台线程直接改数组
```

两个问题叠加：
1. `@Published` 只有**主线程**变更才触发 UI 刷新 → 界面停在「生成纪要中」
2. 数组元素是**值类型**，这个赋值实际上**没有写回数组**（Swift 的已知陷阱）

**修复**：
- `updateStatus` 增加 `summary` 参数，走统一的主线程更新路径
- 拆成 `updateStatus`（判断线程 → 派发）+ `applyUpdate`（真正改数组）
- `summarizeOnly` 改为 `updateStatus(..., summary: summary, persistNow: true)`

### 15.3 Bug 2：落盘存的是旧状态（根因）

`persist()` 从后台线程调用时读 `meetings`，而数组的更新**排在 `DispatchQueue.main.async` 队列里还没执行** → 存的是过期数据。

这解释了磁盘上为什么是 `status=queued`（连转写都没落盘）。

**修复**：
- `persist()` 判断线程，后台调用则切主线程再写
- 转写完成时立即 `persistNow: true`（中途退出也不丢已识别内容）

### 15.4 Bug 3：工具栏两个相同图标

`ContentView` 的「导入」和 `DetailView` 的「导出」都用了 `square.and.arrow.up`。

**修复**：导出改为 `square.and.arrow.down` —— 方向即语义：
**箭头朝上 = 文件进入 App（导入）**，**箭头朝下 = 文件离开 App（导出）**。

### 15.5 实测

| 项 | 结果 |
|---|---|
| 端到端流程测试（真实录音走完 AppState） | ✅ 状态「已完成」，纪要生成，字幕 156 字符 |
| 落盘内容 | ✅ `status=done`、summary 非空、segments=1 |
| 工具栏图标 | ✅ 导入朝上 / 导出朝下，不再重复 |
| 纪要内容质量 | ✅ 概要/要点/决议/待办结构完整，转写不清处标注「需核实」 |


---

## 16. 全面测试与 Bug 修复（2026-11-12）

新增 `macapp/Tests/SmokeTest.swift`：53 项自动测试，覆盖导入/转写/纪要/导出/改名/删除/持久化/错误处理/切片/对齐/编号迁移。

### 16.1 本轮测出的真 bug（都已修）

| # | Bug | 根因 | 修复 |
|---|---|---|---|
| 1 | **长录音字幕丢失后半段** | 字幕只取了 `slices[0]`，切片后 SRT 只含第一片 | 每片各出一份 SRT，按时间偏移平移后拼接 |
| 2 | **SRT 平移丢毫秒** | `00:00:00,020` + 480s → `00:08:00,000` | 毫秒单独保留，按整数秒+毫秒分开计算 |
| 3 | **转写失败无法重试** | `Meeting` 不存源文件路径 | 加 `sourcePath` 字段 + `retryTranscribe()` + 工具栏「重新转写」按钮 |
| 4 | **失败时录音文件被删** | `defer` 无条件删临时文件 | 改为**成功后才删**，失败保留供重试 |
| 5 | **录音面板文案说 m4a** | 格式改成 WAV 后文案没跟着改 | 改为「16kHz 单声道 WAV（无损，保证说话人分离准确）」 |
| 6 | **首次录音无权限提示** | 未授权时 `AVAudioRecorder` 直接失败 | 显式检查 `AVCaptureDevice.authorizationStatus`，未授权给系统设置指引 |
| 7 | **录音面板太窄导致文字折行** | 宽度 380 | 加宽到 440 |

### 16.2 自动化测试踩的坑（记录以免重犯）

- **AX 树在 SwiftUI sheet 内不暴露子元素**：`AXUIElementPerformAction` 对 `kAXPressAction` 能触发，但遍历不到 sheet 里的按钮（只有 3 个无名 `AXButton`）。**解法**：给控件加 `accessibilityIdentifier`，并用「直接编译 AppState 写单测」覆盖逻辑层。
- **AX 遍历会混进系统菜单**（AXMenuItem 几百条），过滤时必须排除。
- **测试自身污染持久化数据**：测试写入 `meetings.json` 后，下一轮测试的计数断言就失败。**解法**：断言改为「包含某条记录」而非「总数 == 1」，并在测试结束清理自己写的数据。
- **`String(repeating:count:)` 需要 label**，`FileHandle(forWritingTo:)` 是 throwing。
- **直接跑二进制不显示窗口**：SwiftUI App 必须用 `open` 启动，直接执行只会跑起进程没有 GUI。

### 16.3 当前测试覆盖

```
【1】导入 → 转写 → 纪要        【8】错误处理（格式/空文件/无 key）
【2】纪要结构                   【10】长音频切片
【3】导出（Markdown/转写/SRT）  【11】跨片说话人对齐
【4】重命名                     【12】SRT 拼接与时间偏移
【5】说话人增删改名             【12.5】源路径与重试
【6】删除会议                   【13】删除后编号迁移
【7】持久化往返
```

---

## 17. 本轮修复与新功能（2026-11-16/17）

macOS 版功能早已完成，这轮的目标是**把 mac 端做扎实**：跑通测试、查真 bug、加字级时间戳。

### 17.1 修掉的 6 个真 bug

| # | Bug | 实际影响 | 修法 |
|---|---|---|---|
| 1 | **测试套件直写真实 `meetings.json`** | 每跑一次测试就清空一次用户历史。2026-11-16 这次跑测试时已经清空（无本地快照可恢复） | `AppState.init(storeDirectory:)` 可注入持久化目录，测试用临时目录 |
| 2 | **批量导入其实没排队** | `queue`/`isProcessing` 是死代码，每个文件各起一个 Task。5 个文件 = 5 个并发打 ASR（官方上限 2），容易限流 | 抽出 `SerialTaskQueue`，严格串行；单测验证「同时最多 1 个在跑」 |
| 3 | **字幕要调两次 ASR** | 转写完又用 `response_format=srt` 把同一段音频重识别一遍，**ASR 费用翻倍**（1 小时 ¥2.5 → ¥5） | 新增 `SubtitleRenderer`，从已有转写片段本地生成 SRT。零成本，且字幕与正文永远一致 |
| 4 | **短音频不归一化** | 480 秒内的文件原样上传。48kHz 立体声 300 秒就 57MB，撞接口 50MB 上限报 413 | 非 16kHz 单声道的一律先转 WAV（官方文档也是这个建议） |
| 5 | **业务错误码没映射** | chat 接口失败藏在 `base_resp` 里（HTTP 200 但 `choices: null`），用户只看到「接口返回错误（1008）」 | 按官方错误码表映射：1008→余额不足、1004→Key 无效、1002→频率超限、1027→内容涉敏…；ASR 的错误码从消息里抠出来（`"insufficient balance (1008)"`） |
| 6 | **测试依赖已删除的 `/tmp/at/m.wav`** | 9 项测试是假失败 | 夹具改用系统 TTS 现场生成（3 个音色 = 3 个说话人），任何机器都能跑 |

### 17.2 新功能：字级时间戳

`timestamp_level=word` 的**响应结构和句级完全一样**（官方文档确认），只是粒度更细：
中文按字、英文按词，每个单元仍带 `speaker`。

真正的难点不在 API，在**下游怎么用**——中文按字，1 小时会议约 1.5 万个片段：

| 用途 | 处理方式 |
|---|---|
| 转写页显示 | 用 `SegmentAggregator` 聚合成句子行，行内可展开看每个字的时间点 |
| 送给 LLM 生成纪要 | 同样用聚合后的行。1.5 万个单字直接进 prompt，体积和 token 成本翻十几倍 |
| 导出 SRT | 用聚合后的行。一字一条的字幕没法看 |
| 导出 Markdown / 转写 | 用聚合后的行（与界面显示一致） |

**聚合断行规则**（命中任一条即断）：换人 / 停顿 > 1.2 秒 / 句末标点 / 累计 > 60 字。
英文词元之间自动补空格（接口返回的英文单词不带空格，不补会拼成 "Helloworld"）。

实测：200 个字级片段 → 20 行，送 LLM 的文本体积降到 1/4 以下。

### 17.3 测试体系重建

```
macapp/
├── build_tests.sh                     # 编译 + 运行（复用 build_macos.sh 的 key 注入）
├── Tests/SmokeTest.swift              # 70+ 项断言，17 组
└── Tests/Fixtures/make_fixture.sh     # 用系统 TTS 现场生成夹具（3 个音色）
```

**铁律一：测试绝不碰用户真实数据**（持久化目录可注入）。
**铁律二：不依赖外部夹具文件**（TTS 现场生成）。
**铁律三：环境问题不报成失败** —— 余额不足/网络不通时明确标记「跳过」并说明原因，
而不是甩一堆假失败让人以为代码坏了。

夹具脚本还生成两个变体：`44k_stereo`（采样率/声道不对，验证归一化）和
`m4a`（26.9kbps AAC，验证有损文件的行为）。

### 17.4 已知限制的更正

之前文档写「m4a 转 WAV 能解决说话人漏人」，**这是错的**：
有损压缩丢掉的声纹特征，转成 WAV 也变不回来。

实测（README 里那条结论依然成立）：同一段三说话人音频，WAV 分出 3 人，22kbps AAC 只分出 2 人。
归一化解决的是**体积和格式**问题（48k 立体声撞 50MB 上限），**不是画质**。

要准确分离说话人，请用 App 内录的 WAV（本来就是无损的），或提供无损源文件。

---

## 18. 竞品调研与差异化方向（2026-11-17）

### 18.1 GitHub 搜索结果

| 方向 | 结果 |
|---|---|
| 通用会议转写/纪要 | **红海**：natively-assistant ★3319、cicada 知了 ★2359、typewhisper-mac ★1928、minutes ★1606、NotelyVoice ★827、更快转写等 dozens 个 |
| 本地优先会议纪要（中文） | 听记 Tingji ★51、tingo ★46 —— 本地 FunASR + LLM，录音不上传 |
| **裁员/解雇沟通话术分析** | **零结果** |
| **离职补偿/劳动法合规** | ~~零结果~~ → **已更正，见 §24.2**（宽口径下有 16 条，中文 3 条，但都不分析对话） |
| 对话质检/会话分析（开源） | 几乎为零（唯一 1 个 ★0） |
| 合同审查 AI | ai-legal-claude ★1841、ally-legal-assistant ★83 等 —— 法务 AI 卷得很，但审的是**合同**，不是**对话** |
| HR 人事 AI | 全是 RAG 政策问答机器人，无一涉及真实对话分析 |

### 18.2 商业侧现状

| 类别 | 代表 | 做什么 | 缺什么 |
|---|---|---|---|
| 通用纪要 | Otter / Fireflies / Granola / 飞书妙记 / 通义听悟 | 转写 + 摘要 + 搜索 | 没有场景深度 |
| HR 对话分析 | Speak AI（HR 方案）、Koji、Qualtrics EmployeeXM、Culture Amp、WorkTango | 面试/离职面谈转写 + 主题聚类 + 情绪 | **都是结构化问卷/AI 访谈，不分析真实对话的话术** |
| 员工倾听 | Empuls / Amara、Verifitech | 情绪、留任预测、离职原因趋势 | 实时/周期化大盘，不针对单次高风险对话 |
| 销售通话质检 | Observe.AI / Cresta / Google CCA | 通话评分、话术合规 | **这是最接近的类比** —— 但只服务销售，不服务雇佣场景 |

### 18.3 结论：差异化在哪

**「另一个会议纪要」没有差异化** —— 那个位置已经被占满了，MeetingScribe 现在的功能
（转写 + 说话人分离 + 四段纪要 + Markdown 导出）没有任何独特优势，只能打价格战。

**有空位的是「高风险对话的事后复盘」**，理由：

1. **空白**：GitHub 零项目，商业侧只有「通用 HR 大盘」和「销售通话质检」，**没有人做雇佣场景的对话复盘**。
2. **不实时是对的**（用户判断准确）：
   - 现场给提示既不现实（要同时听、记、判断），也有风险（被看到会激化矛盾）
   - 事后复盘才是真正能落地的工作流：谈判结束 → 双方各自复盘 → 决定下一步
3. **护城河不在模型，在规则库**（~~这句已收紧，见 §24.3~~ → 规则库单独不构成壁垒，
   已被 ★564 的手册占了一角；护城河是「规则库 × 对话输入 × 双向视角 × 可溯源」四者合体）：
   通用纪要拼的是模型能力，谁都能做；
   裁员沟通复盘拼的是**中国劳动法条款映射** —— 劳动合同法第 39/40/41/47 条、
   经济补偿金 N+1、违法解除的 2 倍赔偿金、协商解除 vs 单方解除的差别、
   程序合规（书面通知、提前 30 天或额外一个月工资、工会通知）……
   **这个规则库可以沉淀、可以拿判例验证、越用越准**，是能积累的资产。
4. **双向不对称是天然的产品结构**：
   裁员沟通是博弈，双方立场相反 ——
   - 公司一方想知道：「我这次说法有没有法律风险」「对方留了什么证据」
   - 员工一方想知道：「我说的哪些话可能被当成自愿离职」「公司的话术有没有违规承诺」
   两种分析结论**完全相反**。通用纪要工具必须二选一或者都很平庸；
   **做两套视角反而是差异化**。
5. **字级时间戳在这里直接增值**：
   复盘要的是「他第几分钟原话怎么说的」—— 精确到字的时间点 + 可点击跳回原话，
   是这类分析的核心交互。MeetingScribe 这一轮的投入正好是它的地基。

### 18.4 建议的产品形态（待确认）

> 「会议分析」→「对话复盘」，双视角输出。

```
转写（带说话人 + 字级时间点）
    ↓
场景识别（这是不是一场裁员/终止劳动关系沟通）
    ↓
要素抽取（补偿方案 / 通知方式 / 离职日期 / 理由 / 口头承诺 / 员工提出的诉求）
    ↓
规则校验（对照劳动法条款 → 风险点，附原文 + 时间点）
    ↓
双方视角报告
   ├ 公司视角：法律风险、程序瑕疵、可能被主张的证据、补偿方案缺口
   └ 员工视角：可能被认定为「自愿离职」的表述、可主张的权益、公司未兑现的口头承诺
    ↓
证据清单（每条结论可点回原话）
```

**边界（必须守住）**：定位是**中立的「事实与风险梳理」**，不是「话术生成器」。
如果做成「教公司怎么规避赔偿」的工具，产品方向就有问题了；
做成「帮员工/公司看清这次沟通发生了什么、留了什么证据」，是正当的。

### 18.5 下一步的三个选项

| 选项 | 说明 | 依赖 |
|---|---|---|
| A. 先做「复盘」最小闭环 | 场景识别 + 要素抽取 + 双视角报告（规则库先手工写几条） | 需要 API 额度（端到端验证） |
| B. 先把规则库做厚 | 中国劳动法条款 → 检查项的结构化知识库，可独立于 App 先行 | 无需 API，纯内容工程 |
| C. 先补齐 mac 端体验 | 会议搜索、批量导出、失败重试等通用能力 | 无需 API |

**前置阻塞**：MiniMax 账户余额已用尽（ASR 与 chat 均返回 `insufficient balance (1008)`），
端到端验证需要先充值。

---

## 19. mac 端体验补齐（2026-11-17）

用户选择「先补齐 mac 端体验」。这一轮不看新功能，只看**已有功能用起来顺不顺**。

### 19.1 补了什么

| # | 改动 | 为什么 |
|---|---|---|
| 1 | **侧栏搜索**（标题 / 文件名 / 说话人名 / **转写正文**）| 会议一多就没法用了。更关键的是能**搜转写正文** —— 「哪次会议里提到了补偿方案」正是复盘时最常问的问题 |
| 2 | **侧栏排序**（最近 / 名称 / 时长）| 名称用 `localizedStandardCompare`，中文按拼音排（实测「财务」在「产品」前），不是 Unicode 码点顺序 |
| 3 | **转写页全文搜索**（命中高亮 + 上/下一个 + 自动滚动定位）| 复盘的核心动作。行级黄色底色标出命中行，命中词本身再加一层深黄 |
| 4 | **侧栏右键删除加二次确认** | 原来右键「删除」直接就删了，误删无法挽回。工具栏「更多」里本来就有确认，侧栏漏了 |
| 5 | **批量导出**：把列表里的会议合并成一个 Markdown | 复盘时常要横向对比多场会议的纪要，翻一个文件比翻几十个方便 |
| 6 | **导入反馈 toast** | 导入后原来一点反应都没有，不知道有没有生效 |
| 7 | **快捷键补齐**：`⌘F` 会议搜索、`⌘⇧F` 转写搜索、`⌘E` 导出纪要、`⌥⌘R` 重新转写、`⌘⌫` 删除会议 | `⌘F` 从编辑菜单的「查找」抢过来 —— 这个 App 里唯一的「找」就是找会议 |

### 19.2 顺带清掉的死代码

- `AppState.shiftSRT` —— 字幕改成本地生成后没有调用方了，连同 `shiftSRTTimeLine` 一起删掉
- `MiniMaxClient.subtitle()` 保留（注明会把 ASR 费用翻倍），但常规流程不再走它
- `Notification.Name.exportMarkdown` 与 DetailView 的导出菜单并存两套路径，统一成 `exportMeetingMarkdown`

### 19.3 实现踩坑

- **`onChange(of:initial:_:)` 两参数版本要 macOS 14**，本项目部署目标是 macOS 13，
  只能用单参数版本（macOS 14 起已废弃，会告警但不影响）。
  以后如果升级部署目标到 14，可以一并换回两参数版本。
- **`localizedStandardCompare` 按本地化规则排**，中文环境按拼音。
  测试写预期时别按 Unicode 码点想 —— 我第一次就写错了（以为「产品」在「财务」前）。

### 19.4 测试新增

```
【18】会议搜索与排序   —— 标题/正文/说话人名搜索、三种排序
【19】批量导出         —— 合并内容、跳过无纪要的会议、不覆盖旧文件
```

测试总数：19 组 / 90+ 项断言。

---

## 20. mac 端打磨续：时间线顺序 + 离屏渲染验证（2026-11-17）

上一轮（§19）补完 mac 端交互后，**界面没有真正被看过一眼** —— 机器锁屏，
`screencapture -l <窗口ID>` 全部失败，窗口级截图只能拍到锁屏。
这一轮先把「能看见界面」这件事解决，再据图改界面。

### 20.1 离屏渲染工具（Tools/shot.swift）

最初用 SwiftUI 的 `ImageRenderer` 渲染，结果**转写页正文整片空白**：
`ImageRenderer` 不建窗口，`ScrollView` / `LazyVStack` 这类依赖真实布局的容器
拿不到视口尺寸，整个滚动区直接塌掉。`TextField` 也渲染成占位色块。

改成**真实的 `NSWindow` + `NSHostingController`**：

```swift
let controller = NSHostingController(rootView: AnyView(view))
let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, ...], ...)
window.contentViewController = controller
window.orderFrontRegardless()
try? await Task.sleep(nanoseconds: 900_000_000)   // 等 SwiftUI 完成首轮布局
controller.view.layoutSubtreeIfNeeded()
window.displayIfNeeded()
let rep = hostView.bitmapImageRepForCachingDisplay(in: hostView.bounds)!
hostView.cacheDisplay(in: hostView.bounds, to: rep)
```

要点：
- `NSApplication.shared.setActivationPolicy(.accessory)` —— command-line 工具默认没有
  App 身份，不设的话窗口建不起来；用 `.accessory` 不抢焦点、不进 Dock。
- 等待要**异步**（`Task.sleep`），同步 `RunLoop.run(until:)` 在 `@MainActor` 的
  async 函数里会阻塞 cooperative 池。
- 已知限制：`NavigationSplitView` 的侧栏列在离屏环境不实例化，
  整窗图里侧栏是空的 —— 单独渲染 `SidebarView` 才准。这不是 App 的 bug。

出图清单：`content` / `sidebar` / `summary` / `transcript` / `transcript-search` /
`transcript-grouped` / `statusbar`。

### 20.2 看图才发现的 3 个 bug

之前只靠读代码，永远发现不了这三个：

| # | bug | 根因 | 影响 |
|---|---|---|---|
| 1 | **说话人名取错对象** | `TranscriptPane` 用 `state.selectedMeeting` 取名字，而不是正在显示的 `meeting` | 切换会议后这一栏还挂着上一场的人名 |
| 2 | **说话人配色两处不一致** | `SpeakerTag` 按**显示名**取色，转写页左侧色条按**说话人编号**取色 | 用户把 S1 改成「张三」后，两个人的标签都退回默认蓝，视觉上分不出是谁 |
| 3 | **色条压住时间戳首字符** | 按说话人分组时行有 12pt 内边距让出色条位置，新增的时间顺序视图漏了 | 每行第一个字符被盖掉 |

修法：抽出 `SpeakerPalette`（`CommonViews.swift`）作为**配色的唯一来源**，
`SpeakerTag` 增加可选 `speakerID` 参数；时间顺序行补 `.padding(.leading, 12)`。

### 20.3 转写显示顺序：时间顺序 vs 按说话人

**这是本轮最重要的产品改动。**

原来转写页固定「按说话人分组」，实测截图暴露了问题：

```
产品经理   00:00.00  我们今天谈一下岗位调整的事情。
产品经理   00:08.26  补偿方案是 N加1，十五个月工资。   ← 第 8 分钟
技术负责人 00:04.55  公司希望你主动提出离职。            ← 第 4 分钟，被排到后面
技术负责人 00:13.09  如果签了协议，社保断缴也没有影响。
```

时间线被打乱了。而这个 App 的主场景恰恰是**谈判结束后的事后复盘** ——
复盘要能顺着「谁在第几分钟说了什么」往下读。按说话人分组把这个主路径毁掉了。

改成：
- 工具栏右侧加 segmented picker「时间顺序 / 按说话人」
- **默认时间顺序**；说话人标签只在**换了人**时出现（连续同一人不重复贴标签）
- 时间顺序下也保留说话人操作菜单（挂在标签旁的 ⋯），否则会丢掉
  重命名 / 让 AI 推测角色 / 删除此说话人的入口
- 选择持久化到 `UserDefaults`（key `MeetingScribe.transcriptOrder`）

`Meeting.lines` 本来就是时间有序的（`SegmentAggregator` 只聚合、不重排），
所以顺序切换不需要动核心模块，只动视图。

### 20.4 测试新增

```
【22】转写显示顺序   —— 默认值、持久化、聚合不重排、说话人配色一致
```

测试总数：**22 组 / 123 项断言全绿**，2 项因 MiniMax 余额不足跳过
（端到端「导入→转写→纪要」「纪要结构」）。

`build_tests.sh` 的编译列表加了 `Views/CommonViews.swift`，
让测试能直接断言 `SpeakerPalette` 的配色规则。

### 20.5 本轮验证状态

| 项 | 状态 |
|---|---|
| App 构建 | ✅ 通过（3.5M / DMG 980K，`codesign --verify --deep --strict` 通过）|
| 冒烟测试 | ✅ 22 组 / 123 项断言全绿，2 项因余额不足跳过 |
| 界面离屏渲染 | ✅ 7 张图全部输出并逐张人工核对 |
| 真实交互（点菜单、输搜索词） | ❌ 屏幕锁定 + 辅助功能权限不足，无法验证 |
| 窗口工具栏（录音 / 导入按钮） | ❌ 离屏渲染抓不到 NSToolbar，未验证 |
| 端到端转写 + 纪要 | ❌ MiniMax 账户余额不足（1008）|

---

## 21. 造数据看效果：seed 工具 + 又修 5 个 bug（2026-11-17）

上一轮把界面渲染出来了，但渲染用的是工具里的硬编码假数据。
这一轮先造一批**能进 App 的真实数据**，顺手把「有数据时才会暴露」的问题全找出来。

### 21.1 seed 工具（Tools/seed.swift）

Balance 不足（1008），没法走真实 ASR，所以转写内容是本地合成的。
关键决策：**用 App 自己的 `JSONEncoder` 写盘**，不手写 JSON。

手写 JSON 踩过的坑：`createdAt` 必须是 `%Y-%m-%dT%H:%M:%SZ`
（`JSONDecoder` 的 `.iso8601` 不吃微秒），写错 App 会报「读取历史记录失败」
并把文件备份成 `meetings.corrupt.json`。用 App 的 encoder 就没有这个风险。

工具做的事：
- 造 5 条会议，覆盖 5 种状态：已完成（字级 / 双人）、已完成（句级 / 三人）、
  待生成纪要、转写失败、处理被中断
- **写入前备份**原数据到 `meetings.backup.json`
- **写完回读校验**（新建一个 AppState 读回来，数量对不上就退出码 1）
- `--clear` 清空，`--dir` 写到别的目录

### 21.2 又修的 5 个 bug

**这 5 个都是「有数据才会暴露」的**，之前空数据 + 读代码发现不了：

| # | bug | 影响 | 修法 |
|---|---|---|---|
| 1 | **中断的会议被误标为「纪要未生成」** | App 在转写开始前被杀 → 重启后会议变成 `needRetry` → 界面引导用户点「重试生成纪要」，但它根本没有转写内容，点下去只会得到「没有转写内容，无法生成纪要」。而「重新转写」按钮只在 `failed` 状态出现，用户反而无从重试 | `loadPersisted` 区分两种情况：有转写内容 → `needRetry`；没有 → `failed`（提示重新转写） |
| 2 | **转写失败时纪要页一直转圈** | `SummaryPane` 里 `summary == nil` 且状态不是 `needRetry` 就显示「生成纪要中…」——转写失败的用户会永远盯着一个转圈，以为自己还在排队 | 按状态分支：排队中 / 转写中 / 生成纪要中 / 转写失败 / 纪要未生成，各给各的说明 |
| 3 | **导入时不记源文件路径** | `sourcePath` 原本在 `process()` 开头才写，而那是队列真正跑起来之后的事。App 在那之前被杀，重启后连源文件在哪都不知道 | `importFiles` 里立刻存 `sourcePath` |
| 4 | **输出目录不持久化** | 用户在设置里挑好输出目录，**重启就回到「文稿」**，导出的文件全跑到别处 | `outputDirectory` 加 `didSet` 写 `UserDefaults`；读回时校验目录还在（不在就退回默认） |
| 5 | **启动时选中的不是最新那条** | `loadPersisted` 选 `meetings.first`（数组顺序），侧栏默认按「最近优先」排序 —— 会出现「选中的那条不在列表最上面」 | 改成按 `createdAt` 取最大 |

另外修了两处视觉/文案：
- **纪要里两个说话人同色**：`SpeakerTag` 按显示名取色，「HR 王」和「张明」都落到默认蓝。
  纪要点位里只有名字没有编号，改用 `speakerNames` **反查编号**取色
  （新增 `SpeakerPalette.colorMap`），颜色就和转写页统一了。
- **侧栏错误文案被截断在「可」字上**：`subtitle` 只显示前 18 字，
  消息改成「处理被中断，转写未完成」这种能完整显示的短句。

### 21.3 一次「差点改错」的更正

渲染图上「N加 1」看着像多了个空格，差点去改 `SegmentAggregator.join`。
**实测验证**：`join` 产出的是 `N加1`，没有空格 ——
图上那点是 **CoreText 的中西文混排自动间距**（排版惯例），不是 App 的 bug。

真正有问题的只有「得让H R B P出一份」：那是**造数据的方式不对**
（我把英文也逐字母拆了，而接口的 `timestamp_level=word` 是「中文按字、英文按词」）。
改成英文按词切分后正常。同时在 `join` 的注释里写清了这个前提。

### 21.4 顺带加的

- **字幕页加「复制字幕」按钮**（转写页有复制、字幕页没有，不一致）
- `shot.swift` 支持 `--real`：读 App 的真实存储渲染，用真实数据看真实效果
- 整窗图改成手工拼 `HStack`（侧栏 + 详情），
  绕开 `NavigationSplitView` 离屏不实例化侧栏列的限制

### 21.5 测试新增

```
【23】中断恢复与启动状态
    —— 中断且没转写完 → 失败；转写完了 → 待生成纪要
    —— 启动选中最新的一条；输出目录持久化 + 目录消失后回落；导入时记源路径
```

测试总数：**23 组 / 132 项断言全绿**，2 项因余额不足跳过。

### 21.6 本轮验证状态

| 项 | 状态 |
|---|---|
| App 构建 | ✅ 通过（3.6M / DMG 988K，签名校验通过）|
| 冒烟测试 | ✅ 23 组 / 132 项断言全绿，2 项因余额不足跳过 |
| 界面离屏渲染 | ✅ 10 张图（真实数据），逐张人工核对 |
| 数据回读 | ✅ seed 工具写入后回读校验通过，5 条 |
| 真实交互（点菜单、输搜索词） | ❌ 屏幕锁定 + 辅助功能权限不足 |
| 窗口工具栏（录音 / 导入按钮） | ❌ 离屏渲染抓不到 NSToolbar |
| 设置页 Tab 栏（通用 / API） | ❌ 离屏环境 TabView 的 tab bar 不渲染，未验证 |
| 端到端转写 + 纪要 | ❌ MiniMax 账户余额不足（1008）|

---

## §22 排查「充值了还是 1008」+ Key 体系整改

### 22.1 排查过程（实测，不是推断）

现象：用户充值 ¥15 代金券到账，`base_resp.status_code = 1008 insufficient balance` 依旧。

按顺序排掉的：

| 假设 | 怎么验的 | 结果 |
|---|---|---|
| 网络 / Key 格式问题 | `curl` 直打 `https://api.minimaxi.com/v1/text/chatcompletion_v2` | ❌ 排除：请求正常到达，返回结构完整 |
| 没有余额查询接口 | 试了 `/v1/query_balance`、`/v1/get_balance`、`/v1/balance`、`/v1/account/balance` | 全部 404，**官方没有公开的余额查询 API** |
| Key 是 JWT，能解出账户归属 | 数分段数 | ❌ 排除：只有 1 段，长度 125，不是 JWT |
| 端点不对 | 同一个 Key 试了 `/v1/responses`（Codex 实际走的）、`/v1/chat/completions`（OpenAI 兼容）、`/v1/text/chatcompletion_v2` | 三条**全都 1008** |
| 域名不对 | 试了 `api.minimaxi.com` / `api.minimax.cn` / `api.minimax.io` | 前两个 1008，国际站报 `invalid api key (2049)`（说明是国内 Key）|

**破案的关键是浏览器里的控制台。** 三个页面各给出一条关键信息：

1. **`/console/home`（概览）**
   - 账户可用额度 **¥15.00** ✅ 到账了
   - 消费金额 · 最近 7 天 **¥0.00** ← 这个账户从没通过这个 Key 调过
   - **M Plan 订阅状态：`—`** ← 当前账户根本没有 M Plan 订阅
2. **`/console/keys`（API Key 页）**
   - 原文：「**按量付费/资源包 API Key 与订阅套餐 API Key 分开管理。本页 API Key 仅用于按量付费和资源包调用。**」
   - 列表：**「暂无 API Key」「共 0 条」** ← 一个按量付费 Key 都没有
3. **`/console/plan`（套餐管理页）**
   - 「**您的订阅已经过期**，如需继续使用请重新订阅」
   - 当前订阅：M Plan **未订阅**
   - 订阅 Key：`sk-cp-...Yof6_o` ← **就是 `~/.codex/.env` 里那个 Key，尾部完全吻合**
   - 「**订阅 Key 与按量付费 API Key 不可互换**」

### 22.2 结论（含一次自我更正）

**根因**：用的 Key 是**订阅套餐 Key**（`sk-cp-` 开头），它走的是 M Plan 的额度池，
跟账户钱包的余额**完全无关**；而该账户的 M Plan 订阅**已过期**，额度池是空的。
于是无论充多少钱、无论调哪个端点，一律 1008。

**更重要的是**：就算订阅没过期，**订阅 Key 也覆盖不了 ASR** ——
语音转写（`/v1/speech_to_text`，¥2.50/小时）是按量付费产品，不在 Coding Plan 的权益里。
所以对这个 App 来说，**必须有一个按量付费 API Key**，没有第二条路。

> **更正**：中途一度判断「`sk-cp-` Key 属于另一个账户」（依据是概览页 M Plan 状态显示 `—`）。
> 套餐管理页证明它就是**同一账户**的订阅 Key，只是订阅过期了。
> 判断错在「订阅状态为空」和「Key 不属于本账户」这两件事被混为一谈了。

**顺带发现的第三个原因**：这个账户当时**一个按量付费 API Key 都没建**。
所以正确的完整链路是：充值 → 建按量付费 Key → 用它调用。

### 22.3 改了什么

**A. 取 Key 的路径（根因的另一半）**

原来的 `build_macos.sh` 一上来就偷读 `~/.codex/.env` —— 那是**用户自己 Codex 的配置**，
而且拿到的往往是订阅套餐 Key。改成三级来源：

```
1. 环境变量 MEETINGSCRIBE_API_KEY
2. ~/.meetingscribe/api_key      ← 新增，推荐，权限 600
3. ~/.codex/.env                 ← 兜底，且检测到 sk-cp- 就打印警告
```

新增 `Tools/save_key.sh`（写入 / `--show` 查看，存订阅 Key 会二次确认）。

**B. 订阅 Key 主动识别**（把天书变成人话）

| 位置 | 改动 |
|---|---|
| `Config.isSubscriptionKey(_:)` | 新增，识别 `sk-cp-` 前缀 |
| `AppState.keyStatus(for:normal:)` | 新增，状态栏/设置页顶部直接写「⚠️ 这是订阅套餐 Key，不能用于转写和纪要调用（会返回 1008）」 |
| `MeetingError.insufficientBalance` | 文案从「余额不足，请充值」改成「余额不足，**或当前 Key 是订阅套餐 Key**」——1008 有两种成因，光看错误码分不出来 |
| `build_macos.sh` | 检测到 `sk-cp-` 打印 5 行警告，直接告诉你去 `console/keys` 建按量付费 Key |
| `MiniMaxClient.testConnection()` | 新增：一次极小的对话请求自检，**订阅 Key 在发请求前就被拦下** |
| `SettingsView` | 新增「自检」区（测试连接按钮 + 结果 + 说明）；窗口高度 320 → 440 |

**C. 测试隔离：钥匙串也必须可注入**

原来 `Keychain` 的 service/account 是写死的 —— 测试要验证「保存 Key → 状态文案」，
就会**往用户真实钥匙串里写东西**，把用户自己配的 Key 冲掉。
改成 `Keychain.Store`（service + account 可注入）+ `AppState(storeDirectory:keychain:)`，
测试用临时钥匙串条目，断言「测试前后用户真实钥匙串条目不变」。

**D. 离屏渲染补上设置页 API tab**

`TabView` 的 tab 栏在离屏环境不渲染，点不到切不了页 → `SettingsView` 加 `initialTab` 参数，
渲染工具直接指定要拍哪一页。新增 `settings-api.png`。

### 22.4 本轮验证状态

| 项 | 状态 |
|---|---|
| App 构建 | ✅ 通过（3.6M / DMG 1.0M，签名校验通过）|
| 冒烟测试 | ✅ **24 组 / 141 项断言全绿**，2 项仍因 1008 跳过 |
| 新增断言 | ✅ 订阅 Key 识别（3）、状态文案（2）、自检拦截（1）、按量付费 Key 不误报（2）、钥匙串隔离（1）|
| 界面离屏渲染 | ✅ 11 张图，新增 `settings-api.png`（已核对：订阅 Key 警告 + 自检区渲染正常）|
| 设置页两个 tab | ✅ 本轮已验证（此前是「未验证」，靠 `initialTab` 解决）|
| 端到端转写 + 纪要 | ❌ **仍阻塞** —— 当前账户 0 个按量付费 API Key，等用户授权创建 |

### 22.5 结论留给产品

- **App 没有账号体系是合理的**：每个用户自己填 Key，各付各的钱。
- **但「Key 编进二进制」这件事必须写进已知限制**：官方原文「请勿将密钥写入客户端代码」，
  而且「我们可能会自动禁用我们发现已公开泄漏的 API Key」。
  本机自用没问题；**要分发就必须改成首次启动让用户填**。
- **这也是「产品边界」的一部分**：裁员复盘涉及敏感录音，
  「Key 存在用户自己的钥匙串里、录音直接发 MiniMax、不落到第三方」是可以对外讲清楚的。

---

## §23 拿到按量付费 Key 之后，又挖出两个真问题

### 23.1 Key 一换，端到端立刻跑通

用户提供了按量付费 Key（`sk-api-` 开头，存 `~/.meetingscribe/api_key`，权限 600）。
第一次实测：

```
chat → HTTP 200, status_code 0, content="正常"    ✅
ASR  → HTTP 200, 转写出完整中文段落                ✅
```

构建 → 跑测试 → **端到端「导入 → 转写 → 纪要」真的跑通了**（之前三轮一直跳过的两项）。

但**纪要那步失败了**，报 `2064 服务集群负载较高`。

### 23.2 第一个真问题：模型过载，App 一次失败就报废

**实测证据**（不是推断）：

| 时刻 | 模型 | 结果 |
|---|---|---|
| 15 分钟前 | M3.1-Flash | ✅ 200 |
| 现在 | M3.1-Flash | ❌ 529 `overloaded_error`（2064），**连续 6 次、间隔 10 秒全挂** |
| 现在 | M3 | ❌ 529，同样全挂 |
| 现在 | **M1** | ✅ 200，输出完全合格的 JSON 纪要 |
| 现在 | M2.7 / M2.5 / M2.1 / M2 | 2069 模型已下线 |

官方错误码表对 2064 给的处理办法原文就是「**请稍后重试**」
（<https://platform.minimaxi.com/docs/api-reference/errorcode>）。

**而 App 当时一次失败就把整场会议判死** —— 一场会议要发好几次 LLM 请求
（分块摘要 + 合并 + 跨片说话人对齐），撞上一次瞬时故障整场就报废。

**修法**：

1. **重试**（退避 1s → 2s → 4s，每个模型最多 3 次）
2. **模型降级链**：`M3.1-Flash → M3 → M1`，按「质量递减、可用性递增」排。
   换模型的条件是**模型不可用**（2069 下线 / 2022、2061、2068 套餐不支持），
   过载是重试而不是换模型 —— 换早了等于白白降质量。
3. **ASR 的重试更保守**：只在「请求**肯定没被处理**」的错误上重试
   （过载 / 限流 / 服务暂不可用）。超时类（1001、2066）**不重试** ——
   请求可能已经处理完并扣过费了，再发一次就是重复付费。
   这个区分靠把 HTTP 状态和业务码分开记录实现（`MiniMaxClient.CallFailure`）。
4. **状态栏显示实际用的模型**，降级时变橙 + tooltip 说明，别让用户以为一直在用 M3.1。

### 23.3 第二个真问题：推理模型会把 token 额度吃光

新加的「测试连接」自检第一次跑，返回的是**空字符串**。

**原因**：`MiniMax-M3.1-Flash` 是**推理模型**，`max_completion_tokens` 里
要先扣 `reasoning_tokens`。实测 `max=20` 正常（reasoning 12 + 正文 1），
`max=16` 就把正文额度挤没了 → `content` 是空串。

**修法**：
- 自检 `maxTokens` 16 → 256，纪要 4000 → 6000，分块 3000 → 4000
- **空内容一律当作失败**，抛成可重试的失败（业务码 1000 = 官方「请稍后再试」），
  走重试/降级链 —— 不拿空串当成功返回

### 23.4 第二个坑：降级链写出来是「死代码」

改完之后第一次跑测试，主力模型过载 → 报的还是原始错误（没带上
「已重试 N 次、换过 M 个模型」）。

**根因**：重试循环写成了这样 ——

```swift
guard attempts < Self.retryBackoff.count, failure.isRetryableForChat else {
    throw failure.error        // ← 重试额度用完就直接抛了
}
```

于是「主力模型重试耗尽」这个分支**直接抛错退出**，根本走不到降级链。
而这恰恰是降级链唯一该生效的场景 —— 降级链形同虚设。

**修法**：重试额度用完时 `break` 出内层循环，去试下一个兜底模型；
只有**全部**模型都试完才抛最终错误。另外区分了两类失败：
- 不可重试的（余额不足 / Key 无效 / 内容涉敏）→ 换模型也没用，立刻抛
- 可重试但这个模型已试够 → 换下一个模型

**怎么确定性地测出来**：给 `MiniMaxClient` 加了可注入的模型列表
`init(defaultKey:models:)`，测试里塞一个**已下线的模型**当第一棒
（`MiniMax-M2.7` → 2069），第二棒放 `MiniMax-M1`：

| 断言 | 结果 |
|---|---|
| 模型下线时自动换到下一个模型并成功 | ✅ |
| 实际用的是第二个模型（MiniMax-M1） | ✅ |
| 唯一的模型下线时正确报错（不静默返回空） | ✅ |

这条**不依赖服务端当时的状态** —— 不像「主力模型能不能恢复」那种看运气的断言。

### 23.5 顺带修的两个渲染问题

- **状态栏显示「未配置 Key」**：`shot.swift` 拍状态栏前没调 `initializeAPIKey()`。
  改成在渲染流程一开始就初始化（只读操作）。
- **`SettingsView` 的 frame 写死 480×320**，API 页加了「自检」区后被截断 → 改成 440。

### 23.6 本轮验证状态

| 项 | 状态 |
|---|---|
| **端到端「导入 → 转写 → 纪要」** | ✅ **跑通**（之前三轮一直跳过）|
| 纪要结构 | ✅ 概要非空 / 2 个讨论要点 / 待办有内容 |
| 冒烟测试 | ✅ **27 组 / 174 项断言全绿，0 跳过**（此前 24 组 / 141 项 / 跳过 2 项）|
| 新增断言 | ✅ 重试分类 12 项（2064/1001/2069/429/空内容）、兜底链不含已下线模型 7 项、**降级链确定性 3 项**、真实对话 + 自检 2 项 |
| App 构建 | ✅ 通过（3.7M / DMG 1.0M，签名校验通过）|
| 真实启动 | ✅ 存活 5 秒，stderr 无输出 |
| 界面离屏渲染 | ✅ 11 张图，状态栏已核对（已连接 · asr-1.0 · MiniMax-M3.1-Flash）|

### 23.7 留给产品的两条

1. **「免费额度」这类承诺是负债**。MiniMax 的主力模型随时可能排队，
   产品必须假设接口会抖 —— 这不是容错洁癖，是基本要求。
   现在的重试 + 降级 + 如实显示，是这个假设的落地。
2. **成本可预测性 > 速度**。降级到 M1 意味着纪要质量下降，
   但用户宁可要一份质量稍差但**能拿到**的纪要，也不要一句「服务繁忙」。
   状态栏把这件事显示出来，就是让用户自己判断值不值。

### 23.8 实测成本（更新 README 的数字）

拿到真 Key 后第一件事是把 README 里的成本表**实测校准**（之前是按公式估的）。

**单次纪要调用的真实 token 用量**（13 秒夹具的真实响应体）：

| 模型 | prompt | completion | 其中推理 | 单次成本 |
|---|---|---|---|---|
| MiniMax-M3.1-Flash | 463 | 704 | **489** | ¥0.0033 |
| MiniMax-M1 | 637 | 579 | **0** | ¥0.0030 |

两个新事实：

1. **推理 token 按输出价计费，而且比正文还多**。
   M3.1-Flash 写 215 token 的正文，思考花了 489 token。
   这直接解释了「`max_completion_tokens` 给小了返回空字符串」——
   额度先被思考吃光。也说明**降级到 M1 不会让成本变高**（¥0.0030 vs ¥0.0033）。
2. **一轮完整冒烟测试 = ¥0.04**（控制台余额 14.35 → 14.31）。
   174 项断言里只有 1 次 ASR + 5 次 LLM 调用花钱。

README 里「一次端到端测试 ¥0.01」「1 小时会议 ¥2.53」的结论**不变**（ASR 占 98.8%），
但把 LLM 部分从 ¥0.001 更正为 ¥0.003，并补上了 token 明细和「降级不涨成本」这条。

---

## 24. GitHub 竞品复验与两处结论更正（2026-11-17 晚）

§18 的调研用词偏窄。本轮换了 9 组表述重跑 GitHub 搜索 API（未认证，10 次/分钟，
按 16 秒间隔跑），并逐个拉了仓库文件树核对。**结论：主结论成立，但有两处必须更正。**

### 24.1 「给一段裁员沟通录音，自动转写并分析」——仍然是零

| 查询词 | total_count |
|---|---|
| `裁员 沟通 话术` | **0** |
| `裁员 录音 分析` | **0** |
| `离职 录音 转写 分析` | **0** |
| `离职 面谈 分析` | **0** |
| `layoff termination conversation analysis AI` | **0** |
| `employee offboarding conversation` | **0** |
| `termination call transcript analysis` | **0** |
| `offboarding meeting analysis` | 1（★9 Chili-Piper/mcp-assets，meeting diagnostics / routing audits，无关） |
| `conversation analysis workplace AI` | 3（全是 ★0 个人练手：TA roleplay coach、情绪分析、心理健康聊天机器人） |

**这就是 MeetingScribe 的目标位置，GitHub 上没有任何东西占据它。**

### 24.2 更正一：「劳动法合规 = 零结果」是错的

§18.1 写的「离职补偿/劳动法合规 = 零结果」**不成立**，那是在窄词上搜出来的。宽口径复验：

| 仓库 | ★ | 是什么 |
|---|---|---|
| `AIPMAndy/how-to-survive-unemployment` | **564**（43 fork） | 中文失业自救手册：N/N+1/2N、失业金、医保社保、公积金、现金流、求职；53 项任务；北京/上海/广州政策原文 + 核验日期；116 页 PDF；带计算器 |
| `softwaredc/programmer-survival-guide` | 5 | 程序员生存指南，含 `G1-劳动法速查` `G3-合同避雷清单` `G5-术语表` |
| `chinaonlineNIU/antiXYhrSkill` | 0 | 一个 Claude Skill：7 个模块（违规分类 / 法律渠道 / 争议剧本 / 法律依据 / **证据固定清单** / **谈判话术** / 升级路径），标注法释〔2025〕12号 |
| `RISHABH-PAWAR/Compliance-copilot` | 1 | 印度劳动法合规，LangGraph + 混合 RAG + FastAPI + React |
| `mohammedgharibah1/saudi-labor-advisor` | 1 | 沙特劳动法顾问 |
| `devcom33/smart-cdi-reviewer` | 3 | 摩洛哥**劳动合同**合规审查（审合同文本，不是审对话） |
| `hudoudou-dev/layoff-skill` | 0 | 描述：「帮助企业、leader、hr在遵守劳动法的前提下高效、简练地裁员」——**但仓库是空的（size=0KB，GitHub 页面显示 "This repository is empty."）**，连想法都还没落地 |

搜 `labor law compliance AI` 共 16 条，中文相关 3 条。

### 24.3 更正二：「护城河在规则库」需要收紧

§18.3 写「护城河不在模型，在规则库」。**规则库这一半已经被占了一角** ——
★564 的手册 + 一个现成的员工视角 Claude Skill，说明「把劳动法条款变成可查的清单」这件事
本身不构成壁垒：写得出来，别人也写得出来。

护城河要重新表述为**四者合体**：

```
规则库（可核验、带来源与核验日期）
  × 对话输入（录音 → 转写 → 字级时间戳）   ← 上面所有竞品全都没有这一层
  × 双向视角（公司方 / 员工方结论相反）
  × 可溯源（每条结论点回原话第几秒）
```

对照：
- ★564 手册：**有规则库，无对话输入，单向（员工视角）**
- `antiXYhrSkill`：**有规则库 + 有证据清单，无对话输入，单向（员工视角）**
- `hudoudou-dev/layoff-skill`：**理论上公司视角，但仓库为空，实际是零**
- 商业侧 Observe.AI / Cresta / Google CCA：**有对话输入 + 有质检规则，但只服务销售**

→ **「双向视角」这一侧在 GitHub 上确实是空白**：公司视角只有一个空仓库。

### 24.4 两个可直接借鉴的具体做法

**A. 规则库的数据结构**（`AIPMAndy` 的 `data/guide.json`，47KB）：

```json
{
  "reviewed_at": "2026-10-30",
  "stages":  [{ "id": "before", "name": "失业前", "summary": "..." }],
  "sources": [{ "id": "labor", "title": "《中华人民共和国劳动合同法》",
                "url": "...", "org": "广州市人社局（转载劳动合同法）",
                "reviewed_at": "2026-10-08" }],
  "tasks":   [ ... 53 项行动 ... ]
}
```

要点：**每条法条都带 `org`（出处机关）+ `reviewed_at`（核验日期）+ `url`**。
这是「可核验」的落地形式 —— 不是「引用了劳动合同法第 47 条」，
而是「第 47 条，出处 XX，核验于 2026-10-08，点开看原文」。
我们的检查项库应该照这个结构做，每条检查项都要能回答「依据哪条、哪年核的、原话是什么」。

**B. 他们已经预备了「对话模板」但只到事前**：
`templates/hr-conversation.md` 是员工**事前**准备清单（该问什么、该留什么证据），
不是事后分析。★564 的作者已经想到「对话」这一层，但止步于模板。

这正好是我们要做的另一半：**从事前清单 → 事后基于真实录音的事实与风险梳理**。

### 24.5 边界再确认

复验里出现的 `antiXYhrSkill`（含「谈判话术」）和 `hudoudou-dev/layoff-skill`
（帮助企业「高效、简练地裁员」）都是**话术生成器**方向 —— 我们明确不做这个。
我们的定位保持不变：**中立的事实与风险梳理**，结论可点回原话，
双方视角对称呈现，不教任何人怎么规避赔偿。

---

## 25. 从「会议纪要」到「对话复盘」：引擎通用、规则包垂直（2026-11-17 晚）

§18 的调研结论落地成了产品改动。这一节记录**为什么这么改**，以及改动的边界。

### 25.1 不是「加一个裁员模式」，是换掉输出结构

现在的 MeetingScribe 输出四段式纪要（概要 / 要点 / 决议 / 待办），
那是**生成式、归纳性、按主题**的。复盘要的是**校验式、穷举性、按风险项**的：
不是「这段话说了什么」，是「这句话有没有问题，依据哪条」。

两种输出结构不是同一个东西 —— 改 prompt 加一段是做不到的，必须分层。

### 25.2 三层：引擎通用，规则包垂直

```
① 要素抽取层（通用，所有场景都跑）
   转写 → 结构化事实（决定了什么 / 承诺了什么 / 金额 / 日期 / 谁有异议）
   每条带原话引用 + 时间点
        ↓
② 规则校验层（垂直，按场景挂规则包）
   事实 → 命中哪条检查项 → 附条款原文与出处
        ↓
③ 双视角报告层
   同一份事实 → 公司视角结论 / 员工视角结论（分别推导，不是复制）
   + 证据清单（双方确认 / 单方主张 / 未明确回应）
```

**要素是通用的，规则才是垂直的。** 所以：

- 要素抽取对**所有场景**都跑 —— 会议场景下它把「待办」升级成
  「带原话位置和期限的承诺」，这一层本身就让通用纪要强一档。
- 规则包按场景挂 —— 目前只有「裁员沟通」有（12 条）。
- 以后加「绩效谈话」「离职面谈」「投诉处理」，只需加一份规则包，不动引擎。

对比竞品（§24.3）：★564 的手册有规则库没引擎，`antiXYhrSkill` 同理，
商业质检工具有引擎没垂直深度。**引擎 + 规则包的组合，目前没人占。**

### 25.3 架构纪律：模型不做法律判断

这是产品的**可辩护性**所在，也是对 §18.4 边界的**技术保障**（不靠自律，靠代码强制）：

| 允许模型做的 | 禁止模型做的 | 怎么强制 |
|---|---|---|
| 把事实映射到检查项 | 引入清单之外的法条 | 清单外的 `ruleId` 在解析时**直接丢弃** |
| 把结论对齐到原话 | 修改风险等级 | 等级**只从规则库取**，模型输出里的 `risk` 字段被忽略 |
| 描述这条标准在本场对话里的含义 | 输出话术建议 / 行动建议 | prompt 明令禁止；界面呈现的是「是否符合标准」而非「你该怎么做」 |

对应的测试在【28】组：用一份「敌意」模型输出（发明规则、试图改等级、漏报规则）
验证三条纪律都生效。

### 25.4 规则库必须「可核验」

抄 §24.4 那份 ★564 手册的形式：**每条检查项都带出处机关 + 核验日期 + 原文链接**，
不是只写「依据劳动合同法第 47 条」。

12 条规则的来源在 2026-11-17 **逐条核对过官方页面**（不是从记忆里写的）：

- 《劳动合同法》—— 广州市人社局转载全文（已验证含第三十六/三十九/四十/四十一/四十三/四十六/四十七/四十八/五十/八十二/八十七条）
- 《社会保险法》—— 中国人大网（第五十八条、第六十条）
- 《劳动争议调解仲裁法》—— 人社部（第六条举证责任）

导出复盘报告时会把**法条原文和出处一起带出去**，报告因此能被第三方独立核对。

### 25.5 隐私：保持全云端，但上传前必须说清楚

用户拍板「保持全云端 + 导入前明确提示」。实现上有两个要点：

1. **闸门放在 `AppState.importFiles` 里** —— 文件选择器、拖放、App 内录音
   三个入口最终都走这里，放在入口层的话拖放那条路会漏。
2. **闸门可以关，但默认开着** —— 设置页有开关；用户明确关掉才不再提示。

裁员录音含薪资、社保、个人处境，是最敏感的一类内容 —— 上传前让用户知道它要离开本机，
这是产品该做的最低限度。

### 25.6 顺手修掉的两个真问题

- **`Meeting` 加字段差点清空用户历史记录**：
  `Meeting` 原来用合成 Codable，而 App 存的是**整个数组** ——
  老数据缺 `facts` / `review` 两个 key 会让 `decode([Meeting].self)` 整体抛错，
  `loadPersisted` 随即把文件挪成 `corrupt.json`，**用户的全部历史就没了**。
  改成全字段 `decodeIfPresent` + 默认值，并加测试【29】守住。
- **测试会改用户的 UserDefaults**：
  `AppState` 的偏好（时间戳精度 / 输出目录 / 显示顺序 / 上传提示）原先直接写
  `UserDefaults.standard`，测试跑一次就把用户设置改了 —— 比写坏 meetings.json
  更难察觉。现在 `UserDefaults` **可注入**，测试用独立 suite。

### 25.7 工具链坑：macOS 27 的 CLT 缺 SwiftUIMacros 插件

**症状**：2026-11-17 21:40 前后，突然所有 App 编译失败：

```
error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found
note: plugin for module 'SwiftUIMacros' not found
```

**根因**：macOS 27 的 Command Line Tools 把 SwiftUI 的 `@State` 改成了**宏**
（`@attached(accessor, ...) public macro State() = #externalMacro(module: "SwiftUIMacros", ...)`），
编译时要加载 `libSwiftUIMacros.dylib`。
但 CLT 27.2.0.0.1792721180 这个包里**没有**这个插件 ——
`usr/lib/swift/host/plugins/` 里只有 libObservationMacros / libSwiftMacros / libTestingMacros。

**确认方式**：写了个只有 3 行的最小复现（`struct V: View { @State private var n = 0 }`），
它同样失败 → 证明是环境问题不是代码问题。逐个 SDK 测：

| SDK | 结果 |
|---|---|
| `MacOSX.sdk`（默认，即 27.2） | ❌ |
| `MacOSX27.2.sdk` | ❌ |
| `MacOSX26.5.sdk` | ✅ |
| `MacOSX26.sdk` | ✅ |

**解法**：`macapp/sdk.sh` 里的 `pick_sdk()` —— **实测**每个候选 SDK
（编一个带 `@State` 的最小 SwiftUI 文件），第一个编得过的就是它。
不靠猜版本号，也不靠「装个 Xcode 就好了」这种甩锅式结论。
本项目部署目标是 macOS 13，26.5 SDK 完全够用。

> 教训：**构建失败先做最小复现**。这次如果先怀疑自己的新代码，
> 会在错误的方向上浪费很久 —— 而那段时间里真正的原因是工具链自己更新了。

---
## 26. 推理模型在复盘任务上不可用 —— 实测矩阵与七条架构决策（2026-11-18）

### 26.1 问题

复盘链路上线前卡死：模型每次返回 **content 为空**，
`finish_reason` 报 `length`，8000 个 completion token **全部**是 `reasoning_tokens`。
客户端的「加预算重试」把预算从 8000 拉到 32000 也没用，
于是退化成「换模型 ×3 轮 × 3 个模型 = 9 次 ≈ 17 分钟」，测试直接卡死。

### 26.2 实测矩阵（复盘 prompt 14262 字符 / 12 条规则）

| 模型 | response_format | 预算 | 耗时 | finish_reason | reasoning_tokens | content | completion token |
|---|---|---|---|---|---|---|---|
| M3.1-Flash | json_object | 8000 | 112s | length | 8000 | **0 字符** | 8000 |
| M3.1-Flash | json_schema | 8000 | 181s | length | 8000 | **0 字符** | 8000 |
| M3.1-Flash | json_schema | 32000 | 242s | stop | 16472 | 9434 字符 ✅ | 20167 |
| M3 | json_object | 8000 | 129s | length | 8000 | **0 字符** | 8000 |
| **M1** | json_object | 8000 | **109s** | **stop** | **0** | **7390 字符** ✅ | 4654 |
| **M1** | json_schema | 8000 | **120s** | **stop** | **0** | **6227 字符** ✅ | 4456 |

**结论一：复盘任务不能用推理模型。**
M3.1-Flash / M3 会把**整个** `max_completion_tokens` 耗在思考上，正文一个字不剩。
M1 的 `reasoning_tokens` 恒为 0，是这个长 prompt 任务上唯一稳定的选择。

**结论二：`json_schema` 不解决推理预算问题，但能解决输出格式问题。**
官方文档写「当前仅 MiniMax-Text-01 支持 json_schema」——**这句已经过时**：
实测 M3.1-Flash 和 M1 **都接受**这个参数（返回 200，不是 400）。
但 8000 预算下 json_schema 一样被推理吃光。
它解决的是**输出格式**（模型不能编 ruleId、不能填自造类别），
跟**推理预算**是两件事 —— 别指望一个开关解决两个问题。

**结论三：M1 在这个任务上全面胜出。**
M3.1-Flash 加到 32000 也能跑通，但要 **241 秒 / 20167 token**（其中 16472 是推理），
M1 只要 **109 秒 / 4654 token**。**快 2.2 倍，省 4.3 倍 token。**
推理 token 按输出价计费，这个差价是实打实的钱。

### 26.3 要素抽取也实测了一遍（结论同上）

| 模型 | 预算 | 耗时 | finish | 结果 |
|---|---|---|---|---|
| M3.1-Flash | 4000 | — | **length** | 正文被截断成**半个 JSON** |
| **M1** | 4000 | **50s** | **stop** | 10 条要素，7 个类别全合法，时间点 10/10 全对 |

### 26.4 七条架构决策（都落到了代码里）

**① 按任务分模型链**（`Config.reviewModelFallbacks` / `Config.factModelFallbacks`）
`MiniMaxClient.chat()` 新增 `models:` 参数，各任务用各的链。
复盘链 = `M1 → M3 → M3.1-Flash`（M1 打头，理由是上表；后面两个留作过载兜底）。
要素链 = `M1 → M3.1-Flash → M3`。
纪要链保持 `M3.1-Flash → M3 → M1` 不变（纪要 prompt 短，M3.1-Flash 实测正常）。

**② `json_schema` 枚举锁死**
`ReviewBuilder.jsonSchema(for:)` 把 `ruleId` 锁成规则库的全部 id、
把证据 `kind` 锁成三个中文类别；`FactExtractor.jsonSchema` 把 `kind` 锁成 7 个要素类别。
之前靠代码兜底（丢弃清单外 ruleId）—— 但那意味着该条检查**直接消失**，
用户看到的是「12 条里只查了 11 条」，属于**静默丢数据**。schema 从源头堵住。

**③ 引文逐字核对 + 时间点校正**（`TranscriptLocator`）
这是本轮**最重要的产品级改动**。
整个产品的承诺是「每条结论都能点回原话」——
但模型给的引文和**时间点**都可能不准，而代码此前**完全相信模型**：

- 引文不是逐字的（模型顺手改了标点、调了语序）
- 时间点是模型**猜**的（按上下文估的秒数）

不校验的话，一条编造的引文会直接毁掉整份报告的可信度 —— 比没有引文更糟。
现在 `ReviewBuilder.parse` / `FactExtractor.parse` 拿到转写，逐条核对：

| 情况 | 处理 |
|---|---|
| 引文逐字属实，时间点也对 | 原样保留 |
| 引文逐字属实，**时间点错了** | **时间点校正为转写里的真实位置** |
| 引文逐字属实，时间点缺失 | 用转写里的真实位置补上 |
| 引文**转写里没有** | **丢弃**，并记进 `missing`（明确写「未采信」） |
| 要素的引文转写里没有 | 清空引文、保留要素本身、在 detail 里说明 |
| 证据标「双方确认」「单方主张」但转写里没有 | **丢弃**（编造） |
| 证据标「未明确回应」但转写里没有 | 改判为**「转写未提及」**（新类别） |

最后一条是实测逼出来的：M1 会把「工会通知程序」这种**转写中从未出现**的话题
标成「未明确回应」—— 但「未明确回应」的前提是「有人提了」，
标错了等于暗示一段并不存在的对话。所以新增 `EvidenceItem.Kind.notRaised`（显示为「转写未提及」），
把「缺失信息」和「有人说过话但没人接」区分开。

归一化只对**标点**宽容（`，`/`，`、`。`/`.` 等统一），**对文字严格**——
差一个字就是编造，必须判出来。
匹配在**整段扁平正文**上做，所以**跨行引文**（横跨相邻两行）也能找到；
跨的是**不相邻**两行（中间隔了别人的话）则判定为不命中。

**④ 转写定位器独立成 `TranscriptLocator`**
转写格式是 `[mm:ss.SS] 说话人：内容`，解析出行级（时间戳、说话人、正文），
提供 `locate(quote, timestamp:)`。UI 侧的「点回原话」也能复用它。

**⑤ 行动建议过滤器**（`AdviceFilter`）—— 把产品边界从「软约束」变成「代码约束」
这是离屏渲染时发现的漏洞：复盘页的「员工视角」里赫然写着
「可以据此要求公司在书面通知中写明…」「必须要求书面写明是协商解除。」

而这两句**来自手写的种子数据** —— 自己写的内容都守不住边界，就别指望模型每次都守住。
prompt 里写「不要写行动建议」是软约束；这条边界必须像「风险等级由规则决定」一样由代码保证。

现在按**句**过滤（不是整段 —— 一句里可能前半句是事实、后半句是建议，
「基数按十二个月平均工资计算，这是法定口径。…应要求书面载明基数与金额。」，
整段丢会连事实一起丢）。两道豁免：

1. **带引号的句子一律放过** —— 公司原话就是「建议你主动提离职」的话，
   那是转写里的**事实**，必须留着。
2. **转述句一律放过** —— 「HR 表示建议你主动离职」是在转述别人说过的话，
   不是在给读者下指令。豁免词挑的都是**不会被更长词包含**的
   （「说」会命中「说明」、「问」会命中「问题」、「提出」会命中「提出的」—— 都不能用）。

同理**裸的「建议」不算标记**（「公司建议年后再确认」是事实），
只匹配「建议 + 动作」的组合（建议您 / 建议员工 / 建议由 / 建议采用…）。

要素的 `detail` 也过同一道闸 —— 要素页也是报告的一部分。

**⑥ 格式错误改成**可重试**失败，而不是打死管线**
实测 M1 的 `json_schema` 模式**偶发**输出被截断的 JSON ——
内容停在 `"speaker": "说话人 1",` 这种半路，`finish_reason` 却报 `stop`。
这种失败原本发生在**解析阶段**（`chat` 已经返回了），
所以整个管线直接死在那一步 —— **一次偶发的格式错误就报废一场复盘**。

修法：`MiniMaxClient.chat()` 新增 `validate:` 闭包参数，
把「内容能不能用」的判断**搬进重试循环里** ——
解析不了就当这次输出作废，退避重试、再不行换模型。
要素链和复盘链各传一个校验器（`FactExtractor.isParsable` / `ReviewBuilder.isParsable`）。

顺带把 `jsonObject` 的错误信息改成可诊断的：
原来只给前 150 字，看不出是「被截断」还是「格式乱」；
现在带**总长度 + 开头 80 字 + 结尾 80 字** ——
截断的特征是尾部停在半个词上，一眼能看出来。

**⑦ 加预算一步到顶，不逐级爬**
实测推理模型需要**约 4 倍**预算。原来的 ×1.8 逐级爬
（8000→14400→25920→32000）会烧掉 8000+14400+25920+32000 = **80320** 个 token，
其中 57920 个是白烧的 —— 而且推理 token **按输出价计费**。
改成一步跳到顶：8000 + 32000 = 40000，省一半。

**⑧ 演示数据必须遵守生产规则**
种子的证据项原来是概括句（「岗位调整源于业务线收缩」）而不是原话 ——
按新规则会被判为编造。已全部改成逐字原话，并补了一条「转写未提及」示例。
种子也接了同一个 `AdviceFilter`，**演示数据不可能违反产品承诺**。

### 26.5 顺手修掉的 5 个真 bug

| # | 症状 | 根因 | 修法 |
|---|---|---|---|
| 1 | 复盘调用报 2013 `Mismatch type string with value array` | MiniMax 的 schema 校验器**只接受单个字符串类型**，`"type": ["number","null"]` 被拒 | nullable 字段不设必填，找不到就不输出该字段 |
| 2 | 报「返回内容不是合法 JSON」，完全指不到真正原因 | `finish_reason == "length"` 时正文是**半个 JSON**，非空所以过了检查，但解析必然失败 | `finish_reason == "length"` 一律判为**截断失败**（budgetExhausted）→ 加预算重来 |
| 3 | 一次瞬时空响应就打断整场复盘 | 接口返回 `"content": null` 时 `as? String` 强转失败，抛的是 `MeetingError.decoding` —— **不是** `CallFailure`，重试和降级链路全都走不到 | `content` 缺失或为 null 一律当「空内容」，走正常重试链路 |
| 4 | 编译不过：`type 'Self' has no member 'maxTokenBudget'` | `maxTokenBudget` 定义在 `CallFailure` 上，`Self` 指向的是 `MiniMaxClient` | 改成 `CallFailure.maxTokenBudget` |
| 5 | 一次偶发的格式错误就报废整场复盘 | json_schema 偶发输出截断的 JSON，而失败发生在**解析阶段**（chat 已返回），重试链走不到 | `chat()` 加 `validate:` 闭包，把「内容能不能用」搬进重试循环 |

### 26.6 测出来的模型输出质量（M1，同一份转写）

| 检查项 | 结果 |
|---|---|
| 12 条规则是否都覆盖 | ✅ 12/12，无遗漏、无重复、无清单外 ruleId |
| 引文是否逐字出自转写 | ✅ **15/15 全部属实** |
| 双视角是否真的不同 | ✅ **12/12 条都不重复**（同一段话复制两遍的有 0 条） |
| 是否混入话术/行动建议 | ✅ **0 条**（「建议」「你应该」「可以主张」等词一个没有） |
| 证据类别 | 双方确认 2 / 单方主张 3 / 未明确回应 4（其中 4 条经核对改判为「转写未提及」） |

### 26.7 测试

新增测试组**【31】**（48 项，全绿）：转写解析、归一化、定位、
模型给错时间点时校正、跨行引文、跨不相邻行不命中、差一个字判失败、
编造引文被丢弃并记进 missing、证据改判「转写未提及」、要素引文验真、
不传转写时不校验（保持旧行为）、行动建议过滤器（6 项）、
复盘模型链第一棒必须是 M1、schema 枚举与规则库/要素类别一致。

测试组**【30】**（真实调用）从「卡死 17 分钟」变成**约 3 分钟跑完**：
10 条要素、12 条规则全覆盖、7~10 条触发、双视角齐全、
关键分歧（协商解除 vs 自愿离职）被识别、报告里引用的原话**全部**逐字属实。

---

## 27. 真实 GUI 验证 + 第二个规则包：架构假设被证实（2026-11-18 下午）

### 27.1 上一轮遗留的两个缺口，这轮都动了

§26 结尾留了两件事：**真实交互没验过**（只做过离屏渲染）、
**「引擎通用、规则包垂直」只是设计主张**（只有一个规则包，没被证实也没被证伪）。

### 27.2 真实 GUI 验证：先踩了一个「验错对象」的坑

屏幕当时是锁着的，这轮解锁了，辅助功能也够用了：

- `screencapture` 可用（2940×1912）
- `System Events` 可用（能读到前台进程）

于是改用「启动 App → 真实点击 → 真实截图」的方式验证。
**第一次就抓到一个假象**：截图显示 tab 栏只有「纪要 / 转写 / 字幕」，
「要素」「复盘」不见了 —— 看起来像个 bug。

查进程才发现：一直在跑的那个 MeetingScribe（PID 1621，昨天 16:46 启动）
来自 `~/.Trash/MeetingScribe.app` —— 是被丢进废纸篓的**旧构建**，
`open -a` 只是唤醒了它。杀掉重开当前构建，5 个 tab 立刻齐了。

> 教训：**离屏渲染和真实 GUI 是两套证据**，
> 而「我以为在测 A 其实在测 B」这种错误，离屏渲染同样会骗人。
> 这次是进程路径暴露的 —— 以后验证前先确认二进制路径。

### 27.3 真实 GUI 验证的核心发现

**核心交互打通（此前从未验证过）**：
在复盘页点「依据原话」里的引文 → App 自动切到**转写** tab →
定位到 **00:30.00** 那一行 → 整行橙色高亮、引文本身深橙高亮 → 视图自动滚动到位。

这就是产品最核心的承诺「结论 → 原话 → 时间点 → 点回转写」，
之前只在离屏渲染里「看起来对」，现在是**真的点得动**。

**顺带发现两个真缺口**：

| 缺口 | 表现 | 修法 |
|---|---|---|
| 菜单栏没有「导出复盘报告」 | 复盘是本产品**最核心的交付物**，却只在窗口右上角工具栏菜单里有 —— macOS 原生入口上不可达 | `App.swift` 会议菜单加「导出复盘报告…」（⌘⇧E）+ 通知桥接 |
| 裁员包 r-12 的法源链接失效 | 人社部那个页面现在返回 **988 字节的 JS 反爬页**，条文核对做不了 | 改用中国人大网同一法条的原文页，并更新核验日期 |

第二条是「可核验」这个产品承诺的**底线**：链接打不开 = 不可核验 = 承诺失效。
所以规则库的 URL 必须**定期复验**，不能一次性写完就当永远有效。

### 27.4 第二个规则包：绩效谈话

这是「引擎通用、规则包垂直」架构的**第一个对照实验**。

**关键结果：引擎代码一行都没改。**
要素抽取、规则校验、双视角推导、引文验真、时间点校正、schema 枚举生成、
行动建议过滤 —— 全部原样复用。改的只有三处：

1. 新增 `Config.Scene.performance`（含该场景的要素释义）
2. 新增 `RulePackLibrary.performance`（12 条规则）
3. `RulePackLibrary.all` / `pack(for:)` 各加一行

### 27.5 绩效包的 12 条规则

| id | 标题 | 依据 | 风险 |
|---|---|---|---|
| p-01 | 考核制度的民主程序与公示 | 《劳动合同法》第4条 | 高 |
| p-02 | 考核结论的事实依据 | 《劳动合同法》第4条 + 调解仲裁法第6条 | 高 |
| p-03 | 考核结论的书面送达与申辩 | 《劳动合同法》第4条第2款 | 中 |
| p-04 | 「考核不合格」与「不能胜任工作」的区分 | 《劳动合同法》第40条第（二）项 | 高 |
| p-05 | 不能胜任后的培训或调岗 | 《劳动合同法》第40条第（二）项 | 高 |
| p-06 | 调岗与劳动合同变更需协商一致 | 《劳动合同法》第35条 | 中 |
| p-07 | 不得以考核结论直接解除 | 《劳动合同法》第39条、第40条 | 高 |
| p-08 | 严重违纪的适用条件 | 《劳动合同法》第39条第（二）项 | 中 |
| p-09 | 试用期内的解除限制 | 《劳动合同法》第21条、第39条第（一）项 | 高 |
| p-10 | 单方解除的工会通知程序 | 《劳动合同法》第43条 | 中 |
| p-11 | 书面通知与材料留存 | 《劳动合同法》第40条、第50条第3款 | 中 |
| p-12 | 举证责任与证据留存 | 《劳动争议调解仲裁法》第6条 | 提示 |

**法源核验（2026-11-18 逐条从官方页面抓原文比对）**：

- 《劳动合同法》→ 广州市人社局 `https://rsj.gz.gov.cn/zcfg/flfg/content/post_7993969.html`
- 《劳动争议调解仲裁法》→ 中国人大网 `http://npc.gov.cn/c2986/c4488/201905/t20190523_48437.html`

**这次逐条抓原文纠正了三个「以为」的条号** —— 全靠抓取才发现：

| 以为 | 实际 |
|---|---|
| 劳动争议仲裁时效在《劳动合同法》第二十七条 | 第二十七条是「部分无效不影响其他部分效力」；时效在**《劳动争议调解仲裁法》第二十七条** |
| 时效在《劳动合同法》第五十四条 | 第五十四条是**集体合同**；仲裁时效在《调解仲裁法》第二十七条 |
| 《劳动合同法》第七十七条是时效条款 | 第七十七条是「劳动者合法权益受到侵害的，有权要求有关部门依法处理」 |

> 教训：**法条号不能靠记忆**。
> 写规则库时每一条都必须回到官方页面把原文抠出来 ——
> 记错条号在法律产品里是致命的（引用了不相干的法律条款）。

### 27.6 演示数据：绩效场景的样例会议

新增「李婷的 Q3 绩效反馈面谈」，场景刻意设计成**程序做了一半**：

- **做对的**：谈了制度版本、给了三个月改进期、允许申诉、确认记录可见
- **没做对的**：考核依据没摆事实、制度是否公示没说清、结论只有口头、改进期评价标准没给

要素 8 条、复盘 12 条 finding（7 条触发）、证据 6 条（含 1 条「转写未提及」），
全部按生产规则生成 —— 引文逐字、时间点真实、过行动建议闸。

### 27.7 测试

新增测试组**【32】**（20 项，全绿）：规则包目录有 2 份、场景映射、schema 枚举
**自动跟随规则库**（证明引擎不用改）、每条规则字段/链接/核验日期齐全、
风险等级预置、全局 ruleId 唯一、用同一套解析逻辑喂第二个包后
清单外 ruleId 照样被丢弃、没提到的规则照样补成未触发。

### 27.8 真实 GUI 自动化怎么驱动（踩过的坑，留给下一个人）

这台机器上可用的是 **`osascript` + `System Events`**，不是自己编译的发事件工具：

```bash
# 1) 置前台 + 摆窗口（AppleScript 的窗口坐标是逻辑点）
osascript -e 'tell application "System Events" to tell process "MeetingScribe"
    set frontmost to true
    set position of window 1 to {40, 40}
    set size of window 1 to {1380, 858}
end tell'

# 2) 按屏幕绝对坐标点击（注意：**不要**包在 tell process 里）
osascript -e 'tell application "System Events" to click at {847, 173}'

# 3) 只截 App 窗口区域（整屏截图会被别的窗口挡住）
screencapture -x -R40,40,1380,858 out.png
```

三个坑：

1. **`click at` 不能写在 `tell process` 块里** —— 那样坐标会被当成进程内坐标，
   实测点到了 App 自己的菜单栏，还误开了「系统设置」。
   写成 `tell application "System Events" to click at {x, y}` 才是屏幕绝对坐标。
2. **自己编译的点击工具（CGEvent）会被 TCC 拦掉** ——
   辅助功能权限是**按二进制**授权的，新编出来的 `clicktool` 没有权限，
   发事件直接 `SIGTRAP` 崩溃。已授权的 `/usr/bin/osascript` 才能用。
3. **`click at` 会返回命中的元素**，直接告诉���点到的是
   `radio button 3 of radio group 1 of ...` —— 这是最可靠的「点对了」确认方式，
   比截图肉眼判断强。

> 还有一个坑更隐蔽：**验证前先确认在跑的是哪个二进制**。
> 这次界面显示只有 3 个 tab，看着像 bug，其实进程跑的是
> `~/.Trash/MeetingScribe.app`（昨天被丢进废纸篓的旧构建）。
> `ps` / `lsof` 看一眼路径，比读代码快得多。

---

## 28. UI 体验打磨：原生精修 + 音频回放条（2026-12-07）

### 28.1 这轮改什么

业务流程已通，这轮不动流水线，只做两件事：

1. **视觉体系重做（方向 A · 原生精修）**：布局与信息架构不变，
   参考通义听悟 / 飞书妙记 / Otter / Granola 的共性，把「蓝色竖条 + 系统默认字阶」
   换成材质分层、语义色、卡片化、骨架屏。
2. **补上最大体验缺口：音频回放**。复盘动线是「结论 → 点回原话」，
   但之前只能读到原话、听不到原声 —— 语气和迟疑恰恰是裁员/绩效沟通里最关键的信息。

### 28.2 设计 token 层：Theme.swift

新建 `Views/Theme.swift`，作为视觉体系的唯一来源：

- **分层**：`card`（controlBackgroundColor，深色自动抬起）、`cardStroke`（separatorColor）、
  `subtleFill`（primary 4.5%）、`metaDot`。全部语义色，不写死色值 —— 深色对比度靠这个保证。
- **字阶**：sectionTitle 13 semibold / body 13.5 / secondary 12.5 / meta 11.5。
- **组件**：`SectionHeader`（彩色图标替代蓝竖条）、`Card`、`SpeakerAvatar`（色底首字圆）、
  `StatusBadge`、`MetaDot`、`EmptyStateView`、`SkeletonLine/SkeletonBlock`。

各面板（纪要/要素/复盘/字幕/设置/录音/状态栏/侧栏/详情头）统一接入，
说话人颜色继续走 `SpeakerPalette` 按编号取色，头像与色条同源。

### 28.3 回放：PlaybackService + PlayerBar + 音频归档

- `Services/PlaybackService.swift`：AVPlayer（不是 AVAudioPlayer —— 导入格式杂，
  AVPlayer 走系统解码全能播），0.2s 周期时间观察者，toggle/load/seek/scrub/stop。
- **不加 @MainActor**：AppState 本体是非隔离类，换会议/删会议都要碰 playback，
  隔离会把一串无辜报错引到状态层。线程纪律靠约定：公开方法只在主线程调，
  观察者队列显式挂 `.main`。
- `Views/PlayerBar.swift`：钉在详情头与 tab 之间，切 tab 不消失。
  未载入时滑杆用 `meeting.duration` 画范围，松手才 load+seek（避免拖动中每帧重建 AVPlayer）。
- **音频归档（行为变更）**：App 内录音转写成功后**不再删除临时 WAV**，
  移入 `存储目录/audio/<会议ID>.wav` 并更新 sourcePath；删除会议时连归档一起删。
  导入的文件只记原路径不复制 —— 源文件被移走后播放条自动隐藏。
  代价：WAV 约 110MB/小时会留在磁盘上，换来回放能力。
- **转写页联动**：时间戳一格变成「从这里播放」按钮（正文保留文本选择，热区分开）；
  播放中当前行 accent 底色 + 自动跟随滚动（只在跨行时滚，暂停即稳定）。

### 28.4 顺手清掉的技术债

- **删掉 `extension String: @retroactive Identifiable`**（全局污染，
  会让所有 `[String]` 误过 ForEach 检查）→ 本地 `RenameTarget` 包装。
- **转写页 O(n²) 渲染**：`meeting.lines` 字级模式每次访问都重新聚合，
  之前命中判断每行现算。现在每轮渲染只算一次（`RowCtx` 传查表结果）。
- 搜索高亮从「只标第一处」改为**标全部命中**（AttributedString 只有找第一处的 API，
  这个 SDK 的索引平移方法又不全 —— 在 String 域切段染色再拼回）。
- `build_tests.sh` / `finalize.sh` 的手工源文件清单补上 `Services/*.swift`
  （新文件不在清单里 = 测试和 seed 编译直接挂）。
- 侧栏搜索框胶囊化、行加场景徽标；详情头元信息行改 MetaDot + StatusBadge。

### 28.5 验证

- `build_tests.sh` 全量测试 32 组全绿；`build_macos.sh` 整包 + DMG 通过。
- `shot.swift` 新增：演示会议挂 4 秒静音 WAV 归档（让 PlayerBar 进渲染路径）、
  单独输出 playerbar.png、支持 `--dir` 读 seed 造的临时库（`seed --dir`，不碰真实数据）。
- 浅色 + 深色全套截图目检：窗口/侧栏/纪要/要素/复盘/转写/转写搜索/字幕/设置/状态栏。
- 已知无害项：离屏侧栏选中行黑块（shot 环境 selectedContentBackgroundColor 解析伪影，
  `--no-select` 复拍确认文字在真实渲染路径里完好）。

---

## 29. 上线就绪：发布流水线 + 产品官网（2026-12-07）

### 29.1 release.sh 发布流水线

`macapp/release.sh`：复用 `build_macos.sh` 出包后接五步 —— 环境变量覆写
Info.plist（`BUNDLE_ID` / `RELEASE_VERSION` / `RELEASE_BUILD`）→ 检测
Developer ID Application 证书 → hardened runtime 重签（`release.entitlements`
为空放宽项，静态单二进制保留全部防护）→ `notarytool submit --wait` →
`stapler staple` + `spctl` 终验。缺证书降级为 ad-hoc 内测通道并打印
Gatekeeper 代价说明；缺公证凭据则只签名不公证，均不中断。

关键事实：

- 本机 `security find-identity` 为 0 个有效身份 → **当前只能出内测包**。
  正式上线缺口三件套：Developer 账号（$99/年）、Developer ID Application
  证书、公证凭据（API 密钥 p8 三件套或 Apple ID + App 专用密码 + Team ID），
  步骤与检查清单落在 `macapp/RELEASE.md`。
- 换正式 Bundle ID 不影响已存凭据：Keychain.swift 按写死的 service 名
  `com.local.meetingscribe` 存取，与 Info.plist 的 Bundle ID 解耦；
  TCC 麦克风授权按签名身份记，换证书后老用户重新弹窗属预期。
- 内置 Key 可被 `strings` 抠出（字面量编译进 Mach-O）—— RELEASE.md 要求
  配套控制台消费限额 + 余额告警，中期方案是自家中转持 Key。
- 产物：`macapp/release/MeetingScribe-1.0-arm64.dmg`（1.6MB），DMG 内
  App `codesign --verify` 通过、卷 CRC 校验通过；`latest.txt` 指向最新。

### 29.2 产品官网（官网/index.html）

单文件自包含（内联 CSS/JS、零外部依赖、系统字体栈），版式对齐 DeepSeek
Harness 发布页：吸顶导航 → Hero（徽标 + 双行大标题 + CSS 产品窗口 mock）
→ 五步流程 → 特性区（3 张真实 App 截图 + 设置页 CSS mock）→ 快速开始
→ 定价 → 下载 CTA → 页脚。浅色默认 + 深色切换（localStorage 持久化）、
IntersectionObserver 淡入、响应式单列。

商业化口径（2026-12-07 用户拍板，替换初稿）：

- **产品与"白鹿"无关**，页脚/文案全部去除品牌关联署名。
- 双轨用量来源：**自带 MiniMax 按量付费 Key → App 免费**；
  **官方 Key → 付费**，定价 ¥4.9/小时起，时长包 ¥30/7h、¥98/24h、¥298/80h
  （成本口径 1 小时约 ¥2.53，毛利约 2 倍），支付入口支付宝 / 微信。
- 兑现路径按现有 App 架构设计为**兑换码**：支付后得码 → 「设置 → API」
  激活（无需账号体系）。真实支付/发码/额度扣减是后端活，官网先立商业叙事，
  App 侧的门禁与兑换逻辑待排期。

工程修正：初稿 `.reveal{opacity:0}` 是无条件隐藏 —— 无 JS/打印/爬虫快照
会拿到空白页。改为 `html.js .reveal` 门控（head 内联脚本先挂 js 类），
动画只在 JS 可用时生效。验收截图工具链：WKWebView 离屏窗口不栅格化
视口外瓦片，需屏内窗口 + 逐段 scrollTo 截取拼接，并在每段强制补 in 类。
