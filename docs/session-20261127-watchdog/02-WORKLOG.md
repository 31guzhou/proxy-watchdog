# 工作日志（时间线）

> 时间为 Asia/Shanghai，均为实际发生的操作与实测结果，未作事后美化。

## 2026-11-26 · 前期（数据集问题）

**01:20** 用户问 Google Drive 文件怎么下载，要求先只讲方法不动手。
给出浏览器/`gdown`/rclone 等方案。

**01:32** 用户反馈：文件 20 多 GB、公开，但"太多人下载"被限流；浏览器下载太慢。
给出"创建副本绕过配额 + rclone 断点续传"方案。

**01:42** 用户截图显示"文件过大无法预览"，确认属正常。
**01:47** 只做只读检查：文件真实大小 23,693,054,969 字节（22.1GiB）；Drive 返回 `Accept-Ranges: bytes`，支持多线程；本机代理 127.0.0.1:12450（SakuraCat）。
**01:49** 测速：单线程 247KB/s（约 26 小时），6 线程并行 736KB/s（约 8.7 小时），瓶颈在代理节点带宽。
**01:52** 用户说"先不动手"，给出 aria2 命令方案。

## 2026-11-26 · 需求阶段

**02:37** 用户提出做"自动切换节点的看门狗"，要求全部放 `D:\all\1-vpn`。
**02:54** 用户澄清：**两个代理都管、谁快用谁**；常驻后台；**绝不改不擅自拉起**；**退出必须干净**；不要开机自启。
**03:14** 三条补充确认：接管系统代理可以；运行期间崩了要自动拉起；用 PowerShell。

## 2026-11-26 · 侦察

**03:20 前后** 确认：
- Clash Verge：GUI + `verge-mihomo`，7897/9097（控制口初始为关）
- SakuraCat：`com.sakuracat.app.exe` + `core.exe`（sing-box 1.13.14-reF1nd.1），12450 + **Clash API 12440**
- 系统代理原值指向 12450

关键发现：两边都能用 Clash 风格 API 控制，**不需要 UI 自动化**。

## 2026-11-26 · v1 实现

**03:38 起** 写 `watchdog.ps1`（PowerShell + 内联 C#）+ `config.json` + `启动看门狗.cmd` + README。
- C# 里实现 TCP 中转（17890）、测速、API 调用、注册表清理
- 踩坑 1：C# 缺 `using System.Net.Sockets` → 编译失败（当时失败得很干净，没动系统）
- 踩坑 2：PowerShell 行续接写错导致 14 处语法错误 → 改为运算符放行尾
- 踩坑 3：PS 编辑后 BOM 丢失 → PowerShell 5.1 读中文乱码，需每次重新加 BOM

**04:02** 首次完整运行通过：接管→测速→中转自检→10 秒状态行→退出清理。
**04:13** 修复 API 调用 bug（PowerShell 把 `$null` 转成空字符串）后，**Clash 节点真实切换成功**（`奶云 MilkCloud` → 🇸🇬 新加坡 AnyTLS 03，49ms）。
**04:15** 环境还原：验证退出后进程/端口/系统代理/状态文件全归零。

## 2026-11-26 · 用户反馈"看不到窗口"

**14:18** 用户问"现在启动了吗？为什么看不到"。
排查：凌晨那次是**测试运行（-RunSeconds）**，到点自动退出并清理，所以没在跑。
**14:23 起** 试图用可见窗口启动 → 进程秒退。抓到错误：`.cmd` 里含中文导致 cmd 解析错乱（`'NoProfile' is not recognized`）。
**23:45** 改为纯 ASCII 启动器后，窗口正常出现在 **Windows Terminal 标签页**。

## 2026-11-27 · v2 加固

**01:35 起** 实现并验证：
- **所有权标记** `state\proxy.owned`：启动时发现标记 → 判定上次异常退出 → 先修复网络再接管（实测强杀后 8 秒内还原成功）
- **探测式还原**：还原前查端口存活，死了就关系统代理
- **两档测速**：10 秒延迟探测（几 KB）+ 60 秒吞吐（各 64KB），流量从 3.22GB/天降到约 0.2GB/天
- **顺序 + 交替测速**：消除两侧抢带宽与顺序偏差
- **verge.yaml 备份 + 按字段还原 + 原子写入**
- 修复：崩溃遗留导致 `verge.yaml` 不被还原；慢代理被误判失败；中转自检太脆

## 2026-11-27 · v3 功能扩展

**01:40-01:56 起** 实现 8-17 项：
- 日志轮转（5MB → `.1`，保留 7 天）
- 主节点组每 5 分钟重解析
- 中转半关闭（`Shutdown(Send)`）
- **SOCKS5 中转 17891**（内部转 HTTP CONNECT）
- 自适应阈值（近 10 次中位数 × 0.3）
- `config.json` 热加载
- Clash 控制口随机密钥（退出还原）
- 启动网络兜底（先检查系统代理是否指向死端口）
- 文档改为推荐 `停止看门狗.cmd`（Q 键会吞键）

**02:00 前后** 实测：SOCKS5 1.63MB/s、HTTP 1.43MB/s；Sakura 节点真实切换验证成功（PUT 204，并还原用户原选择「香港优选」）。

## 2026-11-27 · 内核模式（解决闪窗）

**01:54** 用户："每次启动两个前端都会闪一下，能不能只起内核？"
排查结论：
- Clash：`verge-mihomo.exe` 可独立运行；用当前 profile + 覆盖端口/控制器/密钥生成 `state\clash_core.yaml`
- SakuraCat：`config.json` 加密，但前端会写明文 `config.json.tmp` 再执行 `core.exe run -c` → **15ms 轮询抢抓明文配置**并缓存

**02:00** 内核模式跑通：第二次启动 80ms 轮询 38 秒，**前端进程从未出现**。

## 2026-11-27 · 三轮审计

**02:10 第一轮**（针对内核模式）：
- 强杀后重启会采用残留内核但密钥不匹配 → 修：采用前验认证，失败重启该侧
- Sakura 缓存坏了不自我修复 → 修：失败清除重抓，加 JSON 校验
- 抓配置前没停自己内核 → 修：先 Close-Side
- TUN 继承风险 → 修：强制关闭
- 内核日志丢失 → 修：重定向 `logs\core_*.log`
- 明文凭据 → 修：`icacls` 收紧（期间踩坑：只给 `(R,W)` 导致原子替换失败，改为 `(M)`）
- 增强层忽略 → 修：语义检测（默认空模板不报警）
- 缓存 7 天过久 → 改 2 天 + 节点全失败时标记过期
- 退出强杀内核 → 修：先 `taskkill` 不带 `/F`
- `launch_mode` 改动无提示 → 修：热加载告警

**02:53 第二轮**（压测与故障注入）：
- 8+4 并发拉 10MB：全部有数据流（部分受 25 秒上限截断）
- 杀内核 → 16 秒恢复
- 6.3MB 日志 → 轮转成功
- 占用 17890 启动 → 干净退出且**不接管系统代理**
- 周期平均 10.2 秒、峰值 19 秒

**03:00 第三轮**（重启逻辑与 SOCKS5 基准）：
- 修 1：进程消失立即重启（带连崩退避），实测首个周期即重启
- 修 2：运行中重启改非阻塞 + 不再抓 Sakura 配置
- 修 3：SOCKS5 8 并发聚合 1707KB/s vs HTTP 569KB/s → 中转不是瓶颈
- 顺带证实"连接 N"计数正确（直接开隧道验证显示 1）

## 2026-11-27 · 收尾

**03:24** 发现 `停止看门狗.cmd` 仍在等 `clash-verge.exe`（内核模式下不存在）→ 误报"已停止"。
第一次改写在 `.cmd` 里又写了中文导致解析失败（同一个坑第二次踩）→ 改纯 ASCII + `ping` 替代 `timeout` + 增加 `verge-mihomo`/`core`/17890 端口检查。
**03:26** 实测：5 秒内等到全部退出，watchdog=0、cores=0、17890 关闭、系统代理关闭。
**03:30** 终检：3 个 `.cmd` 纯 ASCII、2 个 `.ps1` 带 BOM、无残留进程/端口/代理设置、语法全部 OK。

## 2026-11-27 · 收尾后追加

**03:47~03:52 中英双语手册**：把原 119 行中文 README 重写为 15 章、638 行、42 KB 的双语手册
（`D:\all\1-vpn\README.md`），新增"给 AI agent 的操作手册"一章（硬性禁令、生命周期契约、
标准验证脚本、测试开关、改码协议、10 条踩坑）。写作中发现并修正两处易错表述：
① 控制口随机密钥只在 `core` 模式写进 `state\clash_core.yaml`，只有 `gui` 模式才临时改写
`config.json` 的密钥（备份在 `state\clash.secret.bak`）；② 重复启动提示的原文是
"检测到另一个看门狗实例正在运行，本实例退出。"且 exit 0。
校对时发现**用户已于 03:49:45 手动启动看门狗**（31 秒就绪、6 端口全监听、系统代理已接管、
连接数 41），只做只读核对未干扰；实时状态行与手册第 10 章逐字一致。

