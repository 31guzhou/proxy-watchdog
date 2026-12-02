# Proxy Watchdog v3.10（Windows）/ mac v0.1 · 代理看门狗

> **中文**：一个"自动选最快代理"的看门狗。同时管理 **Clash Verge** 与 **SakuraCat** 两个代理内核，持续测速，谁快走谁；当前侧变慢就自动换节点。一个终端窗口，无托盘、无弹窗、**绝不开机自启**。
>
> **English**: A watchdog that automatically picks the fastest proxy. It manages both the **Clash Verge** and **SakuraCat** cores, keeps measuring speed, routes traffic through whichever is faster, and rotates nodes when the active side slows down. One terminal window, no tray icon, no pop-ups, **never auto-starts**.

| 项目 / Item | 值 / Value |
|---|---|
| 版本 / Version | Windows `watchdog.ps1` v3.10 · macOS `mac/watchdog.py` v0.1 |
| 平台 / Platform | Windows 10 / 11，PowerShell 5.1（系统自带 / built-in） |
| macOS 版 / macOS port | **✅ 已真机实测（macOS 15.7.4 arm64）** · [`mac/`](mac/)：Python 3 单文件，同一套测速/选边策略，外壳换成 `networksetup`；说明见 [`mac/README.md`](mac/README.md) |
| Android 版 / Android port | **✅ 真机已跑通安装·自检·测速探针·真实切换（24 h 稳定性未验证）** · [`android/`](android/)：不装 APK、不要 root——现成 mihomo 客户端持有 VPN，`android/watchdog.sh` 用 Clash API 测速并翻选择器（只奶云，无 Sakura 兜底）；说明、日常命令与真机故障记录见 [`android/README.md`](android/README.md) |
| iPad 版 / iPadOS port | **⚠️ 控制口侧已验证，iPad 侧未验证** · [`ipad/`](ipad/)：iPadOS 没有 shell，单文件 Python（只用标准库）跑在 a-Shell / iSH 里，判据与 Android 版逐条一致，同样只奶云；前提、命令与故障处理见 [`ipad/README.md`](ipad/README.md) |
| 权限 / Privileges | **不需要管理员 / No admin required**（TUN 已强制关闭 / TUN forced off） |
| 入口 / Entry points | HTTP `127.0.0.1:17890` · SOCKS5 `127.0.0.1:17891` |
| 程序目录 / Program dir | Windows `D:\all\1-vpn` · macOS 仓库的 `mac/` 目录（状态与日志在 `mac/state`、`mac/logs`） |
| 运行模式 / Mode | 前台后台进程 / user process（**不是服务 / not a service**） |

> **克隆即用 / Clone and run**：三端都是「克隆 → 运行一次 -Setup（或直接启动）→ 双击启动」，客户端装在哪、端口多少、订阅组叫什么由脚本自己探测；本机差异写在 config.local.json（git 忽略）。详见 **[QUICKSTART.md](QUICKSTART.md)**。

> **macOS 版快速上手 / macOS quick start**
>
> 1. Clash Verge → 设置：关 **系统代理**、关 **TUN**、关 **代理守卫**（否则和看门狗互相改写，每 10 秒一打架）；
> 2. SakuraCat → 设置：本地代理端口从 `7897` 改成 **`12450`**（不要用 `7898`——Clash 的 `socks-port` 已占用）；
> 3. `cd mac && chmod +x *.command`，然后双击 `启动看门狗.command`（或终端 `python3 watchdog.py`）。
>
> 未移植 / Not ported：`core` 模式、账号额度查询（mac 版只记本机流量）。SakuraCat 切节点依赖它的控制口
> （默认 `39797`，换机器请先用 `lsof -nP -iTCP -sTCP:LISTEN | grep -i vortex` 复核）。
> 完整说明、8 条验收命令、已知差异与一键回滚：**[`mac/README.md`](mac/README.md)**。

> **Android 版快速上手 / Android quick start**
>
> 1. 手机装 **Clash Meta for Android** 或 **FlClash**，导入奶云订阅，打开“外部控制”（`127.0.0.1:9090` + secret）；
> 2. 装 Termux（`termux-change-repo` → Mirrors in China），然后把下面这行贴进去：
>
>    ```bash
>    curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash
>    ```
>
>    raw.githubusercontent 在 Termux 里常被掐（`curl: (35)` / `(28)`），换 jsDelivr 镜像：
>    `https://cdn.jsdelivr.net/gh/31guzhou/proxy-watchdog@main/android/install.sh`；
>    完全没有外网就按 [`android/README.md`](android/README.md) 的“离线安装”拷文件。
>
>    安装器会修依赖、拉脚本、自检、检查控制口，然后直接开始运行（Ctrl+C 退出，**无自启**）。
>
> 3. 日常启动：`bash ~/proxy-watchdog/start.sh`（别名 `wd`）。完整命令表、故障处理、参数说明：
>    **[`android/README.md`](android/README.md)**。
>
> 与 Windows 版的差别：手机只有一条腿（**只有奶云，没有 Sakura 兜底**），且它不持有 VPN——VPN 由客户端持有，控制器只翻选择器。参数已按手机网络噪声放宽（`margin` 2.0、确认 3 轮、冷却 600 s）。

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
2. 每 10 秒给两侧做延迟探测，每 120 秒做一次吞吐测速（各下 200 KB），
3. 谁快（且尊重"优先奶云"的规则）就把 17890 / 17891 的中转指向谁，
4. 当前侧连续 3 次变慢 → 调它的 API 批量测节点延迟，切到最快的那个，
5. 代理进程崩了自动拉起；系统代理被别的软件改掉，每轮自动纠正，
6. 你按 Q / Ctrl+C / 关窗口 → 停中转、优雅关内核、还原系统代理，**不留任何残留**。

