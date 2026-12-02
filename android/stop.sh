#!/usr/bin/env bash
# Proxy Watchdog · 停止器（Termux 里运行）
#
#   bash ~/proxy-watchdog/stop.sh
#
# 后台跑的控制器（nohup / 小组件 / 开机脚本）没有窗口可以 Ctrl+C，只能 pkill；
# 而只杀 watchdog.sh 时锁目录还留着，下次启动就说“已在运行”。这里一次收干净：
#   1. SIGTERM 让 watchdog.sh 自己退出（它有 trap，会打印“退出（Ctrl+C）”）
#   2. 3 秒内没退就 SIGKILL
#   3. 兜底杀掉 start.sh 父进程
#   4. 删掉 .lock / .pid
set -u
HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
PAT="$HERE/watchdog.sh"
PAT2="$HERE/(start|watchdog)\.sh"

say() { printf '%s\n' "$*"; }

pids=$(pgrep -f "$PAT" 2>/dev/null | tr '\n' ' ')
if [ -n "${pids// /}" ]; then
  say "停止 watchdog.sh: $pids"
  pkill -TERM -f "$PAT" 2>/dev/null
  for _ in 1 2 3 4 5 6; do
    sleep 0.5
    pgrep -f "$PAT" >/dev/null 2>&1 || break
  done
  if pgrep -f "$PAT" >/dev/null 2>&1; then
    say "TERM 没退，强杀"
    pkill -KILL -f "$PAT" 2>/dev/null
  fi
else
  say "watchdog.sh 进程本来就不在（残留锁也可能造成“已在运行”的假象）"
fi

# 父进程 start.sh（正常会跟着退出，这里兜底）
pkill -KILL -f "$HERE/start.sh" 2>/dev/null

rm -rf "$HERE/.lock" "$HERE/.pid"
say "已删除锁：$HERE/.lock"

command -v termux-wake-unlock >/dev/null 2>&1 && termux-wake-unlock

if pgrep -f "$PAT2" >/dev/null 2>&1; then
  say "仍有相关进程："
  pgrep -af "$PAT2"
else
  say "现在没有任何 proxy-watchdog 进程"
fi
