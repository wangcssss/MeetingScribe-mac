# MiniMax 接口实测笔记

记录本项目实际调用过的接口、格式和踩过的坑。全部在本机实测。

## 端点

Base URL：`https://api.minimaxi.com`（国际站是 `api.minimax.io`，路径一致）

| 接口 | 用途 | 实测 |
|---|---|---|
| `POST /v1/speech_to_text` | ASR 转写 + 说话人分离 | 200 |
| `POST /v1/text/chatcompletion_v2` | 纪要生成 | 200 |
| `POST /v1/files/upload` | 文件上传（仅 `purpose=voice_clone` 可用） | 200 |

## 认证

```
Authorization: Bearer <MINIMAX_API_KEY>
```

只需这一个 header，不需要 `X-Group-ID`。

## ASR（语音识别）

`multipart/form-data`：

```
model              = asr-1.0
response_format    = verbose_json
timestamp_level    = sentence      # 或 word（中文给到字级）
file               = <音频二进制>
```

响应：

```json
{
  "text": "完整文本",
  "duration": 27.451,
  "n_speakers": 3,
  "segments": [
    {"id": 0, "start": 0.02, "end": 7.9, "speaker": "S1", "text": "我们今天讨论…"}
  ]
}
```

- `speaker` 是匿名编号 `S1`/`S2`，**API 不支持指定人数或命名**
- `start`/`end` 单位是**秒**
- `response_format=srt` / `vtt` 可直接出字幕
- `verbose_json` 不能与 `stream=true` 同用

### 限制

| 项 | 值 | 越界表现 |
|---|---|---|
| 单次时长 | ≤ 500 秒 | 400 `audio duration … exceeds the limit of 500s` |
| 单次大小 | ≤ 50 MB | 413 |
| 并发 | 2 | — |

### 支持格式

`wav` / `aiff` / `flac` / `m4a` / `mp3` / `aac` / `opus` / `ogg`
（m4a 可直接上传，无需转码）

## 纪要生成

```json
{
  "model": "MiniMax-M3.1-Flash",
  "messages": [{"role": "user", "content": "..."}],
  "max_completion_tokens": 4000,
  "response_format": {"type": "json_object"}
}
```

**用 `response_format={"type":"json_object"}` 拿结构化结果，比解析 Markdown 稳得多。**

响应：`choices[0].message.content`，成功时 `base_resp.status_code == 0`。
（`json_object` 模式下 `base_resp` 仍是 0；出错时在 `base_resp.status_msg`）

## 跨片说话人对齐

给 LLM 两片的说话人文本，让它判断对应关系：

```
同一场会议被切成多段，每段说话人编号（S1/S2...）是各自独立的。
【第1段】
S1: 我们今天讨论新产品定价策略…
S2: 我同意定价是关键…
【第2段】
S1: 预算五千元，这周先列出方案提纲…
只输出 JSON：{"mapping":{"S1":"第1段S1"}}，无法对应的写"新"。
```

实测输出：`{"mapping":{"S1":"S1","S2":"S2","S3":"S3","S4":"新"}}` —— 正确。

## 踩过的坑

### 1. `/v1/audio/transcriptions` 是 404

MiniMax **不用** OpenAI 风格的路径。正确路径是 `/v1/speech_to_text`。

### 2. chat 接口不接受音频输入

`chatcompletion_v2` 的 content type 枚举只有 `text` / `image_url` / `video_url`。
下面四种传法全部被拒（模型回「请上传录音文件」）：

- `{"type":"audio_url","audio_url":{"url":"file_id://123"}}`
- `{"type":"audio_url","audio_url":{"url":"123"}}`
- `{"type":"input_audio","input_audio":{"data":"123","format":"wav"}}`
- `{"type":"audio_url","audio_url":{"url":"data:audio/mp4;base64,..."}}`

要用音频，走专门的 ASR 接口，别绕 chat。

### 3. `/v1/files/upload` 的 purpose 枚举不含 audio

合法值只有 `voice_clone` / `prompt_audio` / `t2a_async_input` /
`video_understanding` / `video_generation_input`。传 `purpose=audio` 会报
`invalid file purpose`。ASR 也不需要走这里 —— 直接 multipart 传 `file` 字段。

### 4. AAC 压缩会损伤说话人分离

同一段三说话人音频：WAV 识别出 3 人，22kbps AAC 只识别出 2 人。
**录音和切片都用 WAV（16kHz 单声道 16bit）**。

### 5. 长音频说话人可能多切

同一段 27 秒内容重复 26 遍拼成 490 秒后，识别出 4 个说话人而非 3 个。
长音频的聚类本身有误差，不是 bug。

## 定价

| 项目 | 国内 | 国际 |
|---|---|---|
| ASR (`asr-1.0`) | 2.50 元/小时 | $0.38/小时 |
| M3.1-Flash 输入 | ¥1/百万 tokens | $0.15/百万 |
| M3.1-Flash 输出 | ¥4/百万 tokens | $0.60/百万 |
| 缓存读取 | ¥0.1/百万 tokens | $0.015/百万 |

**ASR 无免费额度**，官方速率限制页明确「仅付费账户可用」。

## 参考

- 使用指南：https://platform.minimaxi.com/docs/guides/speech-to-text
- API 参考：https://platform.minimaxi.com/docs/api-reference/speech-to-text
- 定价：https://platform.minimaxi.com/docs/pricing/overview
- 速率限制（免费额度口径）：https://platform.minimaxi.com/docs/guides/rate-limits
