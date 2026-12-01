#!/usr/bin/env bash
# Proxy Watchdog · Android/Termux 控制器
#
# 它不持有 VPN：mihomo 客户端持有 tun，本脚本只通过客户端的 Clash API
# 测延迟、测吞吐、翻节点的选择器。所以不需要 root、不需要编译、不需要 tun。
# 依赖：curl、jq      （Termux: pkg install curl jq）
#
# 用法：
#   bash watchdog.sh                 # 跑主循环（Ctrl+C 退出）
#   bash watchdog.sh --once          # 只跑一轮
#   bash watchdog.sh --dry-run       # 只算不切（也不改端口选择）
#   bash watchdog.sh --self-test     # 只跑判定逻辑的断言，不联网
set -u

HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
CFG=${WATCHDOG_CONFIG:-$HERE/config.json}
STATE=$HERE/.state
DRY=0
ONCE=0
SELF_TEST=0

while [ $# -gt 0 ]; do
  case "$1" in
    --once)      ONCE=1 ;;
    --dry-run)   DRY=1 ;;
    --self-test) SELF_TEST=1 ;;
    --config)    shift; CFG=${1:-} ;;
    -h|--help)   sed -n '2,14p' "$0"; exit 0 ;;
    *)           echo "未知参数: $1（--help 看用法）"; exit 2 ;;
  esac
  shift
done

command -v curl >/dev/null 2>&1 || { echo "缺少 curl：pkg install curl"; exit 1; }
command -v jq   >/dev/null 2>&1 || { echo "缺少 jq：pkg install jq"; exit 1; }
[ -r "$CFG" ] || { echo "读不到配置：$CFG"; exit 1; }

cfg() { jq -r --arg k "$1" --arg d "${2:-}" '.[$k] // $d' "$CFG"; }

API=$(cfg api "http://127.0.0.1:9090")
GROUP=$(cfg group "奶云 MilkCloud")
CANDS=$(cfg candidates_group "自动选择")
MIXED=$(cfg mixed_port 7890)
INTERVAL=$(cfg interval_seconds 60)
SWEEP_MS=$(cfg sweep_timeout_ms 2500)
TOPK=$(cfg top_k 3)
MARGIN=$(cfg margin 2.0)
CONFIRM=$(cfg confirm_cycles 3)
COOLDOWN=$(cfg cooldown_seconds 600)
MIN_GAP=$(cfg min_interval_seconds 30)
MIN_KBS=$(cfg min_kbs 50)
DEAD_CYCLES=$(cfg dead_cycles_to_switch 2)
GATE=$(cfg latency_gate_ratio 1.5)
PB=$(cfg probe_bytes 200000)
PMAX=$(cfg probe_max_seconds 8)
MANUAL_PAUSE=$(cfg manual_pause_seconds 1800)
PURL=$(cfg probe_url "https://proof.ovh.net/files/10Mb.dat")
PURL2=$(cfg probe_url_alt "https://ash-speed.hetzner.com/100MB.bin")
URL204=$(cfg latency_url "http://www.gstatic.com/generate_204")

SECRET=${WATCHDOG_SECRET:-}
if [ -z "$SECRET" ]; then
  for f in "$HERE/.secret" "$HOME/.proxy-watchdog/secret"; do
    [ -r "$f" ] && { SECRET=$(tr -d '\r\n' < "$f"); break; }
  done
fi
AUTH=()
[ -n "$SECRET" ] && AUTH=(-H "Authorization: Bearer $SECRET")

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
enc() { jq -rn --arg s "$1" '$s|@uri'; }
api() { curl -sS --noproxy '*' --max-time 6 "${AUTH[@]}" "$@" 2>/dev/null; }

# 判定：先看死没死，再看冷却，最后才比吞吐。margin 用 awk 比，避免 bash 浮点。
faster() { awk -v b="$1" -v c="$2" -v m="$3" 'BEGIN{exit !(b >= c*m)}'; }

