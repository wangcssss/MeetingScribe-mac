# MeetingScribe

> **一场对话，一份可核验的报告。**
> macOS 桌面应用 · SwiftUI · 无第三方依赖

把一场**高风险对话**（裁员沟通 / 绩效谈话 / 试用期不通过）变成一份**可核验的复盘报告**：
转写 → 事实要素 → 逐条核对 → 公司与员工双视角结论 → 每条结论都能点回原话。

> **当前状态：界面重写第一期。** 后端（真实模型调用）尚未接入，
> 界面跑在 `MockEngine` 上 —— 但 Mock **真的按规则包跑**，
> 所以看到的结构与接上模型之后完全一致。见 [`docs/需求.md`](docs/需求.md)。

---

## 快速开始

```bash
./build.sh          # 构建（自动挑能编 SwiftUI 的 SDK）
./build.sh test     # 构建并跑测试
./build.sh run      # 构建并运行
./package.sh        # 打成 .app 装到 /Applications
```

**不需要 Xcode**，只要 Command Line Tools。

> ### 为什么 build.sh 里要挑 SDK
>
> macOS 27 的 CLT 把 SwiftUI 的 `@State` 改成了**宏**，编译时要加载
> `libSwiftUIMacros.dylib` —— 但 CLT 27.2.0.1792721180 里**没有**这个插件：
>
> ```
> error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found
> ```
>
> 这**不是代码问题**（写个只有 `@State` 的最小文件同样失败）。
> `build.sh` 会**实测**每个候选 SDK，编译一个带 `@State` 的最小 SwiftUI 文件，
> 第一个编得过的就是它 —— 不靠猜版本号。

---

## 项目结构

```
Package.swift                    真 SPM 包（不是手搓 swiftc）
Sources/
  MeetingCore/                   领域层，**不依赖任何后端**
    Model.swift                  数据模型
    RulePack.swift               规则包加载（含用户目录热更新）
    Engine.swift                 引擎协议 + Mock 实现
    MockTriggers.swift           Mock 用的触发词表
    Resources/rules/*.json       ★ 规则包 = 数据文件，不是代码
  MeetingUI/                     界面层
    Theme.swift                  设计 token + 组件
    Shell.swift                  图标栏 + 外壳
    HomeView.swift               首页
    MeetingListView.swift        会议列表
    DetailView.swift             详情页（主线 + 抽屉）
  MeetingScribe/                 @main
Tools/shot.swift                 离屏渲染界面快照（改版前后对比用）
Tests/MeetingCoreTests/          规则包完整性 + 引擎行为
docs/
  需求.md                        ★ 需求基线（决策完备）
  research/竞品与定位.md          竞品调研
```

---

## 三个不可妥协的约束

**1. 规则包是数据，不是代码**
存在 `Resources/rules/*.json`，运行时**优先读用户目录**
（`~/Library/Application Support/MeetingScribe/rules/`）——
所以**改一条法条口径不需要重新发版**。

**2. 风险等级由规则决定，模型不可改**
模型只负责「把事实映射到检查项 + 对齐原话」，不做法律判断。
模型的 `ruleID` 不在规则包里 → 整条丢弃。

**3. 引文必须逐字能在转写里找到**
定位不到就**丢弃该引文** —— 不许近似、不许改写。
（有测试守着：`复盘结果里，每条引文都能在转写里逐字找到`）

---

## 当前界面结构

```
┌────┬──────────────────────────────────┐
│ 首页│  首页 = 价值主张 + 四个动作 + 最近 │
│ 会议│  会议 = 搜索 + 按天分组           │
│ 回顾│  回顾 = 已生成复盘的会议          │
│ 设置│  详情 = 主线(结论) + 抽屉(原文)   │
└────┴──────────────────────────────────┘
```

**主线 + 抽屉，而不是 tab。**
五个 tab 是数据结构的排列，不是用户的思维顺序；
而且从复盘点「依据原话」跳到转写 tab 之后**没有回去的路**。
抽屉让「结论 ↔ 原文」变成开合关系，关掉就回到结论。

---

## 下一期

- [ ] 接真实后端（实现 `MeetingEngine` 协议的 MiniMax 版，界面不用改）
- [ ] 真实音频转写与切片
- [ ] 导出（Markdown / PDF / SRT）与持久化
- [ ] 补偿估算器（从要素自动预填）
- [ ] 脱敏报告
- [ ] 崩溃上报（脱敏、opt-in）

见 [`docs/需求.md`](docs/需求.md) §11。

---

## 历史版本

改版前的全部实现（UI 改版 + 流程测试 + 7 处断链修复）保留在 git tag：
`archive/pre-rewrite-20261217`。