**03:56 建本地 git 仓库**（用户要求"代码 + 文档 + 工作日志 + 交接一起 commit"）：
- 仓库根 `D:\all\1-vpn`（`main` 分支），git 2.56.1（`C:\Program Files\Git\cmd\git.exe`，不在 PATH）
- `.gitignore`：排除 `logs/`、`state/`、`*.bak/*.tmp/*.log`；`state\clash_core.yaml` 与
  `state\sakura_core_cfg.json` 含**节点明文凭据**，绝不入库（已用 `git check-ignore` 验证）
- 会话文档以**发布快照**形式复制进 `docs\session-20261127-watchdog\`，另写 `docs\README.md` 说明
  "仓库内是快照、工作副本在 `D:\exper\...`"
- 提交：`f59090f` 程序 + 双语手册（8 文件）· `63401b8` 会话文档快照（6 文件）
- **尚未配置 remote / 未推送**：本机无 GitHub 凭据（无 Credential Manager 记录、无 SSH key、无 gh CLI），
  等用户提供仓库 URL 后再 `git remote add origin <url>` + `push -u origin main`

**04:24 上传到 GitHub 私仓**（用户确认"私仓、不公开、完整上传含文档"；此时 gh CLI 已安装并登录）：
- `gh` 2.106.0，账号 `31guzhou`，scopes 含 `repo`；`gh auth setup-git` 配好凭据助手
- `gh repo create proxy-watchdog --private --source D:\all\1-vpn --remote origin --push`
  → **https://github.com/31guzhou/proxy-watchdog**（`visibility: PRIVATE`，默认分支 `main`）
- 校验：本地 `HEAD` 与远端 `commits/main` **sha 完全一致**（`cbce132…`）；GitHub API 列出的远端文件树 14 个
  文件、无 `state/` `logs/` 泄漏；仓库主题 topics 已加
- 环境现象：`github.com:443` 直接连与经两个代理都**间歇性超时**（`api.github.com` 正常 200）；
  推送在 04:24 恰好命中可达窗口成功。后续 `git push` 若卡住属网络问题，重试即可

**04:40 让 GitHub 流量默认走看门狗**（用户要求："后续所有上传 GitHub 都通过代理和看门狗"）：
- 连通性诊断：直连 `github.com:443` 超时；经 7897 / 12450 超时；经 **17890 / 17891 / 7897 可通**；
  `api.github.com` 直连 200 —— 属于只针对 `github.com` 的间歇性阻断
- **git 全局配置**（`~/.gitconfig`）：`http.https://<host>/.proxy = http://127.0.0.1:17890`，
  覆盖 github.com、api.github.com、codeload.github.com、raw.githubusercontent.com、
  objects.githubusercontent.com、gist.github.com、gist.githubusercontent.com
  → `git clone/pull/push` 无需任何参数；绕过方式 `git -c http.https://github.com/.proxy= <cmd>`
- **新增 `带代理运行.cmd`**（纯 ASCII）：先检查 17890 是否在监听，再导出
  `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY=http://127.0.0.1:17890` 与 `NO_PROXY`，无参数进交互窗口，
  带参数则一次性执行（例：`带代理运行.cmd gh repo view ...`）
- 实测：`git ls-remote`、`git clone --depth 1`（14 文件、`.ps1` BOM=True 97317 字节）、`git push`、
  `curl https://github.com`（200 / 1.9 s）全部经 17890 成功，同期直连仍失败
- **刻意不做**用户级全局环境变量（`setx HTTPS_PROXY`）：看门狗未运行时会把所有联网程序
  （含 DSH 自身的模型请求）一起拖垮；只影响 git 的 GitHub 域名 + 手动打开的代理窗口

