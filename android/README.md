# 手机版（Android · Termux）

> **一句话**：手机上的“看门狗”不是一个 APK，而是**现成的 mihomo 客户端持有 VPN** + 本目录一个 shell 控制器。控制器通过客户端的 Clash API 测延迟、测吞吐、翻选择器——不 root、不 tun、不编译。

---

## 它做什么 / 不做什么

| 做 | 不做 |
|---|---|
| 每 60 秒批量测一遍奶云节点延迟（`/group/自动选择/delay`，一次调用拿全组） | 不持有 VPN，不接管流量 |
| 延迟差 1.5 倍以上才花流量测吞吐（每候选 200 KB） | 不管理 Sakura，不做双机场切边 |
| 吞吐差 2 倍、连续 3 轮确认、冷却 10 分钟才切 | 不写系统代理、不动 DNS、不要 root |
| 当前节点超时 2 轮 → 直接切最快节点 | 不注册开机自启，Ctrl+C 即退出 |
| 手动改选节点 → 控制器让位 30 分钟 | 不做后台服务 |

这套参数是 [../config.json](../config.json) 里那套判据的手机版，按手机的网络噪声放宽了：`margin` 1.5→2.0、`confirm` 2→3、`cooldown` 300→600、`min_kbs` 20→50。

---

## 前提（一次性，10 分钟）

1. 手机装一个 mihomo 内核的客户端：**Clash Meta for Android** 或 **FlClash**。
2. 客户端里“添加订阅”，粘贴奶云订阅链接，更新一次。分组里选 `自动选择`（控制器会自动接管，见下）。
3. 客户端设置里打开**外部控制 / External Controller**：
   - 地址 `127.0.0.1:9090`（不同客户端默认端口可能不同，改 `config.json` 的 `api`）
   - 设置一个 secret（可留空）
   - 记下**混合端口**，默认 `7890`（改 `config.json` 的 `mixed_port`）
4. 装 Termux（F-Droid 或 GitHub 版），先把软件源换成国内镜像：`termux-change-repo` → **Mirrors in China**。
5. 跑一次 `termux-setup-storage`，让 Termux 能读 `/sdcard`（离线安装和看日志都要）。

---

## 安装

### 联网安装（首选）

```bash
curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash
```

安装器会检查/修复 `curl` 与 `jq`（含 Termux 那个 openssl 链接坑，只在缺的时候才动 `apt`）→ 拉最新
`watchdog.sh` 与 `start.sh` → 跑 7 条自检 → 按 `config.json` 里的 `api` 检查客户端控制口 → 直接开始运行。
任何一步失败都只打一行带原因的信息然后退出，不会装一半。

参数透传（`-s --` 之后的内容会转给 `watchdog.sh`）：

```bash
... | bash -s -- --no-run           # 只安装，不运行
... | bash -s -- --once --dry-run   # 装完跑一轮干跑再退出
... | bash -s -- --force-config     # 用仓库默认的 config.json 覆盖改过的
```

以后更新控制器，重跑同一行即可；`config.json` 默认**保留本地改过的版本**。

### 直连拉不动 GitHub 时：换镜像

`raw.githubusercontent.com` 在 Termux 里常被掐（`curl: (35)` TLS EOF 或 `(28)` 超时）。换 jsDelivr：

```bash
curl -fsSL https://cdn.jsdelivr.net/gh/31guzhou/proxy-watchdog@main/android/install.sh | bash
```

### 没有外网时：离线安装

USB 把 `watchdog.sh`、`start.sh`、`stop.sh`、`config.json` 四个文件拷到手机共享存储（例如 `/sdcard/phone-apk/`），然后：

```bash
mkdir -p ~/proxy-watchdog
cp /sdcard/phone-apk/watchdog.sh  ~/proxy-watchdog/watchdog.sh
cp /sdcard/phone-apk/start.sh     ~/proxy-watchdog/start.sh
cp /sdcard/phone-apk/stop.sh      ~/proxy-watchdog/stop.sh
cp /sdcard/phone-apk/config.json  ~/proxy-watchdog/config.json
chmod +x ~/proxy-watchdog/*.sh
```

`cp` 报 Permission denied 说明没跑过 `termux-setup-storage`。

离线安装没有自检环节，装完先跑一次 `bash ~/proxy-watchdog/watchdog.sh --once --dry-run` 确认。

---

## 日常命令

