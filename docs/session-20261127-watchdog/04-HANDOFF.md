# 交接文档（给下一个 AI agent）

> 目标：你接手后能在 10 分钟内跑起来、定位问题、不改坏东西。
> 项目：`D:\all\1-vpn`（代理看门狗）。本会话文档：`D:\exper\_session_20261127_watchdog`。

---

## 0. 一分钟上手

```powershell
# 启动
#   * 用户平时双击 'D:\all\1-vpn\启动看门狗.cmd'
#   * agent / 自动化环境【必须】用下面这个（v3.7）：WMI 创建, 脱离调用方进程树,
#     否则宿主(命令运行器/IDE)重启会把整棵进程树静默强杀 -> 代理残留死端口
powershell -NoProfile -ExecutionPolicy Bypass -File 'D:\all\1-vpn\start-detached.ps1'

# 停止
Start-Process 'D:\all\1-vpn\停止看门狗.cmd'

# 强杀/关机后断网时恢复网络（不启动看门狗）
Start-Process 'D:\all\1-vpn\恢复网络.cmd'
```

> **v3.7 起必须知道的故障模式**：看门狗"凭空消失、日志无 `[STOP]`/`[STAT]`，浏览器报代理错误"= 它被宿主进程树**静默强杀**了。守护进程已改为 WMI 创建（父进程 `WmiPrvSE.exe`），这种强杀下也会在 **3 秒内**还原系统代理。诊断命令见 README §12 第 2 行。

成功启动的标志（约 20~40 秒）：

```
[..] Clash 内核配置已生成(... TUN已关闭)
[..] 正在启动 Clash Verge 内核（无界面）...
[..] Clash Verge 就绪 (代理口 7897)
[..] 正在启动 SakuraCat 内核（无界面）...
[..] SakuraCat 就绪 (代理口 12450)
[..] 中转 127.0.0.1:17890 已启动并自检通过 (xxxms)
[..] SOCKS5 中转 127.0.0.1:17891 已启动
[..] 系统代理已接管 -> 127.0.0.1:17890 (已写所有权标记)
状态行（每 ~10 秒）: 探测 Clash=.../Sakura=... | 吞吐 ... | 用 Clash Verge ★首选:7897 | ...
```

---

## 1. 当前环境事实（不要重新猜）

| 组件 | 路径 / 参数 |
|---|---|
| Clash Verge | `D:\app\Clash Verge\clash-verge.exe`（GUI，**本模式不启动**） |
| Clash 内核 | `D:\app\Clash Verge\verge-mihomo.exe`（mihomo v1.19.33），混合口 **7897**，控制口 **9097** |
| Clash 配置目录 | `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev`（`clash-verge.yaml`、`config.yaml`、`profiles\`、`profiles.yaml`） |
| 当前订阅 | `profiles.yaml` 的 `current: R0Vzq19eUAia` → `profiles\R0Vzq19eUAia.yaml`（奶云 MilkCloud） |
| SakuraCat GUI | `D:\app\SakuraCat\com.sakuracat.app.exe`（Flutter，**本模式不启动**，仅在首次抓配置时短暂启动） |
| Sakura 内核 | `%APPDATA%\SakuraCat\SakuraCat\core.exe`（sing-box 1.13.14-reF1nd.1），混合口 **12450**，Clash API **12440**（无认证） |
| Sakura 配置 | `%APPDATA%\SakuraCat\SakuraCat\config.json`（**加密**）；前端运行时写 `config.json.tmp`（明文） |
| 看门狗入口 | HTTP `127.0.0.1:17890`、SOCKS5 `127.0.0.1:17891` |
| 系统代理 | 由看门狗接管为 `127.0.0.1:17890`，退出时还原/关闭 |
| GitHub 仓库 | `https://github.com/31guzhou/proxy-watchdog`（**公开 / public**，`main` 分支；`gh` 账号 `31guzhou`） |
| GitHub 访问 | `github.com:443` 直连**间歇**被阻断。**没有任何全局 git proxy 配置**：`提交推送.cmd` 先直连、失败再显式经 `127.0.0.1:17890` 重试（须看门狗在跑）。gh / npm 用 `带代理运行.cmd`（只影响该窗口）或 `git -c http.proxy=http://127.0.0.1:17890` |
| PowerShell | 系统自带 **5.1**；另装了 **7.7.0**（`pwsh.exe`，商店 MSIX）。三个短脚本启动器优先 `pwsh` —— **5.1 会把全角字符在控制台打印两遍**（`PITFALLS.md` I1）。看门狗本体仍跑 5.1 |