**04:44 新增一键提交推送**（用户："commit+push，每次都要这样"→ 不想每次手敲）：
- 新增 `提交推送.cmd`（纯 ASCII）：检查 17890 → 自动把本目录 `*.md` 同步到
  `docs\session-20261127-watchdog\` → `git add -A`（无改动则跳过）→ 提交（无参数用
  `update: 日期 时间`）→ `git push`，失败自动强制走中转再试一次
- 非交互模式 `-q`：不暂停、用退出码 0/1 汇报，供 agent 调用
- README 补 5.1 节「一键提交推送」、文件表、§13.4 改码协议末尾
- 这个提交本身就用 `提交推送.cmd` 完成，等于一次真实自测

## 2026-11-28 · z.ai「识别到你在国内」排查 + 出口国别守护

**用户问题**：开着看门狗，登录 z.ai 仍提示识别到国内站点。

排查（全部实测）：
- 看门狗在跑：17890/17891 + 7897/9097 + 12440/12450 全监听，系统代理 = `127.0.0.1:17890`
- 出口 IP 实测：Clash 侧 `135.136.140.5`（ipinfo/ip-api/ip.sb/cloudflare 全部判 **JP 东京, AS931 Hyonix**）；
  Sakura 侧 `119.237.242.63`，**APNIC RDAP 权威确认是 HKT 香港（NETVIGATOR, country=HK）**
  —— 我一度误判为"中国电信广东段"，被 RDAP 纠正，纪律：归属结论以 RIR 数据为准
- 浏览器：Edge 有 **49 条** ESTABLISHED 连接到 17890 → 浏览器确实走了代理；无代理类扩展、无 `--proxy-server`、hosts 无劫持
- z.ai 侧：`/api/config` 两个出口返回完全一致；前端 JS 里 `pV="overseas"`、`x-region` 头写死；
  存在 "Based on your region, we're redirecting you to … Go to China site" 弹窗组件 → **判定发生在页面加载时**
- 时间线：11-27 14:02 用户按 Q 停止 → 11-28 00:40 才重新启动，**中间 10 小时浏览器直连（真实国内 IP）**；
  且 00:47:22–00:51:47 走的是 Sakura 香港节点
- 结论：**代理没坏**，最可能是页面在代理生效前/香港节点时段加载，SPA 不会自行重判 → 需硬刷新；
  次因是港澳台 IP 在部分国内库里归入"中国"

已实现（v3.1）：
- C# 新增 `WdNet.Fetch(port,url,timeout,maxChars)`（走指定代理口抓小段正文）
- PS 新增 `Get-SideExitGeo` / `Test-SideDomestic` / `Get-SideExitText` / `Update-ExitGeo` / `Read-GeoConfig`
- `Update-Relay` 增加国别闸门：另一侧被判国内且当前侧可用 → 拒绝切换；当前侧国内且另一侧正常 → 切走
- 状态行追加 `| 出口 <ip> <cc>`（国内时带 `(国内)`）；`config.json` 新增 `geo` 段
- 实测：`ip-api` 的 **http** 端点可用、https 不行；测试实例（独立互斥体/17892-17893/不改系统代理）跑 100 秒，
  输出 `出口 clash: 135.136.140.5 / JP 日本`、`出口 sakura: 155.254.124.196 / TW 台湾`，退出清理正常
- 踩坑：编辑工具会丢掉 `.ps1` 的 BOM，每次改完必须重写 BOM 再 `ParseFile` 校验（本轮又踩一次）
- 副作用：测试实例重启过 Clash 内核，真实看门狗已在 01:12 自动接管恢复，系统代理仍指向 17890

---

## 2026-11-28 01:28–01:50 · v3.2 停止可靠性重做（用户报告"停止没反应"）

### 事故复盘（实测证据）
- 01:26:46 看门狗日志戛然而止，**没有** `finally` 的"退出清理完成" → 进程被外部终止（关窗口）
- 遗留：`verge-mihomo`(22176)、`core.exe`(19672) 成孤儿；`17890/17891` 仍 LISTENING
  但归属 PID 4896 已不存在 → **幽灵端口**（内核继承了监听句柄）
- 系统代理已被 Ctrl 处理器还原（`ProxyEnable=0`），但 state 里 `pids.txt/proxy.owned/STOP` 残留
- 后果：再启动会走到 `if (Test-ListenPort 17890) { throw }` → **直接起不来**
- 已验证：杀掉两个孤儿内核后 17890/17891 立刻释放 → 坐实"子进程继承监听句柄"是根因
- 停止脚本本身：只写 `state\STOP`、从不主动杀进程、结尾无 `pause` → 窗口一闪就关 = "没反应"

### 实现（v3.2）
1. **Job Object**（`WdJob`）：`CreateJobObject` + `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`；
   `Start-Core` / `Start-SideGui` 用 `-PassThru` 取 PID → `Add-JobMember` 纳入作业。
   看门狗任何死法（关窗/任务管理器/崩溃）→ 内核被系统连带杀死
2. **句柄不可继承**：`WdJob.NoInherit` 清 `HANDLE_FLAG_INHERIT`，用于 `WdRelay` / `WdSocks` 的
   监听套接字和每个已接受连接 → 幽灵端口从根上消灭
3. **关窗处理器**（`OnCtrl` t=2/5/6）：`WdJob.Kill()` → `KillRecorded()`（按 pids.txt）→ 还原代理
   → `DropStateFiles()`（pid/备份/标记/STOP）；仍然毫秒级
4. **启动自检** `Clear-StaleRelayPort`：中转口被占时按"命令行含本项目路径 + 进程名"清残留，再按 pids.txt 补刀，
   最多等 6 秒；清不掉才报错（错误信息说明是"别的程序"）
5. **停止脚本重做**：`stop-watchdog.ps1`（UTF-8 BOM）+ `停止看门狗.cmd`（纯 ASCII 外壳）
   - 6 步：互斥体判活 → 写 STOP 并倒计时等待 → 强杀兜底 → 端口确认 → 代理还原（有备份按备份、死端口则关闭）
     → 清 state → 汇总 + `pause`；退出码 0=干净、1=未完全干净
   - 安全：遍历**自身祖先进程链**并跳过；只认 `verge-mihomo|core|clash-verge|com.sakuracat.app`
     且命令行含本项目路径；watchdog 只认 `-File ...\watchdog.ps1`（明确排除 `stop-watchdog.ps1`）
   - 日志：`logs\stop_YYYYMMDD.log`
6. `恢复网络.ps1` 的 `Get-WatchdogRunning` 改用互斥体（不再被幽灵端口骗）
7. README：§4 重写、§9 文件表、§12 故障排查、§13.3 验证流程（含强杀回归测试）、§13.4 结构/踩坑、变更记录 v3.2

### 演练结果（全部实测通过）
| 场景 | 结果 |
|---|---|
| Job Object 单元测试 | `TerminateJobObject` 立即杀死子进程；持有点进程退出后子进程也被杀（KILL_ON_JOB_CLOSE 生效）|
| 正常启动 | 作业对象创建、两个内核均"纳入作业对象"、出口 JP |
| 停止脚本（优雅） | 5 秒收到 STOP、4 秒清理完、总计 8.4 秒、退出码 0、无残留 |
| **任务管理器强杀** | 内核 0 残留、**端口立即释放（无幽灵端口）**；代理仍指向死 17890 → 停止脚本自动还原 |
| **关窗口（WM_CLOSE）** | 内核全灭、代理还原为 0、state 只剩两个缓存、端口全释放（= 原始事故场景已修复）|
| 端口被外部程序占用 | 明确报错"已被其他程序占用"、7 秒后干净退出、不误杀 |
| 已踩坑 | 停止脚本初版用 `watchdog\.ps1` 模糊匹配 + 无祖先保护 → **误杀了调用它的工具 shell**；已修 |

当前状态：v3.2 正在运行（PID 16664，出口 135.136.140.5 / JP）。
---

## 2026-11-28 01:43–01:44 · 真实使用验证：用户强制关闭看门狗（v3.2 关窗路径）

### 触发
用户在 v3.2 运行中**直接强制关闭**看门狗（关窗口），随后要求检查现场。

### 现场实测（01:44）
| 检查项 | 结果 |
|---|---|
| 看门狗进程 | 无；互斥体 `Local\ProxyWatchdog_1_vpn` 已释放（非遗弃态）|
| 两个内核 | **0 残留**（Job Object 连带杀死）|
| 端口 17890/17891/7897/9097/12440/12450 | **全部释放，无幽灵端口** |
| 系统代理 | `ProxyEnable=0` / `ProxyServer` 已清空 → 直连 |
| `state\` | 只剩 `clash_core.yaml` + `sakura_core_cfg.json`；pid/备份/标记/STOP 均已删除 |
| 网络 | 正常（百度 200）；直连出口 `183.36.237.170` / CN |
| 窗口/进程残骸 | 无 |

### 判定
日志停在 `01:43:43` 且**之后没有任何**"退出清理完成/看门狗已退出"→ 走的是 **Ctrl 处理器（关窗 t=2）**路径：
它在系统给的几秒内完成 "`WdJob.Kill()` → `KillRecorded()` → `Restore()` → `DropStateFiles()`"，然后进程被系统回收，所以不写日志。
若是任务管理器 TerminateProcess：内核同样会被 Job 杀死、端口同样释放，但**系统代理会留在死端口**，需要 `恢复网络.cmd`。

### 与旧版事故对比（11-27 那次）
| | 旧版 | v3.2 |
|---|---|---|
| 内核 | 孤儿，持续运行 | 自动全灭 |
| 17890/17891 | 幽灵监听，导致**再启动直接失败** | 立刻释放 |
| 系统代理 | 已还原 | 已还原 |
| state 残骸 | pid/标记/STOP 残留 | 全部清掉 |
| 再次启动 | 报"中转口已被占用" | 正常 |

### 当前状态
看门狗已退出、系统直连（CN 出口）、网络正常。需要代理时双击 `启动看门狗.cmd` 即可。
---

## 2026-11-28 01:48–01:56 · z.ai「检测到你所在的地区」复现与根治（v3.3）

### 用户反馈
看门狗运行中、状态行显示出口 135.136.140.5 JP，但打开 z.ai 仍弹「正在为你切换到中国站点（5 秒）」跳转 zchat.z.ai。

### 排查（全部实测）
| 步骤 | 结果 |
|---|---|
| z.ai 响应 | **307 → https://chat.z.ai/**（国际站把用户送到 chat.z.ai） |
| chat.z.ai DNS | 8.141.102.38 / 39.96.197.62 / 8.147.111.141 / 59.110.167.228 → **阿里云杭州（CN）** |
| 订阅规则 | RULE-SET,cn,DIRECT（第 160 行）、GEOIP,CN,DIRECT（163）在 MATCH,奶云 MilkCloud 之前 |
| Clash 实时判定 | /connections 抓到 host=chat.z.ai  rule=RuleSet/cn  chains=DIRECT ← **决定性证据** |
| 对照 | 同一时刻经 17890 访问 ip-api 得到 135.136.140.5 / JP，说明中转本身没问题 |
| 前端 bundle | index-Ca_NluG1.js 里 A$=["REGION_MISMATCH",...]，会话恢复被拒后 p6(reason) → Rf.set({code}) → 弹「Switching you to our China site」，目标 G8="https://zchat.z.ai" |

### 结论
**代理没坏、浏览器也在走代理**（其它域名都走），只有 chat.z.ai 这个域名被订阅的 RULE-SET,cn 判成国内 → **直连** →
服务器看到真实国内 IP → REGION_MISMATCH → 弹跳转对话框。属于"域名级分流误伤"，不是出口 IP 问题。

### 实现（v3.3）
- config.json → clash.prepend_rules（字符串数组）：构建内核配置时插入到 ules: 最前面，优先级最高
- 写入前校验目标（代理组/节点名）在当前订阅里存在，不存在则 WARN 跳过，绝不让内核配置加载失败
- 默认值：DOMAIN,chat.z.ai,奶云 MilkCloud、DOMAIN,z.ai,奶云 MilkCloud
- README：第 8 章新增 prepend_rules 用法 + 第 16.2 节（z.ai 复现表、验证命令、硬刷新提醒）+ 变更记录 v3.3

### 验证（重启后）
- 日志：[01:52:54] [EVT] 已写入 2 条自定义前置规则(优先于订阅规则)
- 生成的 state\clash_core.yaml：ules: 下前两行即为这两条
- /connections：host=chat.z.ai rule=Domain/chat.z.ai chains=🇯🇵 日本 AnyTLS 04 < 奶云 MilkCloud（不再是 DIRECT）
- 回归：google 302 / baidu 200 / github 200 / chat.z.ai 200，中转正常
- 停止脚本本次也顺带复验：优雅退出 12 秒、退出码 0、零残留

### 备注
- zcode.z.ai 解析到 59.36.45.157（国内），同样被 RuleSet/cn 判直连；若该站也报地区不符，按同样方式加一条规则即可
- 站点可能把上次的 REGION_MISMATCH 留在会话/本地存储，改完必须硬刷新（或开无痕窗口）
---

## 2026-11-28 02:10 「关闭代理后浏览器打不开」→ 异常退出守护 (v3.4)

### 现场（用户反馈）
「我现在关闭代理，但是我浏览器又用不了了，直接说代理和网络有问题」
（Chrome 报 ERR_PROXY_CONNECTION_FAILED / 检查代理服务器和防火墙）

### 实测证据
| 项 | 值 |
|---|---|
| 系统代理 | ``ProxyEnable=1, ProxyServer=127.0.0.1:17890`` ← 关键 |
| 17890 / 17891 | 无监听（中转已随看门狗消失） |
| 7897 / 12450 | 无监听（内核已被作业对象连带杀死） |
| 看门狗 | 不在（互斥体空闲；state\proxy.owned 记录 PID 22316 已死） |
| state\ | proxy.owned / sysproxy.backup / pids.txt 全部还在 |
| 主日志 | 最后一行 02:08:29 普通状态行，**没有任何退出/清理记录** |
| 判定 | 走了 TerminateProcess 强杀路径：Ctrl 处理器没运行，注册表残留指向死端口 |

临时处置（02:12 左右）：直接把 ProxyEnable 置 0 + 删 ProxyServer + InternetSetOption 刷新 → 直连恢复（baidu 200 / bing 302），浏览器可用。

### 根因
关窗口 / 注销 / 关机有 ``SetConsoleCtrlHandler`` 兜底；但**任务管理器「结束任务」、结束控制台宿主(conhost)、结束进程树**是 ``TerminateProcess``，
不给任何执行代码的机会 → 系统代理残留 → 浏览器所有请求发到已死的 17890 → 「代理和网络有问题」。
stop 脚本与下次启动自愈都能修，但用户不会去按，体验上就是「关了就断网」。

### 实现（v3.4）
1. 新增 ``proxy-guard.ps1``：看门狗接管系统代理后拉起（``Start-Process -WindowStyle Hidden``，**独立控制台、不进作业对象**）
   - 每秒检查：ParentPid 是否还活 + ``state\proxy.owned`` 是否还在
   - 正常退出（标记已清）→ 立刻 exit，不留进程
   - 异常消失 → 等 1.5s 复核 → 若已有新实例（互斥体被占）则跳过 → 否则调用 ``watchdog.ps1 -RepairNetwork``
   - 日志 ``logs\guard_YYYYMMDD.log``；PID 记录 ``state\guard.pid``
2. ``watchdog.ps1`` 新增 ``-RepairNetwork`` 修复模式：只做 Restore + 强停记录进程 + 清 state（含 guard.pid），**不启动内核/中转**
3. ``Start-Guardian`` / ``Stop-Guardian``：启动后拉起、退出前收掉（按 guard.pid + 命令行特征识别，绝不盲杀 PID）
4. ``stop-watchdog.ps1``：第 3 步**先收守护再强杀**（否则守护会把「脚本主动强杀」误判成异常退出，重复修复一次）；第 6 步删 guard.pid
5. 版本 v3.3 → v3.4；README：§4 停止、§9 文件清单、§12 症状表首行、§13.3 强杀回归断言、§13.4 结构与踩坑 12/13、变更记录

### 验证（两条路径都实测）
- **A. 强杀**：启动 v3.4 → 02:15:52 接管（guard.pid=23532）→ ``Stop-Process -Force`` 强杀父进程
  → 02:17:02 守护发现异常 → 02:17:04 修复完成 → ``ProxyEnable=0``、17890/17891 无监听、内核 0、state 只剩两个缓存、守护自行退出
- **B. 优雅停止**：启动 → 接管 → ``stop-watchdog.ps1 -NoPause``（5s 优雅退出，exit 0）
  → guard 日志「看门狗已正常退出(所有权标记已清除)，守护结束」（**没有**误修复）；state 只剩两个缓存、代理 ProxyEnable=0

### 踩坑
- ``edit`` 工具保存后会**丢掉 BOM** → PS 5.1 按 GBK 解析中文注释 → 脚本起不来（``Unexpected token 'logs')``）。
  本次被坑一次。规则：**所有编辑结束后**再补 BOM，然后立刻 Parser::ParseFile。
- 守护不要回显修复子进程的 stdout：子进程已把 ``[REPAIR]`` 明细写进同一个日志，父进程再回显会出现编码不一致的乱码行 → 改为只记录退出码。
## 2026-11-28 18:35 「浏览器又用不了了、说是网络问题」→ 真实连通性体检 (v3.5)

**现象**：距上一轮 v3.4 修复约 16 小时后，用户再次报告浏览器打不开、提示网络/代理问题。
与上一轮（强杀残留 `ProxyEnable=1` + 中转已死）**成因完全不同**。

### 现场证据
| 检查项 | 实测 |
|---|---|
| 系统代理 | `ProxyEnable=1` → `127.0.0.1:17890`（**中转是活的**） |
| 端口 | 17890/17891 监听（watchdog PID 18072）、7897（verge-mihomo）、12450（core）、9097 全在 |
| 互斥体 | 存在 → 看门狗在运行；guard.pid 存在 → 守护也在 |
| 经中转 17890 访问 baidu | **000 / SSL 失败**（浏览器打不开的直接原因） |
| 直连 baidu / :7897 baidu | 200 / 200（网络与 Clash 侧都正常） |
| :12450（Sakura） | bing 200、baidu SSL 失败、gstatic **502** → **半死** |
| 日志 18:33:29 | `中转切换: clash -> sakura (另一侧明显更快(需超过1.88倍); Clash=177KB/s, Sakura=487KB/s)`，节点 `[节点选择] 🇹🇼|台湾-IEPL 02` |
| 探测列 | Sakura 长期 `--`（探测一直失败），吞吐却恒定 487KB/s |

### 根因（两层）
1. **直接原因**：节点半死 —— 测速大文件(proof.ovh.net)那条路由还通，真实站点大面积握手失败/被代理 502。中转挂在 Sakura 侧 → 浏览器全量失败。
2. **看门狗没能自救（真 bug）**：
   - 判据只有吞吐与单点延迟；`$curOk = 487 >= min_kbs` ⇒ `$curUsable=true` ⇒ `CurFail` 永远 0，失效切换永不触发；
   - `prefer.return_ratio=0.8`：切回奶云需 `177 >= 487*0.8=390`，永不成立 ⇒ 死锁在坏线上；
   - 探测失败信号（`Sakura=--`）被吞吐数字掩盖（代码里 `$curOk -or ...` 直接短路）。

### 修复（v3.5，6 处）
1. `[WdNet]::RealHealthOne / RealHealth`：用**真实站点**体检。3 站点（gstatic/generate_204、baidu、bing），`拿到响应且 status<500` 才算通；**代理自己返回 5xx(如 502) = 上游坏，不算通**。
2. `config.json` 新增 `health` 块（enabled/every_seconds/min_gap_seconds/timeout_ms/min_ok_ratio/urls）+ `Read-HealthConfig`（支持热加载）。
3. 主循环节流体检：每 30s 或「中转上游失败≥2 次」或「当前侧探测失败」时触发；**当前侧不过就同轮加测另一侧**，让选边在同一轮拿到判决依据。
4. `Update-Relay`：真实连通性作为**最高优先级**证据——当前侧 sick 且另一侧 well ⇒ 立即切边（高于测速门槛/80% 回切比例/出口国别守护）；`curUsable/othUsable/preferUsable` 全部叠加 sick 判定；「切到 sick 侧」的入口逐个加护栏。
5. 节点轮换判据加入 sick：两侧都不通时按 3 次阈值换节点（原来吞吐好看就不换）。
6. 启动首轮体检可**否决测速结论**（日志 `首轮连通性否决`）；状态行新增 `连通 C=x/3 S=y/3`；`WdRelay` 新增 **上游连接失败计数** `UpstreamFails`（浏览器侧故障的直接证据，同时作为体检触发器）。

### 验证
- C# 块单独编译通过（38.6 KB）；单测体检：**Clash 3/3 (2.2s)，Sakura 1/3 (9.4s)**，逐站点结果与 curl 实测吻合。
- 优雅停止旧 v3.4（3s，exit 0，代理已关/端口已释放/state 干净）→ 启动 v3.5：
  `首轮吞吐: Clash=192, Sakura=514 -> 走 sakura` → `真实连通性: Clash=3/3, Sakura=0/3` → **`首轮连通性否决: sakura 只有 0/3 站点可用, 改用 clash`** → 中转自检 531ms → 系统代理接管 → 守护就绪。
- 经 17890 实测：baidu 200 / bing 200 / gstatic 204 / github 200；连续 6 轮状态行稳定在 `用 Clash Verge ★首选`，`连通 C=3/3 S=0/3`。

### 踩坑
- **5xx 不能算"通"**：代理自己返回 502 正是"半死"的典型症状；`WebException` 里拿到 5xx 必须判 false（4xx 才是链路通）。
- 体检有成本：坏线一侧 3 站点要 9~10s。所以只测当前侧，当前侧坏了才加测另一侧（别每轮两侧全测）。
- 排查时写的小工具函数别用 `$args` 当参数名（PS 自动变量），否则 curl 参数被吞。
- 判断"看门狗是否正常"不能只看进程/端口/系统代理：**还要看真实站点是否通**（状态行 `连通` 字段就是为此加的）。
- 版本号：v3.4 → v3.5；README：§1 标题、§6 新增「真实连通性体检」中英双语、§8 顶层配置表 `health.*`、§10 状态行（样例+两个字段）、§11 流量开销、§12 症状表新增「半死节点」行、§13.3 新增 2b 体检断言、变更记录 v3.5、页脚。

## 2026-11-28 19:35 「两个账号用了多少流量」→ 流量查询 + 本机记账 + 脱敏 (v3.6)

**需求**：① 查两个机场账号的流量用量；② 给看门狗加轻量流量记账；③ 文档；④ 脱敏，保证 GitHub 上的内容不含本机敏感信息。

### 关键突破：SakuraCat 用量也能查了
用户给出面板地址 `https://<面板域名>/dashboard`。面板是 **Next.js + Cloudflare**，`/api/v1/*` 全部 403。
从面板前端 JS chunk 里挖出真实调用：`GET /api/user/getSubscribe`（**没有 v1**）。

