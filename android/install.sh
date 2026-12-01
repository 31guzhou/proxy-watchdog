#!/usr/bin/env bash
# Proxy Watchdog · Android 一键安装/更新（在 Termux 里执行）
#
#   curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash
#
# 它做四件事：补齐 curl/jq（含 Termux 的 openssl 链接坑）→ 拉最新脚本 →
# 跑自检 → 检查客户端控制口，然后直接开始运行。
# 参数会原样转给 watchdog.sh，例如：
#   ... | bash -s -- --no-run          只安装不运行
#   ... | bash -s -- --once --dry-run  跑一轮干跑
#   ... | bash -s -- --force-config    用仓库里的 config.json 覆盖你改过的
set -u

REPO=https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android
DEST="${HOME}/proxy-watchdog"
NO_RUN=0
FORCE_CONFIG=0
PASS=()

for a in "$@"; do
  case "$a" in
    --no-run)       NO_RUN=1 ;;
    --force-config) FORCE_CONFIG=1 ;;
    *)              PASS+=("$a") ;;
  esac
done

say()  { printf '[watchdog] %s\n' "$*"; }
die()  { printf '[watchdog] 失败：%s\n' "$*"; exit 1; }

command -v apt >/dev/null 2>&1 || die "没找到 apt——这看起来不是 Termux。请在 Termux 里运行。"

# 1) 依赖。curl 在 Termux 里常因 openssl 没同步升级而“不能链接”，
#    所以这里只在缺的时候才走 apt，正常情况不碰系统包。
if ! curl --version >/dev/null 2>&1 || ! jq --version >/dev/null 2>&1; then
  say "curl/jq 缺失或损坏，用 apt 修（可能需要一两分钟）…"
  apt update -y >/dev/null 2>&1 || say "apt update 有告警，继续尝试"
  apt -y full-upgrade 2>&1 | tail -n 3
  apt -y install curl jq 2>&1 | tail -n 3
fi
curl --version >/dev/null 2>&1 || die "curl 仍不可用——Termux 的包状态坏了，卸载重装 Termux 再跑本脚本"
jq   --version >/dev/null 2>&1 || die "jq 仍不可用——同上，重装 Termux"

# 2) 脚本本体：watchdog.sh 总是更新；config.json 只在你没改过 / 明确要求时覆盖
mkdir -p "$DEST"
say "拉取最新脚本…"
for f in watchdog.sh start.sh; do
  curl -fsSL -o "$DEST/$f.new" "$REPO/$f" || die "下载 $f 失败（网络被挡？）"
  mv "$DEST/$f.new" "$DEST/$f"
done
date +%s > "$DEST/.last_update"   # 刚拉过，start.sh 就不用再查一次更新

if [ -r "$DEST/config.json" ] && jq -e . "$DEST/config.json" >/dev/null 2>&1 && [ "$FORCE_CONFIG" -eq 0 ]; then
  say "保留你现有的 config.json（要恢复默认就加 --force-config）"
else
  curl -fsSL -o "$DEST/config.json.new" "$REPO/config.json" || die "下载 config.json 失败"
  mv "$DEST/config.json.new" "$DEST/config.json"
  say "已写入默认 config.json"
fi

# 3) 自检（不联网）
say "自检…"
bash "$DEST/watchdog.sh" --self-test || die "自检没过，脚本可能下坏了，重跑一次本命令"

# 4) 控制口（地址取自 config.json；有密钥就带上，跟 watchdog.sh 行为一致）
API=$(jq -r '.api // "http://127.0.0.1:9090"' "$DEST/config.json" 2>/dev/null || echo "http://127.0.0.1:9090")
AUTH=()
if [ -n "${WATCHDOG_SECRET:-}" ]; then
  AUTH=(-H "Authorization: Bearer ${WATCHDOG_SECRET}")
elif [ -r "$DEST/.secret" ]; then
  AUTH=(-H "Authorization: Bearer $(tr -d '\r\n' < "$DEST/.secret")")
fi
CODE=$(curl -s --noproxy '*' -m 5 "${AUTH[@]}" -o /dev/null -w '%{http_code}' "${API%/}/proxies" 2>/dev/null || true)
say "客户端控制口 ${API} HTTP=${CODE:-000}"
case "${CODE:-000}" in
  200) : ;;
  401) die "控制口有响应但需要密钥：echo '你的密钥' > $DEST/.secret 后重跑" ;;
  *)   die "控制口不通：客户端 VPN 没开、外部控制没开，或端口不是 ${API##*:}（改 $DEST/config.json 的 api 后重跑）" ;;
esac

[ "$NO_RUN" -eq 1 ] && { say "已就绪（--no-run）。以后启动：bash $DEST/start.sh"; exit 0; }

say "开始运行，Ctrl+C 停止"
if [ "${#PASS[@]}" -gt 0 ]; then
  exec bash "$DEST/start.sh" "${PASS[@]}"
fi
exec bash "$DEST/start.sh"