# decide <当前KB/s> <候选KB/s> <已确认轮数> <冷却剩余秒> <当前是否连续失效>
# 输出: keep | wait | switch | force
decide() {
  local cur=$1 best=$2 conf=$3 cool=$4 dead=$5
  if [ "$dead" -eq 1 ]; then echo force; return; fi
  if [ "$cur" -le 0 ]; then echo force; return; fi
  if [ "$cool" -gt 0 ]; then echo keep; return; fi
  if [ "$cur" -lt "$MIN_KBS" ] && faster "$best" "$cur" "$MARGIN"; then echo switch; return; fi
  if ! faster "$best" "$cur" "$MARGIN"; then echo keep; return; fi
  if [ "$((conf + 1))" -ge "$CONFIRM" ]; then echo switch; else echo wait; fi
}

self_test() {
  local fails=0
  chk() { # chk <name> <want> <got>
    if [ "$2" = "$3" ]; then printf 'ok   %s\n' "$1"
    else printf 'FAIL %s（期望 %s，得到 %s）\n' "$1" "$2" "$3"; fails=$((fails + 1)); fi
  }
  chk "差不到 2 倍不切"        keep   "$(decide 2000 3500 2 0 0)"
  chk "差 2 倍但只确认 1 轮"   wait   "$(decide 2000 5000 0 0 0)"
  chk "差 2 倍且确认满 3 轮"   switch "$(decide 2000 5000 2 0 0)"
  chk "冷却期内不切"           keep   "$(decide 2000 5000 2 300 0)"
  chk "当前吞吐为 0 强制切"    force  "$(decide 0 5000 0 0 0)"
  chk "当前节点连续超时"       force  "$(decide 2000 5000 0 0 1)"
  chk "低于绝对下限立即切"     switch "$(decide 30 300 0 0 0)"
  [ "$fails" -eq 0 ] && { echo "self-test: 7/7 通过"; return 0; }
  echo "self-test: $fails 项失败"; return 1
}
if [ "$SELF_TEST" -eq 1 ]; then self_test; exit $?; fi

# ---- 状态（JSON，用 jq 管，节点名里有空格也不用转义） ----
st_load() {
  LAST_SET=""; LAST_SWITCH=0; CONFIRM_N=0; FAIL_N=0; OVERRIDE_AT=0
  [ -r "$STATE" ] || return 0
  # 一行一个值：@tsv 的空字段会被读命令当空白吃掉，也会把 \r 混进来
  local -a v=()
  mapfile -t v < <(jq -r '.last_set//"", .last_switch//0, .confirm//0, .fails//0, .override_at//0' "$STATE" 2>/dev/null | tr -d '\r')
  [ "${#v[@]}" -eq 5 ] || return 0
  LAST_SET=${v[0]}; LAST_SWITCH=${v[1]:-0}; CONFIRM_N=${v[2]:-0}; FAIL_N=${v[3]:-0}; OVERRIDE_AT=${v[4]:-0}
}
st_save() {
  jq -n --arg a "$LAST_SET" --arg b "$LAST_SWITCH" --arg c "$CONFIRM_N" \
        --arg d "$FAIL_N" --arg e "$OVERRIDE_AT" \
        '{last_set:$a, last_switch:$b, confirm:$c, fails:$d, override_at:$e}' \
        > "$STATE.tmp" && mv "$STATE.tmp" "$STATE"
}

get_now()  { api "$API/proxies/$(enc "$GROUP")"  | jq -r '.now // empty'; }
get_type() { api "$API/proxies/$(enc "$1")"      | jq -r '.type // empty'; }

# 输出 "延迟<TAB>节点名"，已按延迟升序
sweep() {
  api "$API/group/$(enc "$CANDS")/delay?url=$(enc "$URL204")&timeout=$SWEEP_MS" \
    | jq -r 'to_entries|map(select(.value>0))|sort_by(.value)|.[]|"\(.value)\t\(.key)"' 2>/dev/null
}