| 场景 | 命令 |
|---|---|
| 启动（带单实例锁 + 每 7 天检查一次更新） | `bash ~/proxy-watchdog/start.sh` |
| 设置别名，以后只敲 `wd` | `echo "alias wd='bash ~/proxy-watchdog/start.sh'" >> ~/.bashrc` |
| 启动（无锁、不联网、纯前台） | `bash ~/proxy-watchdog/watchdog.sh` |
| 跑一轮看判定，但不实际切换 | `bash ~/proxy-watchdog/watchdog.sh --once --dry-run` |
| 只验判定逻辑（7 条断言，不联网） | `bash ~/proxy-watchdog/watchdog.sh --self-test` |
| 停止（前台窗口还在） | `Ctrl+C` |
| 停止（后台/小组件起的，没有窗口可 Ctrl+C） | `bash ~/proxy-watchdog/stop.sh`（TERM → 3 秒 → KILL，并清掉锁） |
| 提示“已在运行”但进程其实已经死了 | `bash ~/proxy-watchdog/stop.sh`（新版本启动时也会自动清残留锁） |
| 确认没有实例在跑，仍卡在“已在运行” | `bash ~/proxy-watchdog/start.sh --force`（忽略存活检查，可能同时跑两个，慎用） |
| 解除“手动让位 30 分钟” | `rm ~/proxy-watchdog/.state` |
| 换一份配置跑 | `bash ~/proxy-watchdog/watchdog.sh --config 路径` |
| 验吞吐探针（端口对不对、探针通不通） | 见下 |

探针自检（与控制器内部用的是同一条命令，只取 200 KB）：

```bash
curl -sS -x 127.0.0.1:7890 -o /dev/null -r 0-199999 --max-time 8 \
  -w 'http=%{http_code} size=%{size_download} time=%{time_total}\n' \
  https://proof.ovh.net/files/10Mb.dat
```

期望 `http=206` 且 size 非零。返回 `000` 或连不上，说明 `mixed_port` 与客户端不一致。

**启动顺序固定**：先连客户端的 VPN，再启动控制器。反了也能跑，但第一轮会报“候选组测不出任何节点”。

---

## 日志长什么样

```
[02:31:05] 看门狗·Android 控制器：组=奶云 MilkCloud 候选=自动选择 间隔=60s 倍数=2.0 确认=3轮 冷却=600s
[02:31:12] 当前 日本 Reality 04 152ms（本组最快，保）
[02:32:14] 当前 日本 Reality 04 210ms ｜ 最快 日本 Cloudflare 01 98ms ｜ 保（差距不到 1.5 倍，不测吞吐）
[02:33:16] 当前 日本 Reality 04 210ms ｜ 最快 香港 Cloudflare 01 120ms ｜ 待确认 1/3
[02:36:20] 当前 日本 Reality 04 210ms ｜ 最快 香港 Cloudflare 01 120ms ｜ 待确认 3/3
[02:36:22] 切换 → 香港 Cloudflare 01 120ms/2600KB/s（原 日本 Reality 04 210ms/1100KB/s，2.36 倍）
[02:40:00] 手动选了 美国 Reality 02 —— 控制器让位 1800s
```

切换用的选择器就是订阅里的 `奶云 MilkCloud`，`MATCH` 指向它，所以切完立刻生效。
`--dry-run` 下那句“接管为 xxx（162ms）”只是打印，不会真的改选择器。

---

## 参数（`config.json`）

| 键 | 默认 | 含义 |
|---|---|---|
| `api` / `group` / `candidates_group` | 见文件 | 控制口、被控组、测速候选组（必须有 `exclude-filter`，否则会把“剩余流量”这类假节点当候选） |
| `interval_seconds` | 60 | 主循环间隔 |
| `latency_gate_ratio` | 1.5 | 候选快 1.5 倍以上才花流量测吞吐 |
| `margin` | 2.0 | 吞吐差多少倍才切 |
| `confirm_cycles` | 3 | 连续几轮都占优才切 |
| `cooldown_seconds` / `min_interval_seconds` | 600 / 30 | 两次切换的最小间隔 |
| `min_kbs` | 50 | 绝对低速线，跌破且候选更快就立即切（不等确认） |
| `dead_cycles_to_switch` | 2 | 当前节点连续超时几轮就换 |
| `manual_pause_seconds` | 1800 | 手动改选节点后控制器让位多久 |
| `probe_bytes` / `probe_max_seconds` | 200 000 / 8 | 吞吐探针的字节上限与超时（`--range` 请求，服务端不支持 Range 时靠 `3×` 上限丢弃结果） |

流量账：一轮常规 = 一次延迟 sweep（几 KB）+ 0 次吞吐；只有“候选明显更快”时才测 2 个节点 × 200 KB。按每小时触发 6 次算，约 **2.4 MB/小时**。

---

## 真机实录：故障与处理

### 1. `CANNOT LINK EXECUTABLE "curl": cannot locate symbol "SSL_set_quic_tls_early_data_enabled"`

**原因**：`pkg install curl` 把 libcurl 升到 8.23 而 openssl 还是旧的，动态链接断了。更麻烦的是 `pkg` 自己也调用 curl，坏了就修不动。

**处理**：

```bash
apt update && apt -y full-upgrade && apt -y install curl jq
```

**不要**用 `pkg install curl` 装或修 curl，用 `apt`。

### 2. 拉安装器时 `curl: (35) ... unexpected eof while reading` 或 `(28) Connection timed out`

**原因**：Termux 的出网是直连（没被客户端 VPN 收进去，或被订阅规则判成 DIRECT），`raw.githubusercontent.com` 不可达。

