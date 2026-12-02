# 克隆即用 / Quick start

三条命令之内跑起来。所有“本机的东西”（客户端装在哪、端口多少、订阅组叫什么）都由脚本自己探测，探测不到的才需要手写一行配置。

## 需要什么

| | Windows | macOS | Android |
|---|---|---|---|
| 前置 | PowerShell 5.1+（系统自带） | Python 3（系统自带） | Termux |
| 客户端 | Clash Verge / Clash Verge Rev | Clash Verge Rev | Clash Meta for Android 或 FlClash |
| 一侧即可 | 是：只装一个客户端也能跑，另一侧自动禁用 | 同左 | — |

“一侧即可”是这一版的重点：以前两边都缺一不可，现在缺哪边就自动只用另一边，不会每轮刷错误日志。

## Windows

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
  端口 HTTP 中转    17890  空闲
  端口 SOCKS 中转   17891  空闲
  已写入本机覆盖配置: …\config.local.json
```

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

## macOS

```bash
git clone https://github.com/31guzhou/proxy-watchdog.git
cd proxy-watchdog/mac
chmod +x *.command
./启动看门狗.command
```

`mac/watchdog.py` 只依赖 `networksetup`，控制口优先找 Clash Verge 的 unix socket，找不到再退回 TCP。节点组名由控制口自己解析，不需要填。

## Android

```bash
curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash
```

拉不动 GitHub 时换镜像：

```bash
curl -fsSL https://cdn.jsdelivr.net/gh/31guzhou/proxy-watchdog@main/android/install.sh | bash
```

完全没外网就按 [`android/README.md`](android/README.md) 的“离线安装”拷文件。

手机端唯一必须手填的是**订阅里那个节点组的名字**（`android/config.json` 的 `"group"`），因为各家机场叫法不同；客户端控制口地址默认 `127.0.0.1:9090`。

## 常见问题

| 症状 | 处理 |
|---|---|
| `-Setup` 报`[缺] Clash Verge` | 客户端没装或没装标准位置；在 `config.local.json` 里手写 `clash.app_exe` / `clash.core_exe` |
| 端口被占用 | `-Setup` 会标出来；在 `config.local.json` 里改 `relay_port` / `socks_port` |
| 启动后日志刷“不可用” | 该侧没装；`-Setup` 已自动把 `enabled` 写成 false，重跑一次即可 |
| 完全没有任何节点可用 | 先确认客户端自己能连上（看它的界面），控制器只是翻选择器 |
| 只想临时试一下 | `watchdog.ps1 -RunSeconds 30`，30 秒后自己退出并还原代理 |

## 文件分工

| 文件 | 用途 | 入库 |
|---|---|---|
| `config.json` | 通用默认值（阈值、探测地址、端口约定） | 是 |
| `config.local.json` | 本机覆盖：客户端路径、禁用某一侧、自定义端口/前置规则 | **否**（git 忽略） |
| `state/`、`logs/` | 运行期状态、缓存、日志（含节点凭据） | **否** |

改完 `config.json` 不用重启：阈值、探测地址、间隔会热加载；端口和 `launch_mode` 需要重启。