两个坑：
1. **鉴权头是裸 token**：`Authorization: <jwt>`；加 `Bearer ` 反而 403（`{"success":false,"data":"未登录或登陆已过期"}`）。
2. **机场按 User-Agent 校验**：非 `clash-verge/*` 的 UA 请求订阅地址直接 **404**（防白嫖），奶云同样如此。

交叉验证：面板 API 的 `u/d/transfer_enable` 与订阅地址的 `subscription-userinfo` 头完全一致。

### 查到的用量（2026-11-28 19:40）
| 账号 | 已用 | 总额 | 剩余 | 到期 | 套餐 |
|---|---|---|---|---|---|
| 奶云 MilkCloud | 6.68 GiB | 100 GiB | 93.32 GiB | 2027-08-25 | 包月 |
| SakuraCat | 28.56 GiB | 100 GiB | 71.44 GiB | 无期限 | 中量不限时流量包（用完为止，不可叠加） |

> 结论：SC 是一次性总量，比奶云更"贵"，看门狗"奶云优先"策略正确，不用改。

### 实现（ABCD）
**A. `查流量.cmd` + `traffic.ps1`**
- 双账号额度：奶云走订阅头；SC 走面板 API，失败回退订阅头；面板地址/订阅地址/token 只存 `state\quota_sources.json`（gitignored），输出只显示域名；
- 同时输出本机记账（今日/累计，分侧）；
- 主动发现订阅地址（奶云读 `profiles.yaml`，SC 用客户端 token 换），支持 `-Refresh`。

