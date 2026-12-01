#!/bin/bash
# 启动看门狗(前台运行, 这个窗口就是看门狗的控制台)
cd "$(dirname "$0")" || exit 1
PY="$(command -v python3 2>/dev/null)"
if [ -z "$PY" ]; then
  for p in /opt/anaconda3/bin/python3 /usr/local/bin/python3 /opt/homebrew/bin/python3 /usr/bin/python3; do
    [ -x "$p" ] && PY="$p" && break
  done
fi
if [ -z "$PY" ]; then
  echo "找不到 python3，请先安装 Python 3（或按 README 的说明指定解释器）"
  read -r -p "按回车键关闭..." _
  exit 1
fi
"$PY" watchdog.py
echo
read -r -p "看门狗已退出，按回车键关闭窗口..." _