---

## 2. 文件地图（`D:\all\1-vpn`）

| 文件 | 大小 | 作用 |
|---|---|---|
| `watchdog.ps1` | 95KB / 2315 行 | 主程序：内联 C# + PowerShell 逻辑 |
| `config.json` | 2.4KB | 全部可调参数（支持热加载部分） |
| `启动看门狗.cmd` | 0.2KB | 用户启动入口（纯 ASCII） |
| `start-detached.ps1` | 3.5KB | **v3.7** agent/自动化专用启动：WMI 创建 → 父进程 `WmiPrvSE`，不继承调用方进程树 |
| `停止看门狗.cmd` | 1KB | 写 `state\STOP`，并等待内核全部退出（纯 ASCII） |
| `恢复网络.cmd` | 0.2KB | 调 `restore-network.ps1` |
| `restore-network.ps1` | 7.8KB | 只修系统代理，不启动看门狗、不动代理进程 |
| `README.md` | 7.5KB | 面向用户的说明 |
| `logs\watchdog_日期.log` | — | 主日志（5MB 轮转为 `.1`，保留 7 天） |
| `logs\core_clash.*.log` / `core_sakura.*.log` | — | 两个内核的 stdout/stderr（诊断启动失败必看） |
| `state\clash_core.yaml` | 35.8KB | 每次启动从订阅生成的 Clash 内核配置（含随机密钥、TUN 关闭） |
| `state\sakura_core_cfg.json` | 54KB | 抓取到的 Sakura 明文配置（2 天过期，ACL 仅当前用户） |
| `state\proxy.owned` | 运行时 | 所有权标记（异常退出识别，正常退出删除） |
| `state\pids.txt` / `state\sysproxy.backup` / `state\STOP` | 运行时 | 进程记录 / 代理原值 / 停止信号 |

---

## 3. 代码结构（`watchdog.ps1`）

### 3.1 内联 C# 类（顶部 `$cs = @'...'@`，运行时 `Add-Type` 编译）

- **`WdRelay`** — HTTP 中转：`TcpListener` on 17890，接受后连后端并双向搬运；**半关闭**（`Shutdown(Send)`）；`Configure(port)` 切后端，`LiveCount` 当前连接数
- **`WdSocks`** — SOCKS5 中转：17891 上接 SOCKS5，内部改发 HTTP `CONNECT` 给后端（所以后端只需支持 HTTP 代理）
- **`WdWin`** — `EnumWindows` + `ShowWindow(SW_HIDE)`，隐藏前端窗口（仅 GUI 模式/抓配置时用）
- **`WdNet`** — `Api`（调 Clash API，强制直连）、`Probe`（延迟探测）、`ProbePair`、`Speed`（吞吐，**跳过前 25% 算尾部速率**）、`SpeedSeq`、`DelayBatch`（批量测节点延迟，16 线程）
- **`WdCleanup`** — 系统代理接管/还原（**探测式**：原端口死了就关闭）、`RepairDeadProxy`、`Run`（停中转→优雅关内核→还原代理）、`OnCtrl`（关闭/注销/关机事件：**只做毫秒级关代理**）、`TryGraceful`（`taskkill` 不带 `/F`）

### 3.2 关键 PowerShell 函数

| 函数 | 作用 |
|---|---|
| `Ensure-Side` / `Start-Side` / `Start-Core` / `Start-SideGui` | 启动/采用某一侧；`-Runtime` 表示运行中重启（非阻塞、不抓配置） |
| `Get-SideProc` | 取该侧进程（core 模式优先内核进程） |
| `Measure-Probe` / `Measure-Throughput` | 每 10 秒探测 / 每 120 秒吞吐（都顺序 + 交替先后） |
| `Update-Relay` | 选边：偏好侧粘性 + 可用性 + 明显更快才切 |
| `Try-NodeSwitch` | 通过 API 批量测延迟并切节点（黑名单/防抖/主组识别） |
| `Resolve-MainGroup` / `Refresh-MainGroups` | 识别并定期刷新主节点组 |
| `Build-ClashCoreConfig` | 从订阅生成内核配置（改端口/控制器/随机密钥/强制关 TUN/ACL） |
| `Invoke-SakuraCapture` / `Get-SakuraCoreConfig` | 抢抓 Sakura 明文配置并缓存 / 校验与过期处理 |
| `Update-Health` | 健康检查：进程消失→立即重启（带连崩退避）；端口挂死→冷却重启；API 失联重启 |
| `Assert-SysProxy` | 每轮校验系统代理是否被别的程序改掉 |
| `Write-OwnerMarker` / `Read-OwnerMarker` | 异常退出自愈的关键 |
| `Reload-ConfigIfChanged` | 热加载 `config.json`（阈值/测速源/间隔） |
| `Rotate-Logs` | 5MB 轮转 + 清理 7 天前日志与超大内核日志 |