**B. 本机流量记账（watchdog.ps1）**
- C#：`WdRelay` 新增 `_cUp/_cDown/_sUp/_sDown` + `SetKnownPorts/ClassOf/AddTraffic/Stats`；`CopyOneWay` 增加方向参数，在搬运循环里累加；`WdSocks` 同步（SOCKS5 也计入）；
- 状态行加 `| 今日 C 10.7MB / S 0B`；退出日志 `[STAT] 流量: 本次经中转 …`；
- `state\traffic.json` 每 60 秒原子写（今日 + 累计），启动读回，跨天重置 day 但 total 不重置；强杀最多丢 1 分钟。

**C. 文档**：README 新增 §11「查流量」小节（中英）、§9 文件/state 表、§12 症状 3 行、§13.3 验证 5b、变更记录 v3.6；版本 v3.5→v3.6。

**D. 脱敏**
- `config.json` 的 `C:\Users\admin\AppData\Roaming\...` → `%APPDATA%\...`（3 处）；看门狗新增 `Expand-ConfigEnvPaths`（启动 + 热加载都展开），已验证展开后路径真实存在；
- README §14 新增「脱敏硬规则」表 + 提交前自检命令；
- 工具输出只显示域名，从不打印 token；
- 审计：已跟踪文件与 **14 个历史提交**均无 `state/`、`logs/`、订阅 token、面板 token、uuid、邮箱。

### 验证
- C# 隔离单测：临时中转 18990 → 下载 10,485,760 字节 → Clash 侧记录 `10,507,458`（+0.2% TLS/HTTP 开销），Sakura 侧 0；
- v3.6 实跑：启动 → 经 17890 下载 10MB → 下行增量 11,085,085 字节（含探针 54KB），状态行 `今日 C 10.7MB / S 0B`；
- `查流量.cmd`：2/2 成功，账号额度与本机记账并列输出，exit 0；
- 脱敏自检：6 个 `.cmd` 全 ASCII；敏感模式仅命中文档里的"模式名"，无真实值。

### 踩坑
- **`-Host` 不能做参数名**：与 PowerShell 只读自动变量 `$Host` 冲突（`Cannot overwrite variable Host`），改 `-HostName`。
- edit 工具仍会去掉 BOM：改完 `traffic.ps1` 后 PS 5.1 按 GBK 解析报一堆 `Unexpected token`，补 BOM 即好（老问题，第 N 次）。
- `CopyOneWay` 签名加参数后，`WdSocks` 的两处调用也要同步，否则编译不过。
- 面板 `/api/v1/*`（V2Board 老接口）在该面板全部 403，只能从 JS 里挖新接口。

---

## 2026-11-28 23:30 「浏览器又显示代理有问题」→ 静默强杀复盘 + 守护脱离进程树 (v3.7)

### 现象
- 23:20 用户报浏览器"代理有问题"；查：`ProxyEnable=1 / 127.0.0.1:17890`，但 **17890/17891/7897/12450 全无监听**，看门狗与守护进程都不存在。
- `watchdog_20261128.log` 最后一行 23:15:53 是正常状态行，之后**没有任何** `[STOP]`/`[STAT]`/异常行；`core_clash.out.log` 停在 23:15:59；`guard_20261128.log` 自 19:46:33 后无记录。
- 系统未重启（uptime 1天22小时）、无崩溃/关机/电源事件、无计划任务触发、无 PowerShell 操作日志。

### 定位
- 关键证据：**DSH 自身在 23:16:08 重启过**（当前所有 Harness 进程创建时间均为 23:16:08/09 及之后）。
- 19:46 那只看门狗是我用 `Start-Process '...\启动看门狗.cmd'` 从 DSH（命令运行器）里启动的，因此看门狗 + 两个内核 + 守护（作为子孙/同树）都落在宿主的进程树里。宿主 23:15:5x 退出/重启时整棵树被**静默终止**（`TerminateProcess`，不带 CTRL 事件）→ 关窗处理器 `OnCtrl(2)` 没机会跑 → 注册表残留 `ProxyEnable=1` + 死端口 → 浏览器报代理错误。
- 顺带证伪一个判据：`IsProcessInJob(h, NULL)` 在这台机器上对 explorer/dwm 等**所有**进程都返回 True，没有区分度，不能用来判断"是否被宿主作业收容"。

### 修复（v3.7）
1. **守护进程改用 WMI 创建**（`Invoke-CimMethod Win32_Process Create`）：父进程是 `WmiPrvSE.exe`，不再属于看门狗进程树，宿主重启也活着 → 能兜底还原代理；WMI 创建失败时回退 `Start-Process` 并标注方式。
2. **主循环每分钟巡检守护**（`Test-GuardianAlive`：查 `guard.pid` + 进程存在 + 命令行含 `proxy-guard.ps1`），被杀即重新拉起。
3. **启动时打印进程父链**，父链里出现自动化宿主（Harness/node/Code/python 等）时告警说明风险。
4. **新增 `start-detached.ps1`**：走 WMI 拉起 `启动看门狗.cmd`（独立控制台窗口、父进程 `WmiPrvSE`），先查单实例互斥体，再等到"17890 在听 + 系统代理指向 17890"才返回（最长 180 秒；冷启动约 30~80 秒，原来 60 秒会误报超时）。
5. README：标题/页脚 v3.7、§3 守护与 `start-detached` 说明（中英）、§9 文件表、§12 新增"宿主重启导致代理凭空坏"症状行、§13.1 新增硬规则（禁止从宿主 `Start-Process` 启动）、§13.3 加"守护必须挂在 WmiPrvSE 下"断言与 3.16s 实测、变更记录 v3.7。

