# 故障自查手册 / Troubleshooting

**中文**

遇到问题按这个顺序走：**跑没跑 → 代理指着谁 → 哪一侧不通 → 为什么不通**。
能自己定位的就不用重启，下面每条都给了「先查什么」和「怎么办」。

> 本手册对应 `watchdog.ps1` v3.10。配置、路径、版本号变了，以 `README.md` 为准。
> 想知道"为什么这样设计、这个坑当初怎么发现的" → 看 [PITFALLS.md](PITFALLS.md)（踩坑与适配记录）。

**English**

Work through the layers in this order: **is it running → what the proxy points at → which side is unreachable → why**.
Anything localized this way needs no restart; every item below states both "what to check first" and "what to do".

> This manual matches `watchdog.ps1` v3.10. When config, paths or version numbers change, `README.md` wins.
> For "why it is designed this way, and how the pitfall was first found" → see [PITFALLS.md](PITFALLS.md) (pitfalls and adaptation log).

---

## 0. 三条命令，先定位到层 / Three commands: locate the layer first

**中文**

在 `D:\all\1-vpn` 下开一个 PowerShell（不要在看门狗那个窗口里敲）：

```powershell
# 1) 在不在跑（互斥体最可靠，别只看进程名/端口）
$m = New-Object System.Threading.Mutex($false, 'Local\ProxyWatchdog_1_vpn')
try { $got = $m.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }
if ($got) { $m.ReleaseMutex(); '未运行' } else { '正在运行' }
$m.Dispose()

# 2) 系统代理指向哪（期望 1 | 127.0.0.1:17890 |）
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' |
    Select-Object ProxyEnable, ProxyServer, AutoConfigURL

# 3) 两侧各自能不能出去（走各自端口，绕过中转）
curl.exe -s -o NUL -x http://127.0.0.1:7897  --max-time 8 -w "Clash  %{http_code} %{time_total}s`n" http://www.gstatic.com/generate_204
curl.exe -s -o NUL -x http://127.0.0.1:12450 --max-time 8 -w "Sakura %{http_code} %{time_total}s`n" http://www.gstatic.com/generate_204
```

三个结果的含义：

| 结果 / Result | 说明 / Meaning |
|---|---|
| 1 说"未运行" / 1 reports "not running" | 看门狗没起来，或已经被强杀（看 `logs\guard_YYYYMMDD.log` 有没有还原记录的痕迹） / The watchdog never started, or was already force-killed (check `logs\guard_YYYYMMDD.log` for traces of a restore) |
| 2 的 `ProxyEnable=1` 但 1 说未运行 / item 2 shows `ProxyEnable=1` while item 1 says not running | **残留代理**，浏览器必报"检查代理服务器和防火墙" → 双击 `恢复网络.cmd` / **Leftover proxy** — the browser will report "check the proxy server and firewall" → double-click `恢复网络.cmd` |
| 3 某一侧 `000`/`502` / item 3 shows `000`/`502` on one side | 那一侧坏了，往下看第 3、7 节；两侧都 000 先看系统时间/DNS/网卡 / That side is broken; see sections 3 and 7 below. Both sides at 000 → check system time / DNS / NIC first |

**English**

Open a PowerShell under `D:\all\1-vpn` (not inside the watchdog's own window).

The three commands above check liveness, where the system proxy points, and whether each side can get out on its own port. The table above maps the three results to their meaning.

---

## 1. 状态行怎么读 / Reading the status line

**中文**

日志和窗口底部每秒刷新一行：

```
探测 Clash=486ms/Sakura=51ms | 吞吐 Clash=144/Sakura=16KB/s | 用 Clash Verge ★首选:7897 |
中转:17890/17891 | 节点 [奶云 MilkCloud] 🇯🇵 日本 Reality 04 | 连接 26 | 首选 奶云/Clash |
出口 135.136.140.5 JP | 连通 C=3/3 S=3/3 | 今日 C 44.8MB / S 501.8KB
```

| 字段 / Field | 含义 / Meaning | 什么算异常 / What counts as abnormal |
|---|---|---|
| `探测` / probe | 每 10 秒一个 204 请求的延迟 / latency of one 204 request every 10 s | `--` = 这一侧连不上（几千字节/天，很便宜） / `--` = that side is unreachable (a few KB per day, very cheap) |
| `吞吐` / throughput | 每 300 秒下一次 195KB / one 195 KB download every 300 s | `--` = 没测出来；`< 20KB/s` = 判不可用（会在 20 秒后按节流重测） / `--` = not measured; `< 20KB/s` = unusable (re-measured 20 s later, throttled) |
| `用 …` / in use … | 中转当前指向哪一侧 / which side the relay currently points at | 与"连通"里通的那侧不一致就要看日志的"中转切换"原因 / if it differs from the side that passes `连通`, read the `中转切换` reason in the log |
| `节点 [组] 节点名` / node [group] name | 该侧当前选中的叶子节点 / the leaf node currently selected on that side | 组名解析不到会显示 `(空)` / `?` / an unresolvable group shows up as `(空)` / `?` |
| `出口 IP CC` / exit IP + country | 该侧出口国别 / the exit country of that side | `CN` 会触发国别守护，拒绝切过去 / `CN` trips the country guard, which refuses to switch there |
| `连通 C=x/3 S=y/3` / connectivity | 3 个真实站点能打开几个（gstatic / baidu / bing） / how many of 3 real sites open (gstatic / baidu / bing) | **< 2/3 = 这一侧"网页打不开"**，优先于任何吞吐数字 / **< 2/3 = that side "cannot open web pages"**, which outranks any throughput number |
| `今日 C/S` / today's C/S | 本机经中转搬运的字节数 / bytes carried through the relay on this machine | 不是机场账号总额，别拿它对额度 / not the provider's account total; do not compare it against the quota |

判断优先级（代码里的顺序）：**吞吐 ≥ `min_kbs` 为主判据 → 真实连通性可以一票否决 → 探测只在"吞吐没测出来"时顶替**。

> **单侧运行**（`sakura.enabled: false`，本机只装了 Clash Verge）时，Sakura 那半边的字段不会输出，
> 状态行长这样：`探测 486ms | 吞吐 144KB/s | 用 Clash Verge ★首选:7897 | … | 连通 3/3`。
> 所以看到"没有 Sakura 字段"是**正常**的，不代表备用侧掉线。两侧都启用时格式不变。
> With **one side disabled** the Sakura fields are omitted (`探测 486ms | 吞吐 144KB/s | … | 连通 3/3`);
> a missing Sakura field is therefore normal, not a dead backup side.
所以「探测 30ms 但吞吐 15KB/s」= 这一侧**不可用**：延迟只证明握手快，15KB/s 说明节点出口被挤爆。

**English**

The log and the bottom of the window refresh one line per second (sample above).

The table above explains each field and what counts as abnormal.

Priority of the judgement (the order used in the code): **throughput ≥ `min_kbs` is the primary criterion → real connectivity can veto it → the latency probe only substitutes when throughput could not be measured**.
So "probe 30 ms but throughput 15 KB/s" means that side is **unusable**: latency only proves a fast handshake, 15 KB/s means the node's egress is saturated.

---

## 2. 症状速查表 / Symptom quick reference

**中文**

| 现象 / Symptom | 先查 / Check first | 处理 / Action |
|---|---|---|
| 浏览器「检查代理服务器和防火墙」/`ERR_PROXY_CONNECTION_FAILED` / browser reports "check the proxy server and firewall", or `ERR_PROXY_CONNECTION_FAILED` | 0 节第 2 条 / section 0, item 2 | 双击 `恢复网络.cmd`；等 3 秒仍不行再启动看门狗 / double-click `恢复网络.cmd`; if it still fails after 3 s, start the watchdog |
| 状态行 `S=--`，Sakura 从来不通 / status line `S=--`, Sakura never reachable | 0 节第 3 条 + `logs\` 里 `Sakura 节点地址已按订阅刷新` / section 0, item 3, plus `Sakura 节点地址已按订阅刷新` in `logs\` | 见第 3 节（最常见：机场换域名，快照过期） / see section 3 (most common: the provider changed domains, the snapshot is stale) |
| `S=--` 且日志 `Sakura 需要 SakuraCat 生成过一次内核配置骨架` / `S=--` and the log says `Sakura 需要 SakuraCat 生成过一次内核配置骨架` | `state\sakura_core_cfg.json` 是否存在 / whether `state\sakura_core_cfg.json` exists | 打开一次 SakuraCat 让它生成配置；或先按第 3 节填 `sub_url` / open SakuraCat once so it generates the config; or fill `sub_url` per section 3 first |
| 状态行 `S=0/3` 或 `S=1/3`，但 `探测 Sakura` 有数字 / status line `S=0/3` or `S=1/3`, yet `探测 Sakura` has a number | 这一侧吞吐/体检 / throughput and health of that side | 节点质量差，或模式被前端改回 global；见 3.4、3.5 / poor nodes, or the mode was set back to global by the front-end; see 3.4 and 3.5 |
| 两侧吞吐都好看，浏览器大量站点打不开 / both sides show good throughput, many sites fail to open | `连通 C=x/3` | 半死线路，看门狗会自己切；持续不改看第 4 节 / half-dead line; the watchdog switches by itself; if it persists see section 4 |
| `今日 C … / S …` 一直 0 / `今日 C … / S …` stays 0 | 只有经中转的字节才记账 / only bytes through the relay are counted | 正常，直连不算 / normal; direct connections are not counted |
| 启动就退出，日志「中转口 17890 已被占用」 / exits right after start, log says 「中转口 17890 已被占用」 | 日志里"检查是否上次残留"那段 / the "检查是否上次残留" block in the log | 残留会自动清；仍失败见第 6 节 / leftovers are cleared automatically; if it still fails see section 6 |
| 启动就退出，日志「两个代理首轮测速均不达标」 / exits right after start, log says 「两个代理首轮测速均不达标」 | 方括号里的失败类型；生成配置有没有被吞；有没有别的 VPN 抢 DNS / the bracketed failure type, whether the generated config lost its nodes, whether another VPN hijacked DNS | 见 3.7 的排查顺序 / follow the order in 3.7 |
| 双击 `停止看门狗.cmd` 一闪而过 / double-clicking `停止看门狗.cmd` flashes and closes | 旧版行为 / old-version behaviour | v3.2 起会打印 6 步并停住；看退出码 0=干净 / since v3.2 it prints 6 steps and pauses; exit code 0 = clean |
| 关窗/强杀后还有 `verge-mihomo` / `core.exe` / `verge-mihomo` / `core.exe` still around after closing or a hard kill | 旧版孤儿进程 / old-version orphan processes | v3.2 起在 Job Object 里会跟着死；残留用 `停止看门狗.cmd` / since v3.2 both live in a Job Object and die with the watchdog; clean leftovers with `停止看门狗.cmd` |
| 日志「检测到另一个看门狗实例正在运行」 / log says 「检测到另一个看门狗实例正在运行」 | 单实例互斥体 / single-instance mutex | 正常；要重启先停 / normal; stop it before restarting |
| 系统代理老被改回去 / the system proxy keeps being rewritten | 别的客户端（Clash Verge GUI、VPN）在抢 / another client (Clash Verge GUI, VPN) competes for it | 关掉那个软件的"系统代理"开关 / turn off that program's "system proxy" switch |
| 运行中打开 Clash Verge 界面后端口乱了 / ports get confused after opening the Clash Verge GUI while running | 前端又起了一个内核 / the front-end started a second core | 停看门狗 → 关界面 → 再启动 / stop the watchdog → close the GUI → start again |
| 日志乱码 / garbled log text | 读文件没指定编码 / the file was read without specifying an encoding | `Get-Content xxx.log -Encoding UTF8` |
| `查流量.cmd` 报 404 / token 过期 / `查流量.cmd` returns 404 or the token expired | 机场 UA 校验、订阅 token 轮换、面板登录过期 / provider user-agent checks, subscription token rotation, expired panel login | 删 `state\quota_sources.json` 后 `traffic.ps1 -Refresh`；Sakura 面板要重新登录 / delete `state\quota_sources.json` then run `traffic.ps1 -Refresh`; the Sakura panel needs a fresh login |
| 窗口里中文每个字显示两遍（`系系统统`）、全角标点也双份 / every CJK character appears twice (`系系统统`), full-width punctuation too | 这次是 `powershell.exe`（5.1）在跑 / whether `powershell.exe` (5.1) is the one running | 装 PowerShell 7 后启动器会自动改用 `pwsh`，重开窗口即可；文件、日志、功能都不受影响，纯显示问题（见 PITFALLS I1）/ install PowerShell 7 and the launchers switch to `pwsh` on their own — reopen the window; files, logs and behaviour are unaffected, this is display only (see PITFALLS I1) |

**English**

Symptom, first check, action — see the table above.

---

## 3. Sakura 侧整侧不通（最常见，v3.9 已修） / Sakura side entirely unreachable (most common; fixed in v3.9)

**中文**

### 3.1 现象 / Symptoms

- 状态行 `Sakura=--`、`连通 S=0/3`；
- 经 12450 的请求 `502`/`000`，但内核进程活着、端口也在听；
- 日志里可能出现 `SakuraCat 节点全部不可用`、`中转上游失败`。

### 3.2 为什么 / Why

SakuraCat 生成的明文配置是**快照**，节点域名是快照那一刻的。机场会不定期换域名（一次实测：快照里 101 个节点全指 `*.ioioioioioio.com`，机场已经换到 `*.catcat321.com` / `*.tube-cat.com`）。

老域名不一定直接 `NXDOMAIN`，更常见的是**通配符泛解析**，返回一批随机 IP——连 `192.5.6.30`（a.root-servers.net）、`192.33.14.30`（c.root-servers.net）都出现过。于是每个节点都连到一个野地址：TCP 能握手、TLS 立刻失败 → 整侧 502/EOF。

这**不是**国内 DNS 投毒：用阿里 DoH 查同一个域名，返回的还是那批野 IP。

### 3.3 自查 / Self-check

```powershell
# 快照里现在用的节点域名
$j = Get-Content 'state\sakura_core_cfg.json' -Raw -Encoding UTF8 | ConvertFrom-Json
$hosts = ($j.outbounds | Where-Object { $_.type -eq 'trojan' } | Select-Object -First 3).server
$hosts