**English**

1. It launches the two proxy **cores** (without their GUI front-ends).
2. Every 10 s it probes latency on both sides; every 120 s it measures throughput (200 KB per side).
3. Whichever side is faster (respecting the "prefer MilkCloud" rule) becomes the backend of the 17890 / 17891 relays.
4. If the active side is slow 3 cycles in a row, it calls that side's control API to latency-test all nodes and switches to the best one.
5. If a proxy process dies it is restarted automatically; if another program rewrites the system proxy, it is corrected every cycle.
6. When you press Q / Ctrl+C / close the window, it stops the relay, gracefully shuts down the cores and restores the system proxy — **no leftovers**.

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

> **v3.4 起有"异常退出守护"，v3.7 起它真正脱离进程树**：接管系统代理后，看门狗会拉起**隐藏进程** `proxy-guard.ps1`。v3.7 起它**用 WMI 创建**（父进程是 `WmiPrvSE.exe`，不是看门狗的子孙），因此不会被"结束进程树"、也不会被**启动看门狗的那个宿主程序退出/重启**连带杀掉。
> 它每秒检查看门狗是否还活着：**正常退出** → 立刻自行消失（不留进程）；**被强杀** → 调用 `watchdog.ps1 -RepairNetwork` 还原系统代理 + 清残留 + 强停遗留内核，然后退出（实测静默强杀后 **3 秒内**代理已还原为直连）。看门狗还每分钟巡检一次，守护若被杀会自动重新拉起。
> 所以"关了代理、浏览器却报『检查代理服务器和防火墙』"不会再发生。守护自己的日志在 `logs\guard_YYYYMMDD.log`。
>
> **v3.8 起守护进程「无窗口」**：守护用 `CREATE_NO_WINDOW` 创建，**不占任何控制台窗口**，所以任务栏/Windows Terminal 里只会有一个窗口（看门狗本身）。
> 历史说明：v3.7 用 WMI 创建守护时没带窗口标志，系统会额外分配一个控制台 —— 在"默认终端 = Windows Terminal"的机器上表现为**凭空多出一个黑窗口**（有时反复出现，因为守护被重建一次就弹一个）。v3.8 已从根上消除，并顺带修好"WMI 创建进程命令行读不到导致停止脚本杀不掉守护"的残留问题。
>
> **v3.7 新增 `start-detached.ps1`（给自动化用）**：看门狗若从**命令运行器 / IDE / 自动化宿主**里启动，会继承宿主的进程树；宿主一旦重启，整棵树可能被**静默强杀**（连关窗处理器都来不及跑），注册表就残留指向死端口的 `ProxyEnable=1`。用 `start-detached.ps1` 启动（WMI 创建 → 父进程 `WmiPrvSE`）可避开这种连带。用户手动双击 `启动看门狗.cmd` 不受此影响。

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

> **Since v3.4 there is an "exit guard"; since v3.7 it truly lives outside the process tree**: after taking over the system proxy, the watchdog starts the hidden `proxy-guard.ps1`. From v3.7 it is created **through WMI** (parent = `WmiPrvSE.exe`, so it is not a descendant of the watchdog), which means neither "end process tree" nor a **restart of the host program that launched the watchdog** can take it down. Every second it checks whether the watchdog is still alive: normal exit → it disappears immediately; hard kill → it runs `watchdog.ps1 -RepairNetwork`, which restores the system proxy, cleans the leftovers and force-stops orphan cores, then exits (measured: the proxy is back to direct **within 3 s** of a silent hard kill). The watchdog also re-spawns it within a minute if it ever disappears. That is why "I turned the proxy off and the browser now says *checking the proxy server and firewall*" can no longer happen. Its log is `logs\guard_YYYYMMDD.log`.
>
> **New in v3.8 — the exit guard is windowless**: it is created with `CREATE_NO_WINDOW`, so it occupies **no console window at all**; you will only ever see one window (the watchdog). Historically v3.7 created it through WMI without window flags, which made Windows allocate an extra console — on machines whose default terminal is Windows Terminal that showed up as **an extra black window popping out of nowhere** (repeatedly, once per guard rebuild). Fixed at the root in v3.8, together with a leftover-guard bug (WMI-created processes report an empty command line, so the stop script could not identify them).
>
> **New in v3.7 — `start-detached.ps1` (for automation)**: a watchdog started from a **command runner / IDE / automation host** inherits that host's process tree. If the host restarts, the whole tree can be **silently killed** (not even the console-close handler runs) and the registry keeps `ProxyEnable=1` pointing at a dead port. `start-detached.ps1` launches it via WMI (parent `WmiPrvSE`), which avoids that. Double-clicking `启动看门狗.cmd` yourself is unaffected.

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