switch_to() {
  [ "$DRY" -eq 1 ] && { log "dry-run: 本应切到 $1"; return 0; }
  api -X PUT "$API/proxies/$(enc "$GROUP")" -H 'Content-Type: application/json' \
      -d "$(jq -cn --arg n "$1" '{name:$n}')" >/dev/null
}

# probe <节点> -> KB/s（0 表示探不出来）
probe() {
  local node=$1 out size t kbs
  switch_to "$node" || return 1
  sleep 0.3
  for u in "$PURL" "$PURL2"; do
    [ -n "$u" ] || continue
    out=$(curl -sS --max-time "$PMAX" -x "127.0.0.1:$MIXED" -o /dev/null \
          -r "0-$((PB - 1))" -w '%{size_download} %{time_total}' "$u" 2>/dev/null) || continue
    size=${out% *}; t=${out#* }
    kbs=$(awk -v s="$size" -v t="$t" -v cap="$((PB * 3))" \
          'BEGIN{ if (t<=0 || s<=0 || s>cap) print 0; else printf "%.0f", s/t/1024 }')
    [ "${kbs:-0}" -gt 0 ] && { echo "$kbs"; return 0; }
  done
  echo 0
}

round() {
  local now typ map cur_d best_name best_d cur_k best_k action cool ratio dead=0
  now=$(get_now)
  if [ -z "$now" ]; then
    log "读不到 $GROUP 的当前选择——客户端没开、外部控制没开，或端口/密钥不对（$API）"
    return 1
  fi
  typ=$(get_type "$now")

  # 用户手点过别的节点：让位一段时间，别和手指打架
  if [ -n "$LAST_SET" ] && [ "$now" != "$LAST_SET" ] && \
     ! printf '%s' "$typ" | grep -Eq '^(Selector|URLTest|Fallback|LoadBalance|Relay)$'; then
    if [ "$OVERRIDE_AT" -eq 0 ]; then
      OVERRIDE_AT=$(date +%s); CONFIRM_N=0
      log "你手动选了 $now —— 控制器让位 ${MANUAL_PAUSE}s"
    fi
    if [ "$(($(date +%s) - OVERRIDE_AT))" -lt "$MANUAL_PAUSE" ]; then
      log "让位中（剩 $((MANUAL_PAUSE - ($(date +%s) - OVERRIDE_AT)))s）当前 $now"
      return 0
    fi
    OVERRIDE_AT=0
  fi

  map=$(sweep)
  if [ -z "$map" ]; then
    log "候选组「$CANDS」测不出任何节点——检查 config.json 的 candidates_group，或客户端还没连上"
    return 1
  fi

  best_d=$(printf '%s\n' "$map" | head -n1 | cut -f1)
  best_name=$(printf '%s\n' "$map" | head -n1 | cut -f2)
  cur_d=$(printf '%s\n' "$map" | awk -F'\t' -v n="$now" '$2==n{print $1; exit}')
  if [ -z "${cur_d:-}" ]; then dead=1; FAIL_N=$((FAIL_N + 1)); fi

  # 当前选的是分组（比如订阅默认的「自动选择」）＝还在跑那套 url-test，直接接管
  if printf '%s' "$typ" | grep -Eq '^(URLTest|Fallback|LoadBalance|Relay)$'; then
    log "当前是分组 $now（$typ），接管为延迟最优的 $best_name（${best_d}ms）"
    [ "$DRY" -eq 1 ] && return 0
    switch_to "$best_name" && { LAST_SET=$best_name; LAST_SWITCH=$(date +%s); CONFIRM_N=0; FAIL_N=0; st_save; }
    return 0
  fi

  if [ "$dead" -eq 1 ]; then
    if [ "$FAIL_N" -ge "$DEAD_CYCLES" ] && [ "$(($(date +%s) - LAST_SWITCH))" -ge "$MIN_GAP" ]; then
      log "当前 $now 连续 ${FAIL_N} 轮超时，切到 $best_name（${best_d}ms）"
      [ "$DRY" -eq 1 ] && return 0
      switch_to "$best_name" && { LAST_SET=$best_name; LAST_SWITCH=$(date +%s); CONFIRM_N=0; FAIL_N=0; st_save; }
    else
      log "当前 $now 超时（${FAIL_N}/${DEAD_CYCLES}）"
    fi
    return 0
  fi
  FAIL_N=0

  if [ "$now" = "$best_name" ]; then
    log "当前 $now ${cur_d}ms（本组最快，保）"
    CONFIRM_N=0; st_save; return 0
  fi

  # 延迟没明显优势就不去花流量测吞吐
  if ! faster "$cur_d" "$best_d" "$GATE"; then
    log "当前 $now ${cur_d}ms ｜ 最快 $best_name ${best_d}ms ｜ 保（差距不到 $(printf '%.1f' "$GATE") 倍，不测吞吐）"
    CONFIRM_N=0; st_save; return 0
  fi

  if [ "$DRY" -eq 1 ]; then
    log "dry-run: 当前 $now ${cur_d}ms ｜ 候选 $best_name ${best_d}ms ｜ 本应测吞吐（本组最快差 $(awk -v a="$cur_d" -v b="$best_d" 'BEGIN{printf "%.2f", a/b}') 倍）"
    return 0
  fi

  cur_k=$(probe "$now"); switch_to "$now"       # 测完先回到原节点
  best_k=$(probe "$best_name"); switch_to "$now"
  cool=$((COOLDOWN - ($(date +%s) - LAST_SWITCH)))
  [ "$cool" -lt 0 ] && cool=0

  action=$(decide "${cur_k:-0}" "${best_k:-0}" "$CONFIRM_N" "$cool" "$dead")
  ratio=$(awk -v b="${best_k:-0}" -v c="${cur_k:-0}" 'BEGIN{ if (c>0) printf "%.2f", b/c; else print "inf" }')

  case "$action" in
    switch)
      if [ "$(($(date +%s) - LAST_SWITCH))" -lt "$MIN_GAP" ]; then
        log "当前 $now ${cur_d}ms/${cur_k}KB/s ｜ 候选 $best_name ${best_d}ms/${best_k}KB/s ｜ 保（距上次切换不到 ${MIN_GAP}s）"
      else
        switch_to "$best_name"
        log "切换 → $best_name ${best_d}ms/${best_k}KB/s（原 $now ${cur_d}ms/${cur_k}KB/s，${ratio} 倍）"
        LAST_SET=$best_name; LAST_SWITCH=$(date +%s); CONFIRM_N=0
      fi
      ;;
    wait)
      CONFIRM_N=$((CONFIRM_N + 1))
      log "当前 $now ${cur_k}KB/s ｜ 候选 $best_name ${best_k}KB/s（${ratio} 倍）｜ 待确认 ${CONFIRM_N}/${CONFIRM}"
      ;;
    force)
      switch_to "$best_name"
      log "切换 → $best_name（当前 $now 失效或慢到 ${cur_k}KB/s）"
      LAST_SET=$best_name; LAST_SWITCH=$(date +%s); CONFIRM_N=0
      ;;
    *)
      CONFIRM_N=0
      log "当前 $now ${cur_d}ms/${cur_k}KB/s ｜ 候选 $best_name ${best_d}ms/${best_k}KB/s ｜ 保（${ratio} 倍 < ${MARGIN}）"
      ;;
  esac
  st_save
}

trap 'log "退出（Ctrl+C）"; exit 0' INT TERM
st_load
log "看门狗·Android 控制器：组=$GROUP 候选=$CANDS 间隔=${INTERVAL}s 倍数=$MARGIN 确认=${CONFIRM}轮 冷却=${COOLDOWN}s"
log "客户端 API=$API 混合口=$MIXED ｜ 不持有 VPN，只翻选择器"

if [ "$ONCE" -eq 1 ]; then round; exit $?; fi
while :; do
  round
  sleep "$INTERVAL"
done