# 这些域名解析成什么（野 IP 就是中招了）
$hosts | ForEach-Object { "$_ -> " + ((Resolve-DnsName $_ -Type A -DnsOnly -ErrorAction SilentlyContinue).IPAddress -join ', ') }

# 日志里最后一次刷新是什么时候、成没成
Select-String -Path 'logs\watchdog_*.log' -Pattern 'Sakura 节点地址已按订阅刷新|Sakura 订阅刷新失败' |
    Select-Object -Last 3 | ForEach-Object { $_.Line }
```

判据：解析结果里出现**内网/根服务器/明显不相干的云厂商 IP**，或者跟订阅里的域名完全不是一批 → 快照过期。

### 3.4 处理 / Fix

1. 在 SakuraCat 里「复制订阅链接」；
2. 写进 `config.local.json`（这个文件不入库）：

```json
{ "sakura": { "sub_url": "https://…/sabusuku?token=…" } }
```

3. 重启看门狗。日志应出现：

```
[EVT] Sakura 节点地址已按订阅刷新 (101 个变更; 快照里没有的 0 个新节点未加)
```

4. 验证：状态行 `Sakura=NNms`、`连通 S=3/3`。

> 只刷**地址/端口/密码/SNI**，规则和分组仍用快照。所以第一次仍然需要 SakuraCat 生成过一份配置骨架。
> 机场再换域名时，重启就自愈；某侧节点全灭（连续 2 次）也会自动刷新并重启那一侧。

### 3.5 前端把模式改成了 global / The front-end set the mode to global

SakuraCat 会把运行模式存成 `global`（全量走节点）：国内流量也去耗机场额度，百度要 2 秒多。看门狗每次拉起内核后会把它改回 `rule`（国内直连，只有外网走节点）。

自查：`curl.exe -s http://127.0.0.1:12440/configs`，`"mode"` 应为 `Rule`。
若日志有 `Sakura 运行模式设置失败`：控制口 12440 没开或被占用，看第 7 节。

