#!/bin/bash
# 生成测试用音频夹具：3 个不同音色的中文会议录音（16kHz 单声道 WAV）
#
# 为什么用 TTS 而不是放一个二进制文件：
#   - 仓库里不放二进制，diff 可读、来源可追溯
#   - 任何人 clone 下来都能重新生成，测试不会因为夹具丢失而失败
#   - 三个音色 → ASR 能分出 3 个说话人，正好验证说话人分离
#
# 用法：bash make_fixture.sh <输出路径.wav>
# 依赖：macOS 自带的 say / afconvert

set -euo pipefail

OUT="${1:-$(dirname "$0")/meeting_3spk.wav}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# 三个说话人：音色不同 → 声纹不同 → ASR 能分离
A_VOICE="Tingting"   # 女声，产品经理
B_VOICE="Eddy"       # 男声，技术
C_VOICE="Grandpa"    # 男声，老板

speak() {  # speak <voice> <out.aiff> <text>
  # 注意：本机 say 不支持 --data-format（报 "Opening output file failed: fmt?"），
  # 先输出默认 AIFF，再统一用 afconvert 转成 16kHz 单声道。
  say -v "$1" -r 180 -o "$2" "$3"
}

speak "$A_VOICE" "$WORK/a.aiff" "我们今天讨论新产品定价策略。当前定价是九十九元，需要决定是否降价。"
speak "$B_VOICE" "$WORK/b.aiff" "技术上降价没问题，服务器成本可以支撑。但如果要加赠品，需要多一套物流逻辑，开发大概两周。"
speak "$C_VOICE" "$WORK/c.aiff" "我们决定先保持九十九元不变，不做赠品。三月一号之前上线新版本。"
speak "$A_VOICE" "$WORK/a2.aiff" "好的，那我来出定价文档，三月一号之前发给销售团队。"
speak "$B_VOICE" "$WORK/b2.aiff" "明白，我这边开始设计赠品方案的备选流程。"
speak "$C_VOICE" "$WORK/c2.aiff" "另外，把这次讨论的结论同步给市场团队，注意别对外承诺。"

# 全部转成 16kHz 单声道 16bit PCM WAV（无损，说话人分离准确的前提）
i=0
for f in a b c a2 b2 c2; do
  afconvert -f WAVE -d LEI16@16000 -c 1 "$WORK/$f.aiff" "$WORK/$f.wav"
  i=$((i + 1))
done

# 拼接 PCM
python3 - "$WORK" "$OUT" <<'PY'
import pathlib, sys, wave

work = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
parts = ["a", "b", "c", "a2", "b2", "c2"]

frames = b""
params = None
for name in parts:
    with wave.open(str(work / f"{name}.wav"), "rb") as w:
        if params is None:
            params = w.getparams()
        frames += w.readframes(w.getnframes())

with wave.open(str(out), "wb") as w:
    w.setparams(params)
    w.writeframes(frames)

seconds = len(frames) / (params.framerate * params.nchannels * params.sampwidth)
print(f"    主夹具已生成：{out}  ({seconds:.1f} 秒, {params.framerate}Hz, {params.nchannels}ch)")
PY

# 变体 1：44.1kHz 立体声 —— 模拟「采样率/声道不对」的导入文件
#   300 秒的 44.1k 立体声 WAV 有 57MB，会撞上接口 50MB 上限，必须归一化
afconvert -f WAVE -d LEI16@44100 -c 2 "$OUT" "${OUT%.wav}_44k_stereo.wav"

# 变体 2：AAC 有损 —— 模拟 iPhone AirDrop 过来的 m4a
#   实测有损压缩会损伤声纹特征：同一段音频 WAV 分出 3 人，AAC 只分出 2 人
#   注意：`-d aac@64000` 在本机报错（ExtAudioFileSetProperty 'cfmt' failed），
#   必须写成 `-d aac` 不带码率。
afconvert -f m4af -d aac -c 1 "$OUT" "${OUT%.wav}.m4a"

echo "    变体已生成：${OUT%.wav}_44k_stereo.wav, ${OUT%.wav}.m4a"