**处理**：走“换镜像”或“离线安装”两节。注意**控制器本身不需要外网**——它只访问 `127.0.0.1:9090`，测速是让客户端去打的；只有 `start.sh` 的每周更新会用到外网，失败也只是打一行然后照常跑。

### 3. `bash: /data/data/com.termux/files/home/proxy-watchdog/start.sh: No such file or directory`

**原因**：没装过，目录不存在。

**处理**：按“安装”一节走一遍。

### 4. 提示“已在运行”，但确认没有第二个窗口

**原因**：上一次是被系统杀掉的（SIGKILL/重启手机），`start.sh` 的 `trap` 只在正常退出和 Ctrl+C 时执行，锁目录 `~/proxy-watchdog/.lock` 和 `.pid` 留了下来。现在的 `start.sh` 启动前会先 `kill -0` 验活，进程不在就自动清锁继续，这一条基本见不到了。

**处理**：还报“已在运行”，说明 `.pid` 里那个 pid 被系统复用给了别的进程，或者确实还有一个实例在跑。先收干净：

```bash
bash ~/proxy-watchdog/stop.sh
```

确有把握没有实例在跑，再用 `bash ~/proxy-watchdog/start.sh --force` 越过存活检查（会同时跑两个控制器，两边轮流切节点，别常态这么用）。不想碰锁也可以直接 `bash ~/proxy-watchdog/watchdog.sh`（无锁、不管单实例）。

### 5. `--dry-run` 打印了“接管为 xxx”，客户端里的选择器没变

**原因**：dry-run 只打印不写 API，属预期行为。

**处理**：不用处理。去掉 `--dry-run` 才会真正 `PUT`。

### 6. `候选组「自动选择」测不出任何节点`

**原因**：客户端的**外部控制**没开；端口或 secret 与 `config.json` 不符；VPN 还没连；或者订阅改版把 `自动选择` 改了名。

**处理**：核对 `config.json` 的 `api` / `candidates_group`；改过名就改这一行。

### 7. 吞吐始终是 0，日志一直“失效或慢到 0KB/s”

**原因**：`mixed_port` 和客户端的混合端口不一致（探针走 `-x 127.0.0.1:$MIXED`），或者探针 URL 被节点拦。

**处理**：跑“日常命令”里那条探针自检；端口不对就改 `config.json`；URL 不通就换 `probe_url` / `probe_url_alt`。

### 8. 切节点时新连接短暂走了候选节点

**原因**：测吞吐需要先切到候选、测完再切回；既有连接不会被掐（订阅没设 `interrupt_exist_connections`），但那一两秒的新连接会走候选。

**处理**：不用处理。介意的话把 `latency_gate_ratio` 调大，减少测吞吐的次数。

### 9. MIUI 十几分钟就把 Termux 杀了

**原因**：系统省电策略清后台。

**处理**：设置 → 应用 → Termux → 省电策略 **无限制**；最近任务里给 Termux **加锁**；屏幕关闭后还要它活着，装 Termux:API 后跑 `termux-wake-lock`（会常驻一条通知）。

### 10. 控制器退出后，网络停在最后一个节点，不会自动换

**原因**：控制器把 `奶云 MilkCloud` 这个**选择器**写成了具体节点，退出后选择器就停在那个节点上，不再跑 url-test。

**处理**：需要自动切换就重启控制器。**不装自启**是本项目的约定，没有开机自动恢复。

### 11. 在客户端里手动挑了节点，控制器 30 分钟不管

**原因**：`manual_pause_seconds`（默认 1800）会让控制器让位，避免和控制器的判断打架。

**处理**：等 30 分钟，或 `rm ~/proxy-watchdog/.state` 立刻恢复。

### 12. 共享存储里的订阅文件

`/sdcard` 下的订阅地址文件（含账号凭据）任何应用都能读，导入成功后应删除。

---

## 验证到哪一步

- **已在真机验证**（Redmi K80 Ultra，奶云 meta `alpha-0455d0d`）：离线安装、`--self-test` 7/7、控制口连通（`127.0.0.1:9090`）、批量延迟 sweep、从 URLTest 分组接管为具体节点的判定、`--once --dry-run` 的完整输出、**吞吐探针实跑**（两条探针各取 200 KB，实测 `69 KB/s` 与 `149 KB/s`）、**真实切换一次**（`日本 AnyTLS 04` → `新加坡 AnyTLS 01`，117ms/150KB/s，1.39 倍，客户端里的选择器跟着变了）、`start.sh` 单实例拒绝第二个实例、`stop.sh` 收尾清锁。
- **未验证**：24 小时持续运行的稳定性、Termux:Widget 在 MIUI 上被杀的频率、手动改选后的 30 分钟让位（这一项只在 PC 侧验过）。

---

## 为什么不是 APK

自研 APK 要多做三件已经存在的事：gomobile 编 mihomo、VpnService 生命周期、通知栏与权限；而且它派生自 GPLv3 客户端，发布就得开源全部改动。这个控制器只依赖客户端已经暴露的 HTTP API，120 行 shell 就把“测速 + 裁决 + 翻转 + 日志”跑完了——**VPN 是客户端的，脑子是控制器的**。