### 3.6 通，但慢（15KB/s 这种） / Works, but slow (the 15 KB/s case)

探测 30~70ms、体检 3/3、吞吐只有十几 KB/s —— **节点延迟低但出口带宽被挤爆**，常见于超售。看门狗按 `min_kbs=20` 判它不可用，不会拿它当主力；Clash 挂了它仍然能顶（网页能开，只是慢）。

想让它更"能用"：调低 `config.json` 的 `speed.min_kbs`（例如 10）。但这等于接受 10KB/s 当主力，谨慎。

**English**

**3.1 Symptoms**

- the status line shows `Sakura=--` and `连通 S=0/3`;
- requests through 12450 return `502`/`000`, while the core process is alive and the port is listening;
- the log may contain `SakuraCat 节点全部不可用` or `中转上游失败`.

**3.2 Why**

The plaintext config generated by SakuraCat is a **snapshot**: node domains are frozen at the moment it was taken. The provider changes domains without notice (one measured case: all 101 nodes in the snapshot pointed at `*.ioioioioioio.com` while the provider had already moved to `*.catcat321.com` / `*.tube-cat.com`).

The old domain does not always return `NXDOMAIN`; the more common form is a **wildcard catch-all** answering with a batch of random IPs — even `192.5.6.30` (a.root-servers.net) and `192.33.14.30` (c.root-servers.net) have appeared. Every node then connects to a wild address: the TCP handshake succeeds, TLS fails at once → the whole side returns 502/EOF.

