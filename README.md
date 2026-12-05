# Proxy Watchdog v3.12（Windows）/ mac v0.1 · 代理看门狗

> **中文**：一个"自动选最快代理"的看门狗。同时管理 **Clash Verge** 与 **SakuraCat** 两个代理内核，持续测速，谁快走谁；当前侧变慢就自动换节点。一个终端窗口，无托盘、无弹窗、**绝不开机自启**。
>
> **English**: A watchdog that automatically picks the fastest proxy. It manages both the **Clash Verge** and **SakuraCat** cores, keeps measuring speed, routes traffic through whichever is faster, and rotates nodes when the active side slows down. One terminal window, no tray icon, no pop-ups, **never auto-starts**.

| 项目 / Item | 值 / Value |
|---|---|
| 版本 / Version | Windows `watchdog.ps1` v3.12 · macOS `mac/watchdog.py` v0.1 |
| 平台 / Platform | Windows 10 / 11，PowerShell 5.1（系统自带 / built-in） |
| macOS 版 / macOS port | **✅ 已真机实测（macOS 15.7.4 arm64）** · [`mac/`](mac/)：Python 3 单文件，同一套测速/选边策略，外壳换成 `networksetup`；说明见 [`mac/README.md`](mac/README.md) |
| Android 版 / Android port | **✅ 真机已跑通安装·自检·测速探针·真实切换（24 h 稳定性未验证）** · [`android/`](android/)：不装 APK、不要 root——现成 mihomo 客户端持有 VPN，`android/watchdog.sh` 用 Clash API 测速并翻选择器（只奶云，无 Sakura 兜底）；说明、日常命令与真机故障记录见 [`android/README.md`](android/README.md) |
| iPad 版 / iPadOS port | **⚠️ 控制口侧已验证，iPad 侧未验证** · [`ipad/`](ipad/)：iPadOS 没有 shell，单文件 Python（只用标准库）跑在 a-Shell / iSH 里，判据与 Android 版逐条一致，同样只奶云；前提、命令与故障处理见 [`ipad/README.md`](ipad/README.md) |
| 权限 / Privileges | **不需要管理员 / No admin required**（TUN 已强制关闭 / TUN forced off） |
| 入口 / Entry points | HTTP `127.0.0.1:17890` · SOCKS5 `127.0.0.1:17891` |
| 程序目录 / Program dir | **克隆到的目录**（下文命令示例统一用本机路径 `D:\all\1-vpn`）；mac / android / ipad 版在各子目录，状态与日志写在对应目录下的 `state/`、`logs/`，运行时生成、不入库 / the directory you cloned into (examples below use this machine's `D:\all\1-vpn`); the mac / android / ipad ports live in their subdirectories and write `state/` and `logs/` there at runtime (gitignored) |
| 运行模式 / Mode | 前台后台进程 / user process（**不是服务 / not a service**） |

> **克隆即用 / Clone and run**：三端都是「克隆 → 运行一次 -Setup（或直接启动）→ 双击启动」，客户端装在哪、端口多少、订阅组叫什么由脚本自己探测；本机差异写在 config.local.json（git 忽略）。详见 **[QUICKSTART.md](QUICKSTART.md)**。
> **文档地图 / Doc map**：上手 [QUICKSTART.md](QUICKSTART.md) · 出问题 [TROUBLESHOOTING.md](TROUBLESHOOTING.md) · 为什么这么设计 / 踩过的坑 [PITFALLS.md](PITFALLS.md) · 侧栏面板插件 [dsh-vpn-watchdog](https://github.com/31guzhou/dsh-vpn-watchdog)

> **macOS 版快速上手 / macOS quick start**
>
> **中文**
>
> 1. Clash Verge → 设置：关 **系统代理**、关 **TUN**、关 **代理守卫**（否则和看门狗互相改写，每 10 秒一打架）；
> 2. SakuraCat → 设置：本地代理端口从 `7897` 改成 **`12450`**（不要用 `7898`——Clash 的 `socks-port` 已占用）；
> 3. `cd mac && chmod +x *.command`，然后双击 `启动看门狗.command`（或终端 `python3 watchdog.py`）。
>
> 未移植：`core` 模式、账号额度查询（mac 版只记本机流量）。SakuraCat 切节点依赖它的控制口
> （默认 `39797`，换机器请先用 `lsof -nP -iTCP -sTCP:LISTEN | grep -i vortex` 复核）。
> 完整说明、8 条验收命令、已知差异与一键回滚：**[`mac/README.md`](mac/README.md)**。
>
> **English**
>
> 1. Clash Verge → Settings: turn off **system proxy**, **TUN** and **proxy guard** (they would rewrite the proxy behind
>    the watchdog's back every 10 s);
> 2. SakuraCat → Settings: change its local proxy port from `7897` to **`12450`** (not `7898` — Clash's `socks-port`
>    already holds it);
> 3. `cd mac && chmod +x *.command`, then double-click `启动看门狗.command` (or run `python3 watchdog.py` in a terminal).
>
> Not ported: `core` mode and provider quota lookup (the macOS build only records local traffic). SakuraCat node switching
> needs its control endpoint (default `39797`; re-check with `lsof -nP -iTCP -sTCP:LISTEN | grep -i vortex` on a new
> machine). Full manual, 8 acceptance commands, known differences and one-command rollback:
> **[`mac/README.md`](mac/README.md)**.

> **Android 版快速上手 / Android quick start**
>
> **中文**
>
> 手机上的「看门狗」不是一个 APK：**现成的 mihomo 客户端持有 VPN**，Termux 里一个 shell 控制器通过客户端的 Clash API 测速、翻选择器。不 root、不开 TUN、不装自启。
>
> **一次性准备（约 10 分钟）**
>
> 1. 装一个 mihomo 内核客户端：**Clash Meta for Android** 或 **FlClash**；
> 2. 客户端里添加奶云订阅、更新一次，分组选 `自动选择`（控制器接下来会接管这个选择器）；
> 3. 打开**外部控制 / External Controller**：地址 `127.0.0.1:9090`，设一个 secret，顺手记下**混合端口**（默认 `7890`）；
> 4. 装 Termux（F-Droid 或 GitHub 版），`termux-change-repo` → **Mirrors in China**，再跑一次 `termux-setup-storage`。
>
> **安装（三种任选）**
>
> - 联网：`curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash`
> - 拉不动 GitHub（`curl: (35)` / `(28)`）：换 jsDelivr 镜像 `https://cdn.jsdelivr.net/gh/31guzhou/proxy-watchdog@main/android/install.sh`
> - 完全没外网：USB 把 `watchdog.sh` / `start.sh` / `stop.sh` / `config.json` 拷到 `/sdcard`，按 [`android/README.md`](android/README.md) 的「离线安装」放好再跑
>
> 安装器会修 `curl` / `jq`、拉脚本、跑 7 条自检、核对客户端控制口，然后直接开始运行；以后更新就是重跑同一行。
>
> **日常命令**
>
> - 启动 `bash ~/proxy-watchdog/start.sh`（设个别名，以后只敲 `wd`）；停止 `Ctrl+C`，没有窗口就 `bash ~/proxy-watchdog/stop.sh`；
> - 只看判定不实际切换：`watchdog.sh --once --dry-run`；只验逻辑（7 条断言、不联网）：`watchdog.sh --self-test`；
> - 顺序固定：**先连客户端 VPN，再启动控制器**（反了第一轮会报「候选组测不出任何节点」）。
>
> **它什么时候才切**：当前节点比候选慢 1.5 倍以上，才花流量测那一个候选的吞吐；吞吐差 2 倍、连续 3 轮确认、离上次切换满 600 秒才真切；当前节点连续 2 轮超时则直接换最快的。手动在客户端点了节点，控制器让位 30 分钟，避免和人打架。
>
> 流量很省：一轮常规只有一次延迟 sweep（几 KB），按每小时触发 6 次算约 **2.4 MB/小时**；只有「候选明显更快」时才测 2 个节点 × 200 KB。
>
> **常见的坑**
>
> - MIUI / 各家省电策略十几分钟就把 Termux 杀掉 → 省电策略设「无限制」、最近任务里加锁，需要常驻再跑 `termux-wake-lock`；
> - 提示「已在运行」但确定没有第二个实例 → `stop.sh` 收干净；确有把握再用 `start.sh --force` 越过存活检查；
> - 控制器退出后网络停在最后一个节点、不再自动换 → 属预期（选择器被写成了具体节点），重启控制器才恢复；
> - `curl` 报 `CANNOT LINK EXECUTABLE` / `SSL_set_quic_tls_early_data_enabled` → 用 `apt update && apt -y install curl jq` 修，**不要** `pkg install curl`。
>
> **与 Windows 版的差别**：手机只有一条腿（**只有奶云，没有 Sakura 兜底**）；控制器不持有 VPN，VPN 由客户端持有；参数按手机网络噪声放宽（`margin` 2.0、确认 3 轮、冷却 600 s、`min_kbs` 50）。
>
> **验证到哪一步**：真机（Redmi K80 Ultra，奶云 meta `alpha-0455d0d`）已跑通离线安装、7/7 自检、延迟 sweep、真实切换一次、停止清锁；**24 小时长跑未验证**。完整命令表、12 条真机故障与全部参数：**[`android/README.md`](android/README.md)**。
>
> **English**
>
> The "watchdog" on a phone is not an APK: an existing **mihomo client owns the VPN**, and a small shell controller in Termux
> latency-tests and flips the client's selector through its Clash API. No root, no TUN, no auto-start.
>
> **One-time setup (~10 minutes)**
>
> 1. Install an mihomo-based client: **Clash Meta for Android** or **FlClash**.
> 2. Add the MilkCloud subscription, refresh it once, and select `自动选择` (the controller takes over that selector).
> 3. Enable **External Controller**: `127.0.0.1:9090` plus a secret; note the **mixed port** (default `7890`).
> 4. Install Termux (F-Droid or GitHub build), run `termux-change-repo` → **Mirrors in China**, then `termux-setup-storage`.
>
> **Install (pick one)**
>
> - Online: `curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash`
> - GitHub unreachable (`curl: (35)` / `(28)`): `curl -fsSL https://cdn.jsdelivr.net/gh/31guzhou/proxy-watchdog@main/android/install.sh | bash`
> - No external network at all: copy `watchdog.sh` / `start.sh` / `stop.sh` / `config.json` to `/sdcard` over USB and follow
>   the offline-install section of [`android/README.md`](android/README.md).
>
> The installer fixes `curl` / `jq`, fetches the scripts, runs 7 self-checks, verifies the client's control endpoint, then starts
> running. Updating later is the same one-liner.
>
> **Daily use**
>
> - Start with `bash ~/proxy-watchdog/start.sh` (alias it to `wd`); stop with `Ctrl+C`, or `bash ~/proxy-watchdog/stop.sh` when there is no window.
> - Decision only, no switching: `watchdog.sh --once --dry-run`; logic only (7 assertions, offline): `watchdog.sh --self-test`.
> - Order matters: **connect the client VPN first, then start the controller** — the other way round makes the first cycle
>   report "the candidate group returned no nodes".
>
> **When it actually switches**: only when the current node is 1.5× slower than a candidate does it spend traffic measuring that
> one candidate; it switches when throughput is 2× better, confirmed over 3 consecutive cycles, at least 600 s after the last
> switch. Two consecutive timeouts on the current node switch immediately. Picking a node by hand in the client makes the
> controller stand down for 30 minutes.
>
> Traffic is small: a normal cycle is one latency sweep (a few KB) — about **2.4 MB/hour** at 6 triggers per hour; only a
> clearly faster candidate costs 2 × 200 KB.
>
> **Usual traps**
>
> - MIUI / aggressive power saving kills Termux within minutes → set the app's power policy to unrestricted, lock it in recents,
>   and run `termux-wake-lock` if it must stay alive;
> - "already running" with no second instance → clean up with `stop.sh`; only if you are sure, use `start.sh --force`;
> - after the controller exits the network stays on the last node and stops rotating → expected (the selector was pinned to a
>   concrete node); restart the controller;
> - `curl: CANNOT LINK EXECUTABLE` / `SSL_set_quic_tls_early_data_enabled` → fix with `apt update && apt -y install curl jq`,
>   **never** `pkg install curl`.
>
> **Differences from the Windows build**: the phone has a single leg (**MilkCloud only, no Sakura fallback**); the controller does
> not own the VPN — the client does; thresholds are relaxed for mobile networks (`margin` 2.0, 3 confirm cycles, 600 s cooldown,
> `min_kbs` 50).
>
> **How far it is verified**: on real hardware (Redmi K80 Ultra, MilkCloud meta `alpha-0455d0d`) — offline install, 7/7
> self-checks, latency sweeps, one real switch, clean stop; **a 24-hour run is not verified**. Full command table, 12 real-device
> failures and every parameter: **[`android/README.md`](android/README.md)**.

**目录 / Contents**

1. [30 秒上手 / 30-second start](#1-30-秒上手--30-second-start)
2. [它到底做什么 / What it actually does](#2-它到底做什么--what-it-actually-does)
3. [启动 / Start](#3-启动--start)
4. [停止 / Stop](#4-停止--stop)
5. [两个入口 / The two entry points](#5-两个入口--the-two-entry-points)
6. [选边策略 / Selection policy](#6-选边策略--selection-policy)
7. [运行模式 core / gui](#7-运行模式-core--gui)
8. [配置参考 / config.json reference](#8-配置参考--configjson-reference)
9. [文件与目录 / Files and state](#9-文件与目录--files-and-state)
10. [状态行怎么读 / Reading the status line](#10-状态行怎么读--reading-the-status-line)
11. [资源与流量开销 / Cost](#11-资源与流量开销--cost)
12. [故障排查 / Troubleshooting](#12-故障排查--troubleshooting)
13. [给 AI agent 的操作手册 / Manual for AI agents](#13-给-ai-agent-的操作手册--manual-for-ai-agents)
14. [安全与隐私 / Security and privacy](#14-安全与隐私--security-and-privacy)
15. [已知限制 / Known limitations](#15-已知限制--known-limitations)
16. [出口 IP 与「国内站点」判定 / Exit IP and "China site" detection](#16-出口-ip-与国内站点判定--exit-ip-and-china-site-detection)

---

## 1. 30 秒上手 / 30-second start

**中文**

| 我要做什么 | 双击 / 命令 |
|---|---|
| 开始用 | **`启动看门狗.cmd`** |
| 停止（推荐） | **`停止看门狗.cmd`** |
| 被强杀 / 关机后没网 | **`恢复网络.cmd`** |

就这三个。启动后等 **20~40 秒**，窗口出现 `就绪。按 Q / Ctrl+C / 关闭窗口 = 全部退出` 即可正常上网。**没有开机自启**，重启电脑后需要你手动双击一次。

**English**

| I want to | Double-click / command |
|---|---|
| Start using it | **`启动看门狗.cmd`** |
| Stop (recommended) | **`停止看门狗.cmd`** |
| Fix "no internet" after a forced kill / shutdown | **`恢复网络.cmd`** |

That's all three. Wait **20–40 s** after starting until the window prints `就绪。按 Q / Ctrl+C / 关闭窗口 = 全部退出`; then normal browsing works. There is **no auto-start**: after a reboot you must launch it manually.

---

## 2. 它到底做什么 / What it actually does

**中文**

```
                          ┌──────────────────────────┐
  系统代理 / 浏览器 ──────► │ HTTP 127.0.0.1:17890     │──┐
  你的程序            ──────► │ SOCKS5 127.0.0.1:17891   │──┤  看门狗自选中转
                          └──────────────────────────┘  │  (fastest wins)
                                                        │
                        ┌───────────────────────────────┴───────────────┐
                        │                                               │
              ┌─────────▼──────────┐                        ┌───────────▼─────────┐
              │ Clash 内核          │                        │ Sakura 内核          │
              │ verge-mihomo.exe    │                        │ core.exe (sing-box) │
              │ 混合口 7897         │                        │ 混合口 12450        │
              │ 控制口 9097 (随机密钥)│                        │ API 12440 (无认证)  │
              └────────────────────┘                        └─────────────────────┘
                 奶云 MilkCloud（包月，默认可选）              不限时（备用）
```

1. 启动两个代理**内核**（不启动它们的图形界面），
2. 每 10 秒给两侧做延迟探测，每 300 秒做一次吞吐测速（各下 200 KB），
3. 谁快（且尊重"优先奶云"的规则）就把 17890 / 17891 的中转指向谁，
4. 当前侧连续 3 次变慢 → 调它的 API 批量测节点延迟，切到最快的那个，
5. 代理进程崩了自动拉起；系统代理被别的软件改掉，每轮自动纠正，
6. 你按 Q / Ctrl+C / 关窗口 → 停中转、优雅关内核、还原系统代理，**不留任何残留**。

**English**

```
                          ┌──────────────────────────┐
  system proxy / browser ─►│ HTTP 127.0.0.1:17890     │──┐
  your apps              ─►│ SOCKS5 127.0.0.1:17891   │──┤  watchdog-owned relay
                          └──────────────────────────┘  │  (fastest wins)
                                                        │
                        ┌───────────────────────────────┴───────────────┐
                        │                                               │
              ┌─────────▼──────────┐                        ┌───────────▼─────────┐
              │ Clash core         │                        │ Sakura core         │
              │ verge-mihomo.exe   │                        │ core.exe (sing-box) │
              │ mixed port 7897    │                        │ mixed port 12450    │
              │ API 9097 (random)  │                        │ API 12440 (no auth) │
              └────────────────────┘                        └─────────────────────┘
                MilkCloud (monthly, default)                unlimited (backup)
```

1. It launches the two proxy **cores** (without their GUI front-ends).
2. Every 10 s it probes latency on both sides; every 300 s it measures throughput (200 KB per side).
3. Whichever side is faster (respecting the "prefer MilkCloud" rule) becomes the backend of the 17890 / 17891 relays.
4. If the active side is slow 3 cycles in a row, it calls that side's control API to latency-test all nodes and switches to the best one.
5. If a proxy process dies it is restarted automatically; if another program rewrites the system proxy, it is corrected every cycle.
6. When you press Q / Ctrl+C / close the window, it stops the relay, gracefully shuts down the cores and restores the system proxy — **no leftovers**.

### 能力一览 / Capabilities

| 能力 / Capability | 说明 / What it does |
|---|---|
| 双内核自动选边 / automatic side selection | 吞吐为主判据、真实连通性可否决、偏好侧有 1.9 倍滞回，附 2 轮确认 / throughput is the primary gate, real-site health can veto, the preferred side gets 1.9× hysteresis plus 2-cycle confirmation |
| 侧内节点轮换 / node rotation | 调控制 API 并发测所有节点，失败节点进 5 分钟黑名单，切换 30 秒防抖 / latency-tests every node through the control API, blacklists failures for 5 minutes, 30 s switch debounce |
| 真实连通性体检 / real-site health | 3 个真实站点，< 2/3 判坏线并立即切边；启动时可否决测速结论 / 3 real sites; below 2/3 marks the line broken and switches sides at once; at startup it can overrule the speed result |
| 出口国别守护 / exit-country guard | 每侧出口 IP/国别进状态行；当前侧可用时拒绝切到被判国内的出口 / exit IP and country per side go into the status line; refuses to switch to a domestic exit while the active side works |
| 上游失败感知 / upstream failure sensing | 中转层统计上游连接失败次数，涨了立刻体检，不等周期 / the relay counts upstream connection failures and runs a health pass immediately instead of waiting for the period |
| 前置规则 / prepend rules | 自定义规则插到订阅最前面，修「域名被判直连导致地区不符」（z.ai）/ custom rules go above the subscription's own rules, fixing "domain routed DIRECT, so the region check fails" (z.ai) |
| 订阅刷新 / subscription refresh | `sakura.sub_url` 每次启动刷新节点地址，机场换域名不再整侧 502 / `sakura.sub_url` refreshes node endpoints on every start, so a rotated provider domain no longer 502s the whole side |
| 流量记账 / traffic accounting | 中转层零额外开销记上下行 + 查机场账号额度；状态行显示今日用量 / the relay records bytes up and down at zero extra cost, provider quota is queried too, and today's usage shows in the status line |
| 克隆即用 / clone and run | 自动探测客户端路径/端口/订阅组；本机差异写 `config.local.json`；`-Setup` 向导 / client paths, ports and subscription groups are auto-detected; per-machine differences live in `config.local.json`; `-Setup` wizard |
| 强杀安全 / hard-kill safety | 内核在 Job Object；独立守护 1~3 秒还原系统代理；系统代理做备份/探测式还原 / cores live in a job object, a separate guard restores the system proxy within 1–3 s, and the restore itself is backup-based with a port probe |
| 干净停止 / clean stop | 6 步停止脚本（优雅 → 强杀 → 端口 → 代理 → 状态 → 汇总），退出码 0 = 干净 / a 6-step stop script (graceful → force → ports → proxy → state → summary); exit code 0 means clean |
| 单窗口前台 / one foreground window | 无托盘、无服务、**绝不自启**；关窗即退 / no tray icon, not a service, **never auto-starts**; closing the window exits |
| 配置热加载 / hot reload | 阈值、测速源、间隔改完下一轮生效；端口类需重启 / thresholds, speed sources and intervals apply on the next cycle; port changes need a restart |
| 三端 / three platforms | Windows（PowerShell 5.1）、macOS（Python 3，`mac/`）、Android/Termux（`android/`）/ Windows (PowerShell 5.1), macOS (Python 3, `mac/`), Android/Termux (`android/`) |

### 两个代理服务与邀请链接 / The two proxy services

本项目只做**调度**，两个机场的账号需要自己准备。没有账号时可以用下面的邀请链接注册：
This project only does the **scheduling**; you need accounts on the two providers yourself. If you have none, the invite links below can create one.

| 服务 / Service | 定位 / Role | 邀请链接 / Invite |
|---|---|---|
| **奶云 MilkCloud** | 包月流量型，默认可选的主力 / monthly quota, the default preferred side | <https://www.naiyun.vip/i/usIFk7f5> |
| **SakuraCat** | 不限时，作为备用侧 / time-unlimited, the backup side | <https://sakuracat-1.com/register?code=tABi7Dzl> |

> 两条都是**项目作者的邀请链接**：通过它注册会给作者少量返利，**价格与直接访问官网一致**，用不用完全自愿。
> 看门狗不绑定任何一家：`config.json` 里把某一侧 `enabled` 设成 `false`，另一侧可以单独跑。
>
> Both are the **project author's invite links**: signing up through them gives the author a small referral credit at
> **the same price as going to the sites directly** — entirely optional. The watchdog is not tied to either provider:
> set `enabled: false` for one side in `config.json` and the other runs on its own.

### 关联插件：DSH 侧栏面板 / Related plugin: DSH sidebar panel

如果用的是 **DeepSeek Harness（DSH）**，另有一个配套插件把本仓库的操作搬进侧栏面板：启停看门狗、查流量、
恢复网络、带代理运行、提交推送六个按钮，外加状态灯、输出尾巴和用量曲线（数据就是 `logs/` 里的状态行）。
**只做 Windows 与 macOS**；不注册 agent 工具（0 token）、纯本地、**不改本仓库任何文件**——不装也不影响命令行的用法。

→ **[`dsh-vpn-watchdog`](https://github.com/31guzhou/dsh-vpn-watchdog)**

If you use **DeepSeek Harness (DSH)**, a companion plugin moves this repository's operations into a sidebar panel:
six buttons (start, stop, traffic, restore network, run with proxy, commit and push) plus a status light, an output
tail and usage charts (parsed from the status lines in `logs/`). **Windows and macOS only**; no agent tool is
registered (zero tokens), everything is local, and **nothing in this repository is modified** — the CLI keeps
working with or without it.

→ **[`dsh-vpn-watchdog`](https://github.com/31guzhou/dsh-vpn-watchdog)**

---

## 3. 启动 / Start

**中文**

双击 **`启动看门狗.cmd`**。这是唯一入口，它会自动拉起两个内核。

正常启动约 20~40 秒，日志/窗口里依次出现：

```
[..] Clash 内核配置已生成(... TUN已关闭)
[..] 正在启动 Clash Verge 内核（无界面）...
[..] Clash Verge 就绪 (代理口 7897)
[..] 正在启动 SakuraCat 内核（无界面）...
[..] SakuraCat 就绪 (代理口 12450)
[..] 中转 127.0.0.1:17890 已启动并自检通过 (xxx ms) -> clash
[..] SOCKS5 中转 127.0.0.1:17891 已启动 -> clash
[..] 系统代理已接管 -> 127.0.0.1:17890 (已写所有权标记)
[START] 就绪。按 Q / Ctrl+C / 关闭窗口 = 全部退出；关机/注销会自动还原网络
```

**只起内核，不起前端界面**：`clash-verge.exe` / `com.sakuracat.app.exe` 不会启动，所以不会闪窗、不会有托盘图标，只留看门狗这一个终端窗口。

窗口标题：

```
Proxy Watchdog | 中转 127.0.0.1:17890 | 按Q退出
```

首次启动的两个额外行为：

- Clash：从 Clash Verge 的**当前订阅 profile** 生成内核配置 `state\clash_core.yaml`，直接跑 `verge-mihomo.exe`；**强制关闭 TUN**（内核模式无管理员权限，系统代理由看门狗接管）。
- SakuraCat：配置是**加密**的，首次（或缓存超过 **2 天**）需要短暂启动一次前端来解密配置，抓到后立刻关掉前端；之后都走缓存 `state\sakura_core_cfg.json`，完全不起前端。这一次会有约 **5~10 秒**的前端窗口（已尽量第一时间隐藏），只发生一次。

**English**

Double-click **`启动看门狗.cmd`**. It is the only entry point and it launches both cores.

A normal start takes 20–40 s and prints the lines shown above. It starts **cores only, never the GUI front-ends**, so there are no flashing windows and no tray icons — just this one terminal window.

Two first-run behaviours:

- Clash: a core config (`state\clash_core.yaml`) is generated from Clash Verge's **current subscription profile** and `verge-mihomo.exe` is launched directly; **TUN is forced off** (no admin rights in core mode, the system proxy is owned by the watchdog).
- SakuraCat: its config is **encrypted**, so on the first run (or when the cache is older than **2 days**) the front-end is started briefly to decrypt it and is closed immediately afterwards. All later runs use the cache `state\sakura_core_cfg.json` with no front-end at all. That single capture shows a front-end window for about **5–10 s** (hidden as fast as possible) and happens only once.

> **不要在看门狗运行期间手动打开这两个界面**：它们会各自再起一个内核抢端口。要用界面就先 `停止看门狗.cmd`。
> **Do not open either GUI while the watchdog is running** — each would spawn a second core and fight over the ports. Stop the watchdog first.

---

## 4. 停止 / Stop

**中文** —— 四种停止方式，效果都是「内核 + 中转 + 系统代理 全部收干净」：

| 方式 | 说明 |
|---|---|
| **双击 `停止看门狗.cmd`** | 最推荐。打印 6 步进度、最多等 45 秒优雅退出；等不到就按 PID 记录 + 命令行特征强杀，然后还原系统代理、清理 `state\`，最后打印汇总并**停住窗口**（不会一闪而过）。清理干净时退出码为 0 |
| 窗口里按 **Q** | 方便，但运行期间会吞掉你按的其他键（副作用） |
| **Ctrl+C** | 标准中断，走同一套完整清理 |
| **直接关窗口 / 任务管理器强杀** | 也安全：内核放在 **Job Object**（`KILL_ON_JOB_CLOSE`）里，看门狗进程一消失，两个内核会被系统**连带杀死**；关窗口还会顺带还原系统代理、清掉状态文件。**即使是被任务管理器"结束任务"这种完全没机会执行代码的强杀**，独立运行的"异常退出守护"（`proxy-guard.ps1`）也会在 1~3 秒内还原系统代理、清状态文件、收掉遗留内核 |

> **强杀也安全**：两个内核在 Job Object 里（看门狗一消失就被系统杀掉），另有独立守护进程（WMI 创建、**无窗口**、不随宿主进程树死）在 1~3 秒内还原系统代理、清状态、收遗留内核。为什么这样设计、踩过哪些坑，见 [PITFALLS.md](PITFALLS.md) 的 A 组。

正常停止（Q / Ctrl+C / 停止脚本）依次做：

1. 停掉 17890 / 17891 中转；
2. **优雅关闭**两个内核（`taskkill` 不带 `/F`，2.5 秒内没退才强杀）；
3. **探测式**还原系统代理 —— 原端口还活着就还原，死了就关闭（避免指向死端口）；
4. 按字段还原 `verge.yaml`、还原 Clash 控制口密钥；
5. 删除 `state\` 下的运行时文件（`pids.txt`、`sysproxy.backup`、`proxy.owned`、`STOP`）；
6. 关闭作业对象（作业内若还有漏网进程一并终止）。

日志最后两行应类似：

```
[STOP] 退出清理完成: 中转已停; 优雅关闭=2 强停=0; 系统代理已还原为原设置
[STOP] ================ 看门狗已退出 ================
```

`停止看门狗.cmd` 处理的异常场景（这就是它比"只写一个 STOP 文件"可靠的地方）：

- 看门狗**卡死**：等不到优雅退出 → 强杀；
- 看门狗**已经被关掉**但内核还在：只清内核和端口，不动任何 shell；
- 系统代理仍指向已死的 17890：自动还原或关闭（恢复直连）；
- 端口被**别的程序**占着：明确报告"不是自己的"，不会误杀。

停止脚本自身的安全措施：遍历自己的**祖先进程链**并跳过（避免误杀调用它的终端/上层进程）；只处理命令行里带本项目路径的 `verge-mihomo / core / clash-verge / com.sakuracat.app`，以及 `-File ...\watchdog.ps1` 的 PowerShell（明确排除 `stop-watchdog.ps1`）。

**关机 / 注销**是另一条路径：毫秒级关闭系统代理（保证重启后有网）、立即杀内核、清状态文件，不做完整清理。

**English**

Four stop methods, all ending with "cores + relays + system proxy cleaned up":

| Method | Notes |
|---|---|
| **Double-click `停止看门狗.cmd`** | Recommended. Prints 6 numbered steps, waits up to 45 s for a graceful exit, then force-kills by PID record + command-line signature, restores the system proxy, cleans `state\`, and **pauses** so the window stays readable. Exit code 0 = fully clean |
| Press **Q** in the window | Convenient, but it swallows other key presses while running |
| **Ctrl+C** | Standard interrupt, same full cleanup |
| **Close the window / kill from Task Manager** | Also safe: both cores live in a **Job Object** (`KILL_ON_JOB_CLOSE`), so the OS kills them the moment the watchdog process disappears; closing the window also restores the proxy and drops the state files. Even a hard Task Manager kill — with no chance to run cleanup code — is covered by the **exit guard** (`proxy-guard.ps1`) described below |

> **Hard-kill safe**: both cores live in a Job Object (the OS kills them the moment the watchdog disappears), and a separate guard process (created via WMI, **windowless**, not in the watchdog's process tree) restores the system proxy, clears state and reaps orphan cores within 1–3 s. Why it is built this way: [PITFALLS.md](PITFALLS.md), group A.

A normal stop performs, in order: stop the relays → gracefully shut down both cores (`taskkill` without `/F`, force-kill only after 2.5 s) → **probe-based** system-proxy restore (restore if the original port is alive, otherwise disable it) → restore `verge.yaml` and the Clash controller secret field by field → delete the runtime files in `state\` → close the job object (anything left inside is terminated).

`停止看门狗.cmd` handles the ugly cases a bare STOP file cannot: hung watchdog → force-kill; watchdog already gone but cores alive → clean only the cores and ports, never touch a shell; system proxy still pointing at a dead 17890 → restore or disable; port held by **another** program → reports it instead of killing the wrong thing. The script also walks and skips its own **ancestor chain**, so it can never kill the terminal that launched it.

**Shutdown / logoff** takes a different path: it disables the system proxy in milliseconds (so the machine has internet after reboot), kills the cores immediately and drops the state files, skipping the full cleanup.

---

## 5. 两个入口 / The two entry points

| 协议 / Protocol | 地址 / Address | 用途 / Use |
|---|---|---|
| HTTP 代理 / HTTP proxy | `127.0.0.1:17890` | 浏览器、系统代理、aria2 等 / browsers, system proxy, aria2, … |
| SOCKS5 代理 / SOCKS5 proxy | `127.0.0.1:17891` | 需要 SOCKS5 的程序 / apps that need SOCKS5 (games, some tools) |

**中文**：两者永远只填**固定地址**，内部自动接到当前最快的代理；系统代理指向 17890，退出时还原。两个端口都只监听 `127.0.0.1`（回环），局域网内其他机器无法使用，也不会被防火墙弹窗打扰。

**English**: Both are **fixed addresses**; the backend behind them switches automatically. The system proxy points at 17890 and is restored on exit. Both listeners bind to `127.0.0.1` only, so they are not reachable from the LAN and never trigger firewall prompts.

```powershell
# 测试 HTTP 中转 / test the HTTP relay
curl.exe -sS --noproxy '*' -x http://127.0.0.1:17890 -m 15 -o NUL -w "%{http_code} %{speed_download}`n" https://proof.ovh.net/files/10Mb.dat

# 测试 SOCKS5 中转 / test the SOCKS5 relay
curl.exe -sS --noproxy '*' --socks5-hostname 127.0.0.1:17891 -m 15 -o NUL -w "%{http_code} %{speed_download}`n" https://proof.ovh.net/files/10Mb.dat
```

8 并发压测参考：SOCKS5 聚合约 **1.7 MB/s**，HTTP 约 **0.6 MB/s**（受上游节点波动影响，中转本身不是瓶颈）。
8-parallel test reference: SOCKS5 aggregates about **1.7 MB/s**, HTTP about **0.6 MB/s** — upstream variance dominates; the relay itself is not the bottleneck.

### 让别的程序也走看门狗 / Routing other tools through the watchdog

**中文**

中转口是**标准 HTTP 代理**，支持 `CONNECT`（HTTPS 隧道），所以 git / gh / npm / pip / curl 都能直接用。本机已经这样配置好：

| 工具 / Tool | 现状 / Status |
|---|---|
| **git** | 已**全局配置**（`%USERPROFILE%\.gitconfig`）：`github.com`、`api.github.com`、`codeload.github.com`、`raw.githubusercontent.com`、`objects.githubusercontent.com`、`gist.github.com`、`gist.githubusercontent.com` 七个域名自动走 `http://127.0.0.1:17890` → `git clone / pull / push` **不需要加任何参数** |
| **gh / npm / pip / curl 等** | 双击 **`带代理运行.cmd`**：它会检查 17890 是否在监听，然后开一个已设好 `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` / `NO_PROXY` 的窗口；也可以直接带命令：`带代理运行.cmd gh repo view 31guzhou/proxy-watchdog` |
| **临时单条命令** | PowerShell：`$env:HTTPS_PROXY='http://127.0.0.1:17890'`（只对当前会话有效） |

要点：

- **前提是看门狗在跑**。没跑时 git 会**立刻**报 `Failed to connect to 127.0.0.1:17890`（快速失败，不会卡住），启动看门狗即可。
- 想临时**绕过**代理直连：`git -c http.https://github.com/.proxy= <命令>`（等号后留空）。
- 也可以走 SOCKS5：`socks5h://127.0.0.1:17891`。
- 实测：`git ls-remote`、`git clone --depth 1`（14 个文件，含 `.ps1` BOM 校验）、`git push`、`curl https://github.com`（200 / 1.9 s）经 17890 全部成功，而当时**直连全部超时**。
- ⚠️ **不要**为此设置"用户级全局环境变量"：看门狗没开时会把所有联网程序（包括 DSH 自己的模型请求）一起拖垮。本方案只影响 git 的 GitHub 域名，以及你手动打开的代理窗口。

**English**

The relay is a **standard HTTP proxy** that supports `CONNECT` (HTTPS tunnelling), so git / gh / npm / pip / curl all work through it. This machine is already set up:

| Tool | Status |
|---|---|
| **git** | **Global config** (`%USERPROFILE%\.gitconfig`) scopes the proxy to seven GitHub hosts (`github.com`, `api.github.com`, `codeload.github.com`, `raw.githubusercontent.com`, `objects.githubusercontent.com`, `gist.github.com`, `gist.githubusercontent.com`) → `http://127.0.0.1:17890`, so `git clone / pull / push` need **no extra flags** |
| **gh / npm / pip / curl …** | Double-click **`带代理运行.cmd`**: it checks that 17890 is listening, then opens a window with `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` / `NO_PROXY` set. One-shot form: `带代理运行.cmd gh repo view 31guzhou/proxy-watchdog` |
| **Single ad-hoc command** | PowerShell: `$env:HTTPS_PROXY='http://127.0.0.1:17890'` (this session only) |

Notes:

- **The watchdog must be running.** Otherwise git fails *immediately* with `Failed to connect to 127.0.0.1:17890` — start the watchdog; it never hangs.
- To bypass the proxy for one command: `git -c http.https://github.com/.proxy= <cmd>` (empty value).
- SOCKS5 works too: `socks5h://127.0.0.1:17891`.
- Verified: `git ls-remote`, `git clone --depth 1` (14 files, BOM checked), `git push` and `curl https://github.com` (200 / 1.9 s) all worked through 17890 while **direct connections timed out**.
- ⚠️ Do **not** set user-level global proxy environment variables for this: when the watchdog is stopped they would break every networked app (including DSH's own model calls). This setup only touches git's GitHub hosts plus the window you open by hand.

**一键提交推送 / One-click commit + push**

**中文**：改完代码或文档，双击 **`提交推送.cmd`** 即可（或带说明：`提交推送.cmd "fix: 说明"`）。它会依次：

1. 检查 17890 是否在监听（没开就警告，并改为**直连推送**，不会被 scoped git 代理卡住）；
2. 把 `D:\exper\_session_20261127_watchdog\*.md` 同步到 `docs\session-20261127-watchdog\`（目录不存在就跳过）；
3. `git add -A`；没有改动就跳过提交；
4. 用给定说明提交（不传则用 `update: 日期 时间`）；
5. `git push`；失败时依次重试「强制走中转」→「直连（绕过 scoped 代理）」，全失败才报错。

给 agent 用的非交互模式：`cmd /c 提交推送.cmd "msg" -q`（`-q` 表示不暂停，退出码 0/1）。

**English**: after changing code or docs, just double-click **`提交推送.cmd`** (or `提交推送.cmd "message"`). It: checks that 17890 is listening (if not, it warns and switches to a **direct push**, so the scoped git proxy never blocks you) → syncs the session docs snapshot into `docs\session-20261127-watchdog\` (skipped when absent) → `git add -A` → commits (auto message `update: <date> <time>` when omitted) → `git push`, retrying through the relay and then directly. Non-interactive for agents: `cmd /c 提交推送.cmd "msg" -q` (no pause; exit code 0/1).

---

## 6. 选边策略 / Selection policy

**中文**

奶云是**包月**的、SakuraCat 是**不限时**的，所以策略是：**默认用奶云，奶云不行了才用 SakuraCat**，但速度和可用性仍然是第一优先。

规则（配置在 `config.json` 的 `prefer` 段）：

- **启动时**：只要奶云可用，且 SakuraCat 没有比它快 `1.5 × 1.25 ≈ 1.9` 倍以上，就走奶云；
- **在奶云上**：只有 SakuraCat 明显更快（同样 1.9 倍门槛）才切走，防止被一次测速抖动带跑；
- **在 SakuraCat 上**：奶云一旦恢复可用、且速度达到 SakuraCat 的 **80%** 以上，就自动切回奶云；
- **奶云连续不可用（连续 2 次）** → 立即切到 SakuraCat；两侧都不可用才算真断。

状态行会标出当前选择：`用 Clash Verge ★首选` / `用 SakuraCat`，末尾还有 `首选 奶云/Clash`。
想改成"优先 SakuraCat"，把 `prefer.side` 改成 `"sakura"`，下一轮热加载生效。

**节点切换**（同一侧内部）：
- 当前侧连续 **3 次**不达标 → 调该侧控制 API，用 **16 线程**批量测所有节点延迟，切到最快的；
- 失败节点进 **5 分钟黑名单**；切换有 **30 秒防抖**；
- 主节点组每 **5 分钟**重新解析一次（防止你运行期间把 Clash 改成 rule/global 模式后切错组）；
- 判断"慢"用**自适应基线**：取近 10 次吞吐的中位数，跌破其 30%（且不低于 `min_kbs=20`）才算慢，不会因一次抖动就切。

**English**

MilkCloud (奶云) is a **monthly-quota** subscription while SakuraCat is **unlimited**, so the policy is: **prefer MilkCloud, fall back to SakuraCat** — but speed and availability still come first.

Rules (`prefer` block in `config.json`):

- **At startup**: use MilkCloud as long as it is reachable and SakuraCat is not more than `1.5 × 1.25 ≈ 1.9×` faster;
- **While on MilkCloud**: switch away only if SakuraCat is clearly faster (same 1.9× threshold), so a single noisy measurement cannot derail it;
- **While on SakuraCat**: switch back to MilkCloud as soon as MilkCloud is reachable and reaches **80 %** of SakuraCat's throughput;
- **MilkCloud unreachable for 2 cycles in a row** → switch to SakuraCat immediately; only both sides failing counts as "down".

The status line marks the choice (`用 Clash Verge ★首选` / `用 SakuraCat`) and ends with `首选 奶云/Clash`. To prefer SakuraCat instead, set `prefer.side` to `"sakura"` — picked up by hot reload on the next cycle.

**Node rotation** (within a side): 3 consecutive slow cycles → latency-test all nodes through the control API with **16 workers** → switch to the fastest. Failed nodes are blacklisted for **5 minutes**; switching has a **30 s debounce**. The main proxy group is re-resolved every **5 minutes** (so switching Clash to rule/global mode at runtime does not point it at the wrong group). "Slow" uses an **adaptive baseline**: median of the last 10 throughput samples, failing only below 30 % of that (floor `min_kbs=20`), so a single jitter does not trigger a switch.

**v3.10 起 / Since v3.10**

- 吞吐是主判据（≥ `min_kbs` 才算可用）；探测只在"吞吐没测出来"时顶替；真实连通性可以**一票否决**——「探测 30 ms 但吞吐 15 KB/s」= 不可用（延迟只证明握手快，带宽被挤爆）。
  Throughput is the primary criterion (>= `min_kbs`); the probe only stands in when throughput has no number; real connectivity can veto. A 30 ms probe with 15 KB/s throughput counts as **unusable**.
- 测速先看探测：一侧探测不通、另一侧通 → 跳过那一侧的 195 KB；吞吐周期 120 s → 300 s。
  A side whose probe just failed is skipped by the throughput sample (saves 195 KB); the throughput period went from 120 s to 300 s.
- 体检按侧计时，空闲侧每 ~2 分钟也测一次，状态行 `S=x/3` 不再是启动时的旧数字。
  Health freshness is tracked per side and the idle side is re-checked every ~2 minutes, so `S=x/3` is no longer a startup leftover.

### 真实连通性体检（v3.5 起）/ Real-connectivity health check (since v3.5)

**中文**

**为什么还要一层体检**：吞吐和单点延迟只能证明"大文件那条路通"，证明不了"网页能打开"。体检补的就是这一层（来龙去脉见 [PITFALLS.md](PITFALLS.md) 的 B1）。

**做法**：看门狗每 **30 秒**（或中转出现上游失败、当前侧探测失败时立刻）用 **3 个真实站点**过一遍当前侧：`gstatic/generate_204`、`baidu.com`、`bing.com`，数"通了几个"。

- 判据：HTTP 状态 < 500 且拿到响应才算通；代理自己返回 **5xx（如 502）= 上游坏了**，不算通；
- **至少 2/3 通**才算这条线真的好（`health.min_ok_ratio`）；
- **当前侧不通、另一侧通 → 立刻切边**，这条优先级**高于**测速门槛、80% 回切比例和出口国别判断（保网第一）；
- **两侧都不通 → 触发节点轮换**（按原有 3 次阈值），换节点后再体检；
- 启动时也先体检一次：测速说 Sakura 更快、但体检发现它只有 0/3，就**否决测速结论**直接走奶云（见 `首轮连通性否决` 日志）；
- 状态行末尾多了 `连通 C=3/3 S=0/3` 字段，一眼看出两侧真实可用站点数。

**English**

**Why a health pass on top of throughput**: throughput and a single latency probe only prove that the big-file route works, not that pages open. The health pass covers that gap (background: [PITFALLS.md](PITFALLS.md), B1).

**Fix**: every **30 s** (or immediately when relay upstream connections fail or the active side's probe fails) the watchdog opens **3 real sites** through the active side — `gstatic/generate_204`, `baidu.com`, `bing.com` — and counts how many succeed.

- A site counts as reachable only with a real response and HTTP status < 500; **5xx from the proxy itself (e.g. 502) means the upstream is broken** and does not count;
- **At least 2/3** must work (`health.min_ok_ratio`);
- **Active side bad, other side good → switch sides immediately**, and this outranks the throughput margin, the 80 % return ratio and the exit-country guard (network first);
- **Both sides bad → node rotation** (existing 3-cycle threshold), then re-check;
- Startup also runs a health pass: if speed says Sakura is faster but health shows 0/3, the speed verdict is **overruled** and MilkCloud is used (log line `首轮连通性否决`);
- The status line gains `连通 C=3/3 S=0/3` — real usable-site counts for both sides.

---

## 7. 运行模式 core / gui

| 模式 / Mode | 行为 / Behaviour |
|---|---|
| **`core`（默认 / default）** | 只启动内核 `verge-mihomo.exe` / `core.exe`，**没有**图形界面、没有托盘、没有额外窗口。系统代理由看门狗接管。/ Starts only the cores; no GUI, no tray, no extra windows. The watchdog owns the system proxy. |
| `gui` | 启动完整前端（`clash-verge.exe` / `com.sakuracat.app.exe`）并尝试隐藏其窗口；会备份/还原 `verge.yaml` 与控制口密钥。需要看界面或改配置时用。/ Launches the full front-ends and tries to hide their windows; backs up/restores `verge.yaml` and the controller secret. Use it when you want the GUIs. |

**中文**：想回旧的"前端模式"，把 `config.json` 的 `launch_mode` 改成 `gui`（**需要重启看门狗**，不属于热加载项）。
**English**: To go back to the old front-end behaviour, set `launch_mode` to `gui` in `config.json` (requires a **restart**; not hot-reloaded).

---

## 8. 配置参考 / config.json reference

文件 / File: `D:\all\1-vpn\config.json` · **热加载 / hot-reloaded**: 标 ✅ 的改完下一轮生效，其余需要重启 / entries marked ✅ apply on the next cycle, the rest need a restart.

### 顶层 / Top level

| 键 / Key | 默认 / Default | 含义 / Meaning | 热加载 / Hot |
|---|---|---|---|
| `interval_seconds` | `10` | 主循环间隔（秒）/ main loop interval (s) | ✅ |
| `relay_port` | `17890` | HTTP 中转口 / HTTP relay port | — |
| `socks_port` | `17891` | SOCKS5 中转口 / SOCKS5 relay port | — |
| `launch_mode` | `"core"` | `core` 只起内核 / `gui` 起前端 / cores only vs front-ends | — |
| `prefer.side` | `"clash"` | 首选侧 / preferred side: `clash` 或 `sakura` | ✅ |
| `prefer.stickiness` | `1.25` | 偏好侧粘性倍数 / stickiness multiplier | ✅ |
| `prefer.return_ratio` | `0.8` | 首选侧恢复到多少比率即切回 / ratio at which the preferred side wins back | ✅ |
| `health.enabled` | `true` | 是否启用真实连通性体检 / enable real-connectivity health check | ✅ |
| `health.every_seconds` | `30` | 体检周期 / health-check period | ✅ |
| `health.min_gap_seconds` | `12` | 两次体检最小间隔 / minimum gap between checks | ✅ |
| `health.timeout_ms` | `3500` | 单站点超时 / per-site timeout | ✅ |
| `health.min_ok_ratio` | `0.6` | 至少多少比例站点可用才算好线 / fraction of sites that must work | ✅ |
| `health.urls` | `gstatic/generate_204`、`baidu.com`、`bing.com` | 体检用的真实站点 / real sites used for the check | ✅ |
| `tool_proxy.enabled` | `true` | 开着时自动给 git / 环境变量挂中转 / auto-proxy git and env vars while running | ✅ |
| `tool_proxy.env` | `false` | 是否写用户环境变量 `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY/NO_PROXY`（**默认关**，见下文原因）/ whether to write the user env vars (**off by default**, see below) | ✅ |
| `tool_proxy.no_proxy` | `127.0.0.1`、`localhost`、`::1`、`.local`、`api.deepseek.com`、`.deepseek.com`、`chat.z.ai`、`z.ai` | 开了 `env` 时写进 `NO_PROXY` 的直连名单 / hosts bypassed when `env` is on | ✅ |
| `tool_proxy.git_hosts` | GitHub 系列域名 / GitHub host list | 要挂代理的 git 域名 / git hosts to point at the relay | ✅ |

### `speed` — 测速 / measurement

| 键 / Key | 默认 / Default | 含义 / Meaning | 热加载 / Hot |
|---|---|---|---|
| `probe_url` | `http://www.gstatic.com/generate_204` | 延迟探测 URL / latency probe URL | ✅ |
| `probe_timeout_ms` | `4000` | 探测超时 / probe timeout | ✅ |
| `urls` | `proof.ovh.net/files/10Mb.dat`、`ash-speed.hetzner.com/100MB.bin` | 吞吐下载源列表，失败自动轮换 / download sources, rotated on failure | ✅ |
| `max_bytes` | `200000` | 每侧每次下载字节数 / bytes per throughput sample | ✅ |
| `timeout_ms` | `7000` | 吞吐测量超时 / throughput timeout | ✅ |
| `min_kbs` | `20` | 绝对低速阈值（KB/s）/ absolute slow floor | ✅ |
| `throughput_every_seconds` | `300` | 吞吐测量周期 / throughput period | ✅ |
| `throughput_min_gap_seconds` | `60` | 两次吞吐测量的最小间隔 / minimum gap between samples | ✅ |

> 吞吐速率按**尾部**计算（跳过前 25% 的样本，避开 TCP 慢启动），否则 200 KB 的样本会严重低报。
> Throughput is computed from the **tail** of the transfer (first 25 % skipped, to avoid TCP slow start); otherwise a 200 KB sample under-reports badly.

### `switch` — 切换阈值 / switching thresholds

| 键 / Key | 默认 / Default | 含义 / Meaning | 热加载 / Hot |
|---|---|---|---|
| `fail_cycles_to_switch_relay` | `2` | 当前侧连续不可用几次切边 / unreachable cycles before side switch | ✅ |
| `relay_margin` | `1.5` | "明显更快"基础倍数 / "clearly faster" margin | ✅ |
| `relay_confirm_cycles` | `2` | 切边确认周期 / confirm cycles | ✅ |
| `node_fail_cycles` | `3` | 连续几次慢才切节点 / slow cycles before node rotation | ✅ |
| `node_cooldown_seconds` | `300` | 失败节点黑名单时长 / blacklist duration | ✅ |
| `node_min_interval_seconds` | `30` | 切节点防抖 / rotation debounce | ✅ |
| `delay_timeout_ms` | `2500` | 节点延迟测试超时 / node delay timeout | ✅ |
| `delay_workers` | `16` | 并发测速线程 / concurrent workers | ✅ |
| `delay_url` | `http://www.gstatic.com/generate_204` | 节点延迟测试 URL / node delay URL | ✅ |
| `side_restart_cooldown_seconds` | `60` | 端口挂死时的重启冷却 / restart cooldown for hung ports | ✅ |
| `max_side_restarts` | `3` | 单侧最大重启次数 / max restarts per side | ✅ |

### `tool_proxy` — 开看门狗就顺手把 git / 命令行挂上代理 / auto-proxy for git and CLI tools

**中文**：开着看门狗时，它做两件事；退出（含 `-RepairNetwork` / “恢复网络”/“停止看门狗”脚本）时**原样撤掉**，改过什么记在 `state\toolproxy.owned`：

1. **git 全链路**（默认开）：给 `git_hosts` 里每个域名写 `git config --global http.https://<域名>/.proxy http://127.0.0.1:17890`。这样 `clone / fetch / pull / push / submodule` 都走中转。git **不读**系统代理，也不读 `HTTPS_PROXY`，只认这份配置 —— 所以以前"开着看门狗 clone 还是很慢"，多半就是根本没走代理。这条是按域名生效的，不会碰任何别的程序，**安全**。
2. **命令行工具**（默认**关**，`env: true` 才开）：写用户环境变量 `HTTP_PROXY / HTTPS_PROXY / ALL_PROXY` 和 `NO_PROXY`。pip / npm / curl / wget / yt-dlp 这类工具认这套。

> ⚠️ **为什么 `env` 默认是关的**：这三个变量是**全局**的。Electron / Node 程序（比如 DeepSeek Harness）也会读，看门狗一停，中转口 17890 没了，它们所有请求就 `Connection error`；就算看门狗开着，`api.deepseek.com` 没进 `NO_PROXY` 也会被甩到国外节点，直接 `transport failed`。所以默认只做"按域名生效的 git"，不碰全局环境。真要开，务必先确认 `no_proxy` 把 DeepSeek 一类国内服务排掉。

**不覆盖 / 注意**：

- 环境变量只对**之后新启动**的进程生效。已经开着的终端、IDE、下载器要**重开**才吃到；关掉 `env` 也是同理，**老进程还留着旧值**，得重开。
- `git@github.com:` 这种 **SSH 遥控**不走中转（22 端口；中转只做 HTTP CONNECT 和 SOCKS5）。要借力就把远端改成 `https://`。
- **WinHTTP 栈**（`netsh winhttp`，部分系统更新/服务用）不动：它需要管理员，本脚本刻意不碰。
- 想加别的 git 域名（GitLab / Bitbucket）就往 `git_hosts` 里加一行，改完下一轮生效。

**English**: While the watchdog runs it does two things and **undoes both on exit** (also from `-RepairNetwork`, the restore-network and stop-watchdog scripts); what it changed is tracked in `state\toolproxy.owned`:

1. **Git, end to end** (on by default): writes `git config --global http.https://<host>/.proxy http://127.0.0.1:17890` for each entry in `git_hosts`, so `clone / fetch / pull / push / submodule` all go through the relay. Git ignores both the system proxy and `HTTPS_PROXY` — it only honours this config, which is why "the watchdog is running but the clone is still slow" usually means the traffic was never proxied at all. This is scoped per host, so it cannot affect any other program.
2. **CLI tools** (**off by default**, only with `env: true`): writes the user env vars `HTTP_PROXY / HTTPS_PROXY / ALL_PROXY` plus `NO_PROXY`, which pip / npm / curl / wget / yt-dlp honour.

> ⚠️ **Why `env` is off by default**: those three variables are **global**. Electron / Node apps (DeepSeek Harness among them) read them too, so the moment the watchdog stops, the relay port 17890 is gone and all their requests fail with `Connection error`; and even while it runs, `api.deepseek.com` gets pushed to an overseas node unless it is in `NO_PROXY`, which shows up as `transport failed`. Hence the default only does the per-host git config and never touches global env. If you turn it on, make sure `no_proxy` excludes the domestic services you depend on.

**Not covered**: env vars only reach **newly started** processes (reopen the terminal, IDE or downloader) — and the same applies when you turn `env` off, old processes keep their stale copy; `git@github.com:` **SSH remotes** bypass the relay (port 22 — the relay only speaks HTTP CONNECT and SOCKS5); the **WinHTTP** stack (`netsh winhttp`) is deliberately untouched because it needs admin. To cover more git hosts, add them to `git_hosts`.

### `clash` / `sakura` — 环境路径 / environment

| 键 / Key | 说明 / Meaning |
|---|---|
| `clash.app_exe` | Clash Verge 前端（仅 gui 模式 / gui mode only） |
| `clash.core_exe` | `verge-mihomo.exe` 内核 / the mihomo core |
| `clash.proxy_port` / `clash.api_port` | 混合代理口 7897 / 控制口 9097 |
| `clash.api_base` | `http://127.0.0.1:9097` |
| `clash.verge_yaml` / `clash.clash_yaml` | Clash Verge 配置目录下的两个文件 / files under the Clash Verge config dir |
| `clash.prepend_rules` | **自定义前置规则**（字符串数组），插到订阅 `rules:` 最前面，优先级最高 / extra rules prepended above the subscription's own rules |
| `sakura.app_exe` | SakuraCat 前端（仅 gui 模式、仅抓配置 / gui mode and config capture only） |
| `sakura.core_exe` | `core.exe`（sing-box）内核 / the sing-box core |
| `sakura.proxy_port` / `sakura.api_port` | 混合口 12450 / API 12440（无认证 / no auth） |
| `sakura.cache_days` | 明文配置缓存有效期，默认 2 天 / plaintext config cache TTL, 2 days |
| `sakura.sub_url` | 机场订阅链接（写进本地 `config.local.json`，别提交）。有它就从订阅刷新节点地址：机场换域名后，快照里的老域名会被解析成野 IP、整侧全 502 / provider subscription URL (keep it in `config.local.json`); refreshes node endpoints, so a rotated node domain cannot kill the whole side |

> ⚠️ 改路径/端口后必须重启看门狗。改完请用 `启动看门狗.cmd` 验证一次。
> ⚠️ Changing paths or ports requires a restart. Verify with `启动看门狗.cmd` afterwards.

#### `clash.prepend_rules` — 让某个域名强制走代理 / force a domain through the proxy

订阅自带的规则里通常有 `RULE-SET,cn,DIRECT`、`GEOIP,CN,DIRECT`：**目标域名/目标 IP 判为中国就直连**。
绝大多数时候这是对的（国内网站不该绕一圈），但少数「国外服务放在国内 CDN」的域名会被误伤 —— 直连 = 网站看到你的真实国内 IP（详见第 16 章）。

`prepend_rules` 就是给这种情况留的钩子，写在 `rules:` 最前面：

```json
"clash": {
    "prepend_rules": [
        "DOMAIN,chat.z.ai,奶云 MilkCloud",
        "DOMAIN,z.ai,奶云 MilkCloud"
    ]
}
```

- 语法就是 mihomo 规则：`DOMAIN,<域名>,<目标>`，`<目标>` 可以是代理组名（如 `奶云 MilkCloud`）、节点名、`DIRECT`、`REJECT`。
- 目标若是代理组/节点，生成配置时会先校验它**在当前订阅里存在**；不存在就跳过并写 `WARN` 日志，不会把内核配置搞坏。
- **改完要重启看门狗**（规则只在启动时生成）。

Subscriptions usually end their rule list with `RULE-SET,cn,DIRECT` / `GEOIP,CN,DIRECT`, i.e. "if the target is Chinese, connect directly". That is right for Chinese sites, but a few overseas services are hosted on Chinese CDNs and get caught — connecting directly means the site sees your real Chinese IP (see chapter 16). `prepend_rules` injects your own rules above all of them. Targets naming a proxy group are validated against the current subscription; a missing target is skipped with a warning instead of breaking the config. Restart the watchdog after editing.

---

## 9. 文件与目录 / Files and state

### 程序目录（Windows）/ Program directory (Windows)

> 本表是 Windows 版的目录树；mac / android / ipad 版分别放在 `mac/`、`android/`、`ipad/`，文件清单见各自的 README，状态与日志同样写在各自的 `state/`、`logs/`。
> This table describes the Windows tree; the mac / android / ipad ports keep their files under `mac/`, `android/`, `ipad/` (each has its own README) and write `state/` and `logs/` beside them.

| 文件 / File | 作用 / Purpose |
|---|---|
| `启动看门狗.cmd` | 启动入口 / start entry point（纯 ASCII / ASCII-only） |
| `停止看门狗.cmd` | 停止入口：6 步进度 + 强杀兜底 + 还原代理 + 清状态 + 汇总 / stop entry point |
| `stop-watchdog.ps1` | 停止实现（上面那个 `.cmd` 只是 ASCII 外壳）/ the stop implementation |
| `恢复网络.cmd` | 强杀或关机后断网时修复系统代理 / fix a broken system proxy after a hard kill |
| `带代理运行.cmd` | 开一个走看门狗代理的窗口（gh/npm/pip/curl 用）/ window with the watchdog proxy exported |
| `提交推送.cmd` | 一键：同步文档快照 → 提交 → 推送 / one-click sync docs, commit and push |
| `watchdog.ps1` | 主程序（内联 C# + PowerShell，约 3700 行）/ main program |
| `proxy-guard.ps1` | **异常退出守护**：看门狗被强杀时自动还原系统代理（`CREATE_NO_WINDOW` 创建，**无控制台窗口、不弹窗**；v3.8 起）/ exit guard: restores the system proxy when the watchdog is hard-killed (created with `CREATE_NO_WINDOW` since v3.8, so no window and no pop-ups) |
| `start-detached.ps1` | **脱离宿主进程树启动**（v3.7）：给自动化/代理环境用，避免宿主重启时连带静默强杀 / start outside the caller's process tree (v3.7); for automation hosts |
| `查流量.cmd` | 查流量入口：两个账号的额度 + 本机记账（纯 ASCII 外壳）/ traffic report entry point |
| `traffic.ps1` | 查流量实现：查机场额度 + 读本机记账 / the traffic report implementation |
| `restore-network.ps1` | 恢复网络实现（只碰系统代理）/ the restore implementation |
| `config.json` | 全部可调参数 / all tunables |
| `README.md` | 本手册 / this manual |
| `QUICKSTART.md` | 克隆即用的三行上手 / three-command quick start |
| `TROUBLESHOOTING.md` | **遇到问题先看这里**：症状 → 自查 → 处理 / symptom → check → fix |
| `PITFALLS.md` | 踩坑与适配记录：每个设计决策背后的问题、定位过程、验证方法 / incidents, diagnostics and the evidence behind each design decision |
| `.gitignore` | 版本库忽略规则：`logs\`、`state\` 不入库 / VCS ignores `logs\` and `state\` |
| `docs\` | 会话文档快照与文档目录说明 / session-doc snapshots and the docs index |
| `logs\` | 运行日志 / logs |
| `state\` | 运行时状态与内核配置缓存 / runtime state and config caches |

### `logs\`

| 文件 / File | 内容 / Content |
|---|---|
| `watchdog_YYYYMMDD.log` | 主日志，**UTF-8**；超 5 MB 轮转为 `.log.1`；保留 7 天 / main log (UTF-8), rotates at 5 MB, kept 7 days |
| `core_clash.out.log` / `core_clash.err.log` | Clash 内核 stdout / stderr |
| `core_sakura.out.log` / `core_sakura.err.log` | Sakura 内核 stdout / stderr |
| `restore_YYYYMMDD.log` | `恢复网络.cmd` 的日志 / restore log |
| `stop_YYYYMMDD.log` | `停止看门狗.cmd` 的执行记录（每步做了什么）/ stop-script log |
| `guard_YYYYMMDD.log` | 异常退出守护的记录：是否正常退出 / 何时检测到强杀 / 修复结果 / exit-guard log |

> Windows PowerShell 5.1 默认按 ANSI 读文件，直接 `Get-Content` 会乱码。**必须加 `-Encoding UTF8`**。
> PowerShell 5.1 reads files as ANSI by default and shows mojibake. Always pass `-Encoding UTF8`.

```powershell
Get-Content 'D:\all\1-vpn\logs\watchdog_20261127.log' -Encoding UTF8 -Tail 30
```

### `state\`

| 文件 / File | 生命周期 / Lifetime | 内容 / Content |
|---|---|---|
| `clash_core.yaml` | **保留 / kept** | 每次启动从订阅生成的内核配置（含随机密钥、TUN 关闭）/ generated core config (random secret, TUN off) |
| `sakura_core_cfg.json` | **保留 / kept**（2 天过期 / 2-day TTL） | 抓到的 Sakura 明文配置；ACL 只允许当前用户改 / captured plaintext config; ACL restricted to the current user |
| `pids.txt` | 运行时 / runtime | 已启动进程 PID |
| `sysproxy.backup` | 运行时 / runtime | 系统代理原值 / original system-proxy values |
| `proxy.owned` | 运行时 / runtime | **所有权标记**，异常退出靠它自愈 / ownership marker used for crash self-heal |
| `clash.secret.bak` | 仅 `gui` 模式，正常退出删除 / `gui` mode only, removed on clean exit | 控制口密钥原值备份 / backup of the original controller secret |
| `STOP` | 出现即退出 / triggers exit | `停止看门狗.cmd` 写的停止信号 / stop flag |
| `guard.pid` | 运行时 / runtime | 异常退出守护的 PID（正常退出自动删除）/ PID of the exit guard, removed on clean exit |
| `traffic.json` | 持久 / persistent | **本机流量记账**：今日 + 累计，按 Clash / SakuraCat 分侧，单位字节 / local traffic accounting: today + total per side, in bytes |
| `quota_sources.json` | 持久（敏感）/ persistent (sensitive) | **查流量用的订阅地址与面板 token**，只在本机，禁止入库 / subscription URLs and panel token for the traffic report; local only, never commit |

**强制刷新 Sakura 配置缓存**：删掉 `state\sakura_core_cfg.json` 再启动（会短启一次前端抓取，约 5~10 秒窗口）。
**Force a Sakura config refresh**: delete `state\sakura_core_cfg.json` then start (one short front-end capture, ~5–10 s).

---

## 10. 状态行怎么读 / Reading the status line

```
[03:28:34] 探测 Clash=173ms/Sakura=-- | 吞吐 Clash=424/Sakura=429KB/s | 用 Clash Verge ★首选:7897 | 中转:17890/17891 | 节点 [奶云 MilkCloud] 🇯🇵 日本 AnyTLS 04 | 连接 0 | 首选 奶云/Clash | 出口 135.84.210.172 JP | 连通 C=3/3 S=0/3
```

> 实际是一整行，上面按版式换行显示 / it is a single line; wrapped here for readability only.

| 字段 / Field | 含义 / Meaning |
|---|---|
| `探测 Clash=173ms/Sakura=--` | 延迟探测结果；`--` = 该侧不可达 / latency; `--` means unreachable |
| `吞吐 Clash=424/Sakura=429KB/s` | 最近一次吞吐测量 / last throughput sample |
| `用 Clash Verge ★首选:7897` | 当前后端的名字、是否首选侧、它的本地端口 / active backend, preferred marker, its port |
| `中转:17890/17891` | 两个中转口 / the two relay ports |
| `节点 [奶云 MilkCloud] 🇯🇵 日本 AnyTLS 04` | 当前节点组与节点名 / active group and node |
| `连接 0` | 当前经过中转的活跃连接数 / live connections through the relay |
| `首选 奶云/Clash` | 配置的首选侧 / configured preferred side |
| `出口 135.84.210.172 JP` | 当前侧出口 IP 与国别 / exit IP and country of the active side |
| `连通 C=3/3 S=0/3` | **真实连通性**：Clash / Sakura 各通几个真实站点（分母是 `health.urls` 的个数）；`--` = 还没测 / real health: usable sites per side (`--` = not measured yet) |

状态行每约 **10 秒**刷一次（实测平均 10.2 s，最大 19 s）。
The status line refreshes about every **10 s** (measured average 10.2 s, max 19 s).

---

## 11. 资源与流量开销 / Cost

**流量 / Traffic**

| 项目 / Item | 频率 / Frequency | 每次流量 / Per run |
|---|---|---|
| 延迟探测 `generate_204` | 每 10 秒，两侧**顺序** / every 10 s, both sides **sequentially** | 约几 KB / a few KB |
| 真实连通性体检（3 个站点）/ health check (3 sites) | 每 30 秒测**当前侧**；当前侧异常时再测另一侧 / every 30 s for the active side, plus the other side when it looks bad | 每站点几百字节 / a few hundred bytes per site |
| 吞吐测量（每侧 200 KB）/ throughput (200 KB per side) | 每 300 秒（默认 `throughput_every_seconds`），两侧顺序、交替先后；某侧探测不通时跳过 / every 300 s by default, sequential and alternating; a side whose probe failed is skipped | 约 390 KB / ~390 KB |

合计约 **130 MB/天**，其中吞吐占大头（~112 MB/天；旧版每 10 秒各下 200 KB，约 3.2 GB/天）。把 `throughput_every_seconds` 调到 600，吞吐这部分再减半。
Total: about **130 MB/day**, mostly the throughput samples (~112 MB/day; an earlier version downloaded 200 KB every 10 s per side ≈ 3.2 GB/day). Set `throughput_every_seconds` to 600 to halve the throughput share.

**内存 / Memory**：约 **126 MB** 常驻、约 855 句柄、32 线程，长跑无增长（观察值 / observed）；主要来自运行时 `Add-Type` 编译的内联 C# 程序集。
About **126 MB** RSS, ~855 handles, 32 threads, no growth over long runs; mostly the runtime-compiled inline C# assembly.

### 查流量 / Traffic check（v3.6）

**中文**

双击 **`查流量.cmd`** 一次看到两组数字：

| 分组 | 来源 | 含义 |
|---|---|---|
| **账号额度** | 机场服务器（订阅响应头 `subscription-userinfo`，SakuraCat 用面板 `/api/user/getSubscribe`） | 跨设备的真实已用/剩余/到期 |
| **本机记账** | 看门狗中转层累计的实际字节（`state\traffic.json`） | 只算这台机器经 17890/17891 的流量 |

两个数字**不会相等**：账号额度包含你所有设备、所有客户端；本机记账只包含这台机器经中转的部分（直连、其它软件的私设代理都不算）。

**记账怎么来的**：中转层在每个 TCP 搬运循环里累加字节，按连接建立时的后端端口归类（7897 → Clash，12450 → Sakura；SOCKS5 入口同样计入），所以不产生任何额外流量。状态行末尾会显示 `今日 C 10.7MB / S 0B`；退出时日志写一条 `流量: 本次经中转 …`；每 60 秒原子写一次 `state\traffic.json`（强杀最多丢 1 分钟）。

**订阅地址从哪来**：`state\quota_sources.json`（**敏感，已被 .gitignore 排除**）：
- 奶云：从 Clash Verge 的 `profiles.yaml` 自动读取；
- SakuraCat：从客户端 `shared_preferences.json` 的登录 token 调面板接口换取订阅地址；面板地址首次需要填一次 `sakura_api_base`。
- 机场对 **User-Agent 做校验**（非 `clash-verge/*` 直接 404），脚本已伪装成客户端 UA。

**English**

Run **`查流量.cmd`**. It prints two separate things: **account quota** from the provider (subscription header / panel API — spans all your devices) and **local accounting** (bytes that actually passed through the watchdog relay on this machine). They are not equal and are not meant to be.

Accounting is done inside the relay copy loops, classified by the backend port in use when the connection was opened (7897 → Clash, 12450 → Sakura; the SOCKS5 entry counts too), so it costs no extra traffic. The status line ends with `今日 C …MB / S …B`; on exit a `流量: 本次经中转 …` line is logged; `state\traffic.json` is written atomically every 60 s (a hard kill loses at most one minute).

Subscription URLs and the panel token live only in `state\quota_sources.json` (gitignored). Providers reject non-Clash user agents with 404, so the script impersonates `clash-verge/*`.


---

## 12. 故障排查 / Troubleshooting

> 这一节只保留"最常用的一条路"。**完整自查清单（含 Sakura 整侧 502、日志取证、端口占用、流量开销）见 [TROUBLESHOOTING.md](TROUBLESHOOTING.md)**。
> This section keeps only the common path. The **full self-check list lives in [TROUBLESHOOTING.md](TROUBLESHOOTING.md)**.

### 快速判断它到底在不在跑 / Is it running?

```powershell
# 最可靠: 互斥体 Local\ProxyWatchdog_1_vpn 是否被占用 / most reliable: is the mutex held?
$m = New-Object System.Threading.Mutex($false, 'Local\ProxyWatchdog_1_vpn')
try { $got = $m.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }
if ($got) { $m.ReleaseMutex(); 'NOT RUNNING' } else { 'RUNNING' }
$m.Dispose()
# 辅助: 所有权标记 / secondary: ownership marker
Test-Path 'D:\all\1-vpn\state\proxy.owned'
```

> ⚠️ **不要只看 17890 端口**：纯崩溃残留的"幽灵端口"会让端口探测假阳性（v3.2 已从根上修掉，但老日志里的判断别信）。
> ⚠️ **Don't rely on port 17890 alone**: leftover "ghost listeners" used to give false positives (fixed at the root in v3.2).
> ⚠️ **也别只看进程名**：命令行里带 `watchdog.ps1` 的进程会误报（比如你自己开的 shell）。
> ⚠️ **Do not judge by process name**: any shell whose command line contains `watchdog.ps1` gives a false positive.

### 症状 → 处理（只列最常见的，全表见手册）/ Symptom → action (common cases only; full table in the manual)

| 症状 / Symptom | 处理 / Action |
|---|---|
| 浏览器报「检查代理服务器和防火墙」/ `ERR_PROXY_CONNECTION_FAILED` | 双击 `恢复网络.cmd`（守护通常已自动修好，这是兜底）/ double-click `恢复网络.cmd` — the guard usually fixed it already; this is the fallback |
| 状态行 `Sakura=--`、`连通 S=0/3`，Sakura 侧一直不通 | 多数是节点域名过期 → 填 `sakura.sub_url`（手册第 3 节）/ usually expired node domains → set `sakura.sub_url` (manual §3) |
| 吞吐数字好看，但浏览器大量站点打不开 | 看 `连通 C=x/3 S=y/3`；看门狗会自动切边，持续不改见手册第 4 节 / check `连通 C=x/3 S=y/3`; the watchdog switches sides on its own — if it does not, see manual §4 |
| 启动就退出，报「中转口 17890 已被占用」 | 手册第 6 节（残留会自动清；仍失败换 `relay_port`）/ manual §6 — leftovers are cleaned automatically; change `relay_port` if it still fails |
| 内核起不来 / 控制口 `401` | 手册第 7 节，先看 `logs\core_clash.err.log` / `core_sakura.err.log` / manual §7; read `logs\core_clash.err.log` / `core_sakura.err.log` first |
| 日志乱码 | `Get-Content xxx.log -Encoding UTF8` / mojibake in logs: always pass `-Encoding UTF8` |

> 其余场景（守护进程、关窗强杀、静默强杀、端口、推送失败、流量开销、换机器）见 **[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**；每个设计背后的原因见 **[PITFALLS.md](PITFALLS.md)**。
> The remaining cases live in **[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**; the "why" behind each design decision is in **[PITFALLS.md](PITFALLS.md)**.
`恢复网络.cmd` 只做一件事：**修系统代理**。它不启动看门狗、不动代理进程、不改内核配置缓存。
It does exactly one thing: **fix the system proxy**. It never starts the watchdog, never touches proxy processes, never touches the config caches.

```powershell
# 当前系统代理状态 / current system-proxy state
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' |
    Select-Object ProxyEnable, ProxyServer, AutoConfigURL, ProxyOverride
```

---

## 13. 给 AI agent 的操作手册 / Manual for AI agents

> 这一节是给自动化代理看的：硬性规则、验证清单、改代码流程。人类可以跳过。
> This section is for automated agents: hard rules, verification checklists, the code-change protocol. Humans may skip it.

### 13.1 硬性规则 / Hard rules — never do these

| ❌ 禁止 / Never | 原因 / Why |
|---|---|
| 做开机自启（注册表 Run、启动文件夹、计划任务、服务）/ add any auto-start (Run key, Startup folder, scheduled task, service) | 用户明确禁止 / explicitly forbidden |
| 在 `core` 模式下启动 GUI 前端 / launch the GUI front-ends in `core` mode | 用户要求不闪窗、只有终端 / no flashing windows, terminal only |
| 在看门狗运行时手动打开两个代理界面 / open either proxy GUI while it runs | 会起第二个内核抢端口 / spawns a second core, port fight |
| 运行期间触发 Sakura 配置抓取 / trigger a Sakura config capture at runtime | 会闪窗并阻塞主循环 / flashes a window and blocks the main loop |
| 把项目文件搬出本目录（克隆目录）/ move project files out of the clone directory | 所有文件必须在本目录 / everything must stay here |
| 在 `.cmd` 里写中文 / put Chinese text in any `.cmd` | cmd 按 GBK 解析会错位，命令被拆断、窗口秒退（踩过两次）/ GBK parsing breaks commands |
| 保存不带 BOM 的 `.ps1` / save a `.ps1` without a UTF-8 BOM | PowerShell 5.1 会把中文读成乱码 / mojibake or parse errors |
| 改完不验证退出清理 / skip exit-cleanup verification after changes | 最容易回归的点 / the most common regression |
| 下载 `videos.zip` 数据集 / download the dataset | 用户自行处理 / user handles it themselves |
| 用 `Start-Process '...\启动看门狗.cmd'` 从命令运行器/IDE 里启动看门狗 / launch the watchdog with `Start-Process` from a command runner or IDE | 会继承宿主的进程树，宿主重启时整棵树被静默强杀（v3.7 复盘：23:15:5x 事故）。自动化环境一律用 `start-detached.ps1` / inherits the host's process tree and gets silently killed when the host restarts; use `start-detached.ps1` instead |

### 13.2 生命周期 / Lifecycle contract

**中文**

- 用户**手动**启动 → 看门狗负责拉起两个内核；
- 用户**停止**（`停止看门狗.cmd` / Q / Ctrl+C / 关窗口）→ 看门狗、两个内核、两个中转、系统代理**全部归零**；
- 关机/注销 → 只做毫秒级关代理；
- 退出后**绝不**自动拉起任何东西。

**English**

- The user starts it **manually**; the watchdog brings up both cores.
- Any stop path (`.cmd` / Q / Ctrl+C / closing the window) must leave **zero** watchdog processes, zero cores, zero listeners and a restored system proxy.
- Shutdown/logoff only disables the proxy quickly.
- **Nothing is ever relaunched after exit.**

### 13.3 标准验证流程 / Standard verification

```powershell
# 1) 启动 / start
#    用户手动: 双击 启动看门狗.cmd
#    自动化/代理环境: 用它启动, 避免继承调用方进程树 (v3.7)
powershell -NoProfile -ExecutionPolicy Bypass -File 'D:\all\1-vpn\start-detached.ps1'
# 等待 20~60 秒后 / after 20-60 s:
Get-NetTCPConnection -State Listen -LocalPort 17890,17891
Get-Process verge-mihomo,core

# 1b) 守护进程必须挂在 WmiPrvSE 下 (v3.7 断言: 不在看门狗进程树里)
$g = Get-Content 'D:\all\1-vpn\state\guard.pid'
$gp = Get-CimInstance Win32_Process -Filter "ProcessId=$g"
(Get-CimInstance Win32_Process -Filter "ProcessId=$($gp.ParentProcessId)").Name   # 期望 WmiPrvSE.exe

# 1c) v3.8 断言: 守护不能多占控制台窗口 (弹窗回归检查)
(Get-Process OpenConsole -ErrorAction SilentlyContinue | Measure-Object).Count      # 必须是 1 (只有看门狗)
# 可见窗口只应有 "Proxy Watchdog | 中转 ..." 一个; 若多出标题为 ...powershell.exe 的黑窗 = 回归

# 2) 中转可用 / relay works
curl.exe -sS --noproxy '*' -x http://127.0.0.1:17890 -m 15 -o NUL -w "%{http_code}`n" https://proof.ovh.net/files/10Mb.dat

# 2b) 真实连通性（v3.5）/ real health (v3.5)
# 日志应出现"真实连通性: Clash=x/3, Sakura=y/3"；选边被体检否决时应出现"首轮连通性否决"
Get-Content 'D:\all\1-vpn\logs\watchdog_20261128.log' -Encoding UTF8 | Select-String '真实连通性|首轮连通性否决|当前侧真实连通性差'
# 状态行末尾应带 连通 C=x/3 S=y/3；当前侧必须是通的那个
curl.exe -sS --noproxy '*' -x http://127.0.0.1:17890 -m 15 -o NUL -w "%{http_code}`n" https://www.baidu.com   # 期望 200/302

# 3) 停止 / stop（-NoPause 给脚本用；双击 .cmd 时会停住窗口 / -NoPause for automation）
powershell -NoProfile -ExecutionPolicy Bypass -File 'D:\all\1-vpn\stop-watchdog.ps1' -NoPause -WaitSeconds 45
$LASTEXITCODE   # 0 = 全部收干净 / fully clean

# 5b) 流量查询与记账（v3.6）/ traffic report (v3.6)
powershell -NoProfile -ExecutionPolicy Bypass -File 'D:\all\1-vpn\traffic.ps1' -NoPause
$LASTEXITCODE   # 0 = 至少一个账号查到 / at least one account resolved
Get-Content 'D:\all\1-vpn\state\traffic.json' -Encoding UTF8 | ConvertFrom-Json | Select-Object -ExpandProperty total

# 4) 退出后必须全部为空 / everything must be empty afterwards
(Get-Process verge-mihomo,core -ErrorAction SilentlyContinue | Measure-Object).Count   # 0
Get-NetTCPConnection -State Listen -LocalPort 17890,17891,7897,9097,12440,12450 -ErrorAction SilentlyContinue
(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings').ProxyEnable  # 0
Get-ChildItem 'D:\all\1-vpn\state' | Select-Object Name   # 只应剩 clash_core.yaml / sakura_core_cfg.json

# 5) 强杀回归测试 / hard-kill regression test（验证 Job Object + 异常退出守护）
Stop-Process -Id (Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match '[\\/]watchdog\.ps1"' -and $_.CommandLine -notmatch 'stop-watchdog' }).ProcessId -Force
Start-Sleep 5
(Get-Process verge-mihomo,core -ErrorAction SilentlyContinue | Measure-Object).Count   # 必须 0: 作业对象连带杀
Get-NetTCPConnection -State Listen -LocalPort 17890,17891 -ErrorAction SilentlyContinue   # 必须为空: 没有幽灵端口
(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings').ProxyEnable  # 必须 0: 守护已还原
Get-ChildItem 'D:\all\1-vpn\state' | Select-Object Name   # 必须只剩两个缓存: 守护已清状态
Get-Content 'D:\all\1-vpn\logs\guard_20261128.log' -Encoding UTF8 -Tail 5   # 应看到"异常消失 -> 修复完成"
```

强杀测试的预期时间线 / expected timeline of the hard-kill test: 强杀后 ≤1 s 守护发现 → +1.5 s 复核 → 2 s 内完成修复 → 守护自行退出。全程无需人工干预。v3.7 实测：静默强杀后 **3.16 秒** 系统代理已还原为直连、内核与端口全部释放、`state\` 只剩两个缓存。

测试用开关 / test switches（不会污染用户环境，自动退出 / auto-exits, does not disturb the user）:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\all\1-vpn\watchdog.ps1 -RunSeconds 60
powershell -NoProfile -ExecutionPolicy Bypass -File D:\all\1-vpn\watchdog.ps1 -RunSeconds 90 -ForceThroughputTest
```

`-RunSeconds N` = 跑 N 秒后自行退出；`-ForceThroughputTest` = 启动后立刻做一次吞吐测量与节点校验。
`-RunSeconds N` exits by itself after N seconds; `-ForceThroughputTest` runs a throughput test and node sanity check immediately after start.

**退出码 / Exit codes**: `0` = 正常退出 / normal, `1` = 致命错误 / fatal error.

### 13.4 改代码前后的协议 / Code-change protocol

```powershell
# 1) 每次用编辑器改完 .ps1，重新写 UTF-8 BOM / re-apply the BOM after every edit
$p = 'D:\all\1-vpn\watchdog.ps1'
$t = [System.IO.File]::ReadAllText($p)
[System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true)))

# 2) 语法检查必须通过 / syntax check must pass
[System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$err); $err

# 3) .cmd 必须是纯 ASCII / .cmd must be pure ASCII
Get-Content 'D:\all\1-vpn\停止看门狗.cmd' -Encoding Byte | Where-Object { $_ -gt 127 }

# 4) 跑一次短测试 + 完整退出清理验证 / short run + full exit-cleanup verification
powershell -NoProfile -ExecutionPolicy Bypass -File $p -RunSeconds 60
```

改完之后的提交 / committing the result：`cmd /c 提交推送.cmd "msg" -q` —— 自动同步会话文档快照 → `git add -A` → 提交 → 推送（先走 17890；失败依次重试"强制中转"→"直连"），`-q` 表示不暂停、用退出码 0/1 汇报。看门狗没开时也能直连推送。
One command that syncs the session-docs snapshot, commits and pushes; `-q` runs non-interactively and reports via exit code.

**结构速查 / Structure**（`watchdog.ps1`）：
- 顶部内联 C#（`$cs = @'...'@` 后 `Add-Type`）：`WdRelay`（HTTP 中转，半关闭）、`WdSocks`（SOCKS5→HTTP CONNECT）、`WdWin`（隐藏窗口）、`WdNet`（API/探测/吞吐/批量延迟）、`WdJob`（作业对象 + 句柄不可继承）、`WdCleanup`（代理接管与还原、Ctrl 处理、优雅关内核）。
- 关键函数：`Ensure-Side` / `Start-Side` / `Start-Core`（启动后 `Add-JobMember` 纳入作业）、`Clear-StaleRelayPort`（启动前清残留/幽灵端口）、`Start-Guardian` / `Stop-Guardian`（拉起/收掉异常退出守护）、`Measure-Probe` / `Measure-Throughput`、`Update-Relay`（选边）、`Try-NodeSwitch`（切节点）、`Build-ClashCoreConfig`、`Invoke-SakuraCapture` / `Get-SakuraCoreConfig`、`Update-Health`（崩溃重启）、`Assert-SysProxy`、`Write-OwnerMarker` / `Read-OwnerMarker`、`Reload-ConfigIfChanged`、`Rotate-Logs`。
- 异常退出守护：`proxy-guard.ps1`（独立隐藏进程，盯 `watchdog.ps1` 的 PID + `state\proxy.owned`）；看门狗侧对应 `watchdog.ps1 -RepairNetwork` 修复模式（只还原代理 + 清残留，不启动任何东西）。
- 停止侧：`stop-watchdog.ps1`（6 步 + 强杀兜底 + 代理还原 + 状态清理 + 汇总），`停止看门狗.cmd` 只是它的 ASCII 外壳。
- 单实例互斥体 `Local\ProxyWatchdog_1_vpn`。

**踩坑清单 / Pitfalls**（能省两小时 / saves you two hours）:
1. `.cmd` 绝不能含中文；用纯 ASCII + `chcp 65001`。 / Never put Chinese in `.cmd`; ASCII + `chcp 65001`.
2. `.ps1` 必须 UTF-8 **带 BOM**。 / `.ps1` must be UTF-8 **with BOM**.
3. `.cmd` 里不要用 `timeout`（stdout 被重定向时报错），用 `ping -n 2 127.0.0.1 >nul`。 / Don't use `timeout` inside `.cmd`; use `ping`.
4. C# 侧判断请求体用 `string.IsNullOrEmpty(body)`（PS 把 `$null` 变成 `""`）。 / Use `string.IsNullOrEmpty`.
5. 判断"在不在跑"用**互斥体** `Local\ProxyWatchdog_1_vpn`（或 `state\proxy.owned`），**不要**用端口 17890，也**不要**用进程名（v3.2 前的幽灵端口会假阳性）。 / Detect via the mutex or the marker, not the port or process name.
5b. 子进程会**继承父进程的套接字句柄**：给 `TcpListener` 开监听后必须 `WdJob.NoInherit(handle)`，否则父进程死后端口仍被占（"幽灵端口"），下次启动直接报端口被占用。内核启动后必须 `[WdJob]::Add(pid)`，否则看门狗一死内核变孤儿。 / Clear the inherit flag on listeners and put cores in the job object.
6. SakuraCat 配置加密，不能直接 `-c config.json`；必须抢前端写的 `config.json.tmp`（15 ms 轮询）。 / Sakura config is encrypted; capture `config.json.tmp`.
7. Clash 的 `clash-verge.yaml` 里没有 proxies；节点在 `profiles\<uid>.yaml`，`uid` 取自 `profiles.yaml` 的 `current`。 / Proxies live in `profiles\<uid>.yaml`.
8a. 提交说明里别带 `>` `<` `|`（旧版 `提交推送.cmd` 会把 `->` 当成重定向，在仓库里生成垃圾文件；已在 v3.3 修掉：不再 echo 说明，改由 git 自己打印）。 / Avoid `>` `<` `|` in commit messages.
8. mihomo 要 `-d <配置目录>` 才能找到 geo 文件。 / mihomo needs `-d` for geo files.
9. `icacls` 收紧用 `(M)`，用 `(R,W)` 会让原子替换失败。 / Use `(M)`.
10. 复杂命令先写成临时 `.ps1` 再执行，避免引号地狱。 / Write complex commands to a temp `.ps1` first.
11. **本机直连 GitHub 常被阻断**：git 已全局配置为对 GitHub 七个域名走 `http://127.0.0.1:17890`（看门狗中转），`git push/clone` 无需额外参数，但**看门狗必须在跑**；`gh` 需要先 `$env:HTTPS_PROXY='http://127.0.0.1:17890'` 或用 `带代理运行.cmd`。详见第 5.1 节。 / Direct GitHub access is often blocked here: git is globally scoped to the watchdog relay (requires it running); `gh` needs `$env:HTTPS_PROXY` or the launcher. See 5.1.
12. **`edit` 类工具保存后会丢掉 BOM**：每次都必须在**所有编辑结束后**重新补 BOM（否则 PS 5.1 按 GBK 读，中文注释把脚本解析搞崩，报 `Unexpected token`，且没有任何明显线索）。补完立刻 `Parser::ParseFile`。 / Editing tools strip the BOM: re-add it after the *last* edit, then parse-check.
13. **异常退出守护必须是"独立进程 + 独立控制台"**：不能放进作业对象（否则跟内核一起被连带杀死），也不能挂在看门狗的控制台上（关窗时一起收到 CTRL_CLOSE）。抢占用的是 `Start-Process -WindowStyle Hidden`，用 `state\guard.pid` + 命令行特征做安全识别（绝不按 PID 盲杀）。 / The guard must be a separate process with its own console, outside the job object.

### 13.5 相关文档 / Related documents

| 文档 / Document | 位置 / Location |
|---|---|
| 会话交接（给下一个 agent）/ session handoff | `D:\exper\_session_20261127_watchdog\04-HANDOFF.md` |
| 当前状态快照 / status snapshot | `D:\exper\_session_20261127_watchdog\01-STATUS.md` |
| 待办与改进计划 / TODO & roadmap | `D:\exper\_session_20261127_watchdog\03-TODO.md` |
| 工作日志 / work log | `D:\exper\_session_20261127_watchdog\02-WORKLOG.md` |
| macOS 版说明 / macOS manual | `mac\README.md`（含客户端前置设置、8 条验收命令、回滚）/ client prerequisites, 8 acceptance commands, rollback |
| **故障自查手册 / troubleshooting** | `TROUBLESHOOTING.md`（症状速查、日志取证、Sakura 域名过期怎么修）/ symptoms, log forensics, expired Sakura node domains |
| 克隆即用 / clone and run | `QUICKSTART.md` |
| 踩坑与适配记录 / incidents | `PITFALLS.md`（为什么这样设计、每版修了什么、怎么验证）/ why it is built this way, what each version fixed, how it was verified |

> 目录隔离约定：会话文档只放在 `D:\exper\_session_20261127_watchdog`，程序只放在 `D:\all\1-vpn`，两边互不污染。
> Isolation rule: session docs live only in `D:\exper\_session_20261127_watchdog`; the program lives only in `D:\all\1-vpn`.

---

## 14. 安全与隐私 / Security and privacy

**中文**

- 两个中转口只监听 **127.0.0.1**，不对外暴露；**SOCKS5 无认证**，但外网访问不到，且连不上外网时也不会被利用。
- `state\sakura_core_cfg.json`、`state\clash_core.yaml` 里含**节点明文凭据**；已把这两个文件的 ACL 收紧到"仅当前用户可改"（`icacls ... (M)`）。
- Clash 控制口 9097 在 **`core` 模式**下使用**每次启动随机生成的密钥**（24 字节 / 48 位十六进制），只写进 `state\clash_core.yaml`，**不会修改** Clash Verge 的 `config.yaml`；只有 `gui` 模式才会临时改写该密钥，并在退出时按 `state\clash.secret.bak` 还原。
- Sakura 的 API 12440 无认证，但同样只监听回环。
- 日志里可能出现节点名（如 `🇯🇵 日本 AnyTLS 04`），不含密码；分享日志前可自行脱敏。

**脱敏 / 提交前必读（v3.6 起）**

本仓库要保证"提交上去的东西不含本机敏感信息"。硬规则：

| 绝不能提交 / Never commit | 说明 / Why |
|---|---|
| `state\` 与 `logs\` | 含节点明文凭据、订阅缓存、运行日志 / plaintext node credentials, subscription caches and runtime logs |
| **订阅地址**（带 `token=`） | 等于账号凭据；奶云与 SakuraCat 各一条 / equivalent to an account credential — one per provider |
| **面板登录 token / uuid / 邮箱** | `state\quota_sources.json` 里存的就是这些，仅限本机 / that is exactly what `state\quota_sources.json` holds; keep it on this machine |
| 本机用户名路径 | `config.json` 已改用 `%APPDATA%` 环境变量，不再出现 `C:\Users\<用户名>` / `config.json` now uses `%APPDATA%`-style variables, so `C:\Users\<name>` never appears |

`config.json` 支持 `%APPDATA%` / `%USERPROFILE%` 这类环境变量（看门狗启动时展开），所以路径可以脱敏后入库。`查流量` 的输出**只显示域名**，从不打印 token。

提交前自检（应无输出）/ pre-commit check (expect no output):

```powershell
cd D:\all\1-vpn
git ls-files | ForEach-Object { git grep -n -E 'token=|eyJ|@qq\.com|uuid|subscribe_url|Users\\[^<]' -- $_ }
```

2026-11-28 核查结论：14 个提交的历史里**从未**出现 `state/`、`logs/`、订阅 token、面板 token、uuid 或邮箱。

**English**

- Both relays listen on **127.0.0.1** only; the SOCKS5 relay has **no authentication**, but it is unreachable from outside the machine.
- `state\sakura_core_cfg.json` and `state\clash_core.yaml` contain **plaintext node credentials**; their ACL is restricted to the current user (`icacls ... (M)`).
- In **`core` mode** the Clash controller on 9097 uses a **per-run random secret** (24 bytes / 48 hex chars) written only into `state\clash_core.yaml`; Clash Verge's real `config.yaml` secret is **not** touched. Only `gui` mode rewrites it temporarily and restores it from `state\clash.secret.bak` on exit.
- Sakura's API on 12440 has no auth but also binds to loopback only.
- Logs may contain node names but no passwords; redact them before sharing.

**Redaction rules (v3.6+)**: never commit `state\`/`logs\`, subscription URLs (they carry `token=`), panel tokens, uuid or e-mail; local user-name paths have been replaced by `%APPDATA%`-style environment variables in `config.json` (the watchdog expands them at startup). The traffic report prints the **host only**, never a token. A history audit on 2026-11-28 found no `state/`, `logs/`, tokens, uuid or e-mail in any of the 14 commits.

---

## 15. 已知限制 / Known limitations

**中文**

1. **没有开机自启**（刻意如此）。重启后要手动启动。
2. 已填 `sakura.sub_url` 时**不需要**前端；只有当既没有订阅链接、也没有可用快照时，才会短启一次 Sakura 前端（约 5~10 秒窗口）。
3. `core` 模式下 Clash Verge 的 **Merge / Script / Rules 等增强层不会生效**（日志会警告；默认空模板不算）。需要这些特性请用 `launch_mode: gui`。
4. `core` 模式下 **TUN 关闭**，只支持系统代理 / 显式代理的程序；需要全局 TUN 的设备（某些游戏、UWP 应用）用不了。
5. 运行期间不会重建 Sakura 的配置**骨架**（避免闪窗）；节点地址按订阅刷新，骨架只在下次启动或该侧全灭时重建。
6. 代理软件的订阅到期、账号异常，看门狗无法修复，只能切到另一侧。
7. 常量内存约 126 MB，来自内联 C# 的运行时编译；未做 `-OutputAssembly` 缓存优化。
8. 吞吐测速受上游节点波动影响，单次数据仅供参考，策略已用中位数/尾部速率降噪。

**English**

1. **No auto-start** by design; you must start it manually after a reboot.
2. With `sakura.sub_url` set the front-end is **not** needed; it only appears when there is neither a subscription URL nor a usable snapshot (5–10 s).
3. In `core` mode Clash Verge **Merge / Script / Rules overlays do not apply** (a warning is logged; default empty templates do not count). Use `launch_mode: gui` if you need them.
4. **TUN is off** in `core` mode: only apps that use the system proxy or an explicit proxy are covered; TUN-only devices (some games, UWP apps) won't work.
5. The Sakura config **skeleton** is not regenerated while running (to avoid window flashes); node endpoints are refreshed from the subscription, the skeleton is rebuilt on the next start or when that side dies.
6. Subscription expiry or account problems inside a proxy service cannot be fixed by the watchdog — it can only switch sides.
7. Constant ~126 MB RSS from runtime C# compilation (no `-OutputAssembly` caching yet).
8. Throughput numbers vary with upstream nodes; medians and tail-rate sampling are used to damp noise.

---

## 16. 出口 IP 与「国内站点」判定 / Exit IP and "China site" detection

**中文**

有些站点（尤其国内公司的**国际版**产品，如 z.ai）会在页面加载时判断你的出口 IP 属于哪个国家/地区，
若判成"中国"就提示"你在国内站点，正在跳转"。**代理开着也可能被判成国内**，常见原因有三类：

1. **节点出口不在它声称的国家**：机场把"香港/日本"节点卖给你，但出口 IP 实际落在别的国家或国内号段；
2. **港澳台/亚太 IP 被国内 IP 库归入"中国"**：例如香港 HKT 的 IP，在部分国内库里显示"中国 香港"，
   站点若只比较国家字段就会误判；
3. **页面是代理生效前加载的**：SPA 只在首次加载时判定一次，之后不会自动重查——启动看门狗后必须**硬刷新**。

看门狗从 v3.1 起内置**出口国别探测**：每 `check_every_seconds`（默认 600 秒）或节点变化时，
分别经两侧代理查一次出口 IP 与国别，写进日志和状态行：

```
[01:11:03] [EVT] 出口 clash: 135.136.140.5 / JP 日本
状态行末尾: ... | 首选 奶云/Clash | 出口 135.136.140.5 JP
```

若出口被判为国内，会标 `(国内)`，并可按配置**阻止切过去**（`avoid_domestic_exit`）。

| 配置项 / Key (`config.json` → `geo`) | 默认 / Default | 含义 / Meaning |
|---|---|---|
| `enabled` | `true` | 开关出口国别探测 / enable exit-IP country probing |
| `check_every_seconds` | `600` | 复检周期；节点一变化立即重查 / interval; node change forces a re-check |
| `api` | `http://ip-api.com/json/?lang=zh-CN` | 查询接口，需支持被代理访问 / geo API（must work through the proxy; use **http**, not https） |
| `domestic_countries` | `["CN"]` | 视为"国内"的国家码 / country codes treated as domestic |
| `avoid_domestic_exit` | `true` | 当前侧可用时，拒绝切到被判国内的出口 / refuse to switch to a domestic exit while the active side is fine |
| `domestic_nodes` | `[]` | 额外把哪些**节点名**当作国内出口（按名字模糊匹配）/ extra node names to treat as domestic |
| `show_in_status` | `true` | 状态行显示出口 IP / show exit IP in the status line |

**看到"国内站点"提示时的处理顺序**：

1. 先看状态行末尾的出口 IP，确认它是境外（如 `JP`）；若显示 `(国内)`，说明当前节点出口真在国内或港澳台被判国内；
2. **硬刷新页面**（`Ctrl+Shift+R`）或关掉标签页重新打开 —— 这是最常见的实际原因；
3. 仍不行就在浏览器里打开 `https://ip.sb` 核对：若浏览器看到的 IP ≠ 状态行出口 IP，说明浏览器没走代理
   （检查 Edge「设置 → 系统和性能 → 代理」是否跟随系统代理，或有没有装代理类扩展）；
4. 换一个节点（奶云里挑日本/美国节点）后再刷新页面；
5. **出口是境外但仍然被判国内** → 看第 16.2 节：多半是该域名被订阅规则判成"直连"了。

**English**

Some sites — mostly the **international** editions of Chinese companies (z.ai is one) — decide your region from your exit IP while the page loads, and if it looks Chinese they announce "you are on the China site, redirecting". **The proxy can be up and the site still calls you domestic.** Three common causes:

1. **The node's exit is not in the country it claims**: the provider sells a "Hong Kong / Japan" node whose exit IP actually sits elsewhere, sometimes in a Chinese range;
2. **HK / Macau / Taiwan and APAC IPs are filed under "China"** in Chinese IP databases (an HKT address shows as "China Hong Kong"), so a site that compares only the country field gets it wrong;
3. **The page loaded before the proxy took effect**: a SPA decides once, on first load, and never re-checks — hard-refresh after the watchdog is running.

Since v3.1 the watchdog probes the **exit country**: every `check_every_seconds` (600 s by default), or whenever the node changes, it asks each side's proxy for its exit IP and country and writes both to the log and to the status line (sample above). A domestic exit is tagged `(国内)` and, depending on config, blocks switching to it (`avoid_domestic_exit`).

**When a site says it detected the China site**, in order:

1. Read the exit IP at the end of the status line and confirm it is foreign (e.g. `JP`); `(国内)` means the node's exit really is domestic, or an HK/TW address that the site's database files as China;
2. **Hard-refresh the page** (`Ctrl+Shift+R`), or close the tab and reopen it — this is the most common real cause;
3. Still broken: open `https://ip.sb` in the browser. If the IP the browser sees differs from the status-line exit, the browser is not using the proxy (check Edge → Settings → System and performance → Proxy, and look for proxy extensions);
4. Switch to another node (a Japan/US one in MilkCloud) and refresh again;
5. **Foreign exit but still flagged domestic** → §16.2: the domain is most likely routed `DIRECT` by the subscription rules.

### 16.2 出口是境外却仍被判国内：域名被规则判成直连 / Overseas exit, yet still flagged as domestic

**中文**

**怎么处理**：把这个域名插到订阅规则**最前面**，强制走节点（`clash.prepend_rules`，见第 8 章）：

```json
"prepend_rules": ["DOMAIN,chat.z.ai,奶云 MilkCloud", "DOMAIN,z.ai,奶云 MilkCloud"]
```

重启看门狗后验证 —— `/connections` 里该域名应走节点而不是 `DIRECT`：

```powershell
# 取当前内核密钥 / take the current core secret
$sec = (Select-String 'D:\all\1-vpn\state\clash_core.yaml' -Pattern '^secret:' | ForEach-Object { ($_.Line -split ':\s*',2)[1] })
$h = @{ Authorization = "Bearer $sec" }
(Invoke-RestMethod 'http://127.0.0.1:9097/connections' -Headers $h).connections |
    Where-Object { $_.metadata.host -like '*z.ai*' } |
    Select-Object @{n='host';e={$_.metadata.host}}, rule, @{n='chain';e={$_.chains -join ' < '}}
# 期望: host=chat.z.ai  rule=Domain  chain=🇯🇵 … < 奶云 MilkCloud
```

改完记得**硬刷新**页面（站点会把上一次 `REGION_MISMATCH` 的判断留在会话/本地存储里，必要时用无痕窗口或先登出）。

> 通用手法：任何"出口明明是境外但仍提示地区不符"的站点，先在 `/connections` 里查该域名的 `rule` / `chains`；出现 `DIRECT` 就是被订阅规则判成直连了。完整案例（证据链、`REGION_MISMATCH` 前端依据）见 [PITFALLS.md](PITFALLS.md) 的 D1。

**English**

That single domain is routed `DIRECT` by the subscription's China rules (`RULE-SET,cn,DIRECT` / `GEOIP,CN,DIRECT`),
so the browser hits a Chinese server with your real Chinese IP. Fix it with `clash.prepend_rules` (chapter 8 — the
JSON and the `/connections` verification are in the Chinese part above), restart the watchdog, then hard-refresh the
page (the site caches the previous mismatch in session/local storage; an InPrivate window is quickest).
Full case study: [PITFALLS.md](PITFALLS.md), D1.

---

## 变更记录 / Changelog

| 版本 / Version | 变更 / Changes |
|---|---|
| v3.12 | **修正 v3.11 的坑**：`tool_proxy.env` 默认改回 `false`（全局环境变量会把 DeepSeek Harness 这类 Electron/Node 程序拖下水），新增 `no_proxy` 直连名单；`恢复网络`/`停止看门狗` 先按崩溃前备份精确还原（备份里没填服务器 = 直连，不再被 7897 顶替）；主循环每 300 s 复查一次工具链代理 / **fixes the v3.11 fallout**: `tool_proxy.env` is off by default again (global env vars drag Electron/Node apps like DeepSeek Harness down), adds a `no_proxy` bypass list; `restore-network` and `stop-watchdog` now restore exactly what the pre-crash backup said (an empty server means direct — no more being replaced by 7897); the main loop re-checks the toolchain proxy every 300 s |
| v3.11 | 工具链代理：开着看门狗就自动给 git（`http.<url>.proxy`）和 `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY` 环境变量挂上中转，退出时原样撤掉（所有权记在 `state\toolproxy.owned`）；`-RepairNetwork` 与“恢复网络”脚本一并还原 / toolchain proxy: while the watchdog runs it points git (`http.<url>.proxy`) and the `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY` env vars at the relay and removes them again on exit (ownership tracked in `state\toolproxy.owned`); `-RepairNetwork` and the restore-network script undo them too |
| v3.10 | Sakura 整侧 502 真因修复（节点域名过期 → `sub_url` 刷新）、rule 模式、吞吐以探测为门槛、体检按侧；文档拆成 README / QUICKSTART / TROUBLESHOOTING / PITFALLS 并全部中英双语 / real fix for the Sakura side returning 502 (expired node domains → `sub_url` refresh), rule mode, the probe now gates the throughput sample, health tracked per side; docs split into README / QUICKSTART / TROUBLESHOOTING / PITFALLS, all bilingual |
| v3.9 | Sakura 侧修复初诊（DNS 解析器）+ 通用化（`config.local.json` 叠加、自动探测、`-Setup`）/ first attempt on the Sakura side (DNS resolver) plus portability (`config.local.json` overlay, auto-detection, `-Setup`) |
| v3.8 | 守护进程无窗口（`CREATE_NO_WINDOW`）/ windowless guard process (`CREATE_NO_WINDOW`) |
| v3.7 | 静默强杀兜底（WMI 守护、`start-detached.ps1`、进程父链告警）/ cover for silent kills (WMI guard, `start-detached.ps1`, parent-chain warning) |
| v3.6 | 流量查询与记账、凭据脱敏、机场 UA 校验适配 / traffic report and accounting, credential redaction, provider user-agent handling |
| v3.5 | 真实连通性体检（节点半死）/ real-site health check (half-dead nodes) |
| v3.4 | 异常退出守护（强杀也能还原代理）/ exit guard (the proxy is restored even after a hard kill) |
| v3.3 | 自定义前置规则（z.ai 被判直连）/ custom prepend rules (z.ai routed DIRECT) |
| v3.2 | 停止可靠性（6 步脚本、Job Object、幽灵端口、互斥体）/ reliable stop (6-step script, Job Object, ghost ports, mutex) |
| v3.1 | 出口 IP / 国别探测 / exit IP and country probing |
| v3 | 双语手册、core 模式、SOCKS5 中转、偏好侧、自适应阈值、日志轮转 / bilingual manual, core mode, SOCKS5 relay, preferred side, adaptive thresholds, log rotation |
| v2 | 双内核、双层测量、节点轮换、系统代理守护 / two cores, two measurement layers, node rotation, system-proxy guard |
| v1 | 单代理测速切换 / one proxy, speed-based switching |
| mac v0.1 | macOS 移植：Python 单文件，同一套测速/选边，系统代理改用 `networksetup` / macOS port: single-file Python, same measurement and selection, system proxy via `networksetup` |

> 每一版踩了什么坑、怎么定位、怎么验证，都在 **[PITFALLS.md](PITFALLS.md)**；现在出问题怎么排查见 **[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**。
> What each version tripped over, how it was located and how it was verified: **[PITFALLS.md](PITFALLS.md)**. What to do when something breaks now: **[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**.

---

*文档版本 / Doc version: 2026-12-05 · 程序 / Program: `watchdog.ps1` v3.12 · `mac/watchdog.py` v0.1 · 全部文档中英双语 / all docs are bilingual*
