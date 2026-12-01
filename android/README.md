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
| 你手点了别的节点 → 让位 30 分钟 | 不做后台服务 |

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
5. 剩下的不再手动拷文件——用下一节那条命令。

---

## 跑（一条命令）

在 Termux 里只敲这一行：

```bash
curl -fsSL https://raw.githubusercontent.com/31guzhou/proxy-watchdog/main/android/install.sh | bash
```

它自动完成：检查/修复 `curl` 与 `jq`（含 Termux 那个 openssl 链接坑，只在缺的时候才动 `apt`）→ 从仓库拉最新
`watchdog.sh` → 跑 7 条自检 → 按 `config.json` 里的 `api` 检查客户端控制口 → 直接开始运行。
任何一步失败都只打一行带原因的信息然后退出，不会装一半。

参数透传（`-s --` 之后的内容会转给 `watchdog.sh`）：

```bash
... | bash -s -- --no-run           # 只安装，不运行
... | bash -s -- --once --dry-run   # 跑一轮干跑再退出
... | bash -s -- --force-config     # 用仓库默认的 config.json 覆盖你改过的
```

以后更新控制器，重跑同一行即可；`config.json` 默认**保留你改过的版本**。

## 日常启动（一个字 / 一次点击）

`install.sh` 会装好 `start.sh`：它带**单实例锁**（重复点不会跑出两个控制器互相翻）和**每周自动更新**，
所以日常只要启动一次它。

**A. 别名（0 个新 app，设置一次）**

```bash
echo "alias wd='bash ~/proxy-watchdog/start.sh'" >> ~/.bashrc
```

以后开 Termux 敲 `wd` 回车就启动，日志在窗口里（Ctrl+C 停）。

**B. 桌面小组件（零输入，需要 Termux:Widget）**

装 [Termux:Widget](https://github.com/termux/termux-widget/releases)（10.6 MB），然后：

```bash
mkdir -p ~/.shortcuts
echo 'bash ~/proxy-watchdog/start.sh >> ~/proxy-watchdog/run.log 2>&1' > ~/.shortcuts/看门狗.sh
```

桌面长按 → 添加小组件 → Termux:Widget → 选「看门狗」，以后点一下图标就启动。
注意小组件是**后台静默运行**（没有窗口），日志落在 `~/proxy-watchdog/run.log`，
想看就 `tail -f ~/proxy-watchdog/run.log`。

## 手动跑（不用安装器）

```bash
cd ~/proxy-watchdog
echo '你的secret' > .secret        # 客户端没设 secret 就跳过这行
bash watchdog.sh                   # 前台跑，Ctrl+C 退出
```

别的入口：

```bash
bash watchdog.sh --self-test   # 只验判定逻辑（7 条断言，不联网）
bash watchdog.sh --once        # 只跑一轮，看日志
bash watchdog.sh --dry-run     # 只算不切，先观察几轮再实跑
```

secret 也可以走环境变量：`WATCHDOG_SECRET=xxx bash watchdog.sh`。

---

## 日志长什么样

```
[02:31:05] 看门狗·Android 控制器：组=奶云 MilkCloud 候选=自动选择 间隔=60s 倍数=2.0 确认=3轮 冷却=600s
[02:31:12] 当前 日本 Reality 04 152ms（本组最快，保）
[02:32:14] 当前 日本 Reality 04 210ms ｜ 最快 日本 Cloudflare 01 98ms ｜ 保（差距不到 1.5 倍，不测吞吐）
[02:33:16] 当前 日本 Reality 04 210ms ｜ 最快 香港 Cloudflare 01 120ms ｜ 待确认 1/3
[02:36:20] 当前 日本 Reality 04 210ms ｜ 最快 香港 Cloudflare 01 120ms ｜ 待确认 3/3
[02:36:22] 切换 → 香港 Cloudflare 01 120ms/2600KB/s（原 日本 Reality 04 210ms/1100KB/s，2.36 倍）
[02:40:00] 你手动选了 美国 Reality 02 —— 控制器让位 1800s
```

切换用的选择器就是订阅里的 `奶云 MilkCloud`，`MATCH` 指向它，所以切完立刻生效。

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
| `manual_pause_seconds` | 1800 | 你手点节点后控制器让位多久 |
| `probe_bytes` / `probe_max_seconds` | 200 000 / 8 | 吞吐探针的字节上限与超时（`--range` 请求，服务端不支持 Range 时靠 `3×` 上限丢弃结果） |

流量账：一轮常规 = 一次延迟 sweep（几 KB）+ 0 次吞吐；只有“候选明显更快”时才测 2 个节点 × 200 KB。按每小时触发 6 次算，约 **2.4 MB/小时**。

---

## 已知限制

1. **MIUI 会杀后台**：Termux 要在通知栏开“获取唤醒锁 / wake lock”，否则几分钟就没了。控制器死了不会断网，只是退回客户端自己的 url-test。
2. **测吞吐时会短暂把流量导到候选节点**：探测要先切过去，测完切回来。既有连接不会被掐（订阅没设 `interrupt_exist_connections`），但那一两秒的新连接会走候选。
3. **不管 Sakura**：奶云额度用完就断（国内规则仍直连）。要兜底得回 PC。
4. **候选组写死在配置里**：订阅改版把 `自动选择` 改名后，控制器会报“候选组测不出任何节点”并停下——不会乱切，但需要你改一行 `candidates_group`。
5. **未在真机验证**：本文的参数与 API 调用在 PC 的 mihomo 上验过（批量延迟、单点延迟、`PUT` 切换、200 KB 探针），手机端的客户端差异（端口、secret、是否支持 `/group/:name/delay`）需要你实机跑一次 `--once` 确认。

---

## 为什么不是 APK

自研 APK 要多做三件已经存在的事：gomobile 编 mihomo、VpnService 生命周期、通知栏与权限；而且它派生自 GPLv3 客户端，发布就得开源全部改动。这个控制器只依赖客户端已经暴露的 HTTP API，120 行 shell 就把“测速 + 裁决 + 翻转 + 日志”跑完了——**VPN 是客户端的，脑子是我们的**。