### 验证
- 修复代理：`watchdog.ps1 -RepairNetwork` → `ProxyEnable=0`，直达网络恢复。
- 脱离启动：`start-detached.ps1` → exit 0；看门狗 28740/26300 的父链为 `powershell <- cmd.exe`；守护 15012/31020 的父进程 = **WmiPrvSE.exe**（已脱离）。
- **强杀回归**：`Stop-Process -Force` 静默杀看门狗 → 守护 1 秒内发现、**3.16 秒**完成修复（`ProxyEnable=0`、内核被杀、17890/17891 无监听、`state\` 只剩两个缓存），守护日志 `修复子进程结束, 退出码=0`。
- 中转实测：`gstatic/generate_204` 204、`baidu` 200、`bing` 200（204.9KB）。

### 踩坑
- **BOM 必须最后一次补**：我在补过 BOM 后又用 edit 改了两处（删 `InJob` → 换成父链诊断），BOM 再次被剥掉 → PS 5.1 按 GBK 解析 → `-RepairNetwork` 解析失败、守护修复退出码=1、代理没还原。补 BOM 后立刻恢复。这是本轮唯一一次"修复没生效"，教训记为流程硬约束。
- `IsProcessInJob` 无区分度（见上）；`NtQueryInformationProcess(ProcessJobObjectInformation=26)` 在此环境返回 `job=NULL`，也不可靠 → 改用"父进程链"这种可解释证据。
- `Add-Type -MemberDefinition` 里不能写 `using`，必须全限定名。
- `$pid` 是只读自动变量，函数参数不能叫 `-pid`。
---

## 2026-11-28 23:50 「为什么有两个窗口，怎么老是有弹窗」→ 守护进程无窗口化 (v3.8)

### 现象
- 任务栏/Windows Terminal 里有两个窗口：`Proxy Watchdog | 中转 …`（左，正常）和 `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`（右，全黑、空的）。
- 用户反馈"老是弹出来"。

### 定位
- 右窗口 = **异常退出守护** `proxy-guard.ps1` 的控制台。v3.7 为脱离宿主进程树改用 `Invoke-CimMethod Win32_Process Create`，但**没有传任何窗口标志** → 系统给它分配一个可见控制台；本机默认终端是 Windows Terminal，于是表现为多开一个黑窗。
- "老是弹"的原因二连：① 守护每次被重建就弹一个（看门狗 60 秒巡检发现守护消失会重建；23:30→23:33 就重建过一次）；② 我每轮修 bug 的 stop/start 也各弹一个。
- 三种创建方式实测对比（`AttachConsole` + `GetConsoleWindow` + `IsWindowVisible`）：WMI 裸创建 = 可见；WMI + `-WindowStyle Hidden` = 仍创建第二个控制台会话（`OpenConsole` 计数 +1）；**`CREATE_NO_WINDOW` = 无控制台窗口**。
- 顺带发现：WMI 创建的进程 `Win32_Process.CommandLine` 为空 → `Stop-Guardian` 的"命令行含 proxy-guard.ps1"判据识别不到，停止时会残留守护进程（23:44 现场抓到 pid=15228）。

### 修复
1. 内联 C# 新增 `WdSpawn.StartNoWindow()`：`CreateProcess` + `CREATE_NO_WINDOW|CREATE_NEW_PROCESS_GROUP`，SW_HIDE。
2. `Start-Guardian` 首选 `WdSpawn`（无控制台窗口），WMI 降为回退（会多窗口，仅在 CreateProcess 失败时用），日志记录"方式=CREATE_NO_WINDOW(无控制台窗口)"。
3. `proxy-guard.ps1` 的修复子进程（`watchdog.ps1 -RepairNetwork`）改用 `ProcessStartInfo` + `CreateNoWindow=$true`（原来 `& $psExe` 在无控制台的守护里会再分配一个控制台 → 修复时弹窗）。
4. `Stop-Guardian` 增加回退判据：命令行**为空**且进程名 `powershell.exe` 且 PID 来自本项目 `state\guard.pid` → 也认作守护并杀死（防残留）。
5. 巡检日志加"第 N 次"计数，便于发现守护反复死亡。

### 验证
- 启动后：`OpenConsole` 计数 = **1**（只有看门狗）、可见窗口只有 `Proxy Watchdog`、守护 30944/32584 父进程 `powershell.exe`、`窗口可见=False`。
- 强杀回归：`Stop-Process -Force` 杀掉看门狗 → **2.6 秒**自愈（代理还原、内核/端口清理、`state` 清空），修复子进程退出码 0，**过程中可见窗口数始终 = 1**（无弹窗）。
- 经中转实测：gstatic 204 / bing 200。

### 踩坑
- **`-WindowStyle Hidden` 不等于"没有控制台"**：它只是隐藏窗口，控制台会话照建；在 WT 默认终端下仍可能多一个窗口/标签。要真正不弹窗必须 `CREATE_NO_WINDOW`。
- `IsWindowVisible(GetConsoleWindow())` 在 WT 托管的伪控制台下会给出误导结果；用 **`OpenConsole` 进程计数** 判断"有没有多开控制台会话"更可靠。
- WMI 创建的进程在 `Win32_Process.CommandLine` 里可能为空字符串 → 任何"按命令行识别自己人"的逻辑都要有回退判据。
---

## 2026-11-29 14:31 「Watchdog exited … 谁触发的？」→ 看门狗与守护同时被静默杀掉（未定凶，已恢复）

### 现象
- 14:31:14 最后一行正常状态行后，日志**直接断掉**：无 `[STOP]`、无 `[STAT]`、无 `流量: 本次经中转`；控制台停在 `Watchdog exited. All child processes stopped.` + `pause`（`启动看门狗.cmd` 第 6~8 行，任何退出都会打）。
- `state\proxy.owned` 仍在、`ProxyEnable=1` + `127.0.0.1:17890` 但 17890/17891/7897/12450 全无监听 → 浏览器死代理。
- 守护 `guard_20261129.log` 只有 01:39:43 的启动行：**没有任何** "看门狗已正常退出" / "异常消失，检查网络是否需要修复" / "开始修复"。= 守护没走任何退出分支，是被同时杀掉。

### 定位（已排除项）
| 怀疑对象 | 证据 | 结论 |
|---|---|---|
| DSH 宿主重启（v3.7 那次真凶） | `DeepSeek Harness.exe` pid 31176 CreationDate = 11-28 23:52:30，全程未重启；本实例是 WMI 脱离式启动（父链 `powershell.exe(25876) <- cmd.exe(29644)`，cmd 的父 29640 已退 = `cmd /c start` 链） | 排除 |
| 崩溃 / WER | Application 日志 13:00-15:30 无 1000/1002/1026；`Windows Error Reporting` 无记录 | 排除 |
| 内存耗尽 | `Resource-Exhaustion-Detector` 今日无 1003（最近一次是 11-27） | 排除 |
| 计划任务 | 14:20-14:40 只跑了 WpsUpdate + 语言同步 | 排除 |
| 关窗 / 关终端标签 | `WindowsTerminal.exe(8900)` 与 `cmd.exe(29644)` 都还活着（窗口仍在，才显示 `Press any key`） | 排除 |
| 优雅退出路径 | 无 `[STOP]`，`proxy.owned` 未删 → 连 Ctrl+C 的 `CancelKeyPress`（`$e.Cancel=$true` → 走正常收尾）都没发生 | 排除 |
| 守护误判自杀 | 守护无任何日志行，且标记 PID=25876 与 `-ParentPid` 一致 | 排除 |

### 现场唯一活跃的第三方
- **Netmaker 客户端 `netclient.exe` 处于异常自愈循环**：守护进程自己每 ~70 秒执行 `cmd /c winsw restart netclient`（实证链 `netclient.exe(18252) <- cmd.exe(27580) <- winsw.exe(28596)`），WinSW 每次 `Process terminated` + `Found child process <pid> / Stopping / terminated`。
- 14:30:34 公网 IP 变化 `183.36.237.119 → 183.36.237.247`；14:30:38 `restarting netclient due to network change`；14:31:12~15 正在 `Starting firewall… legacy Defender ACL cleanup took 2.6s / firewall FlushAll took 4.45s / WFP ACLs`，期间以每秒 5+ 个 `powershell.exe` 执行 `Get-NetFirewallRule -Group 'Netmaker-ACL' | Remove-NetFirewallRule` 等。
- 时间上我们的两个 `powershell.exe` 正好死在这段 firewall Flush/WFP ACL 重装中间。**但没有任何直接证据**证明是它杀的（`netclient.exe` 里找不到 `taskkill`/`Stop-Process`；它杀的 "child process" 是它自己子进程）。

### 结论（诚实版）
- 定性：**外部一次性静默 `TerminateProcess`（或等价强杀）**，同一瞬间干掉看门狗 + 守护（可能还有内核），无退出事件、无崩溃记录。与 v3.7 那次同类，但这次**不是宿主进程树**的问题。
- 未定性：**具体是哪个进程/工具**。本机没有 Sysmon，也没有开"审核进程跟踪"（4689），事后无法回溯凶手。
- 设计缺口：守护与看门狗同为 `powershell.exe` 镜像；任何"按镜像名批量杀 powershell"或"整组强杀"都会把兜底一起带走 → 兜底对这类事件无效。

### 处置
- 用 `start-detached.ps1` 重新拉起：看门狗 pid 19032（14:57:01），守护 23388，17890/17891/7897/12450 全部监听，系统代理回到 127.0.0.1:17890，经中转 gstatic 204。
- 遗留：旧实例的暂停窗口还在（WT pid 8900 + cmd 29644，自 01:38），按任意键/关掉即可。

### 待办（需用户决定）
1. 开一次**审核进程跟踪**（需管理员）：`auditpol /set /subcategory:"{0CCE9227-69AE-11D9-BED3-505054503030}" /success:enable`，下次同类事件在安全日志 4689 里直接点名凶手。
2. 守护改为**非 powershell 镜像**（`csc` 编译成 `proxy-guard.exe`），可躲过"按名杀 powershell"；对整组强杀仍无解。
3. 顺带修 `proxy-guard.ps1` 头部注释（仍写着 v3.8 的"WMI + `-WindowStyle Hidden`"，实际已是 `CREATE_NO_WINDOW`）。

## 2026-12-01 18:00 macOS 移植：mac/watchdog.py（P0+P1+P2 一次做完）

### 目标与决策
- 收到第三方评估（ADAPTATION.md / PORTING-CHECKLIST.md / config.mac.example.json）。用户决策：Python 单文件、放同一仓库 `mac/`、首版 P0+P1+P2 全做、用户可在真机 Mac 上跑命令并回贴结果。

### 交付
- `mac/watchdog.py`（2256 行）：HTTP 17890 + SOCKS5 17891 中转、探测/吞吐/真实连通性、`Update-Relay` 策略逐条移植、mihomo REST（TCP + unix socket）切节点、国别守护、`networksetup` 备份/接管/还原/死端口修复、flock 单实例、所有权标记自愈、守护子进程（`--guard`）、STOP/Q/信号退出、本机流量记账。
- `mac/config.json`、`mac/README.md`、4 个 `.command` 入口；根 README 加 macOS 版一行；`.gitignore` 加 `__pycache__/`。
- 提交 `6e0e277`，已推送 origin/main。

### 本机验证（Windows + 打包 Python 3.12，不是 mac）
- `py_compile` 通过；自写冒烟测试 13 项全过：中转透传/后端切换、SOCKS5 握手 + CONNECT 透传、按侧记账、配置装载、选边判定（保持偏好 / 明显更快切换 / 当前不可用回切）。
- **未验证**：所有 macOS 专属路径（`networksetup`、`pgrep`/`ps`、unix socket、`open -a`、守护轮询）。

### 待办
1. 用户在 mac 上按 `mac/README.md` §3 逐条验收；先 `python3 watchdog.py --no-sysproxy --run-seconds 60` 干跑。
2. SakuraCat 控制口未实测（`api_port: 0` → 该侧只选边不切节点）；抓到端口后补。

## 2026-12-01 20:00 审 PR #1 并合并：mac 版真机修复（外部贡献者 `3332926041-ctrl`）

- 审法：diff 只动 `mac/`（7 文件，+190/−31），无新增依赖、无外网调用、无凭据；base 是我们的 `df34fd2`，`mergeable=CLEAN`。
- 合并前本地 checkout `pr1`：`py_compile` 通过、13 项冒烟全过；随后 squash 合并为 `eb09199` 并推回 main。
- 采纳的修复（均合理，且多数对应我上一轮标"未验证/不确定"的点）：
  - 退出还原：原值为空时先 `-setwebproxy <svc> "" 0` 再关，清掉残留的 `Server 127.0.0.1 Port 17890`；
  - bypass 只在备份非空时写回（实测写空列表会变成"一个空条目"，networksetup 清不掉）；
  - PAC 纳入备份/接管/还原（PAC 优先级高于固定代理，不关会让部分程序绕过中转口）；
  - 启动失败退避 30/60/120/240/300s，连续 5 次暂停；`wait_side_ports` 可被 Ctrl-C 打断；
  - `.command` 加执行位（644→755）+ 自动探测 python3，修"双击打不开/一闪而过"；
  - SakuraCat 按真机对齐：`proxy_port 12450`、`api_port 39797`（`-ext-ctl`）、`core_exe` 指向 `~/.config/com.vortex.helper/com.vortex.helper`。
- 合并后补两处（本机已过编译+冒烟）：`proxy_current_ok` 增加"PAC 必须关闭"校验；系统代理备份改用 `target_services()`，与 `sysproxy.services` 配置保持一致。
- 真机结论（贡献者，macBook Air / macOS 15.7.4 arm64）：还原前后逐字节一致、强杀后守护 2s 内还原、`WARN=0 ERROR=0`；未验证：Sakura 侧切节点（上游 502）、睡眠唤醒、多网卡。

## 2026-12-02 02:40 Android 控制器（android/watchdog.sh）：只奶云、无 APK、无 root

### 目标与决定
- 用户要“手机上像 PC 一样自动选最快的节点”，随后把范围收窄成“只做奶云内部切换”，并明确指出订阅自带的 `自动选择(url-test)` 判据太垃圾（300 s 才测、只测 204、无吞吐、无冷却、容差 50 ms 乱翻）。
- 决定：不写 APK。现成 mihomo 客户端持有 VPN，Termux 里一个 shell 控制器通过 Clash API 复刻我们的判据。Android 只有一个 VpnService 槽位，PC 上“双内核 + 中转”的结构在手机上不成立。

### 交付
- `android/watchdog.sh`（267 行）：批量延迟（`/group/:name/delay`）→ 候选快 1.5 倍才花流量测吞吐（200 KB range 探针）→ margin 2.0 / 确认 3 轮 / 冷却 600 s / min_kbs 50 / 连续 2 轮超时强切；手点节点后让位 30 分钟；当前选择是分组则直接接管。
- `android/config.json`（只有阈值，无凭证）、`android/README.md`（前提/三步/参数/日志/限制）。
- 根 `README.md` 加 Android 行 + 快速上手块；`.gitignore` 加 `android/.state`、`.state.tmp`、`.secret`、`logs/`。

### 本机验证（PC 的 mihomo，不是手机）
- `bash -n` 通过；`--self-test` 7/7（差 2 倍才切、确认轮数、冷却、吞吐为 0、连续超时、绝对低速线）。
- 对 9097 真实 API 跑 `--once --dry-run`：配置读取、Bearer 鉴权、批量延迟（含 emoji 节点名）、当前节点定位、手动让位分支均正常；连跑两次无状态残留错误。
- 修掉一个 Windows 侧才暴露的问题：`jq -r` 的 `@tsv` 空字段被 `read` 当空白吃掉 + 输出带 CRLF → `[: : integer expected`；改成“一行一值 + `tr -d '\r'`”。
- 200 KB range 探针实测 `size_download=200000`，算法得 83 KB/s（当前节点）；证明 `-r 0-199999` 被服务端接受、`3×` 上限不会误丢。
- **未验证**：手机上客户端差异（控制口默认 9090、secret、`/group/:name/delay` 是否都支持）、MIUI 后台存活。

### 待办
1. 用户在 Redmi 上按 `android/README.md` 先 `--dry-run` 两轮再实跑，把端口/组名差异回填 `config.json`。
2. 真机跑一周后再定 `min_kbs` / `margin`（纸面推算不作数）。
## 2026-12-02 03:35 Android 一键安装器 android/install.sh（把手机端十来步压成一行）

### 目标与决定
- 用户反馈：装手机版要反复截图回话，太麻烦。根因是 agent 没有到手机的通路（只有 MTP 能传文件），每步都得人肉回报。
- 决定：先把剩余动作压成一条命令（A 案）；adb 远程接管（B 案）留给用户决定，未实施。

### 交付
- `android/install.sh`：检查/修复 curl+jq（apt 分支只在缺时走，正常不碰系统包）→ 拉 `watchdog.sh`（`config.json` 默认保留用户改动，`--force-config` 才覆盖）→ 跑自检 → 按 `config.json` 的 `api` 查控制口（200 过 / 401 提示建 `.secret` / 其它报端口不通）→ exec 运行。`--no-run` 只装不跑，其余参数透传。
- 控制口地址不再写死 9090；`watchdog.sh` 的 API 调用与安装器检查都加 `--noproxy '*'`，避免环境里的 `http_proxy` 把 127.0.0.1 请求也代理走。
- `android/README.md` 新增“跑（一条命令）”，原手动流程降级为备选；根 README 的 Android 快速上手换成一行安装器。

### 本机验证（模拟 Termux，非真机）
- `bash -n` 通过。
- 假 apt + 临时 HOME 跑通：拉取、写 config、自检 7/7、控制口 200、参数透传 `--once --dry-run` 并成功进入控制器（打印决策行）。
- 依赖缺失分支：PATH 去掉 jq → 进 apt 分支 → 提示“jq 仍不可用”并退出（符合预期）。
- **未验证**：真机上 `curl | bash` 的完整链路（Termux 里 GitHub raw 可达性、apt 分支耗时）。

### 待办
1. 用户在手机上重跑一行命令，确认 `HTTP=200` 后自动进入运行。
### 续（03:44）start.sh：把日常启动压到「一个字 / 一次点击」
- `android/start.sh`：目录锁防双实例（两个控制器同时翻选择器会打架）+ 7 天自动更新（失败即用现有脚本）+ 参数透传；`install.sh` 一并安装，并在装完写 `.last_update` 避免重复拉取。
- `android/README.md` 新增「日常启动（一个字 / 一次点击）」：别名 `wd` 与 Termux:Widget 两种用法（小组件是静默运行，日志落 `run.log`）；`.gitignore` 加 `.lock`/`.last_update`/`run.log`/`*.new`。
- 实锤的坑：新文件 push 后 `raw.githubusercontent.com` 可能还 404 数十秒（CDN 滞后，API 已经能看到文件）。安装器只会报“下载失败”，重跑一次即可，不会装一半。
- 本机验证：临时 HOME + 假 apt 跑通 `install.sh --once --dry-run` → 拉两个脚本、保留 config、自检 7/7、控制口 200、exec `start.sh` 起控制器；锁存在时再跑一次得到“已在运行”。
- 未验证：Termux:Widget 在 MIUI 上的后台存活与静默日志。

### 续（2026-12-02 20:52–20:55）PR #2 合并 + Redmi 真机验收
- 上游只有 1 个待处理 PR（#2，作者 `t282410t-ctrl`）：`.pid` 验活清残留锁 + 新增 `stop.sh`。合并时改三处：`alive()` 只认 `kill -0`（原实现 grep `/proc/pid/cmdline` 里的目录名，`cd 目录 && bash start.sh` 这种相对路径启动会误判成“残留”，实测会起第二个实例）、删掉 `mkdir` 前多余的 `rm -rf`（破坏原子性，两个并发启动可双双建锁成功）、`--force` 加“可能同时跑两个”的警示。`.gitignore` 补 `android/.pid`，README 补 `stop.sh`/`--force`。
- 真机验收（adb + `run-as com.termux`，这台机器 Termux 是 debuggable，可直接写 app 私有目录）：`--once --dry-run` 判“保”（120ms vs 119ms）；把 `latency_gate_ratio` 降到 1.0 强制走探针 → 69 KB/s vs 149 KB/s（2.16 倍）→ 待确认 1/3；随后两轮候选变化使确认计数归零（防抖符合预期）；把 `margin`/`confirm_cycles` 放松到 1.0/1 跑一轮 → 真实切换 `日本 AnyTLS 04`（175ms/108KB/s）→ `新加坡 AnyTLS 01`（117ms/150KB/s，1.39 倍），客户端选择器确实跟着变，`.state` 落盘。
- `start.sh`/`stop.sh` 真机联测：起实例写 `.lock` + `.pid`；实例在跑时再启动得到“已在运行（pid 4305）”；`stop.sh` 收尾后无进程、无锁，`.state` 保留。
- 坑：`run-as` 下没有 Termux 的 PATH，自检会误报“缺少 curl”，带上 `PATH=/data/data/com.termux/files/usr/bin` 即正常；`run-as com.termux jq` 直接 exec 被 SELinux 拒（`Permission denied`），配置改在本机生成再灌进去；`stop.sh` 的 TERM 大概率“没退”——循环里的 `sleep` 挡住了 trap，3 秒后 KILL 兜底，属正常现象（代码没改，靠 stop.sh 收尾）。
- 更新检查这次真跑了一次（`.last_update` 原本不存在，`now - 0` 必然越过阈值），从 GitHub raw 拉到同版本 `watchdog.sh`（哈希一致），之后 168 小时内不再联网。
### 续（2026-12-02 23:25–23:33）Sakura 侧全灭的真因：DNS 被投毒
- 复查：`S=0/3`、`探测 Sakura` 多数 `--`、吞吐 0，中转永远 `Clash`。面板 API 正常（200）、已用 28.6/100 GB、订阅可拉（109 条、78 KB）。
- 交叉验证：同一份订阅喂 mihomo（`verge-mihomo`，7899/9099）→ 26 个节点有延迟、连续请求 3/4 成功；SakuraCat 的 sing-box 内核吃同一批节点几乎全 `EOF`。所以不是账号/节点/机场的问题，是客户端侧。
- 差异定位在解析：系统 DNS 与 mihomo 的 DoH 对同一节点域名给出不同 IP（如 `Sclass-B1.catcat321.com` → 3.0.182.214 vs 18.139.114.130）。sing-box 配置里的 `dns-local` 组混着 `dns-udp-ten/ali`，UDP 解析最快、返回的却是被投毒的地址，拿毒 IP 连节点 → TLS 被重置。
- 实验：同一份配置、同一内核，只把 DNS 组限制成 DoH/DoT → 12450 从 `502/000` 变成 `200`（0.9–2.2 s）。进一步确认。
- 修复：新增 `Repair-SakuraDns`（剔除 DNS 组里名字带 udp 的解析器，保留 DoH/DoT，幂等），在「抓取后」和「复用缓存前」各调用一次；`cache_days` 的 `[int]` 换成 `[double]`。
- 结果（重启后 2 分钟）：`探测 Sakura=175–246ms`、吞吐 `528KB/s`（Clash 105）、`连通 S=3/3`、出口 `103.172.183.75 SG`，中转自动切到 `SakuraCat:12450`。
- 附带发现：缓存里的端点（`ioioioioioio.com`）与今天订阅里的端点（`tube-cat.com`/`catcat321.com`）**0 重合**——抓取只是让前端把它自己的离线配置再吐一遍，不会真去拉订阅。这一点与全灭无关，但值得记着。

## 2026-12-05 · 控制台叠字（PowerShell 5.1）与启动器切 pwsh

- **用户报告**：`恢复网络` 窗口里整行中文变成 `系系统统代代理理…`，全角标点也双份，`联网自检` 被挤到同一行。此前多次反馈，一直没找到，曾怀疑是文案里的叠字。
- **先排除文案**：对 30 个 `.ps1/.cmd/.md/.json` 做字节级 + 正则扫描，19 处相邻重字全是正常词（明明、往往、双双、"项目目录"）。文件里没有叠字。
- **再排除字符串**：同一 `$Msg` 写入 `logs\restore_*.log`（8 次）与 `logs\watchdog_*.log` 的单份；重定向到文件也是单份。内存里的字符串是对的。
- **拿到现场**：枚举可见窗口发现用户那个窗口是 **Windows Terminal**（`%%Startup` 键不存在，默认终端仍是 conhost）。用 UI Automation 直接读 TermControl 的文本缓冲区：
  看门狗窗口里那段是 `本本机机记记账账(今今日日)`，字符码 `U+672C U+672C`，是**两个真实字符**，并且换行丢失、多行被并成一行；ASCII 部分（`[INFO ]`、`↑254.5MB`）全单份。
- **排除的其它可能**（逐个做实验否掉）：字体缺字形（默认已是 `新宋体`，有字形）、输出码页（chcp 65001 复现不出）、行过长折行（160 汉字 320 格打出来仍干净）、窗口缩放重排（反复缩放仍干净）、脚本内容（用真脚本在新窗口跑干净）。
- **决定性对照**：同机、同终端、同 `chcp 65001`、同一份 `restore-network.ps1` 背靠背各跑一次 —— `powershell.exe`（5.1）**dup=20 复现**，`pwsh`（7.7.0）**dup=0**。
  → 根因是 **PowerShell 5.1 的控制台写入路径把全角字符填进两个单元格**，纯显示问题。
- **改动**：用户选择"只改三个短脚本"（不动看门狗本体）。`恢复网络.cmd` / `停止看门狗.cmd` / `查流量.cmd` 改为
  `set PSEXE=powershell.exe` → `where pwsh.exe` 命中则换成 `pwsh.exe`。两条分支实测：有 pwsh → `SELECTED=pwsh.exe`；无 → `FALLBACK-ALLOWS=powershell.exe`。
- **PS 7 兼容性体检**：6 个 `.ps1` 解析全通过；`config.json` 等 5 个 JSON 解析键数一致；P/Invoke `Add-Type`、互斥体、CIM、注册表正常；
  `traffic.ps1`（完整额度 + 记账输出）、`stop-watchdog.ps1`（6 步全过，代理/`state\` 无副作用）实跑通过。
- **未切看门狗本体**：`watchdog.ps1` 的 44 KB 内联 C# 在 .NET 9 下编译失败，两处——
  `-ReferencedAssemblies @('System.dll','System.Core.dll')` 覆盖了默认引用集导致 `CS1069`（`TcpClient` 在 `System.Net.Sockets`）；
  去掉后 `WebRequest.Create` 的 `SYSLIB0014` 过时告警被当错误。已验证"去掉该参数 + 加 `-IgnoreWarnings`"两边都能编译，但 .NET 9 下的运行时行为（Job Object、端口接管、进程树 kill）没把握，留给用户决定。
- **观察**：排查期间看门狗在 18:57:32 启动后异常结束（日志无 `[STOP]`，`pids.txt` / `proxy.owned` 已清），之后一直未运行；
  系统代理保持 `ProxyEnable=1` + 空服务器（直连）。