This is **not** domestic DNS poisoning: the same domain queried through Ali DoH still returns those wild IPs.

**3.3 Self-check**

The three commands above: the node domains currently in the snapshot, what they resolve to, and the last subscription-refresh attempts in the log.

Criterion: the resolution result contains **private-network / root-server / clearly unrelated cloud-vendor IPs**, or a set of domains that is not the subscription's at all → the snapshot is stale.

**3.4 Fix**

1. In SakuraCat, use "copy subscription link";
2. write it into `config.local.json` (this file is not committed):

(the JSON is shown above)

3. restart the watchdog. The log should show:

(the log line is shown above)

4. verify: the status line shows `Sakura=NNms` and `连通 S=3/3`.

> Only **address / port / password / SNI** are refreshed; rules and groups still come from the snapshot. That is why a config skeleton produced once by SakuraCat is still required the first time.
> When the provider changes domains again, a restart self-heals; a side whose nodes all die (2 times in a row) is refreshed and restarted automatically as well.

**3.5 The front-end set the mode to global**

SakuraCat stores the running mode as `global` (all traffic through the nodes): domestic traffic then burns provider quota and baidu takes over 2 seconds. Every time the watchdog brings the core up it sets the mode back to `rule` (domestic direct, only foreign traffic through the nodes).

