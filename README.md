# MeetingScribe

会议 / 头脑风暴录音 → **带说话人分离的转写稿** + **结构化会议纪要**（Markdown）。

原生 macOS App（`MeetingScribe`），`.dmg` 约 1.5MB，无需安装任何依赖。

---

## 快速开始

```bash
cd 录音识别总结/macapp
bash build_macos.sh          # 编译 + 打包
open .build/MeetingScribe.dmg
```

把 App 拖进「应用程序」即可。

**发布打包**（签名 + 公证流水线）：

```bash
bash release.sh              # 构建 → Developer ID 签名 → DMG → 公证装订（缺条件自动降级）
```

产物在 `release/MeetingScribe-<版本>-arm64.dmg`。本机暂无 Developer ID
证书，当前走的是 ad-hoc 内测通道；正式上线缺口与补齐步骤见
[`macapp/RELEASE.md`](macapp/RELEASE.md)。

**API Key**：需要一个**按量付费 API Key**（在 [开放平台 → API Key](https://platform.minimax.cn/console/keys) 创建）。
把 Key 存到本地，构建时会自动注入：

```bash
bash Tools/save_key.sh sk-你的key     # 写入 ~/.meetingscribe/api_key（权限 600）
```

或者用环境变量 `MEETINGSCRIBE_API_KEY=sk-xxx bash build_macos.sh`。
想换 Key，在 App 的「设置 → API」里覆盖（存 macOS 钥匙串，优先级最高），
点「**测试连接**」可以立刻确认这个 Key 能不能用 —— 一次极小的请求，几厘钱。

> ⚠️ **别用订阅套餐 Key（`sk-cp-` 开头）**。见下面「两种 Key 不能混用」。

---

## 功能

| | |
|---|---|
| **录音** | 原生 `AVAudioRecorder`，实时电平表 + 计时 |
| **导入** | 拖放（**整个窗口**都能接）/ 文件选择器，支持 m4a / mp3 / wav / aac / aiff / flac / opus / ogg |
| **批量** | 一次导入多个，**排队依次处理**（严格串行，不打爆接口并发上限） |
| **搜索** | 侧栏搜标题 / 文件名 / 说话人名 / **转写正文**；转写页内还有全文搜索（命中高亮 + 上/下一个）|
| **排序** | 最近优先 / 名称（中文按拼音）/ 时长 |
| **转写** | 带时间戳和说话人分离；**句级 / 字级可切**（设置里改）；默认**紧凑模式**，一屏能读十几行 |
| **显示顺序** | 转写页可切「**时间顺序** / 按说话人」，默认时间顺序 —— 事后复盘要能顺着时间线读 |
| **重命名 / 删除** | 会议条目和说话人都可改名、删除（侧栏右键 / 双击 / 工具栏「更多」），删除有二次确认 |
| **纪要** | 概要 / 讨论要点 / 决议事项 / 待办事项（表格）；**5 种场景**（会议 / 头脑风暴 / 访谈 / 绩效谈话 / 裁员沟通），导入后也能在标题旁单独切换 |
| **复盘** | 裁员 / 绩效场景带规则包：逐条对照法条、公司与员工双视角、引用原话一键跳到转写；按风险筛选、目录跳转，默认只显示触发项 |
| **回放** | 详情页常驻播放条：播放 / 暂停、±15 秒、拖动进度；**点转写行左侧时间戳从该句播放**，播放中当前行高亮并自动跟随滚动。App 内录音转写成功后自动归档原声（`音频归档`，导入的文件用原路径，源文件移走后播放条自动隐藏）|
| **字幕** | 由转写内容**本地生成 SRT**（不额外调识别）；界面按条目阅读，可切原始 SRT 核对格式 |
| **复制** | 纪要、待办、转写一键复制**纯文本**（不带 Markdown 标记，直接粘到微信 / 邮件）|
| **导出** | Markdown 纪要 / 完整转写 / SRT 字幕，存到「文稿」；可**一次导出多场会议**（合并成一个文件）|
| **长录音** | 自动切片（按静音点断开）+ 跨片说话人对齐 |
| **断网** | 转写稿先保存，联网后点「重试生成纪要」，不用重新识别 |
| **抗抖动** | 服务端过载自动**重试**（1/2/4 秒退避）+ **自动降级模型**（M3.1-Flash → M3 → M1）|
| **状态栏** | 底部常驻：连接状态 / **实际使用**的模型 / 队列数 / 时长 / 字级标记 / 场景 |
| **深色模式** | 跟随系统 |

### 快捷键

| 快捷键 | 作用 |
|---|---|
| `⌘O` | 导入录音文件 |
| `⌘F` | 搜索会议（聚焦侧栏搜索框） |
| `⌘⇧F` | 在转写中搜索（聚焦转写页搜索框） |
| `⌘E` | 导出当前会议的 Markdown 纪要 |
| `⇧⌘R` | 重新生成纪要（转写已完成，只重跑摘要） |
| `⌥⌘R` | 重新转写（重新识别音频） |
| `⌘⌫` | 删除当前会议（有二次确认） |


### 字级时间戳

设置 → 通用 → 时间戳精度，可选**句级**或**字级**。

- **句级**：每段一句话。段落少、好读，纪要抽取也更准。
- **字级**：每个字/词单独打时间点（中文按字、英文按词），能精确定位到原话。
  转写页聚合成可读的句子行；关掉紧凑模式后展开一行，能看到每个字自己的时间点。

代价要说清楚：1 小时中文会议在字级下约 1.5 万个片段。
所以界面显示、字幕导出、送去生成纪要的文本，**都会先聚合成句子行** ——
既不撑爆界面，也不撑爆 LLM 的 prompt。

### 转写页的显示顺序

工具栏右侧可切「**时间顺序** / 按说话人」。

- **时间顺序**（默认）：顺着「谁在第几分钟说了什么」往下读。事后复盘就靠这条时间线，
  说话人标签只在**换了人**的时候出现，不会满屏都是标签。
- **按说话人**：想看「这个人一共说了什么」时用，按首次出现顺序分组。

选择会被记住，下次打开还是你上次用的那种。

旁边的「紧凑 / 展开」按钮控制行距和字级时间摘要：默认紧凑，一屏能多读十几行；
需要核对每个字的时间点时再切到展开。

### 场景与复盘

场景决定纪要口径、要素口径，以及**要不要出复盘报告**：

| 场景 | 纪要 / 要素 | 复盘（规则包） |
|---|---|---|
| 会议 / 头脑风暴 / 访谈 | ✅ | — |
| 绩效谈话 | ✅ | ✅ 绩效考核规则包 |
| 裁员沟通 | ✅ | ✅ 解除劳动关系规则包 |

- **设置 → 通用 → 场景** 是**新导入会议**的默认值，选择会持久化。
- 每场会议可以在标题旁的**场景标签**里单独切换。选错场景不用重新导入：
  切换会用已有转写重新跑文本分析（约几分钱），**不重新识别音频**。
- 切换前会明确提示「当前派生内容会先清空」；新分析失败时显示「待生成」，
  不会把旧场景的旧结论挂在新场景下面。
- 复盘页默认只显示**已触发**的检查项，顶部可按高 / 中 / 低 / 提示筛选；
  「目录」可以直接跳到某条规则，「显示未触发项」用来核对覆盖范围。


### 改名和删除

| 对象 | 怎么操作 |
|---|---|
| **会议** | 侧栏条目**双击**改名，或右键 → 重命名 / 删除；工具栏「更多」菜单也有 |
| **说话人** | 转写页说话人旁的 **⋯** 菜单 → 重命名 / 让 AI 推测角色 / 删除此说话人 |

删除说话人会移除他的全部发言，并把剩余说话人**重新连续编号**（不会出现 S1、S3 这种断号）；
自定义名字跟着编号一起迁移，不会错位到别人头上。

---

## 关于识别

识别和纪要**都走 MiniMax 云端 API**，录音会离开本机。

- 语音识别：`POST /v1/speech_to_text`，模型 `asr-1.0`
- 纪要生成：`POST /v1/text/chatcompletion_v2`，模型 `MiniMax-M3.1-Flash`

官方单价（[定价概览](https://platform.minimaxi.com/docs/pricing/overview)，
2026-11-17 核对）：

| 项目 | 单价 |
|---|---|
| 语音识别 ASR | **¥2.50 / 小时** |
| M3.1-Flash 输入 | ¥1.00 / 百万 tokens |
| M3.1-Flash 输出 | ¥4.00 / 百万 tokens |

官方给的字符比：**1600 中文字符 ≈ 1000 tokens**。

### 一场会议到底多少钱

按 App 的实际调用链算（转写 → 跨片说话人对齐 → 分块摘要 → 合并摘要）：

| 场景 | ASR | 纪要 LLM | 合计 |
|---|---|---|---|
| 一次端到端测试（13 秒夹具） | ¥0.009 | ¥0.003 | **¥0.01** |
| 15 分钟会议 | ¥0.63 | ¥0.01 | **¥0.64** |
| 30 分钟会议 | ¥1.25 | ¥0.01 | **¥1.26** |
| **1 小时会议** | **¥2.50** | **¥0.03** | **¥2.53** |

**ASR 占了 98.8%**，纪要那一堆 LLM 调用加起来才 3 分钱。
所以控制成本看的是**录音时长**，不是纪要写得多细。

> 字幕**不额外收费** —— 早期版本为了生成 SRT 会把同一段音频再识别一遍，
> 等于把 ASR 费用翻倍（1 小时 ¥2.50 → ¥5.00）。
> 现在字幕直接由已转写的片段本地生成，**每场会议省 ¥2.50**。

**实测单次纪要调用的 token 用量**（13 秒夹具的真实响应）：

| 模型 | prompt | completion | 其中推理 | 单次成本 |
|---|---|---|---|---|
| MiniMax-M3.1-Flash | 463 | 704 | **489** | ¥0.0033 |
| MiniMax-M1 | 637 | 579 | **0** | ¥0.0030 |

两个值得记下的事实：

- **推理 token 按输出价计费**。M3.1-Flash 写 215 token 的正文，思考却花了 489 token ——
  思考的部分是正文的两倍多，全按 ¥4.00/百万算。
  这也是为什么 `max_completion_tokens` 给小了会返回空字符串（额度被思考吃光）。
- **M1 不产生推理 token**，同样的活成本几乎一样（¥0.0030 vs ¥0.0033）。
  也就是说**降级到 M1 不会让成本变高** —— 纪要那三毛钱本来就不是成本大头。

**实测一轮完整冒烟测试 = ¥0.04**（控制台余额 14.35 → 14.31，2026-11-17）。
170+ 项断言里只有 1 次 ASR + 5 次 LLM 调用会花钱，其余全是本地逻辑。

**充值**：[MiniMax 开放平台充值页](https://platform.minimax.cn/user-center/payment/balance)
（余额在 [API 用量页](https://platform.minimax.cn/console/consumption-detail) 看）。
ASR 无免费额度，必须充值。平台支持**余额预警**，建议在账户里设一个 ——
余额耗尽时正在跑的任务会直接失败。

### 两种 Key 不能混用（充值了还是报 1008 的原因）
开放平台上有**两套互不相通**的 Key，混用就会出现「明明刚充了钱，还是报余额不足」：

| | **按量付费 API Key** | **订阅套餐 Key（M Plan）** |
|---|---|---|
| 长相 | `sk-...` | `sk-cp-...` |
| 扣的是 | 账户钱包余额（现金 + 代金券）| 订阅套餐的额度池（每 5 小时刷新）|
| 能调 ASR（转写） | ✅ | ❌ |
| 能调纪要 LLM | ✅ | ❌（只给 Coding Plan 那几款模型）|
| 在哪创建 | [console/keys](https://platform.minimax.cn/console/keys) | [console/plan](https://platform.minimax.cn/console/plan) |

控制台原话：「**按量付费/资源包 API Key 与订阅套餐 API Key 分开管理**」
「**订阅 Key 与按量付费 API Key 不可互换**」。

**排查过的一个真实坑**（花了三轮才定位，记在这免得重蹈）：

- 现象：充值 ¥15 代金券到账（账户可用额度 ¥15.00），调接口仍然 `1008 insufficient balance`。
- 原因一：用的 Key 是 `sk-cp-` 订阅套餐 Key —— 它查的是订阅额度池，跟账户钱包余额无关。
- 原因二：该账户的 M Plan 订阅**已过期**（控制台显示「您的订阅已经过期」「当前订阅：未订阅」）。
- 原因三：这个账户当时**一个按量付费 API Key 都没建**（[API Key 页](https://platform.minimax.cn/console/keys)显示「暂无 API Key」）。

所以正确姿势是：充值 → 建一个**按量付费** API Key → 存到 `~/.meetingscribe/api_key` →
在「设置 → API」点「测试连接」确认。

> App 现在会**主动识别订阅套餐 Key**：设置页顶部直接写明「这是订阅套餐 Key，
> 不能用于转写和纪要调用（会返回 1008）」，构建脚本也会打印同样的警告。
> 不用再靠猜。

### 模型会过载，App 会自己扛

2026-11-17 实测：主力模型 `MiniMax-M3.1-Flash` 在高峰期持续返回
`2064 服务集群负载较高`（HTTP 529 `overloaded_error`）——
**连续 6 次请求、间隔 10 秒全挂**，而同一时刻 `MiniMax-M1` 完全正常。

官方错误码表对 2064 给的处理办法就是「**请稍后重试**」，
一场会议要发好几次 LLM 请求（分块摘要 + 合并 + 跨片说话人对齐），
撞上一次瞬时故障整场就报废，所以 App 必须自己扛：

| 机制 | 做法 |
|---|---|
| **重试** | 退避 1 秒 → 2 秒 → 4 秒，每个模型最多 3 次 |
| **模型降级** | M3.1-Flash → M3 → M1，按「质量递减、可用性递增」排 |
| **换模型的条件** | 模型下线（2069）/ 套餐不支持（2022、2061、2068）才换 —— 过载是重试，不是换模型 |
| **ASR 的重试更保守** | 只在「请求**肯定没被处理**」的错误上重试（过载 / 限流 / 服务暂不可用）。超时类（1001、2066）**不重试** —— 请求可能已经处理完并扣过费了，再发一次就是重复付费 |
| **如实显示** | 状态栏显示**实际用的**模型，降级时变成橙色并有 tooltip 说明 |

顺带记录两个模型层面的坑：

- **推理模型会先扣 token 额度**。M3.1-Flash 是推理模型，`max_completion_tokens`
  里要先扣 `reasoning_tokens`。给小了会出现「模型思考完，正文额度没了 → 返回空字符串」。
  实测 `max=16` 时就踩到（`max=20` 正常）。现在自检用 256、纪要用 6000，
  并且**空内容一律当作失败**走重试/降级，不当成功返回。
- **老模型已下线**。`MiniMax-M2.7` / `M2.5` / `M2.1` / `M2` 都返回 `2069 模型已下线`，
  兜底链里不能有它们。


---

## 两个实测结论（影响使用）

### 1. 录音存 WAV 不存 m4a

同一段三说话人音频：

| 格式 | 识别出的说话人数 |
|---|---|
| WAV（16kHz 单声道，无损） | **3 人** ✅ |
| AAC（22kbps） | 2 人 ❌ |

有损压缩损伤了声纹特征，speaker diarization 会漏人。
代价是体积：约 110 MB/小时。480 秒的切片约 14.6 MB，仍在接口 50MB 限制内。

**注意：转成 WAV 救不回已经丢掉的声纹。** 转成 WAV 只解决**体积和格式**
（比如 48kHz 立体声 300 秒就有 57MB，会撞上接口 50MB 上限），
不解决画质 —— 压缩时丢掉的特征变不回来。
要准确分离说话人，请用 App 内录的 WAV，或提供无损源文件。


### 2. 长录音的说话人对齐靠 LLM 判断

切片后每片的说话人编号是独立的（片1 的 S1 和片2 的 S1 可能不是同一人）。
实测三种方案：

| 方案 | 结果 |
|---|---|
| 按出现顺序重编号 | 同一人被分到不同编号 ❌ |
| 文本相似度 | 相似度仅 0.10–0.37，区分度不足 ❌ |
| **让 LLM 判断对应关系** | 完全正确 ✅ |

所以跨片对齐是一次额外的 LLM 调用。**局限**：本质是文本语义推断而非声纹比对，
两人说话内容高度相似时可能判错。

---

## 已知限制

- **录音内容上传到 MiniMax** —— 涉密会议请谨慎
- **ASR 单次上限 500 秒 / 50MB** —— 超过由 App 自动切片
- **导入的有损文件可能少分一个说话人** —— 手机录的 m4a 属于这类，客户端无法修复（见上）
- **长音频可能多切出说话人** —— 实测同一内容重复 26 遍时，27s 识别 3 人、490s 识别 4 人
- **说话人只能匿名编号** —— API 不支持指定人数或命名，App 里手动改或让 AI 推测
- **MiniMax 的主力模型会排队** —— 实测高峰期 `MiniMax-M3.1-Flash` 连续 6 次请求全挂
  （2064 服务集群负载较高）。App 会自动重试并降级到 M3 / M1，但极端情况下
  仍可能失败；纪要生成本身也会因降级而质量下降
- **`.dmg` 分发给他人会被 Gatekeeper 拦** —— 需 Apple Developer ID + 公证，本机无证书
  （本地构建 + ad-hoc 签名不带 quarantine，双击即开不受影响）
- **只能用自己的 MiniMax 账号** —— App 没有账号体系，每个用户自己填 API Key，各付各的钱。
  顺带一提：官方明确要求「请勿将密钥写入客户端代码」，
  而构建脚本把 Key 编进二进制这件事本身就是个隐患 —— **别把 `.dmg` 发给别人**，
  里面的 Key 会被别人白嫖，MiniMax 也可能因此自动禁用你的 Key。
  自己用没问题；真要分发，必须改成「首次启动让用户填 Key」。


---

## 目录结构

```
录音识别总结/
├── PLAN.md              详细实施计划（含竞品调研与差异化方向）
├── README.md            本文档
├── macapp/
│   ├── build_macos.sh   构建脚本
│   ├── build_tests.sh   编译 + 运行测试
│   ├── Package/Sources/MeetingCore/    核心逻辑（iOS 阶段直接复用）
│   │   ├── MiniMaxClient.swift    API 客户端
│   │   ├── Models.swift           数据模型
│   │   ├── AudioPrep.swift        格式校验 / 切片 / 归一化
│   │   ├── SpeakerAligner.swift   跨片说话人对齐
│   │   ├── SegmentAggregator.swift 字级片段聚合成句级行
│   │   ├── SerialTaskQueue.swift  串行任务队列（批量导入不超并发上限）
│   │   ├── SubtitleRenderer.swift  本地生成 SRT
│   │   ├── SummaryBuilder.swift   纪要 prompt + JSON 解析
│   │   └── MarkdownRenderer.swift 导出
│   ├── Sources/MeetingScribe/       macOS 界面
│   │   ├── Views/Theme.swift        设计 token + 通用组件（卡片/头像/骨架屏）
│   │   ├── Views/PlayerBar.swift    音频播放条（点转写行跳时间点）
│   │   ├── Services/PlaybackService.swift  AVPlayer 回放服务
│   │   ├── Views/StatusBar.swift    底部状态栏
│   │   ├── Views/CommonViews.swift  复制按钮 / 说话人配色
│   │   └── Views/ContentView.swift  侧栏 + 详情 + 工具栏
│   ├── Tests/SmokeTest.swift     冒烟测试（170+ 项断言，32 组，CLI）
│   ├── Tests/Fixtures/            测试音频夹具（TTS 现场生成）
│   ├── Tools/shot.swift           离屏渲染快照工具（出 PNG 验证界面）
│   ├── Tools/seed.swift           演示数据生成器（造 5 条会议看真实效果）
│   ├── Tools/save_key.sh          保存 API Key 到 ~/.meetingscribe/api_key
│   ├── release.sh                 发布流水线（Developer ID 签名 + 公证，缺条件自动降级）
│   ├── RELEASE.md                 发布手册（账号缺口、检查清单、内置 Key 风险）
│   └── preview/index.html           UI 预览
├── 官网/
│   ├── index.html                 产品官网（单文件，深浅色，含定价与支付入口）
│   └── assets/                    官网内嵌的真实 App 截图
└── docs/
```

---

## 开发

```bash
cd macapp
bash build_macos.sh                        # 完整构建
./.build/MeetingScribe.app/Contents/MacOS/MeetingScribe   # 直接跑（看 stderr 日志）

# 测试（170+ 项断言，32 组）
bash build_tests.sh                        # 编译 + 运行
bash build_tests.sh --build                # 只编译不运行

# Key 管理
bash Tools/save_key.sh sk-你的key          # 存到 ~/.meetingscribe/api_key（权限 600）
bash Tools/save_key.sh --show              # 看当前存的是哪个 Key（不显示明文）
```

**取 Key 的优先级**（`build_macos.sh` / `build_tests.sh` 都走这条）：

1. 环境变量 `MEETINGSCRIBE_API_KEY`
2. `~/.meetingscribe/api_key`
3. `~/.codex/.env` 的 `MINIMAX_API_KEY`（兜底，且会打印警告 —— 那通常是订阅套餐 Key）

App 运行时则是：**钥匙串里用户设的 Key** > 构建时注入的 Key。

测试音频夹具用系统 TTS 现场生成（3 个音色 = 3 个说话人），不依赖仓库里的二进制文件：

```bash
bash Tests/Fixtures/make_fixture.sh        # 生成 meeting_3spk.wav + 两个变体
```

**测试不会碰你的真实会议记录，也不会碰你的钥匙串** ——
持久化目录和钥匙串条目都可注入（`AppState(storeDirectory:keychain:)`），
测试用的是临时目录 + 临时钥匙串条目。

编译不需要 Xcode —— 只用 Command Line Tools 自带的 `swiftc`。

### 离屏渲染快照

不想开 App、或者屏幕锁着的时候，可以直接渲染界面成 PNG 检查：

```bash
cd macapp
SDK="$(xcrun --show-sdk-path --sdk macosx)"
swiftc -I .build -L .build -lMeetingCore -sdk "$SDK" -target arm64-apple-macos13.0 \
  -framework SwiftUI -framework AVFoundation -framework AppKit \
  -o .build/shot \
  Sources/MeetingScribe/AppState.swift Sources/MeetingScribe/Notifications.swift \
  Sources/MeetingScribe/Services/*.swift Sources/MeetingScribe/Views/*.swift Tools/shot.swift
.build/shot /tmp/ms_shots            # 内置演示数据
.build/shot /tmp/ms_shots --real     # 读 App 的真实存储（看真实数据长什么样）
```

工具用**真实的 `NSWindow` + `NSHostingController`** 渲染，不是 `ImageRenderer` ——
后者不建窗口，`ScrollView` / `LazyVStack` / `TextField` 会渲染成空白或占位色
（实测转写页正文整片空白，差点被当成真 bug）。
唯一的已知限制：`NavigationSplitView` 的侧栏列在离屏环境下不会实例化，
所以整窗图是手工拼的 `HStack`（侧栏 + 详情），不是真的 `NavigationSplitView`。

设置页的 `TabView` 同理 —— tab 栏画不出来，点不到也切不了页。
所以 `SettingsView` 带一个 `initialTab` 参数，渲染工具直接指定要拍哪一页：

```bash
.build/shot /tmp/ms_shots --real      # 会输出 settings.png 和 settings-api.png 两张
```

### 造演示数据

余额不足、或者想先看看 App 有数据时长什么样，可以造几条：

```bash
cd macapp
SDK="$(xcrun --show-sdk-path --sdk macosx)"
swiftc -I .build -L .build -lMeetingCore -sdk "$SDK" -target arm64-apple-macos13.0 \
  -framework SwiftUI -framework AVFoundation -framework AppKit \
  -o .build/seed \
  Sources/MeetingScribe/AppState.swift Sources/MeetingScribe/Notifications.swift \
  Sources/MeetingScribe/Services/*.swift Sources/MeetingScribe/Views/*.swift Tools/seed.swift
.build/seed              # 造 5 条会议写进真实存储（会先备份原数据）
.build/seed --clear      # 清空
```

造的 5 条覆盖不同状态：裁员沟通复盘（字级时间戳 / 双人）、V2.4 评审（句级 / 三人）、
客户访谈（转写完了纪要没生成）、季度述职（转写失败）、入职谈话（处理被中断）。
写数据用的是 **App 自己的 `JSONEncoder`**，不是手写 JSON —— 手写踩过格式坑
（`createdAt` 必须是 `%Y-%m-%dT%H:%M:%SZ`，写错 App 会报「读取历史记录失败」
并把文件备份成 `meetings.corrupt.json`）。


---

## iOS（第二阶段）

**需要先装 Xcode**（约 15GB，App Store 下载，需 Apple ID 登录）。
本机当前没有 iOS SDK，无法编译 iOS 程序。

装好后 `MeetingCore` 可直接复用，只需重写 UI 层（`NavigationStack` + `TabView`）。
iOS 侧的录音与导入功能也都走同一套 MiniMax API，不依赖 Mac。