**问题**：只拿"吞吐"和"单点延迟"判断一条线路好不好，会漏掉一种很常见的坏法——**节点半死**：测速文件（大文件 CDN）还能跑几百 KB/s，但真实站点大面积打不开（握手失败、代理返回 502）。这时看门狗会认为"这条线很棒"而一直不切，用户看到的就是**浏览器打不开、看门狗却显示一切正常**。

**做法**：看门狗每 **30 秒**（或中转出现上游失败、当前侧探测失败时立刻）用 **3 个真实站点**过一遍当前侧：`gstatic/generate_204`、`baidu.com`、`bing.com`，数"通了几个"。

- 判据：HTTP 状态 < 500 且拿到响应才算通；代理自己返回 **5xx（如 502）= 上游坏了**，不算通；
- **至少 2/3 通**才算这条线真的好（`health.min_ok_ratio`）；
- **当前侧不通、另一侧通 → 立刻切边**，这条优先级**高于**测速门槛、80% 回切比例和出口国别判断（保网第一）；
- **两侧都不通 → 触发节点轮换**（按原有 3 次阈值），换节点后再体检；
- 启动时也先体检一次：测速说 Sakura 更快、但体检发现它只有 0/3，就**否决测速结论**直接走奶云（见 `首轮连通性否决` 日志）；
- 状态行末尾多了 `连通 C=3/3 S=0/3` 字段，一眼看出两侧真实可用站点数。

**English**

**Problem**: judging a line only by *throughput* and a *single latency probe* misses a very common failure — a **half-dead node**: the big-file speedtest CDN still streams a few hundred KB/s while real sites mostly fail (TLS handshakes fail, the proxy answers 502). The watchdog then believes the line is excellent and never switches — the user sees a **broken browser while the status line says everything is fine**.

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

### 程序目录 / Program directory `D:\all\1-vpn`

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
| 吞吐测量（下 200 KB）/ throughput (200 KB) | 每 120 秒，两侧顺序、交替先后 / every 120 s, sequential, alternating order | 约 400 KB / ~400 KB |

合计峰值约 **275 MB/天**（旧版每 10 秒各下 200 KB，约 3.2 GB/天）。
Total: about **275 MB/day** at peak (an earlier version downloaded 200 KB every 10 s per side ≈ 3.2 GB/day).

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

### 症状 → 处理 / Symptom → action