Self-check: `curl.exe -s http://127.0.0.1:12440/configs`; `"mode"` should be `Rule`.
If the log shows `Sakura 运行模式设置失败`: controller port 12440 is closed or taken — see section 7.

**3.6 Works, but slow (the 15 KB/s case)**

Probe 30–70 ms, health 3/3, throughput only a dozen KB/s — **low node latency with saturated egress**, common on oversold plans. The watchdog judges the side unusable at `min_kbs=20` and never makes it the primary one; it still covers for a dead Clash (pages open, only slowly).

To make it more "usable": lower `speed.min_kbs` in `config.json` (for example 10). That accepts 10 KB/s as the primary side — use with care.

### 3.7 启动就退出：首轮测速不达标 / Exits right after start: the first throughput sample fails

**中文**

日志结尾长这样，看门狗保护性退出、**不接管系统代理**（这是对的，但它曾经不告诉你为什么）：

```
[ERROR] 致命错误: 两个代理首轮测速均不达标(Clash=--KB/s [FAIL|TimeoutException], Sakura=--KB/s [FAIL|WebException])，退出且不接管系统代理
```

方括号里自 2026-12-09 起就是 `WdNet::Speed` 的原始失败类型，先按它分流：

| 方括号内容 | 含义 | 下一步 |
|---|---|---|
| `FAIL|HTTP403` / `HTTP404` | 测速源有响应但拒绝/没有该文件 | 换 `speed.urls` 里的地址 |
| `FAIL|TimeoutException` / `FAIL|WebException` | 连不上、握手失败 | 往下走第 2、4 步（节点或 DNS） |
| `只下到 1234B 就断了(门槛 8KB)`（原 `FAIL|TOOFEW`） | 连上了但几乎没流量 | 节点半死或出口被限速 |
| `HTTP200, 195000B/8200ms = 23.2KB/s` | 测出来了、但低于 `min_kbs` | 线路本身慢，不是故障 |

确定不是"纯粹慢"之后，按这个顺序查（**先怀疑配置生成，最后才怀疑网络**）：

1. **看生成的内核配置有没有被吞**：
   ```
   Get-Content 'D:\all\1-vpn\state\clash_core.yaml' | Measure-Object -Line
   Select-String 'D:\all\1-vpn\state\clash_core.yaml' -Pattern '^proxies:|^proxy-groups:|^rules:'
   ```
   源订阅几百行而生成结果只有几十行、缺 `proxies:` → 配置生成出了问题（v3.10 之前 `tun:` 段正则开启 dotall 就会这样，现已修）。内核"看起来在跑、端口都在听"最容易骗人。
    自 2026-12-09 起生成后会**自检节点来源**：一个都没有就直接报
    `生成的内核配置没有任何节点来源(来源 x.yaml: N 行 -> 处理后 M 行)，已中止`，不会再让内核空跑到"测速不达标"。
