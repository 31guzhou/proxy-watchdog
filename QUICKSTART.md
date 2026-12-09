# 克隆即用 / Quick start

**中文**

三条命令之内跑起来。所有“本机的东西”（客户端装在哪、端口多少、订阅组叫什么）都由脚本自己探测，探测不到的才需要手写一行配置。

**English**

Up and running within three commands. Everything machine-specific — where the clients are installed, which ports they use, what the subscription group is called — is detected by the scripts themselves; only what cannot be detected needs one hand-written line of config.

## 需要什么 / What is needed

**中文**

| | Windows | macOS | Android |
|---|---|---|---|
| 前置 / Prerequisite | PowerShell 5.1+（系统自带；装了 PowerShell 7 时启动器自动优先 `pwsh`——5.1 会把全角字符在控制台打印两遍）/ 5.1+ built in; launchers prefer `pwsh` when installed (5.1 draws full-width chars twice) | Python 3（系统自带） / built in | Termux |
| 客户端 / Client | Clash Verge / Clash Verge Rev | Clash Verge Rev | Clash Meta for Android 或 FlClash / Clash Meta for Android or FlClash |
| 一侧即可 / One side is enough | 是：只装一个客户端也能跑，另一侧自动禁用 / Yes: one client alone is enough, the other side is disabled automatically | 同左 / Same as above | — |

“一侧即可”是这一版的重点：以前两边都缺一不可，现在缺哪边就自动只用另一边，不会每轮刷错误日志。

**English**

"One side is enough" is the point of this release: both sides used to be mandatory; now a missing side simply means only the other side is used, with no error log every cycle.

## Windows

**中文**

```powershell
git clone https://github.com/31guzhou/proxy-watchdog.git
cd proxy-watchdog
powershell -ExecutionPolicy Bypass -File .\watchdog.ps1 -Setup
```

`-Setup` 会打印它找到的东西，并写出一份 **`config.local.json`**（这台机器专用的覆盖配置，已被 git 忽略）：

```
==== Proxy Watchdog 本机配置向导 / setup ====
  [OK] Clash Verge  内核: D:\app\Clash Verge\verge-mihomo.exe
                    前端: D:\app\Clash Verge\clash-verge.exe
  [OK] SakuraCat    内核: C:\Users\…\SakuraCat\SakuraCat\core.exe
       Clash Verge 当前订阅: 奶云 MilkCloud
       流量: 25.59 GB / 100.00 GB（已用 25.6%）
       到期: 2027-08-25（还剩 259 天）
  端口 HTTP 中转    17890  空闲
  端口 SOCKS 中转   17891  空闲
  已写入本机覆盖配置: …\config.local.json
```

那两行**订阅身份**值得看一眼再启动：Clash Verge 里同时留着多个订阅时，`current` 指的那个未必是你在用的。选错订阅 / 订阅快到期是最常见的"看起来全都正常但就是不通"。这里只打印订阅名、流量、到期，**不打印订阅链接**（链接里带 token）。