| 症状 / Symptom | 原因 / Cause | 处理 / Action |
|---|---|---|
| **关掉代理后浏览器打不开网页，报「检查代理服务器和防火墙」/ `ERR_PROXY_CONNECTION_FAILED`** | 关得太"硬"（任务管理器结束任务、控制台宿主崩溃）：系统代理还开着并指向已死的 17890，而中转已随作业对象消失 / hard kill left `ProxyEnable=1` pointing at a dead 17890 | **v3.4 起不用管**：异常退出守护会在 1~3 秒内自动还原代理（看 `logs\guard_YYYYMMDD.log`）；万一没生效，双击 `恢复网络.cmd` / auto-fixed since v3.4; otherwise run `恢复网络.cmd` |
| **任务栏/终端里多出一个黑窗口（标题是 `…\WindowsPowerShell\v1.0\powershell.exe`，里面全黑）** | 那是**异常退出守护**的控制台。v3.7 用 WMI 创建守护时没带窗口标志 → 系统多分配一个控制台；本机默认终端是 Windows Terminal，于是多一个窗口；守护每次被重建就再弹一个 / the exit guard's own console (v3.7 created it without window flags) | **v3.8 已修**：守护用 `CREATE_NO_WINDOW` 创建，不占任何窗口。升级后只会剩看门狗一个窗口；确认方法：`(Get-Process OpenConsole).Count` 应为 1 / fixed in v3.8; verify `OpenConsole` count is 1 |
| **看门狗明明在跑、也没人碰它，代理却突然坏了；日志在某个时刻"凭空断掉"，没有 `[STOP]` / 没有 `[STAT]`** | **静默强杀**：看门狗是从某个**宿主程序**（命令运行器 / IDE / 自动化代理）里启动的，宿主退出或重启时把整棵进程树连带终止，连关窗处理器都不给机会，注册表残留 `ProxyEnable=1` + 死端口。v3.7 实测：2026-11-28 23:15:5x 因宿主重启触发 / **silent hard kill**: the watchdog was launched by a host program which terminated its whole process tree on restart | **v3.7 起自动兜底**：守护进程用 `CREATE_NO_WINDOW` 创建（v3.8 起无窗口），宿主重启也能在 **3 秒内**还原代理并清理残留；一分钟巡检会自动补拉被杀掉的守护。**长期使用请自己双击 `启动看门狗.cmd`；自动化环境用 `start-detached.ps1`** / auto-covered since v3.7/3.8; start it yourself, or use `start-detached.ps1` from automation |
| **看门狗明明在跑、状态行"吞吐"数字还挺好看，但浏览器大量站点打不开** | **节点半死**：测速大文件那条路由还通，真实站点的握手/多站点访问大面积失败（日志里 `Sakura=--`、体检 `S=0/3`，中转上游失败计数上涨）/ **half-dead node**: the speedtest route still works while real sites fail | **v3.5 起自动处理**：体检发现当前侧真实站点大面积不通、另一侧正常 → 立刻切边（日志 `当前侧真实连通性差`）；两侧都不通 → 自动换节点。想看现状就看状态行的 `连通 C=x/3 S=y/3` / auto-handled since v3.5; watch the `连通` field |
| `查流量.cmd` 报「订阅地址不可用(HTTP 404)」 | 机场对 UA 校验；或订阅 token 已被轮换（在 Clash Verge 里更新过订阅）/ provider UA check, or the subscription token was rotated | 先删 `state\quota_sources.json`，再运行 `traffic.ps1 -Refresh`；仍失败就在 Clash Verge 里更新一次订阅 / delete the state file and rerun with `-Refresh` |
| `查流量.cmd` 报「缺少面板地址」/「登录 token 可能过期」 | SakuraCat 面板地址没填，或客户端登录态过期 / panel base missing or session expired | 用 `-Refresh` 前先把 `sakura_api_base` 填进 `state\quota_sources.json`；或打开一次 SakuraCat 客户端刷新登录 / fill it in, or open the client once |
| 状态行 `今日 C … / S …` 一直是 0 | 记账从 v3.6 才开始，且只统计经中转的流量 / accounting starts at v3.6 and only counts relayed bytes | 正常；浏览器走系统代理时会有数字，直连不算 / expected |
| 重启电脑后"没网" | 看门狗被强杀/关机时系统代理残留指向 17890 / stale system proxy pointing at a dead 17890 | 双击 **`恢复网络.cmd`**；或直接启动看门狗（启动第一步会自愈）/ run `恢复网络.cmd`, or just start the watchdog (self-heals first) |
| 看不到窗口 | 默认终端是 Windows Terminal，看门狗是它的一个标签页 / default terminal is Windows Terminal and the watchdog is one of its tabs | 找 WT 的标签页；或用 `停止看门狗.cmd` 停掉重来 / look for the WT tab |
| 两侧都显示失败 | 测速源被墙/超时 / speed-test sources blocked or timing out | 看 `logs\`；在 `config.json` 的 `speed.urls` 加备用源 / check logs, add fallback downloads |
| SOCKS5 程序连不上 | 看门狗没跑（17891 只在运行时监听）/ watchdog not running | 启动看门狗 / start it |
| Clash 内核起不来 | 订阅 profile 缺失/损坏、端口被占 / bad profile, port taken | 看 `logs\core_clash.err.log`；确认 Clash Verge 里有一个**可用订阅**并已选中 / check the log and the active profile |
| Sakura 内核起不来 | 缓存损坏或过期抓不到 / corrupt or stale cache | 看 `logs\core_sakura.err.log`；删 `state\sakura_core_cfg.json` 重试（会自动重抓一次）/ delete the cache and retry |
| 启动瞬间退出并报"中转口 17890 已被其他程序占用" | 17890 真的被别的程序占用（不是看门狗残留）/ 17890 is genuinely held by another program | 看日志里"检查是否上次残留"那一段：残留会自动清；仍失败就找出占用者改 `relay_port` / the log shows the stale-cleanup attempt; if it still fails, find the owner or change `relay_port` |
| 双击 `停止看门狗.cmd` 感觉"没反应" | 旧版只写 STOP 文件、窗口一闪就关 / old version only wrote a flag and exited immediately | v3.2 起会打印 6 步进度并停住窗口；看 `logs\stop_YYYYMMDD.log` 与退出码（0 = 干净）/ v3.2 prints 6 steps and pauses; check the log and exit code |
| 关窗/强杀后还有 `verge-mihomo` / `core.exe` 在跑 | 旧版内核是普通子进程，父进程死了就成孤儿 / old versions left orphan cores | v3.2 起内核在 Job Object 里，看门狗一死内核必被系统杀死；残留用 `停止看门狗.cmd` 清 / v3.2 kills them via the job object; use the stop script for leftovers |
| 日志出现"检测到另一个看门狗实例正在运行，本实例退出。"（exit 0） | 单实例互斥体 `Local\ProxyWatchdog_1_vpn`，已有实例在跑 / single-instance mutex, another instance is running | 正常现象；要重启就先 `停止看门狗.cmd` / expected; stop the old one first |
| 系统代理老是被改回去 | 别的软件（Clash Verge GUI、VPN 客户端）在抢 / another app fights over it | 关掉那个软件的"系统代理"开关 / disable system-proxy in that app |
| 运行中开了 Clash Verge 界面，端口乱了 | 前端又起了一个内核 / the front-end spawned another core | 停看门狗 → 关界面 → 再启动 / stop, close the GUI, start again |
| 日志乱码 | 没加 `-Encoding UTF8` / read as ANSI | `Get-Content ... -Encoding UTF8` |
| 关机后要等很久 | 不在看门狗职责内；看门狗本身只做毫秒级关代理 / not caused by the watchdog | 检查别的常驻程序 / look at other resident apps |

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
| 把项目文件搬出 `D:\all\1-vpn` / move project files out of this directory | 所有文件必须在本目录 / everything must stay here |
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
| macOS 版说明 / macOS manual | `mac\README.md`（含客户端前置设置、8 条验收命令、回滚） |
| **故障自查手册 / troubleshooting** | `TROUBLESHOOTING.md`（症状速查、日志取证、Sakura 域名过期怎么修） |
| 克隆即用 / clone and run | `QUICKSTART.md` |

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
| `state\` 与 `logs\` | 含节点明文凭据、订阅缓存、运行日志 |
| **订阅地址**（带 `token=`） | 等于账号凭据；奶云与 SakuraCat 各一条 |
| **面板登录 token / uuid / 邮箱** | `state\quota_sources.json` 里存的就是这些，仅限本机 |
| 本机用户名路径 | `config.json` 已改用 `%APPDATA%` 环境变量，不再出现 `C:\Users\<用户名>` |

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
2. 首次或缓存过期时会短启一次 Sakura 前端（约 5~10 秒窗口），无法完全避免。
3. `core` 模式下 Clash Verge 的 **Merge / Script / Rules 等增强层不会生效**（日志会警告；默认空模板不算）。需要这些特性请用 `launch_mode: gui`。
4. `core` 模式下 **TUN 关闭**，只支持系统代理 / 显式代理的程序；需要全局 TUN 的设备（某些游戏、UWP 应用）用不了。
5. 运行期间**不会**刷新 Sakura 配置缓存（避免闪窗），过期只能在下次启动时处理。
6. 代理软件的订阅到期、账号异常，看门狗无法修复，只能切到另一侧。
7. 常量内存约 126 MB，来自内联 C# 的运行时编译；未做 `-OutputAssembly` 缓存优化。
8. 吞吐测速受上游节点波动影响，单次数据仅供参考，策略已用中位数/尾部速率降噪。

**English**

1. **No auto-start** by design; you must start it manually after a reboot.
2. On the first run (or when the cache expires) the Sakura front-end appears for about 5–10 s; unavoidable.
3. In `core` mode Clash Verge **Merge / Script / Rules overlays do not apply** (a warning is logged; default empty templates do not count). Use `launch_mode: gui` if you need them.
4. **TUN is off** in `core` mode: only apps that use the system proxy or an explicit proxy are covered; TUN-only devices (some games, UWP apps) won't work.
5. The Sakura config cache is **not** refreshed while running (to avoid window flashes); expiry is handled on the next start.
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

### 16.2 出口是境外却仍被判国内：域名被规则判成直连 / Overseas exit, still flagged

2026-11-28 实测案例（`chat.z.ai`）：

| 证据 | 结果 |
|---|---|
| `z.ai` 返回 | `307 → https://chat.z.ai/`（国际站会把域名跳到 chat.z.ai） |
| `chat.z.ai` 解析 | `8.141.102.38 / 39.96.197.62 / 8.147.111.141 …` → **阿里云杭州（CN）** |
| 订阅规则命中 | `/connections` 里看到 `host=chat.z.ai  rule=RuleSet/cn  chains=DIRECT` |
| 后果 | 浏览器**直连**国内机器 → 服务器看到你真实国内 IP → 会话被 `REGION_MISMATCH` 拒绝 → 前端弹「正在为你切换到中国站点」(5 秒倒计时) |
| 网页依据 | 前端 bundle 里 `A$=["REGION_MISMATCH",…]`，命中后弹 "Switching you to our China site"，目标 `zchat.z.ai` |

