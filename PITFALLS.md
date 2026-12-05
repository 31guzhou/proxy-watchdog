# 踩坑与适配记录 / Incidents & adaptations

**中文**

这份文档记的是**为什么现在的代码长这样**：本项目踩过的坑、当时怎么定位、怎么修、怎么验证。
想知道"现在出问题了怎么办" → 看 [TROUBLESHOOTING.md](TROUBLESHOOTING.md)；想知道"为什么这么设计" → 看这里。

条目按主题分组，每条都给「现象 / 根因 / 处理 / 验证 / 版本」。时间线汇总在最后。

**English**

This document records **why the current code looks the way it does**: the pitfalls this project hit, how each was diagnosed at the time, how it was fixed, and how the fix was verified.
For "something is broken now, what to do" → see [TROUBLESHOOTING.md](TROUBLESHOOTING.md); for "why was it designed this way" → this file.

Entries are grouped by topic; each gives symptom / root cause / fix / verification / version. The timeline is summarised at the end.

---

## A. 退出与清理 / Exit and cleanup

### A1. 关掉代理后浏览器报「检查代理服务器和防火墙」 / Browser reports "check the proxy server and firewall" after the proxy stops

**中文**

**现象**：`ERR_PROXY_CONNECTION_FAILED`。看门狗已经被杀掉，但系统代理还写着 `ProxyEnable=1`、
`ProxyServer=127.0.0.1:17890`，而中转已死。

**根因**：旧版强杀（任务管理器结束任务、控制台宿主崩溃）时进程没有机会跑清理代码，注册表残留指向死端口。

**处理**：
1. 两个内核放进 **Job Object**（`KILL_ON_JOB_CLOSE`），看门狗进程一消失内核必被系统杀掉；
2. 独立的**异常退出守护** `proxy-guard.ps1`：接管系统代理后拉起，每秒盯看门狗；正常退出自己消失，被强杀则在 1–3 秒内执行 `watchdog.ps1 -RepairNetwork`（还原代理 + 清残留 + 强停遗留内核）；
3. `恢复网络.cmd` 作为手动兜底（只碰系统代理）。

**验证**：`taskkill /F` 看门狗 → 3 秒内浏览器恢复直连、`logs\guard_YYYYMMDD.log` 有记录。

**版本**：v3.4。

**English**

**Symptom**: `ERR_PROXY_CONNECTION_FAILED`. The watchdog is already dead, but the system proxy still says `ProxyEnable=1`, `ProxyServer=127.0.0.1:17890`, and the relay is gone.

**Root cause**: On a force-kill with the old version (End task in Task Manager, a console host crash), the process had no chance to run its cleanup code, so the registry kept a dead port.

**Fix**:
1. Both cores are put into a **Job Object** (`KILL_ON_JOB_CLOSE`), so the system kills them as soon as the watchdog process disappears;
2. A separate **exit guard** `proxy-guard.ps1`: it is launched after the system proxy has been taken over and watches the watchdog every second; on a clean exit it removes itself, and after a force-kill it runs `watchdog.ps1 -RepairNetwork` within 1–3 s (restore the proxy + clear leftovers + force-stop orphan cores);
3. `恢复网络.cmd` as a manual fallback (system proxy only).

**Verification**: `taskkill /F` the watchdog → the browser is back to a direct connection within 3 s, and `logs\guard_YYYYMMDD.log` has an entry.

**Version**: v3.4.

### A2. 宿主程序重启，看门狗整棵进程树被"静默强杀" / Host restart silently kills the whole watchdog process tree

**中文**

**现象**：看门狗明明在跑、没人碰它，代理突然坏了；日志在某个时刻**凭空断掉**，没有 `[STOP]`、没有 `[STAT]`。

**根因**：看门狗是从命令运行器 / IDE / 自动化宿主里 `Start-Process` 起来的，**继承了宿主的进程树**。宿主重启（实测 2026-11-28 23:16:08）把整棵树静默终止，连关窗处理器都没机会跑。

**处理**：
1. 守护改用 **WMI 创建**（父进程 `WmiPrvSE.exe`，不在看门狗的进程树里），宿主重启也能活着并还原代理；
2. 主循环每分钟巡检守护，被杀就补拉；
3. 启动时打印**进程父链**，从自动化宿主里启动会告警；
4. 新增 `start-detached.ps1`（WMI 拉起，自动化专用）。

**验证**：静默强杀后 **3.16 秒**完成代理还原 + 内核/端口清理 + 状态清空。

**版本**：v3.7。

**English**

**Symptom**: The watchdog is clearly running and nothing touches it, yet the proxy suddenly breaks; the log **stops out of nowhere** at some point, with no `[STOP]` and no `[STAT]`.

**Root cause**: The watchdog was started with `Start-Process` from a command runner / IDE / automation host and **inherited the host's process tree**. When the host restarted (observed at 2026-11-28 23:16:08), it silently terminated the whole tree, and even the window-close handler never got to run.