2. **看内核日志里流量到底走没走代理**：`logs\core_clash.out.log` 里搜 `match` 与 `using`；全是 `dial DIRECT` 就是没匹配到规则。
3. **区分"节点连不上"和"节点慢"**：同一份日志里搜 `connect error` / `i/o timeout`。成片出现就是节点服务器地址失效（订阅过期、机场换域名），去 Clash Verge 里更新订阅。
4. **本机有没有别的 VPN 在抢 DNS**（实测 2026-12-09 踩到）：
   ```
   Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object ServerAddresses
   Resolve-DnsName github.com -Type A -DnsOnly
   ```
   如果域名一律解析成 `198.18.0.x` 这类地址，说明有个 fake-ip 型客户端接管了系统 DNS（例如第三方 VPN 建的虚拟网卡）。内核去解析自己的 DoH 服务器域名时拿到假地址，于是 `dns resolve failed` → 全部 dial 失败 → 首轮测速必然 0。**这时候看门狗怎么重启都没用**，要么关掉那个客户端，要么别让它们同时运行。
5. **别用本机 `curl` 判断**：本机可能正挂着别的代理或沙箱代理，`curl` 拿到的出口 IP 会骗人。要用内核自己的接口：
   ```
   GET http://127.0.0.1:9097/proxies/<组名>/delay?url=https://www.gstatic.com/generate_204&timeout=8000
   ```

只有以上都正常，才去调 `speed.timeout_ms`（冷启动时内核还在下 `rule-providers`，7 秒确实偏紧）。

**English**

Since 2026-12-09 the error line carries the raw `WdNet::Speed` failure type in brackets. Read that first: `FAIL|HTTP403`, `FAIL|TimeoutException` / `WebException`, `只下到 NB 就断了` (formerly `FAIL|TOOFEW`), or a real `HTTP200, NByT/ms = K KB/s` that is simply below `min_kbs`.

Then check, in this order — **suspect the generated config before the network**: (1) whether `state\clash_core.yaml` still has `proxies:` / `proxy-groups:` / `rules:` and roughly the source line count; (2) whether `logs\core_clash.out.log` shows `dial DIRECT` instead of matching a proxy group; (3) whether that log is full of `connect error` / `i/o timeout` (expired node addresses — refresh the subscription); (4) whether **another VPN client has hijacked DNS** so every name resolves to `198.18.0.x`, which makes the core's own DoH lookups fail and the first sample certainly 0; (5) never trust a local `curl` for the exit IP — ask the core's API instead. Only after all that, consider `speed.timeout_ms`.

---

## 4. 选边看着不对 / 迟迟不切 / Side choice looks wrong, or never switches

**中文**

看日志里有没有这三类行，它们会写明原因：

```
中转切换: clash -> sakura (当前侧真实连通性差(0/3 站点可用); …)
中转切换: sakura -> clash (另一侧明显更快(需超过1.9倍); …)
Sakura 当前节点「…」已是测速最优，继续观察
```

规则回顾（README 第 6 节有完整版）：

- 换侧要**连续 2 轮**确认、跨过 `relay_margin × stickiness ≈ 1.9` 倍门槛；
- 换节点要**连续 3 轮**不达标，且用近 10 次吞吐中位数的 30% 做自适应基线（地板 20KB/s）；
- 真实连通性 < 2/3 可以**一票否决**，这是"浏览器都打不开了"的兜底。

觉得太迟钝：调小 `switch.relay_confirm_cycles` / `switch.node_fail_cycles`；
觉得太敏感：调大 `prefer.stickiness`。

**English**

Check the log for these three kinds of line; each of them states its reason (sample above):

- switching sides needs **2 consecutive rounds** and must clear the `relay_margin × stickiness ≈ 1.9` multiple;
- switching nodes needs **3 consecutive rounds** below target, against an adaptive baseline of 30% of the median of the last 10 throughput runs (floor 20 KB/s);
- real connectivity < 2/3 can **veto** a switch — the fallback for "the browser cannot open anything at all".

Too sluggish → lower `switch.relay_confirm_cycles` / `switch.node_fail_cycles`;
too twitchy → raise `prefer.stickiness`.