然后双击 `启动看门狗.cmd`。首次启动会在 `logs\` 里写日志。

探测顺序：`%LOCALAPPDATA%\Programs\Clash Verge` → `%ProgramFiles%` → 卸载注册表里的 `InstallLocation`/`DisplayIcon`。所以绿色版、装在 D 盘、装在别的盘，只要注册表里有卸载项就能找到。

**跑起来之后出问题**：看 [TROUBLESHOOTING.md](TROUBLESHOOTING.md)（症状 → 自查命令 → 处理），别先重启。

**SakuraCat 这一侧要填订阅链接**：把 App 里「复制订阅」拿到的链接写进 `config.local.json`：

```json
{ "sakura": { "sub_url": "https://…/sabusuku?token=…" } }
```

机场会不定期换节点域名。不填也能跑，但用的是 SakuraCat 上次生成的快照，域名一换整侧就全 502；填了以后每次启动都会用订阅里的新地址覆盖节点（规则/分组仍用快照）。

**手工覆盖**：`config.local.json` 里写什么就盖什么，结构跟 `config.json` 一样，只需要写想改的那几项。例如：

```json
{
  "clash": { "app_exe": "D:\\tools\\Clash Verge\\clash-verge.exe" },
  "relay_port": 17890
}
```

**English**

`-Setup` prints what it found and writes **`config.local.json`** — a machine-specific override file, already gitignored (output as in the block above). Those **subscription identity** lines are worth a glance before starting: when several subscriptions are kept in Clash Verge, the one `current` points at is not necessarily the one you pay for, and a wrong subscription or a nearly expired one is the most common "everything looks fine but nothing works" case. Only the name, traffic and expiry are printed — never the subscription URL, which carries the token.

Then double-click `启动看门狗.cmd`. The first start writes a log under `logs\`.

Probe order: `%LOCALAPPDATA%\Programs\Clash Verge` → `%ProgramFiles%` → the `InstallLocation` / `DisplayIcon` values in the uninstall registry. A portable copy, a copy on drive D: or on any other drive is still found as long as the uninstall entry exists.

**Trouble after it is running**: see [TROUBLESHOOTING.md](TROUBLESHOOTING.md) (symptom → self-check command → fix). A reboot is not the first thing to try.

**The SakuraCat side needs a subscription URL**: put the link from 「复制订阅」(copy subscription) in the app into `config.local.json` (JSON above).

Providers rotate node domains now and then. Running without the URL works, but it uses the snapshot SakuraCat produced last time, and one domain change makes the whole side return 502. With the URL, every start overwrites the node endpoints with the fresh ones from the subscription (rules and groups still come from the snapshot).

**Manual overrides**: whatever is written in `config.local.json` is layered on top; the structure is the same as `config.json` and only the entries to change need to be written. Example (JSON above).

## macOS

**中文**

```bash
git clone https://github.com/31guzhou/proxy-watchdog.git
cd proxy-watchdog/mac
chmod +x *.command
./启动看门狗.command
```

`mac/watchdog.py` 只依赖 `networksetup`，控制口优先找 Clash Verge 的 unix socket，找不到再退回 TCP。节点组名由控制口自己解析，不需要填。

**English**

Commands above: clone the repository, enter `mac`, make the launchers executable, then run `启动看门狗.command`.

`mac/watchdog.py` depends only on `networksetup`; the control endpoint prefers a Clash Verge unix socket and falls back to TCP. Node group names are resolved by the control endpoint, so nothing has to be entered.

## Android

**中文**

```bash
curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash
```

拉不动 GitHub 时换镜像：

```bash
curl -fsSL https://cdn.jsdelivr.net/gh/31guzhou/proxy-watchdog@main/android/install.sh | bash
```

完全没外网就按 [`android/README.md`](android/README.md) 的“离线安装”拷文件。

手机端唯一必须手填的是**订阅里那个节点组的名字**（`android/config.json` 的 `"group"`），因为各家机场叫法不同；客户端控制口地址默认 `127.0.0.1:9090`。

**English**

The one-liner above installs straight from GitHub.

When GitHub is unreachable, use the jsDelivr mirror instead (second command above).

With no external network at all, copy the files as described under 「离线安装」(offline install) in [`android/README.md`](android/README.md).

The only value that must be typed by hand on the phone is **the name of the node group inside the subscription** (`"group"` in `android/config.json`), because providers name it differently; the client control endpoint defaults to `127.0.0.1:9090`.

## 常见问题 / FAQ

| 症状 / Symptom | 处理 / Action |
|---|---|
| `-Setup` 报`[缺] Clash Verge` / reports `[缺] Clash Verge` (missing) | 客户端没装或没装标准位置；在 `config.local.json` 里手写 `clash.app_exe` / `clash.core_exe` / The client is missing or not in a standard location; write `clash.app_exe` and `clash.core_exe` by hand in `config.local.json` |
| 端口被占用 / Port already in use | `-Setup` 会标出来；在 `config.local.json` 里改 `relay_port` / `socks_port` / `-Setup` flags it; change `relay_port` / `socks_port` in `config.local.json` |
| 启动后日志刷“不可用” / The log spams 「不可用」(unavailable) after a start | 该侧没装；`-Setup` 已自动把 `enabled` 写成 false，重跑一次即可 / That side is not installed; `-Setup` already wrote `enabled` as false, so running it once more is enough |
| 完全没有任何节点可用 / No node works at all | 先确认客户端自己能连上（看它的界面），控制器只是翻选择器 / First confirm that the client itself can connect (check its UI); the controller only flips selectors |
| 只想临时试一下 / A quick trial only | `watchdog.ps1 -RunSeconds 30`，30 秒后自己退出并还原代理 / `watchdog.ps1 -RunSeconds 30` exits by itself after 30 s and restores the proxy |

## 文件分工 / File map

**中文**

| 文件 / File | 用途 / Purpose | 入库 / Committed |
|---|---|---|
| `config.json` | 通用默认值（阈值、探测地址、端口约定） / Shared defaults (thresholds, probe addresses, port conventions) | 是 / Yes |
| `config.local.json` | 本机覆盖：客户端路径、禁用某一侧、自定义端口/前置规则 / Machine overrides: client paths, disabling a side, custom ports / prepend rules | **否**（git 忽略） / **No** (gitignored) |
| `state/`、`logs/` | 运行期状态、缓存、日志（含节点凭据） / Runtime state, caches and logs (including node credentials) | **否** / **No** |

改完 `config.json` 不用重启：阈值、探测地址、间隔会热加载；端口和 `launch_mode` 需要重启。

**English**

Changing `config.json` needs no restart: thresholds, probe addresses and intervals are hot-reloaded; ports and `launch_mode` need a restart.