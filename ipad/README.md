# iPad 版（iPadOS · Python 单文件）

> **一句话**：iPadOS 不是 macOS——没有 shell、没有 `networksetup`、没有常驻脚本、没有 Termux。所以这里不是一个系统服务，而是**一个单文件 Python 控制器**，关掉就跑在 **a-Shell / iSH** 里，只通过客户端暴露的 Clash API 测延迟、测吞吐、翻选择器。

判据与 [android/watchdog.sh](../android/watchdog.sh) **逐条一致**：批量延迟 sweep、候选快 1.5 倍才花流量测吞吐、吞吐差 2 倍 + 连续 3 轮确认 + 冷却 10 分钟才切、当前节点连续超时 2 轮直接切、手动改选让位 30 分钟。只有奶云，不动 Sakura；无自启。

---

## 能不能用：先确认三件事

这套代码在**控制口这一侧已经验证过**（对真实 mihomo 1.19 跑通，见文末），能不能在 iPad 上跑起来取决于三件本机条件：

1. **客户端要暴露 Clash 兼容 API**：至少要有
   `GET /proxies`、`GET /group/:name/delay`、`PUT /proxies/:group`。
   设置里通常叫“外部控制 / HTTP API / 远程控制”。**不提供的客户端用不了**（多数 iOS 客户端不提供，此时只能用客户端自带的 url-test / fallback 组）。
2. **a-Shell（或 iSH）能访问那个 127.0.0.1 端口**。iOS 上跨应用访问 loopback 未验证；iSH 是虚拟机，`127.0.0.1` 指向虚拟机内部，**默认连不到宿主机的客户端**。
3. **接受 iOS 的后台冻结**：切到别的 app 后几秒进程就被挂起，不存在 `termux-wake-lock` 那种保活。实际用法是前台跑着 a-Shell，屏幕别锁。

---

## 安装

1. App Store 装 **a-Shell**（自带 Python 3）。
2. 把本目录（`watchdog.py` + `config.json`）拷进 a-Shell 的 `~/Documents/ipad/`。
3. 按客户端实际值改 `config.json`：`api`（端口）、`secret`（有就填）、`group`、`candidates_group`、`mixed_port`。

跑一次自检（不联网、不碰客户端）：

```bash
cd ~/Documents/ipad && python3 watchdog.py --self-test
```

---

## 命令

| 场景 | 命令 |
|---|---|
| 主循环（Ctrl+C 退出） | `python3 watchdog.py` |
| 只跑一轮，看判定 | `python3 watchdog.py --once` |
| 干跑一轮，不实际切 | `python3 watchdog.py --once --dry-run` |
| 只验判定逻辑（7 条断言） | `python3 watchdog.py --self-test` |
| 换配置 | `python3 watchdog.py --config 路径` |
| 停 | `Ctrl+C` |

secret 的优先级：`WATCHDOG_SECRET` 环境变量 → `config.json` 的 `secret` → 同目录 `.secret` → `~/.proxy-watchdog/secret`。

---

## 参数（`config.json`，与 Android 版同名同义）

| 键 | 默认 | 含义 |
|---|---|---|
| `api` / `secret` | `http://127.0.0.1:9090` / 空 | 客户端控制口 |
| `group` / `candidates_group` | `奶云 MilkCloud` / `自动选择` | 被控的选择器、测速候选组 |
| `mixed_port` | 7890 | 客户端混合端口，吞吐探针经它出去 |
| `interval_seconds` | 60 | 主循环间隔 |
| `latency_gate_ratio` | 1.5 | 候选快 1.5 倍以上才测吞吐 |
| `margin` | 2.0 | 吞吐差多少倍才切 |
| `confirm_cycles` | 3 | 连续几轮占优才切 |
| `cooldown_seconds` / `min_interval_seconds` | 600 / 30 | 两次切换最小间隔 |
| `min_kbs` | 50 | 绝对低速线，跌破且候选更快就立即切 |
| `dead_cycles_to_switch` | 2 | 当前节点连续超时几轮就换 |
| `manual_pause_seconds` | 1800 | 手动改选后让位多久 |
| `probe_bytes` / `probe_max_seconds` | 200000 / 8 | 探针字节上限与超时（`Range: bytes=0-199999`） |

流量账：一轮常规只有一次延迟 sweep（几 KB）；只有候选明显更快时才测 2 个节点 × 200 KB，约 2.4 MB/小时。

---

## 故障处理

| 症状 | 原因 | 处理 |
|---|---|---|
| `控制口返回 401` | secret 不对 | 改 `config.json` 的 `secret` 或写 `.secret` |
| `连不上控制口 http://127.0.0.1:9090` | 客户端没开 / 没开外部控制 / a-Shell 连不到该端口 | 先确认客户端里那个开关；iSH 里要改成宿主机地址 |
| `候选组「自动选择」测不出任何节点` | 组名不符 / 订阅改版 / VPN 没连 | 核对 `candidates_group`；先 `--once` 单跑 |
| 吞吐恒为 0，反复“失效或慢到 0KB/s” | `mixed_port` 与客户端不一致，或探针 URL 被拦 | 改 `mixed_port`；换 `probe_url` / `probe_url_alt` |
| 跑到一半没动静了 | iOS 把 a-Shell 挂起了 | 前台跑，屏幕常亮；别切到别的 app |
| `dry-run` 打了“接管为 …”但选择器没变 | 干跑只打印不写 API | 去掉 `--dry-run` |

---

## 已验证 / 未验证

**已验证**（在 PC 上对真实 mihomo `v1.19.33`，走同一套 HTTP API）：

- `--self-test` 7/7；
- 批量延迟 sweep（一次调用拿全组，161ms / 46ms 这类结果正常解析）；
- 最优节点判定与 1.5 倍门槛（“差距不到 1.5 倍，不测吞吐”）；
- 200 KB `Range` 探针经客户端混合端口出去：`http=206`、`size=200000`、约 90 KB/s；
- 配置文件带 BOM 也能读（Windows 记事本保存的 JSON）。

**未验证**（iPad 侧，需要实机确认）：

- a-Shell 能否访问客户端暴露的 127.0.0.1 控制口；
- 目标客户端是否真的提供 Clash 兼容 API；
- iOS 后台冻结对主循环的实际影响；
- 一次真实切换。

---

## 为什么没有 iPad 原生版

iOS/iPadOS 上能常驻的只有 Network Extension（VPN 客户端本体），第三方 app 不能装 mihomo 二进制、不能改系统代理、不能起守护进程；而要写一个带 mihomo 的 Network Extension，就得自己打包 GPLv3 内核并上架。所以 iPad 上能复用的只有客户端已经暴露的那一层 API——**VPN 是客户端的，脑子是这个脚本**。