### 3.3 主流程顺序（`try` 块内）

```
0 清 STOP 标志
1 自愈: 读 proxy.owned → 有则还原代理+清陈旧状态
1.8 启动网络兜底: RepairDeadProxy（系统代理指向死端口就先关掉）
2 备份系统代理 → state\sysproxy.backup
3 备份 verge.yaml（仅 gui 模式）
4 中转口预检（17890 被占则直接失败退出，不接管代理）
5 Ensure-Side clash / sakura（core 模式：生成配置→起内核）
5.5 隐藏前端窗口（gui 模式用）
6 首轮吞吐测量 → 决定初始后端
7 启动 HTTP 中转 + 自检（分层判断：中转坏 vs 上游坏）
7.5 启动 SOCKS5 中转
8 Save-Pids → 接管系统代理 → 写 proxy.owned
9 主循环: 热加载 → 5分钟刷主组 → 10分钟轮转日志
         → 健康检查 → 探测 → 需要时吞吐 → 选边 → 节点切换 → 系统代理守护 → 状态行 → 等 10 秒
finally: Run(清理内核+还原代理) → 还原 verge.yaml/密钥 → 清 state
```

---

## 4. `config.json` 参考

```jsonc
{
  "interval_seconds": 10,          // 主循环间隔
  "relay_port": 17890,             // HTTP 中转口（改需重启）
  "socks_port": 17891,             // SOCKS5 中转口（改需重启）
  "launch_mode": "core",           // core=只起内核(默认) / gui=起前端
  "speed": {
    "probe_url": "http://www.gstatic.com/generate_204",
    "probe_timeout_ms": 4000,
    "urls": [ ... 两个下载测速源 ... ],
    "max_bytes": 200000,           // 每侧吞吐样本
    "timeout_ms": 7000,
    "min_kbs": 20,                 // 绝对低速阈值
    "throughput_every_seconds": 120,
    "throughput_min_gap_seconds": 60
  },
  "switch": {
    "fail_cycles_to_switch_relay": 2,   // 当前侧连续不可用几次切边
    "relay_margin": 1.5,                // "明显更快"基础倍数
    "relay_confirm_cycles": 2,          // 切边确认周期
    "node_fail_cycles": 3,              // 连续几次慢才切节点
    "node_cooldown_seconds": 300,       // 失败节点黑名单
    "node_min_interval_seconds": 30,    // 切节点防抖
    "delay_timeout_ms": 2500,
    "delay_workers": 16,
    "delay_url": "http://www.gstatic.com/generate_204",
    "side_restart_cooldown_seconds": 60,
    "max_side_restarts": 3
  },
  "prefer": { "side": "clash", "stickiness": 1.25, "return_ratio": 0.8 },
  "clash": { ...路径/端口/配置... },
  "sakura": { ...路径/端口..., "cache_days": 2 }
}
```

切换门槛：Sakura 需比奶云快 `relay_margin × stickiness ≈ 1.875 倍`；奶云恢复到 Sakura 的 80% 即切回。

---

## 5. 常见操作 / 测试配方

**看它是否在跑**
```powershell
Get-NetTCPConnection -State Listen -LocalPort 17890   # 有监听=在跑
Get-Process verge-mihomo,core                          # 两个内核
```

**看最近状态**
```powershell
Get-Content 'D:\all\1-vpn\logs\watchdog_20261127.log' -Tail 20
```

**测中转是否可用**
```powershell
curl.exe -sS --noproxy '*' -x http://127.0.0.1:17890 -m 15 -o NUL -w "%{http_code} %{speed_download}`n" https://proof.ovh.net/files/10Mb.dat
curl.exe -sS --noproxy '*' --socks5-hostname 127.0.0.1:17891 -m 15 -o NUL -w "%{http_code} %{speed_download}`n" https://proof.ovh.net/files/10Mb.dat
```

**测试运行（自动退出，不污染用户环境）**
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\all\1-vpn\watchdog.ps1 -RunSeconds 60
```