**Fix**:
1. The guard is now created via **WMI** (parent process `WmiPrvSE.exe`, outside the watchdog's process tree), so it survives a host restart and can still restore the proxy;
2. The main loop audits the guard every minute and relaunches it if killed;
3. At startup the **process parent chain** is printed, and starting from an automation host raises a warning;
4. New `start-detached.ps1` (WMI launch, for automation).

**Verification**: After a silent force-kill it takes **3.16 s** to restore the proxy, clean up cores/ports and clear the state.

**Version**: v3.7.

### A3. 任务栏多出一个黑窗口（守护进程的） / An extra black window (the guard process) appears in the taskbar

**中文**

**现象**：多出一个标题为 `…\WindowsPowerShell\v1.0\powershell.exe` 的黑窗口，**反复出现**。

**根因**：v3.7 用 WMI 创建守护时没带窗口标志 → 系统给它分配控制台；默认终端是 Windows Terminal 时就会多一个窗口，守护每被重建一次就再弹一个（每分钟巡检会重建）。

**处理**：新增内联 C# `WdSpawn`（`CreateProcess` + `CREATE_NO_WINDOW`）创建守护；`proxy-guard.ps1` 的修复子进程也改 `CreateNoWindow`。
实测对比：WMI 裸创建=窗口可见、`-WindowStyle Hidden`=仍多开一个控制台会话、**`CREATE_NO_WINDOW`=无窗口**。
顺带修了 `Stop-Guardian` 认不出 WMI 进程（命令行为空）导致残留守护的问题。

**验证**：`(Get-Process OpenConsole).Count` = 1；硬规则见 README 第 13.3 节 1c。

**版本**：v3.8。

**English**

**Symptom**: An extra black window titled `…\WindowsPowerShell\v1.0\powershell.exe`, appearing **again and again**.

**Root cause**: v3.7 created the guard via WMI without window flags → the system allocated a console for it; when the default terminal is Windows Terminal this adds a window, and one more pops up each time the guard is recreated (the per-minute audit recreates it).

**Fix**: Added inline C# `WdSpawn` (`CreateProcess` + `CREATE_NO_WINDOW`) to create the guard; the repair child process in `proxy-guard.ps1` also switched to `CreateNoWindow`.
Measured comparison: raw WMI creation = visible window, `-WindowStyle Hidden` = still one extra console session, **`CREATE_NO_WINDOW` = no window**.
Also fixed `Stop-Guardian` failing to recognise WMI processes (empty command line), which left guards behind.

**Verification**: `(Get-Process OpenConsole).Count` = 1; hard rule in README section 13.3, item 1c.

**Version**: v3.8.

### A4. 停止脚本"看起来没反应"、甚至误杀终端 / The stop script "seems to do nothing" and may even kill the terminal

**中文**

**现象**：双击 `停止看门狗.cmd` 一闪而过；或看门狗卡死时停不掉；或把启动它的终端一起杀了。

**根因**：旧实现只写一个 STOP 文件就退出，不等待、不确认、不报告；强杀时按进程名匹配容易打偏。

**处理**：6 步脚本（进度 / 45 s 优雅等待 / 按 PID 记录 + 命令行特征强杀 / 端口确认 / 代理还原 / 状态清理 / 汇总 + 停住窗口 + 退出码 0）；**遍历并跳过自身祖先进程链**；只处理命令行里带本项目路径的进程。

**验证**：`[STOP] 退出清理完成: 中转已停; 优雅关闭=2 强停=0`，退出码 0。

**版本**：v3.2。

**English**

**Symptom**: Double-clicking `停止看门狗.cmd` just flashes past; or the watchdog is hung and cannot be stopped; or the terminal that started it is killed too.

**Root cause**: The old implementation only wrote a STOP file and exited — no wait, no confirmation, no report; force-kill matched by process name and easily hit the wrong process.

**Fix**: A 6-step script (progress / 45 s graceful wait / record by PID + command-line signature force-kill / port confirmation / proxy restore / state cleanup / summary + hold the window + exit code 0); it **walks and skips its own ancestor chain**; only processes whose command line contains this project's path are handled.

**Verification**: `[STOP] 退出清理完成: 中转已停; 优雅关闭=2 强停=0`, exit code 0.

**Version**: v3.2.

### A5. 幽灵端口：父进程死了端口还被占着 / Ghost port: the port stays bound after the parent process dies

**中文**

**现象**：启动时报"中转口 17890 已被占用"，但没有任何进程在听。

**根因**：监听句柄被**子进程继承**，父进程被杀后句柄仍存活。

**处理**：监听句柄设为不可继承；启动时自动清理上次残留；"是否在运行"改用**互斥体**判断（不再看端口）。

**版本**：v3.2。

**English**

**Symptom**: Startup reports "relay port 17890 is already in use", yet no process is listening.

**Root cause**: The listening handle was **inherited by child processes**, so it stayed alive after the parent was killed.

**Fix**: The listening handle is made non-inheritable; leftovers from the previous run are cleaned at startup; the "is it running" check now uses a **mutex** instead of the port.

**Version**: v3.2.

---

## B. 线路质量判断 / Judging line quality

### B1. 节点半死：测速几百 KB/s，网页却打不开 / Half-dead node: a few hundred KB/s measured, yet pages do not open

**中文**

**现象**：日志 `Sakura=--`、状态行吞吐数字还好看，但浏览器大量站点打不开；看门狗一直不切。

**根因**：测速打的是大文件 CDN，**这条路由通**；真实站点要 DNS + TLS + 多站点，全挂。只看吞吐和单点延迟就会判"这条线很棒"。

**处理**：v3.5 起加**真实连通性体检**：每 30 秒用 3 个真实站点（gstatic 204 / baidu / bing）各开一次，数通了几个；< 2/3 判坏线，另一侧好就立刻切边（优先级高于测速门槛和回切比例）。状态行加 `连通 C=x/3 S=y/3`。

**验证**：实测 `C=3/3 S=1/3`、`S=0/3` 时自动切走。

**版本**：v3.5。

**English**

**Symptom**: The log shows `Sakura=--` and the status-line throughput still looks good, yet the browser cannot open many sites; the watchdog never switches.

**Root cause**: The speed test downloads a large CDN file, and **that route works**; a real site needs DNS + TLS + multiple sites, all of which fail. Judging by throughput and single-point latency alone leads to the conclusion "this line is great".

**Fix**: Since v3.5, a **real-connectivity health check** runs: every 30 s, three real sites (gstatic 204 / baidu / bing) are opened once each and the number of successes is counted; below 2/3 marks the line bad, and if the other side is good the side is switched immediately (higher priority than the throughput threshold and the switch-back ratio). The status line adds `连通 C=x/3 S=y/3`.

**Verification**: With `C=3/3 S=1/3` and `S=0/3` measured live, it switches away automatically.

**Version**: v3.5.

### B2. 低延迟无带宽：探测 30 ms、吞吐 15 KB/s / Low latency, no bandwidth: 30 ms probe, 15 KB/s throughput

**中文**

**现象**：状态行 `探测 Sakura=33ms | 吞吐 Sakura=15KB/s`，看着"很快"其实下载像拨号。

**根因**：节点 TCP 握手很快（30 ms 对台湾节点完全正常），但出口带宽被超售挤爆。**延迟只证明"通"，不证明"能用"**。

**处理**：v3.10 起明确判据优先级——**吞吐 ≥ `min_kbs` 是主判据**，探测只在"吞吐没测出来"时顶替，体检可以一票否决。所以 30 ms + 15 KB/s = 不可用。

**验证**：同一节点 `curl -x 12450 https://proof.ovh.net/files/1Mb.dat` 只有十几 KB/s。

**版本**：v3.10。

**English**

**Symptom**: The status line shows `探测 Sakura=33ms | 吞吐 Sakura=15KB/s`; it looks "fast" but downloads feel like dial-up.

**Root cause**: The node's TCP handshake is fast (30 ms is entirely normal for a Taiwan node), but the egress bandwidth is oversold and saturated. **Latency only proves "reachable", not "usable"**.

**Fix**: Since v3.10 the priority of criteria is explicit — **throughput ≥ `min_kbs` is the primary criterion**; probing only stands in when throughput has not been measured, and the health check can veto. So 30 ms + 15 KB/s = unusable.

**Verification**: On the same node, `curl -x 12450 https://proof.ovh.net/files/1Mb.dat` yields only a dozen KB/s.

**Version**: v3.10.

### B3. 选边被一次测速带跑，切走后再也回不来 / One throughput sample hijacks side selection, and it never switches back

**中文**

**现象**：启动一下子切到 Sakura（它当时 420 KB/s，Clash 102），之后按 80% 回切条件永远回不来（`102 ≥ 420×0.8` 不成立）。

**根因**：早期策略是"纯吞吐优先"，没有偏好侧、没有滞回、没有确认轮数。

**处理**：`prefer.side` + `stickiness`（1.25）+ `relay_margin`（1.5）→ 切走要跨过 **≈1.9 倍**；回切看 **80%**；两者都要**连续 2 轮**确认。

**验证**：日志 `首轮吞吐: Clash=154KB/s, Sakura=148KB/s -> 走 clash`。

**版本**：v3.10（选边语义定型）。

**English**

**Symptom**: At startup it switched to Sakura at once (420 KB/s then, Clash 102), and afterwards the 80% switch-back condition never holds (`102 ≥ 420×0.8` is false).

**Root cause**: The early policy was "pure throughput first", with no preferred side, no hysteresis and no confirmation rounds.

**Fix**: `prefer.side` + `stickiness` (1.25) + `relay_margin` (1.5) → switching away must cross **≈1.9×**; switching back looks at **80%**; both need **2 consecutive rounds** of confirmation.

**Verification**: Log `首轮吞吐: Clash=154KB/s, Sakura=148KB/s -> 走 clash`.

**Version**: v3.10 (side-selection semantics finalised).

### B4. 状态行的 `S=x/3` 永远是启动那一次的旧数字 / The S=x/3 in the status line stays at the startup value forever

**中文**

**现象**：改完配置后 S 一直 0/3，重启才变 3/3；看着像"这侧坏了"，其实早就好了。

**根因**：体检只测**当前侧**；空闲侧的数字停在启动时那一次，而启动时可能正好是坏状态。

**处理**：体检新鲜度按侧计时；空闲侧每 ~2 分钟也测一次（3 站点各读首包，约 3 KB）。

**验证**：改完持续 `S=3/3`，不再重启才刷新。

**版本**：v3.10。

**English**

**Symptom**: After a config change S stays 0/3 until a restart, when it becomes 3/3; it looks like "this side is broken" although it recovered long ago.

**Root cause**: The health check only measured the **active side**; the idle side's number was frozen at startup, which may have caught a bad moment.

**Fix**: Health freshness is tracked per side; the idle side is also checked about every 2 minutes (3 sites, first packet only, ~3 KB).

**Verification**: After the change S=3/3 holds continuously, with no restart needed to refresh.

**Version**: v3.10.

---

## C. SakuraCat 侧 / The SakuraCat side

### C1. 整侧全灭：先是误判成 DNS 投毒，真因是节点域名过期 / Whole side dead: first misdiagnosed as DNS poisoning, the real cause was expired node domains

**中文**

**现象**：每轮 `Sakura=--`、`连通 S=0/3`、吞吐 `--`；经 12450 的请求全部 `502`，TLS 直接 EOF。

**第一次误判（v3.9）**：以为缓存配置里的国内 UDP DNS 解析器把节点域名解析成毒 IP → 写 `Repair-SakuraDns` 剔除 `*udp*`，只留 DoH/DoT。部分节点确实恢复了，于是记成"修好了"。**但整侧仍然半坏**。

**真因（v3.10）**：快照里 101 个节点仍指向 `*.ioioioioioio.com`，机场已经换到 `*.catcat321.com` / `*.tube-cat.com`。老域名现在是**通配符泛解析**，返回随机 IP：

```
z1.ioioioioioio.com  DoH-Ali -> 114.37.217.49
                     UDP53   -> 114.37.217.49, 170.33.32.214, 140.205.1.13,
                                47.74.160.227, 47.88.82.208, …, 192.5.6.30
```

`192.5.6.30` 是 a.root-servers.net，`192.33.14.30` 是 c.root-servers.net。**连阿里 DoH 都这么答** → 不是投毒，是域名死了。TCP 能握手、TLS 立刻失败，正好解释了 `502`。

**怎么区分"投毒"和"域名过期"**（重要经验）：
- 投毒：用国内 **UDP** 解析 🡒 野 IP；换 DoH（`https://dns.alidns.com/resolve`）🡒 正常 IP；
- 域名过期/泛解析：**UDP 和 DoH 都给野 IP**，而且同一次查询给出一大把互不相干的 IP。

**处理**：新增 `sakura.sub_url`，每次启动用订阅里的 **地址/端口/密码/SNI** 覆盖快照（规则和分组仍用快照）；某侧连续 2 轮节点全灭 → 自动刷新并重启该侧。

**验证**：同一份骨架，改地址前 gstatic `502` 4.3 s / `S=0/3`；改后 `204` 0.061 s / `S=3/3`，出口 `103.172.183.85 / TW`。

**版本**：v3.9（初诊）→ v3.10（真因 + 修复）。

**English**

**Symptom**: Every round `Sakura=--`, `连通 S=0/3`, throughput `--`; every request through 12450 returns `502` and TLS ends in EOF.

**First misdiagnosis (v3.9)**: The domestic UDP DNS resolver in the cached config was assumed to resolve node domains to poisoned IPs → `Repair-SakuraDns` was written to remove `*udp*` and keep only DoH/DoT. Some nodes did recover, so it was recorded as "fixed". **But the whole side was still half-broken.**

**Real cause (v3.10)**: In the snapshot, 101 nodes still point to `*.ioioioioioio.com`, while the provider has moved to `*.catcat321.com` / `*.tube-cat.com`. The old domains are now **wildcard catch-alls** returning random IPs:

`192.5.6.30` is a.root-servers.net and `192.33.14.30` is c.root-servers.net. **Even Ali DoH answers this way** → it is not poisoning, the domain is dead. TCP handshakes succeed and TLS fails immediately, which exactly explains the `502`.

**How to tell "poisoning" from "expired domain"** (important lesson):
- Poisoning: a domestic **UDP** lookup 🡒 wild IPs; switching to DoH (`https://dns.alidns.com/resolve`) 🡒 normal IPs;
- Expired domain / wildcard: **both UDP and DoH return wild IPs**, and a single query returns a large set of unrelated IPs.

**Fix**: Added `sakura.sub_url`; every start overwrites the snapshot with the **address/port/password/SNI** from the subscription (rules and groups still come from the snapshot); if one side has all nodes dead for 2 consecutive rounds → refresh automatically and restart that side.

**Verification**: With the same skeleton, before the address change gstatic `502` 4.3 s / `S=0/3`; after it, `204` 0.061 s / `S=3/3`, exit `103.172.183.85 / TW`.

**Version**: v3.9 (first diagnosis) → v3.10 (real cause + fix).

### C2. 前端把运行模式存成 `global`，国内流量也去耗机场额度 / The front-end stored mode global, so domestic traffic also burned provider quota

**中文**

**现象**：Sakura 侧百度要 2.5 秒；体检 0/3；额度掉得快。

**根因**：SakuraCat 把 `flutter.clash_mode` 存成 `global`，sing-box 于是**全量走节点**（连国内站也绕一圈）。

**处理**：内核起来后 `PATCH /configs {"mode":"rule"}`，国内直连、只有外网走节点。

**验证**：`curl -s http://127.0.0.1:12440/configs` 里 `"mode":"Rule"`；百度变 60 ms。

**版本**：v3.10。

**English**

**Symptom**: On the Sakura side, Baidu takes 2.5 s; health 0/3; quota drains fast.

**Root cause**: SakuraCat stores `flutter.clash_mode` as `global`, so sing-box routes **everything through the node** (even domestic sites take the long way around).

**Fix**: After the core starts, `PATCH /configs {"mode":"rule"}` — domestic traffic goes direct, only foreign traffic uses the node.

**Verification**: `curl -s http://127.0.0.1:12440/configs` shows `"mode":"Rule"`; Baidu drops to 60 ms.

**Version**: v3.10.

### C3. 机场换域名这件事会反复发生 / Provider domain changes recur

**中文**

**结论**：机场不定期换节点域名，任何"快照式"配置都会在某天变成废纸。所以不要试图一次性修好：保留 `sub_url` 的刷新能力，比修一次快照更重要。

**衍生坑**：SakuraCat 自己的面板 token 会过期（`未登录或登陆已过期`），过期后 App 刷不出订阅、也生成不出新快照——但**订阅链接本身通常还有效**，看门狗现在只依赖订阅链接。

**English**

**Conclusion**: Providers change node domains from time to time; any "snapshot-style" config will become waste paper one day. So do not try to fix it once and for all: keeping the refresh capability of `sub_url` matters more than repairing a snapshot once.

**Derived pitfall**: SakuraCat's own panel token expires (`未登录或登陆已过期`); after that the app cannot refresh the subscription or generate a new snapshot — but **the subscription URL itself is usually still valid**, and the watchdog now relies only on the subscription URL.

---

## D. 出口 IP 与规则 / Exit IP and rules

### D1. 出口是境外，站点仍提示"你在国内站点"（z.ai `REGION_MISMATCH`） / Foreign exit IP, yet the site still reports "China site" (z.ai REGION_MISMATCH)

**中文**

**现象**：`chat.z.ai` 打开后弹"正在为你切换到中国站点"（5 秒倒计时）；换节点也没用。

**定位**（2026-11-28 实测）：

| 证据 / Evidence | 结果 / Result |
|---|---|
| `z.ai` | `307 → https://chat.z.ai/` |
| `chat.z.ai` 解析 / `chat.z.ai` resolution | `8.141.102.38 …` → **阿里云杭州（CN）** / `8.141.102.38 …` → **Alibaba Cloud Hangzhou (CN)** |
| 订阅规则命中 / Subscription rule match | `/connections`：`host=chat.z.ai rule=RuleSet/cn chains=DIRECT` |
| 后果 / Consequence | 浏览器**直连**国内机器 → 服务器看到真实国内 IP → 会话被拒 / the browser connects **directly** to a domestic machine → the server sees the real domestic IP → the session is rejected |
| 网页依据 / Page evidence | 前端 bundle 里 `A$=["REGION_MISMATCH",…]` / `A$=["REGION_MISMATCH",…]` in the front-end bundle |

**根因**：不是代理坏了，也不是浏览器没走代理，而是**这个域名被订阅的 `RULE-SET,cn,DIRECT` 判成直连**。

**处理**：`clash.prepend_rules`（插到订阅 `rules:` 最前面，优先级最高）：

```json
"prepend_rules": ["DOMAIN,chat.z.ai,奶云 MilkCloud", "DOMAIN,z.ai,奶云 MilkCloud"]
```

写入前会校验目标组是否存在；不存在就跳过并告警。

**验证**：`/connections` 里该域名应显示 `chains=🇯🇵 … < 奶云 MilkCloud`，而不是 `DIRECT`；之后**硬刷新**页面（站点会把上次判定存在 session/localStorage 里）。

**同类通用手法**：任何"出口境外但仍提示地区不符"的站点，先查 `/connections` 里该域名的 `rule`/`chains`，出现 `DIRECT` 就是被规则判成直连了。

**版本**：v3.3。

**English**

**Symptom**: Opening `chat.z.ai` pops up "正在为你切换到中国站点" (a 5-second countdown); switching nodes does not help.

**Diagnosis** (measured 2026-11-28):

**Root cause**: The proxy is not broken and the browser is not bypassing it; **this domain is classified as a direct connection by the subscription's `RULE-SET,cn,DIRECT`**.

**Fix**: `clash.prepend_rules` (prepended to the subscription's `rules:`, highest priority):

The target group is validated before writing; if it does not exist the rule is skipped and a warning is logged.

**Verification**: In `/connections` the domain should show `chains=🇯🇵 … < 奶云 MilkCloud` instead of `DIRECT`; then **hard-refresh** the page (the site stores the previous verdict in session/localStorage).

**Same general technique**: For any site that "has a foreign exit but still reports a region mismatch", first check `rule`/`chains` for that domain in `/connections`; `DIRECT` means the rules classified it as a direct connection.

**Version**: v3.3.

### D2. 节点出口在别的国家，或港澳台 IP 被国内库归为"中国" / Node exit in another country, or HK/Macau/Taiwan IPs classified as "China" by domestic databases

**中文**

**处理**：v3.1 起每 10 分钟（或节点变化时立刻）经两侧各查一次出口 IP 与国别，写进状态行；`avoid_domestic_exit` 可在当前侧可用时**拒绝**切到被判国内的出口。`domestic_nodes` 可额外按节点名拉黑。

**版本**：v3.1。

**English**

**Fix**: Since v3.1, every 10 minutes (or immediately when a node changes) the exit IP and country are queried through both sides and written to the status line; while the active side is usable, `avoid_domestic_exit` can **refuse** a switch to an exit classified as domestic. `domestic_nodes` can additionally blocklist nodes by name.

**Version**: v3.1.

---

## E. 凭据、账务与通用化 / Credentials, accounting and portability

### E1. 机场按 User-Agent 校验订阅 / Provider validates subscriptions by User-Agent

**中文**

**现象**：`查流量.cmd` 报「订阅地址不可用(HTTP 404)」，同样的链接浏览器能打开。

**根因**：机场只对 `clash-verge/*` 之类的 UA 返回订阅内容，其它 UA 一律 404（反爬/防白嫖）。

**处理**：请求统一带 `clash-verge/2.4.2`（订阅与流量查询都是）。

**版本**：v3.6。

**English**

**Symptom**: `查流量.cmd` reports "订阅地址不可用(HTTP 404)" while the same link opens in a browser.

**Root cause**: The provider returns subscription content only for a UA such as `clash-verge/*` and answers 404 for everything else (anti-scraping / anti-leeching).

**Fix**: All requests send `clash-verge/2.4.2` (both subscription and traffic query).

**Version**: v3.6.

### E2. 公开仓库里的本机信息 / Local machine details in a public repository

**中文**

**问题**：`config.json` 里曾直接写死 `C:\Users\<用户名>\AppData\…` 和订阅地址，仓库是 public 的。

**处理**：
- 路径改用 `%APPDATA%` 环境变量展开；
- 订阅地址 / 面板 token 只存 `state\quota_sources.json`（gitignored），工具输出只显示域名；
- 核查 14 个历史提交均无凭据泄露；
- README 增加脱敏硬规则与提交前自检。

**版本**：v3.6。

**English**

**Problem**: `config.json` used to hard-code `C:\Users\<用户名>\AppData\…` and the subscription URL, and the repository is public.

**Fix**:
- Paths now expand the `%APPDATA%` environment variable;
- Subscription URLs / panel tokens are stored only in `state\quota_sources.json` (gitignored), and tool output shows the host name only;
- All 14 historical commits were checked and none leaks credentials;
- README adds hard redaction rules and a pre-commit self-check.

**Version**: v3.6.

### E3. "只在一台机器上能跑" → "克隆即用" / From "runs on one machine only" to "clone and run"

**中文**

**问题**：早期所有路径、端口、订阅组名都写死在本机配置里，换台机器就得手改 6 个地方。

**处理**：
- `config.json`（入库，通用，路径留空）+ `config.local.json`（本机覆盖，gitignored）**深合并**，热加载同时监听两个文件；
- 自动探测：`%LOCALAPPDATA%\Programs\Clash Verge` → `%ProgramFiles%` → 卸载注册表 `InstallLocation`/`DisplayIcon`（去掉引号）→ 同目录 `verge-mihomo.exe`；Sakura 找 `%APPDATA%\SakuraCat\…\core.exe`；
- 找不到的一侧自动 `enabled=false`，`Start-Side`/`Ensure-Side` 直接返回，不会拖死另一侧；
- `watchdog.ps1 -Setup` 向导：打印探测结果、写 `config.local.json`、检查端口占用；
- 三端各自的 [QUICKSTART.md](QUICKSTART.md)。

**验证**：干净机器 `git clone` → `-Setup` → 双击启动即可；只有 Clash Verge 的机器自动单侧运行。

**版本**：v3.9（通用化层）。

**English**

**Problem**: Early versions hard-coded every path, port and subscription group name in machine-local config; moving to another machine meant editing 6 places by hand.

**Fix**:
- `config.json` (committed, generic, paths empty) + `config.local.json` (machine overrides, gitignored) are **deep-merged**, and hot reload watches both files;
- Auto-detection: `%LOCALAPPDATA%\Programs\Clash Verge` → `%ProgramFiles%` → uninstall registry `InstallLocation`/`DisplayIcon` (quotes stripped) → `verge-mihomo.exe` in the same directory; for Sakura it looks for `%APPDATA%\SakuraCat\…\core.exe`;
- A side that cannot be found is set to `enabled=false`, and `Start-Side`/`Ensure-Side` return immediately instead of dragging down the other side;
- `watchdog.ps1 -Setup` wizard: prints detection results, writes `config.local.json`, checks port usage;
- Each of the three ports has its own [QUICKSTART.md](QUICKSTART.md).

**Verification**: On a clean machine `git clone` → `-Setup` → double-click to start; a machine with only Clash Verge runs on one side automatically.

**Version**: v3.9 (portability layer).

### E4. 订阅快照过期（同类问题的通用结论） / Subscription snapshots expire (general conclusion for this class of problem)

**中文**

**结论**：凡是"应用生成一份配置、再用它连网"的设计（SakuraCat、某些客户端导出的订阅），都会遇到**快照过期**。处理办法只有两种：要么定期从源头刷新，要么别依赖快照。

**版本**：v3.10。

**English**

**Conclusion**: Any design where "an app generates a config and then uses it to connect" (SakuraCat, subscriptions exported by some clients) runs into **snapshot expiry**. Only two remedies exist: refresh from the source periodically, or do not depend on the snapshot.

**Version**: v3.10.

---

## F. 多端移植 / Multi-platform ports

### F1. Android / Termux（`android/`） / the Android / Termux port (`android/`)

**中文**

**做了什么**：把同一套测量/选边逻辑用 shell + `meta` 客户端 API 重写；`start.sh` 单实例、`stop.sh` TERM→3 s→KILL→清锁。

**踩的坑**：
1. 单实例锁用 `.lock` 目录 + `.pid` 验活：系统 SIGKILL 后残留的 `.lock` 会让下次启动起不来 → 改为启动时自动清理；
2. `run-as com.termux` 写文件被 SELinux 拒绝、也没有 Termux 的 PATH（自检会误报"缺少 curl"）→ 配置改在 PC 上生成，推送验证；
3. `group` 名拿不到自动探测 → 必须手填（已知限制）。

**验证**：Redmi K80 Ultra 真机：dry-run 判「保」、200 KB 探针 69 / 149 KB/s、真实切换 `日本 AnyTLS 04 → 新加坡 AnyTLS 01`（117 ms / 150 KB/s，1.39 倍）、第二个实例被拒、`stop.sh` 无残留。

**版本**：android v0.2（PR #2）。

**English**

**What was done**: The same measurement / side-selection logic was rewritten in shell with the `meta` client API; `start.sh` is single-instance and `stop.sh` does TERM→3 s→KILL→lock cleanup.

**Pitfalls hit**:
1. The single-instance lock used a `.lock` directory + `.pid` liveness check: a stale `.lock` left by a system SIGKILL prevented the next start → changed to automatic cleanup at startup;
2. `run-as com.termux` file writes were denied by SELinux, and the Termux PATH was missing (the self-check falsely reports "missing curl") → generate config on the PC and push it for verification;
3. The `group` name cannot be auto-detected → must be entered manually (known limitation).

**Verification**: On a Redmi K80 Ultra: dry-run decides "keep", 200 KB probes at 69 / 149 KB/s, a real switch `日本 AnyTLS 04 → 新加坡 AnyTLS 01` (117 ms / 150 KB/s, 1.39×), a second instance is rejected, `stop.sh` leaves nothing behind.

**Version**: android v0.2 (PR #2).

### F2. macOS（`mac/`） / the macOS port (`mac/`)

**中文**

**踩的坑**：
1. service 模式下 Clash 控制口**不监听 TCP 9097**，只走 **unix socket** → 客户端要支持 unix socket；
2. `networksetup -setwebbypassproxy` 传空列表**不可逆** → 只在该服务备份非空时写回；
3. 还原时要清掉残留 `Server 127.0.0.1`，否则浏览器还指着一个死端口；
4. PAC 也要纳入备份/接管/还原，否则会绕过 HTTP 代理设置；
5. SakuraCat 在 mac 上端口/API 与 Windows 不同（12450 / 39797），内核 helper 路径也要单独找。

**未验证**：SakuraCat 侧切节点（上游 502）、睡眠唤醒、多网卡。

**版本**：mac v0.1（PR #1）。

**English**

**Pitfalls hit**:
1. In service mode the Clash controller **does not listen on TCP 9097**, only on a **unix socket** → the client must support unix sockets;
2. `networksetup -setwebbypassproxy` with an empty list is **irreversible** → only write back when that service's backup is non-empty;
3. Restoring must clear a stale `Server 127.0.0.1`, otherwise the browser still points at a dead port;
4. PAC must also be covered by backup/takeover/restore, otherwise it bypasses the HTTP proxy settings;
5. On mac, SakuraCat's ports/API differ from Windows (12450 / 39797), and the core helper path must be located separately.

**Not verified**: node switching on the Sakura side (upstream 502), sleep/wake, multiple network interfaces.

**Version**: mac v0.1 (PR #1).

---

## G. 改代码时的坑（本项目专用） / Pitfalls when changing code (project-specific)

| 坑 / Pitfall | 现象 / Symptom | 规矩 / Rule |
|---|---|---|
| 编码 / Encoding | 改完 `.ps1` 中文变乱码、或启动直接解析失败 / after an edit, Chinese in the `.ps1` turns into mojibake, or startup parsing fails outright | `.ps1` 必须 **UTF-8 with BOM**；任何"先写后补"都要把 BOM **最后一次**写 / `.ps1` must be **UTF-8 with BOM**; any "write first, patch later" flow must write the BOM **last** |
| 换行 / Line endings | git 提示 CRLF 将被替换 / git warns that CRLF will be replaced | 统一 LF；写完检查 `git diff --numstat` 只差预期行数 / use LF only; after writing, check that `git diff --numstat` shows only the expected line counts |
| `.cmd` | 中文注释让 cmd 乱码/执行异常 / Chinese comments make cmd output mojibake or execute incorrectly | `.cmd` 纯 ASCII，中文放 `.ps1` / keep `.cmd` pure ASCII; put Chinese in `.ps1` |
| 语法 / Syntax | 改了却跑不起来 / edited but it does not run | 每次 `[scriptblock]::Create((Get-Content … -Raw -Encoding UTF8))` 过一遍 / run it through `[scriptblock]::Create((Get-Content … -Raw -Encoding UTF8))` every time |
| PowerShell | `git push` 显示红色 + `exit code 1` 以为失败 / `git push` prints in red with `exit code 1`, which looks like a failure | git 往 stderr 写进度就是这表现；看 `git status -sb` 是否还 `ahead` / that is just git writing progress to stderr; check whether `git status -sb` still says `ahead` |
| 推送 / Push | 直连 GitHub 超时 / a direct GitHub connection times out | 走中转：`git -c http.proxy=http://127.0.0.1:17890 -c https.proxy=… push` / go through the relay: `git -c http.proxy=http://127.0.0.1:17890 -c https.proxy=… push` |
| 深度合并 / Deep merge | 热加载后 `$Cfg.clash` 变成 `Object[]` / after a hot reload, `$Cfg.clash` becomes `Object[]` | 递归调用要用 `[void](Merge-CfgDeep …)` 吞掉返回值 / recursive calls must swallow the return value with `[void](Merge-CfgDeep …)` |

---

## H. 流量开销（一直在权衡的事） / Traffic cost (an ongoing trade-off)

**中文**

**结论**：探测/体检很便宜，**吞吐测速才是大头**。

| 项目 / Item | 频率 / Frequency | 每次 / Per run | 约每日 / Per day (approx.) |
|---|---|---|---|
| 延迟探测 / Latency probe | 10 s | 约 0.3 KB × 2 侧 / ~0.3 KB × 2 sides | ~5 MB |
| 真实连通性 / Real connectivity | 30 s | 3 站点 × 首包（约 1–2 KB） / 3 sites × first packet (~1–2 KB) | ~6 MB |
| 吞吐测速 / Throughput test | 300 s | 195 KB / 侧 / 195 KB per side | 56–112 MB |

优化过的点：探测不通的那一侧**跳过**测速（省 195 KB/次）；周期 120 s → 300 s；体检只读首包（省 3/4 字节）。
**没做**：把吞吐测速改成"只在需要决策时测"——那样选边会依赖过期数字，暂不采纳。

**English**

**Conclusion**: Probing and the health check are cheap; **throughput testing is the big cost**.

What was optimized: the side that fails probing **skips** the throughput test (saves 195 KB per run); the interval went from 120 s to 300 s; the health check reads only the first packet (saves 3/4 of the bytes).
**Not done**: changing throughput testing to "measure only when a decision is needed" — that would leave side selection depending on stale numbers, so it is not adopted for now.

---

---

## I. 工具链代理：git 根本不读系统代理 / Toolchain proxy: git never reads the system proxy

**中文**

**现象**：看门狗明明在跑、系统代理也指着 `127.0.0.1:17890`，浏览器和部分程序都很快，**git clone / push 还是慢**，甚至超时。尤其是 agent 在终端里跑 clone 的时候，人容易先怀疑中转。

**真因**（实测，不是猜的）：

1. **git 不读系统代理，也不读 `HTTPS_PROXY`**。它只认自己的 `http.proxy` / `http.<url>.proxy` 配置。没配就是直连 —— 而直连 GitHub 在同一时段只有中转的 **约 1/3** 速度（实测 772 KB/s vs 2.03–2.21 MB/s，同一个 10.6 MB 包）。
2. **中转本身不是瓶颈**。同一台中转：单连接大约是"直接连 Clash 7897"的 85–90%；3 路并行 1.11–1.25 MB/s（直接 7897 是 0.79–1.20）；小仓库 clone 固定开销两侧都约 1.6 s；`push --dry-run` 1.6 s 通过；上传 5 MB 到 Cloudflare 测速端点 —— **直连直接失败（42 s 超时），走中转 606 KB/s**。
3. **每个新连接都要重握手**。走中转时 `github.com` 的 TLS 握手约 0.5 s（节点是 Reality 时更久），clone 要开好几条连接，这笔钱按连接数乘。所以"换节点协议"和"clone 快不快"是同一件事的两个面。

**处理**（v3.11）：`tool_proxy` 段。启动时按 `git_hosts` 写 `git config --global http.https://<域名>/.proxy http://127.0.0.1:17890`，并写用户环境变量 `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY/NO_PROXY`；退出时把自己加的东西原样撤掉，所有权记在 `state\toolproxy.owned`，所以**不会留下"指向死端口"的 git 配置**（这正是加这个功能前的老毛病：配置是手写的、看门狗退出后没人撤）。

**v3.11 自己踩的坑**（v3.12 修）：那一版把 `HTTP_PROXY` 等三个变量写成了**全局**的，默认开着。结果：

1. **Electron / Node 程序被拖下水**。DeepSeek Harness 读这套变量，看门狗一停、中转口 17890 一没，它每个请求都 `Connection error` / `Messages transport failed`，表现为"必须开着看门狗才能用"。
2. **国内服务被甩到国外**。`api.deepseek.com` 不在 `NO_PROXY` 里，就算看门狗开着也被 MATCH 规则送去日本节点，`transport failed`。
3. **恢复网络反而把代理塞给你**。备份里 `ProxyEnable=1, ProxyServer` 为空 = 直连，但老逻辑遇到空服务器就去探 7897/12450，端口活着就"接管为系统代理" —— 于是"恢复网络"之后系统代理指着 Clash，而不是你原来的直连。
4. **停看门狗不清环境变量**。强制结束路径走不到 `finally`，`toolproxy.owned` 留着，git 和读环境变量的程序继续戳死端口，即"半代理"状态。

**v3.12 的处理**：

- `tool_proxy.env` 默认**关**。默认只做按域名生效的 git 配置 —— 它碰不到别的程序，这才是这件事的正确范围。
- 新增 `no_proxy` 配置项，开 `env` 时写进 `NO_PROXY`，默认含 `api.deepseek.com` / `.deepseek.com` / `chat.z.ai` / `z.ai` / 回环 / `.local`。
- `restore-network.ps1` 与 `stop-watchdog.ps1` 先按崩溃前备份**精确**还原（空服务器 = 直连），只有**没有备份**时才去探候选端口。
- 主循环每 300 s 复查一次工具链代理，被别的工具改掉能自愈；没变化不打日志。

**没覆盖**：SSH 遥控（`git@github.com:`，22 端口，中转只做 HTTP CONNECT / SOCKS5）；WinHTTP 栈（需管理员）；已经在运行的进程（环境变量只对新进程生效，关掉 `env` 后老进程仍保留旧值）。

**版本**：v3.11（引入）→ v3.12（修正）。

**English**

**Symptom**: the watchdog is running and the system proxy points at `127.0.0.1:17890`, the browser and most apps are fast — yet **git clone / push is still slow**, sometimes timing out. When an agent runs the clone in a terminal, the relay is the first thing blamed.

**Real causes** (measured, not guessed):

1. **Git ignores the system proxy and `HTTPS_PROXY`.** It only honours its own `http.proxy` / `http.<url>.proxy` config. Without it the traffic is direct — and direct GitHub ran at **about 1/3** of the relay's speed in the same window (772 KB/s vs 2.03–2.21 MB/s for the same 10.6 MB tarball).
2. **The relay is not the bottleneck.** Against the same relay: a single connection runs at 85–90 % of talking to Clash's port 7897 directly; 3 in parallel gave 1.11–1.25 MB/s (0.79–1.20 direct); the fixed cost of a small clone was ~1.6 s either way; `push --dry-run` completed in 1.6 s; uploading 5 MB to Cloudflare's speed endpoint **failed entirely when direct (42 s timeout) and ran at 606 KB/s through the relay**.
3. **Every new connection pays a fresh handshake.** Through the relay the `github.com` TLS handshake takes ~0.5 s (more on a Reality node), and a clone opens several connections — so the cost multiplies.

**Fix** (v3.11): the `tool_proxy` block. On start it writes `git config --global http.https://<host>/.proxy http://127.0.0.1:17890` for each entry in `git_hosts` and sets the user env vars `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY/NO_PROXY`; on exit it removes exactly what it added, tracked in `state\toolproxy.owned`, so it **never leaves a git config pointing at a dead port** (the old bug: the config was hand-written and nobody removed it after the watchdog exited).

**The pit v3.11 dug for itself** (fixed in v3.12): that release wrote `HTTP_PROXY` and friends as **global** user variables, on by default. Consequences:

1. **Electron / Node apps got dragged in.** DeepSeek Harness reads those variables; the moment the watchdog stopped and relay port 17890 disappeared, every request failed with `Connection error` / `Messages transport failed` — i.e. "you have to keep the watchdog running".
2. **Domestic services were pushed abroad.** `api.deepseek.com` was not in `NO_PROXY`, so even with the watchdog up the MATCH rule sent it to a Japanese node → `transport failed`.
3. **"Restore network" forced a proxy on you.** The backup said `ProxyEnable=1` with an empty `ProxyServer`, i.e. direct. The old code treated an empty server as "go find one": it probed 7897/12450 and, if the port was alive, took it over — so after "restore" the system proxy pointed at Clash instead of your original direct setting.
4. **Stopping the watchdog left the env vars behind.** The force-kill path never reaches `finally`, so `toolproxy.owned` survived and git plus every env-reading app kept hammering a dead port — the "half-proxied" state.

**What v3.12 does**:

- `tool_proxy.env` is **off by default**; the default is only the per-host git config, which cannot touch any other program — that is the correct scope for this.
- New `no_proxy` setting, written into `NO_PROXY` when `env` is on; defaults include `api.deepseek.com` / `.deepseek.com` / `chat.z.ai` / `z.ai` / loopback / `.local`.
- `restore-network.ps1` and `stop-watchdog.ps1` now restore **exactly** what the pre-crash backup said (an empty server means direct); candidate probing happens only when there is **no backup at all**.
- The main loop re-checks the toolchain proxy every 300 s so it heals if another tool changed it, and stays silent when nothing changed.

**Not covered**: SSH remotes (`git@github.com:`, port 22 — the relay only speaks HTTP CONNECT and SOCKS5); the WinHTTP stack (needs admin); already-running processes (env vars only reach new ones, and turning `env` off leaves old processes holding the stale value).

**Version**: v3.11 (introduced) → v3.12 (fixed).

---

## 时间线 / Timeline

| 版本 / Version | 这一版主要在解决什么 / What this version mainly solved |
|---|---|
| v1 | 单代理测速切换（每 10 秒各下 200 KB，约 3.2 GB/天） / speed-based switching on a single proxy (200 KB every 10 s, ≈3.2 GB/day) |
| v2 | 双内核、双层测量、节点轮换、系统代理守护 / dual cores, two-layer measurement, node rotation, system-proxy guard |
| v3 | 双语手册、core 模式、SOCKS5 中转、偏好侧、自适应阈值、探测式还原、崩溃自愈、日志轮转 / bilingual manual, core mode, SOCKS5 relay, preferred side, adaptive thresholds, probe-based restore, crash self-heal, log rotation |
| v3.1 | 出口 IP / 国别探测 / exit IP / country probing |
| v3.2 | 停止可靠性（6 步脚本、Job Object、幽灵端口、互斥体） / stop reliability (6-step script, Job Object, ghost port, mutex) |
| v3.3 | 自定义前置规则（z.ai 直连误判） / custom prepend rules (z.ai direct-match misjudgement) |
| v3.4 | 异常退出守护（强杀也能还原代理） / exit guard (restores the proxy after a force-kill) |
| v3.5 | 真实连通性体检（节点半死） / real-connectivity health check (half-dead node) |
| v3.6 | 流量查询与记账、脱敏 / traffic report and accounting, redaction |
| v3.7 | 静默强杀兜底（WMI 守护、`start-detached.ps1`） / silent-kill fallback (WMI guard, `start-detached.ps1`) |
| v3.8 | 守护进程无窗口 / windowless guard process |
| v3.9 | Sakura 整侧修复初诊（DNS 解析器）+ 通用化（`config.local.json` / `-Setup`） / first Sakura-side diagnosis (DNS resolver) + portability (`config.local.json` / `-Setup`) |
| v3.10 | Sakura 真因：节点域名过期（`sub_url` 刷新）、rule 模式、探测为门槛、体检按侧 / real Sakura cause: expired node domains (`sub_url` refresh), rule mode, probe as threshold, per-side health |
| v3.12 | 修正 v3.11 的连带伤害：`tool_proxy.env` 默认关（全局环境变量会拖垮 Electron/Node 程序）、新增 `no_proxy`、恢复网络按备份精确还原、停止时清工具链代理 / fixes v3.11's collateral damage: `tool_proxy.env` off by default (global env vars break Electron/Node apps), plus `no_proxy`, exact backup-based restore, and tool-proxy cleanup on stop |
| v3.11 | 工具链代理：git 不读系统代理（写 `http.<url>.proxy`）、CLI 环境变量，退出时全部撤掉 / toolchain proxy: git ignores the system proxy (write `http.<url>.proxy`) plus CLI env vars, all undone on exit |
| android v0.2 | Termux 单实例锁 + `stop.sh`（PR #2，真机验收） / Termux single-instance lock + `stop.sh` (PR #2, verified on a device) |
| mac v0.1 | macOS 移植（PR #1，真机验收） / macOS port (PR #1, verified on a device) |