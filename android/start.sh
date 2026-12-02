#!/usr/bin/env bash
# Proxy Watchdog · 手机端统一入口（单实例 + 每周自动更新）
#
# 它只做两件事：确认没有第二个实例在跑、顺手把脚本更新到最新，然后把活交给 watchdog.sh。
# 别名和桌面小组件都指它，所以点哪儿都安全。
#
#   bash start.sh              正常启动
#   bash start.sh --dry-run    参数原样转给 watchdog.sh
#   bash start.sh --force      忽略存活检查强起（没把握时会同时跑两个实例）
#   UPDATE_HOURS=0 bash start.sh   强制先更新一次
#
# 锁的说明：老版本只用一个空的 .lock 目录当锁，释放全靠 trap。被系统 SIGKILL
# （清后台、重启手机、Termux 被回收）时 trap 不执行，.lock 就永久残留 ——
# 之后每次启动都报“已在运行”，而进程其实早就没了，还没法用 Ctrl+C 救回来。
# 现在多写一个 .pid：启动时先 kill -0 验活，进程不在就直接清掉旧锁继续。
set -u
HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
LOCK=$HERE/.lock
PIDF=$HERE/.pid
UPD=${UPDATE_HOURS:-168}          # 7 天才检查一次更新，避免每次启动都联网
BASE=https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android

FORCE=0
ARGS=()
for a in "$@"; do
  case "$a" in
    --force) FORCE=1 ;;
    *) ARGS+=("$a") ;;
  esac
done

# pid 是否还活着。只看 kill -0：实例可能是 `cd 目录 && bash start.sh` 起的，
# 那种 cmdline 里没有目录名，拿它当判据会把活实例当残留。代价是 PID 复用时误判，
# 所以留了 --force 越过。
alive() {
  [ -n "${1:-}" ] || return 1
  kill -0 "$1" 2>/dev/null
}

if [ "$FORCE" -eq 1 ]; then
  alive "$(cat "$PIDF" 2>/dev/null)" && \
    echo "[watchdog] --force：pid $(cat "$PIDF") 还活着，确认没有实例在跑再用，否则会同时跑两个"
  echo "[watchdog] --force：清掉锁 $LOCK"
  rm -rf "$LOCK" "$PIDF"
elif [ -f "$PIDF" ] && alive "$(cat "$PIDF" 2>/dev/null)"; then
  echo "[watchdog] 已在运行（pid $(cat "$PIDF")）。要停：bash $HERE/stop.sh"
  exit 0
elif [ -e "$LOCK" ]; then
  echo "[watchdog] 上次的锁是残留的（进程已不在），自动清理后继续"
  rm -rf "$LOCK" "$PIDF"
fi

# 单实例：目录锁 + pid 文件，跨 Termux 版本都能用；Ctrl+C / 被 kill 时由 trap 收尾
# 这里不能再 rm -rf：mkdir 的原子性就是互斥本身，先删会把并发实例刚建的锁抹掉
if ! mkdir "$LOCK" 2>/dev/null; then
  echo "[watchdog] 建锁失败：$LOCK（可用 bash start.sh --force 强制启动）"
  exit 1
fi
echo $$ > "$PIDF"
cleanup() { rm -f "$PIDF"; rmdir "$LOCK" 2>/dev/null; }
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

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

bash "$HERE/watchdog.sh" ${ARGS[@]+"${ARGS[@]}"}
