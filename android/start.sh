#!/usr/bin/env bash
# Proxy Watchdog · 手机端统一入口（单实例 + 每周自动更新）
#
# 它只做两件事：确认没有第二个实例在跑、顺手把脚本更新到最新，然后把活交给 watchdog.sh。
# 别名和桌面小组件都指它，所以点哪儿都安全。
#
#   bash start.sh              正常启动
#   bash start.sh --dry-run    参数原样转给 watchdog.sh
#   UPDATE_HOURS=0 bash start.sh   强制先更新一次
set -u
HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
LOCK=$HERE/.lock
UPD=${UPDATE_HOURS:-168}          # 7 天才检查一次更新，避免每次启动都联网
BASE=https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android

# 单实例：目录锁，跨 Termux 版本都能用；Ctrl+C / 被 kill 时由 trap 收尾
if ! mkdir "$LOCK" 2>/dev/null; then
  echo "[watchdog] 已在运行。要重启用先关掉那个窗口（Ctrl+C）。"
  exit 0
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT INT TERM

now=$(date +%s)
last=$(cat "$HERE/.last_update" 2>/dev/null || echo 0)
case "$last" in ''|*[!0-9]*) last=0 ;; esac
if [ $((now - last)) -ge $((UPD * 3600)) ]; then
  if curl -fsSL -m 15 -o "$HERE/watchdog.sh.new" "$BASE/watchdog.sh" 2>/dev/null; then
    mv "$HERE/watchdog.sh.new" "$HERE/watchdog.sh"
    echo "$now" > "$HERE/.last_update"
    echo "[watchdog] 脚本已更新到最新"
  else
    rm -f "$HERE/watchdog.sh.new"
    echo "[watchdog] 更新检查失败，用现有脚本继续"
  fi
fi

bash "$HERE/watchdog.sh" "$@"