---

## 5. 系统代理 / 网络 / System proxy and network

**中文**

| 问题 / Problem | 处理 / Action |
|---|---|
| 浏览器 ERR_PROXY_CONNECTION_FAILED / browser shows ERR_PROXY_CONNECTION_FAILED | 双击 `恢复网络.cmd`（只碰系统代理，不启动看门狗） / double-click `恢复网络.cmd` (touches only the system proxy, never starts the watchdog) |
| 重启电脑后"没网" / "no network" after a reboot | 同上；或直接启动看门狗（启动第一步就自愈） / same as above; or just start the watchdog (its first step self-heals) |
| 手动改了系统代理想还原 / the system proxy was changed by hand and needs restoring | `恢复网络.cmd` |
| 想看当前注册表 / to read the current registry values | 0 节第 2 条 / section 0, item 2 |

看门狗退出时会还原成**启动前备份**的那一份（`state\sysproxy.backup`），不是硬编码"关闭代理"。

**English**

Problems and actions — table above.

On exit the watchdog restores the copy it **backed up before start** (`state\sysproxy.backup`), not a hard-coded "disable the proxy".

---

## 6. 端口被占用 / Port already in use

**中文**

启动日志会打印：

```
中转口 17890 已被占用，检查是否上次残留…
```

- 是残留（上次异常退出）→ 脚本自动清掉，继续启动；
- 真被别的程序占 → 在 `config.local.json` 换端口：

```json
{ "relay_port": 17891, "socks_port": 17892 }
```

端口类配置需要**重启**才生效（其余阈值热加载）。

**English**

The startup log prints the line above.

- leftover from the previous abnormal exit → the script clears it and keeps starting;
- genuinely held by another program → change the ports in `config.local.json` (JSON above).

Port settings only take effect after a **restart** (the other thresholds hot-reload).

---

## 7. 内核起不来 / Core fails to start

**中文**

| 侧 / Side | 先看 / Read first | 处理 / Action |
|---|---|---|
| Clash | `logs\core_clash.err.log`；日志「Clash 内核启动失败，重新生成配置后重试」 / log line "Clash core failed to start; retry after regenerating the config" | 确认 Clash Verge 里有**可用订阅**且已选中；再不行删 `state\clash_core.yaml` 重启 / confirm Clash Verge has a **usable subscription** selected; if that fails, delete `state\clash_core.yaml` and restart |
| Sakura | `logs\core_sakura.err.log` | 有 `FATAL…bind` = 端口被占；`Sakura 需要 SakuraCat 生成过一次内核配置骨架` = 缺 `state\sakura_core_cfg.json`，见 3.4 / `FATAL…bind` = the port is taken; `Sakura 需要 SakuraCat 生成过一次内核配置骨架` = `state\sakura_core_cfg.json` is missing, see 3.4 |

控制口自检：

```powershell
curl.exe -s http://127.0.0.1:9097/version   # Clash
curl.exe -s http://127.0.0.1:12440/version  # Sakura（sing-box）
```

`401` = Clash 密钥对不上（上次被强杀留下的实例）→ 看门狗会自己重启该侧；反复出现就 `停止看门狗.cmd` 再启动。

**English**

Per side, the log to read first and the fix — table above.

Controller self-check (commands above).

`401` = the Clash secret does not match (an instance left behind by a hard kill) → the watchdog restarts that side on its own; if it recurs, run `停止看门狗.cmd` and start again.

---

## 8. 节点组 / 节点名 / Node groups and node names

**中文**

- 组解析不到时日志有 `主节点组重新解析: (空) -> 组名`，组名变了会自动跟；
- 想固定：`config.local.json` 里给该侧加 `"group": "组名"`（Android 端目前必须手填）；
- 节点切换走控制 API，被切走的节点进 5 分钟黑名单。

**English**

- when a group cannot be resolved, the log shows `主节点组重新解析: (空) -> 组名`; a renamed group is followed automatically;
- to pin it: add `"group": "组名"` for that side in `config.local.json` (the Android side still has to be filled in by hand);
- node switching goes through the control API; a node that gets switched away enters a 5-minute blacklist.

---

## 9. 日志与取证 / Logs and forensics

**中文**

