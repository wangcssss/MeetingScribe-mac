# MeetingScribe 发布手册（RELEASE.md）

> 2026-12-07 现状：`bash macapp/release.sh` 已跑通，产出
> `macapp/release/MeetingScribe-1.0-arm64.dmg`（1.6MB，ad-hoc 签名，
> DMG 内 App `codesign --verify` 通过）。**这是内测通道，不是可公开
> 分发的上线包** —— 本机没有 Apple Developer ID 证书，缺签名身份与
> 公证两道 Gatekeeper 通行证。补齐需要下面第 2 节的账号。

## 1. 发布流水线

`release.sh` 六步：完整构建（复用 `build_macos.sh`，含 API Key 注入）→
按环境变量覆写 Info.plist → 检测 Developer ID 证书 →（有则）hardened
runtime 重签 →（有凭据则）`notarytool` 公证 → `stapler` 票据装订 +
`spctl` 终验。任何一步缺条件都降级而不是中断：无证书走 ad-hoc 并明确
警告，有证书无公证凭据则只签名跳过公证。

常用覆写：

```bash
BUNDLE_ID=com.yourdomain.meetingscribe \
RELEASE_VERSION=1.0.0 RELEASE_BUILD=2 \
bash macapp/release.sh
```

## 2. 正式上线还缺什么（按顺序补齐）

1. **Apple Developer 账号**（$99/年，公司账号需 DUNS）。个人免费账号
   不能出 Developer ID。
2. **Developer ID Application 证书**：developer.apple.com 生成 CSR →
   签发 → 导入本机钥匙串。`security find-identity -v -p codesigning`
   能看到 `"Developer ID Application: ..."` 即可。
3. **公证凭据**（二选一）：
   - App Store Connect API 密钥（.p8 + Key ID + Issuer ID，推荐，可进 CI）；
   - Apple ID + App 专用密码 + Team ID。
4. **正式 Bundle ID**：现在是 `com.local.meetingscribe`，发布前应换成
   公司域名反写。用 `BUNDLE_ID=` 覆写即可 —— 钥匙串条目按代码里写死
   的 service 名 `com.local.meetingscribe` 存取，不受 Bundle ID 影响；
   但 TCC 麦克风授权按签名身份记，换证书后老用户会被重新问一次麦克风
   权限，属预期。

补齐后重跑 `release.sh`，产出即双击直装、无 Gatekeeper 拦截。

## 3. 内测通道（当前状态）的已知代价

- 用户从网上下载后首次打开被 Gatekeeper 拦：需**右键 → 打开**，或
  `xattr -d com.apple.quarantine /Applications/MeetingScribe.app`。
- ad-hoc 签名的 TeamIdentifier 每次构建都不同 → TCC/钥匙串视作不同
  App，重装后要重新授权麦克风、重填 Key。
- 不能上 Mac App Store，也不能过公证。

## 4. 内置 API Key 的风险与对策

构建时 Key 以字面量编进二进制，`strings` 可直接抠出。**商业化口径
（2026-12-07）：官方 Key 是付费商品（时长包 + 兑换码），因此对外发布包
一律不内置 Key** —— `release.sh` 现在默认置空 `MEETINGSCRIBE_API_KEY`
阻断回落链（曾经的坑：1.0 内测包就是这么把 `~/.meetingscribe/api_key`
编了进去）。要出自用带 Key 的内测包，须显式 export 非空 Key；发布机
上不建 `~/.meetingscribe/api_key` 更保险。用户两条路：

- 自带 MiniMax 按量付费 Key：「设置 → API」填入，费用直结 MiniMax；
- 官方 Key：支付宝/微信购买时长包 → 兑换码在「设置 → API」激活。

待排期（App 侧门禁）：兑换码校验、额度扣减与剩余时长展示 —— 需要最小
后端（发码/核销服务），当前 App 尚无对应逻辑，属原型外的真实工程。
若泄露兜底：MiniMax 控制台侧设消费限额 + 余额告警。

## 5. 分发

- 命名：`MeetingScribe-<版本>-arm64.dmg`，`release/latest.txt` 指向最新。
- 上传到静态下载位（官网按钮指向同一路径占位 `./MeetingScribe.dmg`，
  上线时替换为真实下载地址）。
- 版本发布节奏：Info.plist 里 `CFBundleShortVersionString`（用户可见）
  + `CFBundleVersion`（构建号）都要递增，公证记录按 CDHash 认。

## 6. 每次发版检查清单

- [ ] `bash macapp/build_tests.sh` 32 组冒烟全绿
- [ ] 确认注入的是**按量付费 Key**（`sk-cp-` 开头的订阅 Key 付不了 ASR 的钱）
- [ ] `RELEASE_VERSION` / `RELEASE_BUILD` 覆写
- [ ] `bash macapp/release.sh` 全程无 ⚠️（Developer ID + 公证都走通）
- [ ] 挂载产物 DMG，跑一遍：录音→转写→纪要→回放
- [ ] 官网下载地址与版本号同步更新