**结论：这不是代理坏了，也不是浏览器没走代理**（其它域名都在走），而是这个域名被订阅里
`RULE-SET,cn,DIRECT` 判成了国内 → 直连。修复用 `clash.prepend_rules`（见第 8 章）：

```json
"prepend_rules": ["DOMAIN,chat.z.ai,奶云 MilkCloud", "DOMAIN,z.ai,奶云 MilkCloud"]
```

重启看门狗后验证（`/connections` 应显示走节点而不是 DIRECT）：

```powershell
# 取当前内核密钥 / take the current core secret
$sec = (Select-String 'D:\all\1-vpn\state\clash_core.yaml' -Pattern '^secret:' | ForEach-Object { ($_.Line -split ':\s*',2)[1] })
$h = @{ Authorization = "Bearer $sec" }
(Invoke-RestMethod 'http://127.0.0.1:9097/connections' -Headers $h).connections |
    Where-Object { $_.metadata.host -like '*z.ai*' } |
    Select-Object @{n='host';e={$_.metadata.host}}, rule, @{n='chain';e={$_.chains -join ' < '}}
# 期望: host=chat.z.ai  rule=Domain  chain=🇯🇵 日本 AnyTLS 04 < 奶云 MilkCloud
```

改完记得**硬刷新**页面（站点会把上一次 `REGION_MISMATCH` 的判断留在会话/本地存储里，必要时用无痕窗口或先登出）。