```
logs\watchdog_YYYYMMDD.log   主日志（状态行 + 事件）
logs\guard_YYYYMMDD.log      异常退出守护
logs\stop_YYYYMMDD.log       停止过程
logs\core_clash.err.log      Clash 内核 stderr
logs\core_sakura.err.log     Sakura 内核 stderr
```

```powershell
# 最近 50 行
Get-Content (Get-ChildItem logs\watchdog_*.log | Sort-Object LastWriteTime | Select-Object -Last 1).FullName -Encoding UTF8 -Tail 50

# 只看事件（切换/刷新/报错）
Select-String -Path 'logs\watchdog_*.log' -Pattern '\[(EVT|WARN|ERROR)' | Select-Object -Last 20 | ForEach-Object { $_.Line }
```

日志 10 分钟自动轮换，单文件不至于太大。

**English**

The files above, in order: main log (status line + events), abnormal-exit guard, stop trace, Clash core stderr, Sakura core stderr. The two snippets above tail the last 50 lines and filter events only.

Logs rotate every 10 minutes, so no single file grows too large.

---

## 10. 流量开销 / Traffic cost

**中文**

固定开销（不浏览时）：

| 项目 / Item | 频率 / Frequency | 每次 / Per run | 约每日 / Per day |
|---|---|---|---|
| 延迟探测 / latency probe | 10 秒 / every 10 s | 约 0.3KB × 2 侧 / ~0.3 KB × 2 sides | ~5MB |
| 真实连通性 / real connectivity | 30 秒 / every 30 s | 3 站点 × 首包（约 1–2KB） / 3 sites × first packet (~1–2 KB) | ~6MB |
| 吞吐测速 / throughput test | 300 秒 / every 300 s | 195KB/侧（探测不通的那侧会跳过） / 195 KB per side (a side that fails the probe is skipped) | 56–112MB |

嫌多：`speed.throughput_every_seconds` 调到 600 就减半；或把探测/吞吐的 URL 换成更小的 204 端点。
查账号额度用 `查流量.cmd`（面板 + 本机记账两套数字，别混）。

**English**

Fixed overhead while not browsing — table above.

To cut it down: raise `speed.throughput_every_seconds` to 600 to halve it, or point the probe/throughput URLs at a smaller 204 endpoint.
Account quota comes from `查流量.cmd` (panel figures and local accounting are two different sets; do not mix them).

---

## 11. 提交 / 推送失败 / Commit and push failures

**中文**

```
fatal: unable to access … Failed to connect … 127.0.0.1:7890
```

看门狗跑着就走中转：

```powershell
git -c http.proxy=http://127.0.0.1:17890 -c https.proxy=http://127.0.0.1:17890 push
```

PowerShell 里 git 往 stderr 写进度会显示成红色 + `exit code 1`，**不一定失败**，看 `git status -sb` 是否还写着 `ahead`。

**English**

While the watchdog is running, git goes through the relay (command above).

In PowerShell, git writing progress to stderr shows up red with `exit code 1` and **does not necessarily mean failure**; check whether `git status -sb` still says `ahead`.

---

## 12. 换机器 / 重装 / New machine or reinstall

**中文**

1. 删掉 `config.local.json`，运行 `watchdog.ps1 -Setup` 重新探测客户端；
2. SakuraCat 若换了订阅，**重新填一次 `sakura.sub_url`**；
3. `git status -sb` 确认没有把 `config.local.json`、`state\`、`logs\` 提交上去。

**English**

1. Delete `config.local.json` and run `watchdog.ps1 -Setup` to re-detect the clients;
2. if SakuraCat has a new subscription, **fill in `sakura.sub_url` again**;
3. run `git status -sb` and confirm `config.local.json`, `state\` and `logs\` are not committed.

---

## 13. 不要做的事 / Do not do these

**中文**

- 不要手动改 `state\` 里的文件（内核配置每次启动会重写）；
- 不要把 `config.local.json` 提交（含本机路径和订阅 token）；
- 不要同时开 Clash Verge / SakuraCat 的界面（会各起一个内核抢端口）；
- 不要把看门狗注册成服务或开机自启（设计上就是前台进程，关窗即退）。

**English**

- do not edit files under `state\` by hand (core configs are rewritten on every start);
- do not commit `config.local.json` (it holds local paths and subscription tokens);
- do not open the Clash Verge / SakuraCat GUIs at the same time (each spawns a core and fights over ports);
- do not register the watchdog as a service or an auto-start entry (it is a foreground process by design; closing the window ends it).