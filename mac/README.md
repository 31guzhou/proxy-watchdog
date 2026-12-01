# proxy-watchdog · macOS 版

Windows 版 `watchdog.ps1` 的 Python 移植：两个代理客户端（Clash Verge / SakuraCat）各自测速，
谁快就走谁；真实站点打不开时保网优先；可自动切节点、防国内出口；接管 macOS 系统代理，
退出/崩溃自动还原。

- 只依赖 macOS 自带 `python3`、`networksetup`、`lsof`、`pgrep`、`ps`，不需要装任何包。
- **不自启**：手动开、手动关。不装 LaunchAgent，不开 TUN，不用 sudo。
- 前台运行，这个终端窗口就是看门狗。

## 1. 用之前，先改两个客户端（必做）

| # | 在哪 | 做什么 |
|---|---|---|
| 1 | Clash Verge → 设置 | 关 **系统代理**、关 **TUN**、关 **代理守卫**（这三项会和看门狗互相改写，形成每 10 秒来回打架） |
| 2 | SakuraCat → 设置 | 本地代理端口从 `7897` 改成 **`12450`**（默认和 Clash 的 mixed-port 硬冲突；不要用 `7898`——Clash 的 `config.yaml` 里 `socks-port: 7898` 已占用） |
| 3 | 两个 App | 都不要设开机自启 |

## 2. 首次运行

```bash
cd mac
chmod +x *.command watchdog.py
python3 watchdog.py            # 前台运行；按 Q 或 Ctrl-C 退出
```

建议先干跑一次（不接管系统代理，只验证测速/选边/节点）：

```bash
python3 watchdog.py --no-sysproxy --run-seconds 60
```

## 3. 验收（逐条复制执行）

```bash
# 中转层
curl -x http://127.0.0.1:17890 -o /dev/null -w '%{http_code}\n' http://www.gstatic.com/generate_204   # 期望 204
curl -x http://127.0.0.1:17890 -o /dev/null -w '%{http_code}\n' https://www.bing.com                   # 期望 200

# 系统代理已被接管(应显示 127.0.0.1 / 17890)
networksetup -getwebproxy Wi-Fi; networksetup -getsecurewebproxy Wi-Fi

# SOCKS5 中转
curl --socks5-hostname 127.0.0.1:17891 -o /dev/null -w '%{http_code}\n' https://www.bing.com

# 退出后系统代理必须逐字还原(与启动前对比)
networksetup -getwebproxy Wi-Fi

# 强杀看门狗 -> 守护进程应在 2 秒内还原系统代理
kill -9 <watchdog PID>; sleep 3; networksetup -getwebproxy Wi-Fi

# 节点切换后组里的 now 应变化
curl --unix-socket /var/run/clash-verge-service/users/501/verge-mihomo.sock http://localhost/proxies | python3 -m json.tool | head
```

## 4. 入口

| 文件 | 用途 |
|---|---|
| `启动看门狗.command` | 前台启动（双击，在 Terminal 里跑） |
| `停止看门狗.command` | 写 STOP 标志，等退出并还原代理 |
| `恢复网络.command` | 网络异常时手动还原系统代理 |
| `查流量.command` | 打印本机记账（经中转的字节，不是账号总额） |
| `watchdog.py` | 全部逻辑；`--repair-network` / `--stop` / `--traffic` 是子命令 |

状态与日志都在 `mac/state/`、`mac/logs/`（已 gitignore）。所有权标记 `state/proxy.owned`
在异常退出后用于自愈还原。

## 5. 配置要点（`config.json`）

- `relay_port` / `socks_port`：中转口，默认 17890 / 17891。
- `clash.api_unix`：Clash Verge service 模式的控制口是 **unix socket**（TCP 9097 不监听）。
  文件存在时优先用 socket；否则用 `api_base` 的 TCP。
- `sakura.api_port: 39797`：实测 SakuraCat 的内核由 `~/.config/com.vortex.helper/com.vortex.helper`
  以 `-ext-ctl 127.0.0.1:39797` 启动（端口固定、无 secret），该侧因此也能切节点。
  填 0 则降级为"只参与选边"。注意：**App 启动后要在界面里点"连接"**，否则 core 在跑但出口 502。