> 同类判断方法：任何"出口明明是境外但仍提示地区不符"的站，先查 `/connections` 里该域名的 `rule`/`chains`；
> 出现 `chains=DIRECT` 就是被订阅规则判成直连了。

**English**

### 16.2 Overseas exit, yet still flagged as domestic

Real case (`chat.z.ai`, 2026-11-28): `z.ai` answers `307 → https://chat.z.ai/`; `chat.z.ai` resolves to
**Alibaba Cloud Hangzhou (CN)** addresses; the subscription's `RULE-SET,cn,DIRECT` matches the domain, so
`/connections` shows `host=chat.z.ai rule=RuleSet/cn chains=DIRECT`. The browser therefore connects directly
and the backend sees your real Chinese IP, rejects the session with `REGION_MISMATCH`, and the front-end shows
the "Switching you to our China site" dialog. The proxy is not broken — that single domain is being routed
directly by the rules. Fix it with `clash.prepend_rules` (chapter 8) and restart the watchdog; verify that
`/connections` now shows a node instead of `DIRECT`. Hard-refresh the page afterwards (the site may cache the
previous mismatch in session/local storage; an InPrivate window is the quickest way to be sure).

Some sites (notably the international editions of Chinese products, e.g. z.ai) decide your region from your
**exit IP** at page-load time and show "you are on the China site, redirecting…". The proxy can be up and you can
still be classified as China, for three common reasons: (1) the node's exit IP is not where the provider claims;
(2) HK/Macau/Taiwan IPs are mapped to "China" by some Chinese IP databases; (3) **the page was loaded before the
proxy took effect** — SPAs decide once and never re-check, so hard-refresh after starting the watchdog.

**What to do when you see the "China site" prompt** (same order as the Chinese list above):

1. Check the exit IP at the end of the status line — it should be overseas (e.g. `JP`); `(国内)` means the node itself exits in China or in HK/Macau/Taiwan classified as China.
2. **Hard-refresh the page** (`Ctrl+Shift+R`) or reopen the tab — by far the most common cause.
3. Still flagged? Open `https://ip.sb` in the same browser: if the IP differs from the status line, the browser is not using the proxy (check Edge "System and performance → Proxy", or a proxy extension).
4. Switch to another node (JP/US in 奶云) and reload.
5. **Overseas exit but still flagged** → see 16.2: that domain is probably routed `DIRECT` by the subscription's China rules.

Since v3.1 the watchdog probes each side's exit IP and country every `check_every_seconds` (or immediately when the
node changes) and logs it plus appends it to the status line (`出口 135.136.140.5 JP`, with `(国内)` when classified
as domestic). With `avoid_domestic_exit` enabled it refuses to switch to a domestic exit while the active side works.

Remedy order when you see the "China site" prompt: check the exit IP in the status line → **hard-refresh the page**
(`Ctrl+Shift+R`) → verify in the browser with `https://ip.sb` that it sees the same IP → switch to a JP/US node and reload.

---

## 变更记录 / Changelog