**强制刷新 Sakura 配置缓存**
删除 `D:\all\1-vpn\state\sakura_core_cfg.json` 后启动（会短启一次前端抓取，约 5~10 秒窗口）

**验证 Clash 控制 API**
```powershell
# 密钥是随机生成的，看 state\clash_core.yaml 里的 secret: 行
Select-String '^secret:' D:\all\1-vpn\state\clash_core.yaml
```

**改代码后必须做的三件事**
```powershell
# 1) 确保 UTF-8 带 BOM（PS 5.1 读中文必需）
# 2) 语法检查
[System.Management.Automation.Language.Parser]::ParseFile('D:\all\1-vpn\watchdog.ps1',[ref]$null,[ref]$err)
# 3) 至少跑一次 -RunSeconds 60，并检查退出后：无进程/无监听/系统代理已还原/state 只剩缓存
```

---

## 6. 踩过的坑（务必看，能省你两小时）

1. **`.cmd` 文件绝对不能含中文**（哪怕是注释或提示语）。cmd 按 GBK 解析 UTF-8 字节会错位，导致命令被拆断、窗口秒退。本会话踩了两次。用纯 ASCII + `chcp 65001`。
2. **`.ps1` 必须 UTF-8 带 BOM**，否则 PowerShell 5.1 把中文读成乱码，甚至报"字符串缺少终止符"。每次用编辑工具改完都要重新写 BOM。
3. **`.cmd` 里不要用 `timeout`**（在 stdout 被重定向时报 `Input redirection is not supported`）。用 `ping -n 2 127.0.0.1 >nul`。
4. **PowerShell 里 C# 的 `$null` 会变成空字符串**：C# 方法判断 GET 请求体要用 `string.IsNullOrEmpty(body)`，不能用 `body != null`。
5. **工具命令里的引号**：在 pwsh 工具里写含中文引号/嵌套引号的单行命令极易 `ParserError`。复杂脚本请先写成临时 `.ps1` 文件再执行。
6. **SakuraCat 配置是加密的**：不能直接 `core.exe -c config.json`（会报 `cannot unmarshal`）。必须从前端的 `config.json.tmp` 抢抓（前端用 15ms 级轮询才能抢到，见 `Invoke-SakuraCapture`）。
7. **Clash 的 `clash-verge.yaml` 里没有 proxies**（只有端口/控制器）；真正的节点在 `profiles\<uid>.yaml`，`uid` 从 `profiles.yaml` 的 `current` 读。
8. **mihomo 需要 `-d <配置目录>`** 才能找到 geo 文件；`-f` 指向生成的配置。
9. **`icacls` 收紧到 `(R,W)` 会导致原子替换写文件失败**（删不掉目标文件）。用 `(M)`。
10. **判断"看门狗是否在运行"别看进程名**：用 `Get-NetTCPConnection -LocalPort 17890` 或 `state\proxy.owned` 是否存在，最可靠。
11. **用户默认终端是 Windows Terminal**，看门狗窗口是它的一个标签页，不是独立窗口。

---

## 7. 禁区（不要做）

- ❌ 不要下载 `videos.zip` 数据集（用户明确自行处理）
- ❌ 不要做开机自启（注册表 Run / 启动文件夹 / 计划任务 / 服务）
- ❌ 不要在 core 模式下改成启动 GUI（用户要求不闪窗）
- ❌ 不要在运行期间触发 Sakura 配置抓取（会闪窗 + 阻塞主循环）
- ❌ 不要把项目文件搬出 `D:\all\1-vpn`
- ❌ 不要把本会话文档写出 `D:\exper\_session_20261127_watchdog`
- ❌ 改动后不要跳过"退出清理验证"（最容易回归的点）

---

## 8. 交接时的系统状态（2026-11-27 03:30）

```
看门狗进程: 0
代理进程  : 0
监听端口  : 17890/17891/7897/9097/12440/12450 全部未监听
系统代理  : ProxyEnable=0（已还原为关闭，可正常直连上网）
state     : clash_core.yaml, sakura_core_cfg.json（两个缓存，正常保留）
文件校验  : 3 个 .cmd 纯 ASCII；2 个 .ps1 带 BOM；语法检查通过
日志      : logs\watchdog_20261127.log（另有 .1 为轮转样本 6.3MB）
```

下一步最值得做的两件事：**24 小时长跑**、**睡眠唤醒恢复验证**（见 `03-TODO.md` P1）。