- `sakura.core_exe`：真实内核是上面那个 helper（不是 App 包里 `Resources/binary/darwin/arm64/core`），
  App 被强杀后 helper 约 6 秒自行退出；若残留，看门狗按此路径清理。
- `sysproxy.services`：`"auto"`（默认）= 所有启用的网络服务；也可写 `"Wi-Fi"` 或
  `["Wi-Fi","Thunderbolt Bridge"]`。写了但不存在/已禁用的服务会被忽略（日志提示一次）。
- `sysproxy.bypass`：默认空串 = 不动系统的 bypass 列表；填了才设置。退出时**只有备份里原本非空才写回**
  （写空列表会变成"一个空条目"，`networksetup` 清不掉，实测不可逆）。
- **PAC（自动代理配置）**：接管时会备份并临时关闭（`-getautoproxyurl` / `-setautoproxystate`），
  退出按备份还原状态。PAC 优先级高于固定代理，不关会让部分程序绕过中转口。
  运行期间每轮还会校验 PAC 是否被客户端重新打开，开了就纠正（日志 `检测到系统代理被改动`）。
- `launch_mode`：mac 上只支持 `gui`（让 App 自己带内核；core 模式相关代码未移植）。
- `geo.avoid_domestic_exit`：另一侧出口被判为国内时，当前侧可用就不切过去。

## 6. mac 与 Windows 的行为差异

- **CLI 工具不读系统代理**：`git`/`npm`/`pip` 需要显式 `HTTPS_PROXY=http://127.0.0.1:17890`，
  `curl` 需要 `--proxy`。Windows 版靠 WinINet 全局生效，这里没有等价物。**不要**把它设成全局环境变量
  （DSH 等程序走它时，一旦看门狗停了会连模型调用一起断）。
- **多网卡/切换 Wi-Fi**：`networksetup` 是按网络服务设置的，看门狗每轮校验并重设（`Wi-Fi`、`Thunderbolt Bridge` 等）。
- **SakuraCat 是 Electron 壳 + 独立 core**：App 崩溃 core 可能残留，切侧时会按 `core_exe` 一起清。
- **不要改 `config.yaml` 的 `secret:`**：service 模式会重写它，白忙；要密钥就在 Verge UI 里设。

## 7. 安全

- `~/Library/Application Support/sakuracat/vortex.json` **明文存着账号密码和订阅 token**：
  不要打印、不要提交、建议 `chmod 600`。
- 本仓库的 `state/`、`logs/` 已排除；`config.json` 里不写订阅链接、token、uuid、邮箱。
- 看门狗日志只出现节点名与端口，不出现密码。

## 8. 出问题一键回滚

```bash
# 关掉所有网络服务的代理开关(最粗暴、最可靠)
networksetup -listallnetworkservices | tail -n +2 | sed 's/^\*//g' | grep -v '^\s*$' | while IFS= read -r s; do
  networksetup -setwebproxystate "$s" off        >/dev/null 2>&1
  networksetup -setsecurewebproxystate "$s" off  >/dev/null 2>&1
  networksetup -setsocksfirewallproxystate "$s" off >/dev/null 2>&1
done
curl -sI http://www.baidu.com | head -1
```

## 9. 已验证 / 未验证

本轮由贡献者在 macBook Air（macOS 15.7.4 arm64）实测：中转 17890/17891、系统代理接管与还原（含 PAC/bypass，
启动前后逐字节一致）、强杀后守护 2s 内还原、`--stop` / `--traffic` / `--repair-network`、双侧测速与选边、
节点轮换、出口国别、本机流量记账。
未验证：SakuraCat 侧的节点切换（本次运行期间其上游 502，只验证了降级）、睡眠唤醒后的重新接管、
多网卡（本机只有 Wi-Fi 与 Thunderbolt Bridge）。
- SakuraCat API 端口实测为 39797（重启后不变），见 §5；`allow-lan` 默认 **true**（代理监听 `*:12450`），
  在公共 Wi-Fi 上建议在 App 设置里关掉"允许局域网连接"。
- 守护进程用 `kill -0` 等价物（`ps -p ... -o stat=`）判断父进程，僵尸进程按已死处理。