| 版本 / Version | 变更 / Changes |
|---|---|
| v3.10 | **SakuraCat 整侧 502 的真因：快照里的节点域名过期（不是 DNS 投毒）**。机场换域名后，快照里 101 个节点仍指向 `*.ioioioioioio.com`；该域名现在通配符泛解析，返回 `114.37.217.49`、`47.74.160.227`，甚至 `192.5.6.30`（a.root-servers.net）/`192.33.14.30`（c.root-servers.net）这类地址——连阿里 DoH 也这么答，所以不是投毒。节点 TCP 能握手、TLS 立刻失败 → 每轮 `Sakura=--`、`连通 S=0/3`、吞吐 `--`。修复：① 新增 `sakura.sub_url`（填在 `config.local.json`），每次启动用订阅里的 **地址/端口/密码/SNI** 覆盖快照（规则/分组仍用快照），节点全灭（连续 2 次）时自动刷新并重启该侧；② 内核起来后把前端存下的 `global` 模式改回 `rule`（原先国内流量也走节点，百度要 2.5 s）；③ 吞吐测量以探测为门槛——一侧探测不通、另一侧通就跳过它的 195 KB，周期 120 s → 300 s；④ 体检新鲜度按侧计算、空闲侧每 ~2 分钟也体检（状态行 `S=x/3` 不再是启动那一次的旧数字），且每站点只读首包（省 3/4 字节）。实测同一份骨架：改地址前 gstatic `502` 4.3 s、`S=0/3`；改后 `204` 0.061 s、`S=3/3`，出口 `103.172.183.85 / TW`。新增 `TROUBLESHOOTING.md`（自查手册，不再往 README 堆症状行） |
| android v0.2 | **手机控制器真机验收 + PR #2 修复**：单实例锁改为「目录锁 + `.pid` 验活」，被系统 SIGKILL 后残留的 `.lock` 会在下次启动时自动清掉（旧版只能 `rmdir` 手动救）；新增 `stop.sh`（TERM → 3 秒 → KILL → 清锁），给后台/小组件起的实例一个出口；`--force` 加并发警示。**真机实测**（Redmi K80 Ultra，奶云 meta `alpha-0455d0d`）：dry-run 判「保」、两条 200 KB 探针实测 69 / 149 KB/s、真实切换 `日本 AnyTLS 04` → `新加坡 AnyTLS 01`（117ms/150KB/s，1.39 倍，客户端选择器确实跟着变）、`start.sh` 拒绝第二个实例、`stop.sh` 收尾无残留。未验证：24 h 稳定性、MIUI 后台存活 |
| v3.9 | **SakuraCat 侧节点全灭的真因：DNS 投毒**。缓存配置里 `dns-local`/`dns-resolver` 组混着国内 UDP 解析器（223.5.5.5 等），对机场节点域名返回被投毒的 IP，sing-box 拿毒 IP 去连节点 → TLS 直接被重置（`unexpected eof`）→ 每轮探测都是 `--`、连通 0/3、吞吐 0，中转永远只走 Clash。新增 `Repair-SakuraDns`：缓存写入/复用时把 DNS 组里的 udp 解析器剔除，只留 DoH/DoT（幂等，修过就不再写）。实测同一份配置、同一批节点：修复前 走 12450 全部 502、S=0/3；修复后 探测 175–246ms、吞吐 528KB/s、S=3/3，中转自动切到 SakuraCat。另把 `cache_days` 的 `[int]` 改成 `[double]`（0.5 天这种小数才有意义）。**更正（见 v3.10）**：这次归因不完整——剔除 UDP 解析器只是让部分节点恢复，真正让整侧全灭的是快照里的节点域名过期 |
| mac v0.1 | **macOS 移植（真机实测）**：`mac/watchdog.py` 单文件 Python 3，零第三方依赖。保留测量与选边策略（`Update-Relay` 逐条移植、真实连通性、自适应阈值、出口国别），外壳改为 `networksetup` 接管系统代理 + `signals`/`start_new_session` 退出语义 + `pgrep`/`ps` 认进程 + `lsof` 清残留口；Clash 控制口支持 **unix socket**（service 模式 TCP 9097 不监听）。守护用 `--guard` 子进程（每秒盯父进程 + 所有权标记），被强杀 2 秒内还原代理。**PR #1 真机修复**：退出还原清掉残留 `Server 127.0.0.1`、bypass 只在备份非空时写回（写空列表不可逆）、PAC 纳入备份/接管/还原、启动失败退避、`wait_side_ports` 可 Ctrl-C 打断、`.command` 加执行位并自动探测 `python3`、SakuraCat 端口 `12450`/API `39797`/内核 helper 路径对齐。合并后跟进：每轮校验 PAC 必须关闭；系统代理备份按 `sysproxy.services` 取服务。未验证：SakuraCat 侧切节点（上游 502）、睡眠唤醒、多网卡 |
| v3.8 | **守护进程无窗口化，彻底消除"多一个黑窗口"**：v3.7 改用 WMI 创建守护时没带窗口标志 → 系统为它分配控制台；本机默认终端是 Windows Terminal，于是任务栏多出第二个黑窗口（标题 `…\WindowsPowerShell\v1.0\powershell.exe`），且守护每被重建一次就再弹一个（看门狗每分钟巡检会重建）。实测对比三种创建方式：WMI 裸创建=窗口可见、`-WindowStyle Hidden`=仍多开一个控制台会话、**`CREATE_NO_WINDOW`=无控制台窗口**。修复：新增内联 C# `WdSpawn`（`CreateProcess` + `CREATE_NO_WINDOW`），守护重启也用它创建；`proxy-guard.ps1` 里的修复子进程改用 `ProcessStartInfo.CreateNoWindow` 启动（否则修复时会弹一次窗）；顺带修 `Stop-Guardian` 对 WMI 创建进程（命令行为空）识别不到、导致残留守护的问题。验证：`OpenConsole` 计数=1、可见窗口只有 `Proxy Watchdog`、静默强杀自愈 **2.6 s** 且全程无新窗口 |
| v3.7 | **静默强杀兜底**：定位到 2026-11-28 23:15:5x 那次"浏览器又报代理有问题"的真因——看门狗是从 DSH（命令运行器）里用 `Start-Process` 启动的，宿主在 23:16:08 重启时把整棵进程树**静默终止**（日志凭空断掉、无 `[STOP]`/`[STAT]`，关窗处理器没机会跑），注册表残留 `ProxyEnable=1` + `127.0.0.1:17890` 死端口。修复：① 异常退出守护改用 **WMI 创建**（父进程 `WmiPrvSE.exe`），不再属于看门狗进程树，宿主重启也能存活并还原代理；② 主循环每分钟**巡检守护**，被杀即重新拉起；③ 启动时打印**进程父链**并在自动化宿主下告警；④ 新增 `start-detached.ps1`（WMI 拉起的脱离式启动，自动化专用）；⑤ README 增加"宿主重启导致代理坏"的症状行与硬规则。实测：静默强杀后 **3.16 s** 自愈完成（代理还原 + 内核/端口清理 + 状态清空）。另修复：改文件后忘记补 BOM 导致 `-RepairNetwork` 解析失败（守护修复退出码 1）——BOM 必须**最后一次**写 |
| v3.6 | **流量查询与记账**：① 中转层按后端分侧累计上下行字节（零额外流量），状态行加 `今日 C …/ S …`，退出写 `流量: 本次经中转 …`，每 60 秒原子落盘 `state\traffic.json`（今日 + 累计，强杀最多丢 1 分钟）；② 新增 `查流量.cmd` / `traffic.ps1`：一次输出**账号额度**（奶云走订阅响应头；SakuraCat 走面板 `/api/user/getSubscribe`，失败回退订阅头）与**本机记账**；③ **脱敏**：`config.json` 改用 `%APPDATA%` 环境变量（不再含本机用户名），订阅地址/面板 token 只存 `state\quota_sources.json`（gitignored），工具输出只显示域名；README 新增脱敏硬规则与提交前自检；核查 14 个历史提交均无凭据泄露。踩坑：机场按 User-Agent 校验（非 `clash-verge/*` 直接 404） |
| v3.5 | **真实连通性体检**：新增 `config.health`（3 个真实站点 / 30 秒一轮 / 至少 2/3 通才算好线）。解决"**节点半死**"——测速大文件还能跑 487KB/s，真实站点却大面积失败，看门狗判定"可用"而永不切换，用户浏览器一片打不开（实测 Sakura 侧 `C=3/3 S=1/3`、`S=0/3`）。当前侧体检不过而另一侧正常 → **立刻切边**（优先级高于测速门槛、80% 回切比例、出口国别守护）；两侧都不通 → 触发节点轮换；启动时体检可**否决测速结论**（日志 `首轮连通性否决`）。中转新增**上游连接失败计数**（`UpstreamFails`）作为浏览器侧故障的直接证据并触发体检。状态行新增 `连通 C=x/3 S=y/3` |
| v3.4 | **异常退出守护 `proxy-guard.ps1`**：接管系统代理后拉起一个隐藏独立进程，每秒盯看门狗 PID + 所有权标记；正常退出立刻自行消失，**被强杀（任务管理器结束任务/控制台宿主崩溃）则在 1~3 秒内自动执行 `watchdog.ps1 -RepairNetwork`**：还原系统代理、强停遗留内核、清状态文件。彻底解决"关掉代理后浏览器报『检查代理服务器和防火墙』"（旧版强杀时进程没机会跑清理，注册表残留 `ProxyEnable=1` → 死端口）。`-RepairNetwork` 修复模式新增；`停止看门狗.cmd` 会先收掉守护再动手（避免误判为异常退出而重复修复）；强杀回归测试新增"代理已还原 + 状态已清"断言 |
| v3.3 | **自定义前置规则** `clash.prepend_rules`：把自定义规则插到订阅 `rules:` 最前面（优先级最高），用于修"域名被 `RULE-SET,cn,DIRECT` 判成直连导致网站看到真实国内 IP"这类问题；写入前会校验目标代理组是否存在，不存在则跳过并告警；默认已加 `DOMAIN,chat.z.ai` / `DOMAIN,z.ai` 走代理节点。新增第 16.2 节（z.ai `REGION_MISMATCH` 实测复盘） |
| v3.2 | **停止可靠性重做**：`停止看门狗.cmd` 改为 6 步脚本（进度 / 45s 优雅等待 / 按 PID 记录强杀 / 端口确认 / 代理还原 / 状态清理 / 汇总 + 停住窗口 + 退出码）；内核放进 **Job Object**（`KILL_ON_JOB_CLOSE`），关窗、任务管理器强杀、崩溃都会**连带杀死内核**，不再有孤儿；监听句柄设为**不可继承**，消灭"幽灵端口"（父进程死了端口仍被占）；关窗处理器升级为「立即杀内核 + 还原代理 + 清状态」；启动时自动清理上次残留内核/幽灵端口；"是否在运行"改用**互斥体**判断（`停止看门狗.cmd`、`恢复网络.cmd` 同步改）；停止脚本跳过自身祖先进程链，绝不误杀调用者终端 |
| v3.1 | 新增**出口 IP / 国别探测**（`config.geo`）：状态行显示出口 IP 与国别、日志记录、可选阻止切到国内出口；新增第 16 章说明「国内站点」判定与处置 |
| v3 | 中英双语手册；core 模式（不起前端）；SOCKS5 中转；偏好侧策略（奶云优先）；自适应慢阈值；探测式代理还原；崩溃自愈与所有权标记；日志轮转；`恢复网络.cmd` |
| v2 | 双内核管理、延迟/吞吐双层测量、节点轮换、系统代理守护 |
| v1 | 单代理测速切换（每 10 秒各下 200 KB，约 3.2 GB/天） |

---

*文档版本 / Doc version: 2026-12-03 · 程序 / Program: `D:\all\1-vpn\watchdog.ps1` v3.10 · `mac/watchdog.py` v0.1*
