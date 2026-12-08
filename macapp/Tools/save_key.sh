#!/bin/bash
# 保存 MiniMax 按量付费 API Key 到 ~/.meetingscribe/api_key
#
# 用法：
#   bash Tools/save_key.sh sk-xxxxxxxx        # 直接给 key
#   cat key.txt | bash Tools/save_key.sh      # 从 stdin 读
#   bash Tools/save_key.sh --show             # 只看当前存的是哪个 key（不显示明文）
#
# 这个文件权限 600，build_macos.sh 会从这里读 key 编译进去。
# App 运行后也可以在「设置 → API」里覆盖（存 macOS 钥匙串），优先级更高。

set -euo pipefail

KEYFILE="$HOME/.meetingscribe/api_key"

case "${1:-}" in
  --show)
    if [ -f "$KEYFILE" ]; then
      K=$(tr -d '"'"'"' \r\n' < "$KEYFILE")
      echo "已保存：长度 ${#K}，前缀 ${K:0:6}"
      case "$K" in
        sk-cp-*) echo "⚠️  这是订阅套餐 Key，付不了按量付费调用（会返回 1008）" ;;
      esac
    else
      echo "未保存（$KEYFILE 不存在）"
    fi
    exit 0
    ;;
esac

if [ -n "${1:-}" ]; then
  KEY="$1"
elif [ ! -t 0 ]; then
  KEY=$(tr -d '"'"'"' \r\n' < /dev/stdin)
else
  echo "用法：bash Tools/save_key.sh <key>   或   cat key.txt | bash Tools/save_key.sh" >&2
  exit 1
fi

if [ -z "$KEY" ]; then
  echo "key 为空" >&2
  exit 1
fi

case "$KEY" in
  sk-cp-*)
    echo "⚠️  这是「订阅套餐 Key」（sk-cp- 开头）。" >&2
    echo "    订阅 Key 与按量付费 API Key 不可互换，且订阅 Key 不覆盖 ASR，" >&2
    echo "    用它调用会返回 1008 insufficient balance。确认要存吗？" >&2
    read -r reply
    case "$reply" in
      y|Y|yes|YES) ;;
      *) echo "已取消" >&2; exit 1 ;;
    esac
    ;;
esac

mkdir -p "$(dirname "$KEYFILE")"
umask 077
printf '%s' "$KEY" > "$KEYFILE"
chmod 600 "$KEYFILE"

echo "已写入 ${KEYFILE}（长度 ${#KEY}，权限 $(stat -f '%Lp' "$KEYFILE")）"
echo "下次构建时 build_macos.sh 会自动读取。"
