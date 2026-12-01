#!/bin/bash
# 查看本机记账流量(经看门狗中转的字节, 不是机场账号总额)
cd "$(dirname "$0")" || exit 1
PY="$(command -v python3 2>/dev/null)"
if [ -z "$PY" ]; then
  for p in /opt/anaconda3/bin/python3 /usr/local/bin/python3 /opt/homebrew/bin/python3 /usr/bin/python3; do
    [ -x "$p" ] && PY="$p" && break
  done
fi
if [ -z "$PY" ]; then echo "找不到 python3"; read -r -p "按回车键关闭..." _; exit 1; fi
"$PY" watchdog.py --traffic
read -r -p "按回车键关闭..." _
