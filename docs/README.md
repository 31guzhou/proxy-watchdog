# 文档目录 / docs

本目录存放**随项目一起发布的文档快照**。

This directory holds **documentation snapshots published together with the project**.

> 仓库 / Repository: `https://github.com/31guzhou/proxy-watchdog`（**私有 / private**）


## 1. 使用手册 / User manual

- **`../README.md`** — 中英双语使用手册（15 章）：快速上手、启停、两个入口、选边策略、
  `config.json` 全参数、文件与状态、状态行解读、故障排查、**给 AI agent 的操作手册**、
  安全说明、已知限制。
- **`../README.md`** — bilingual (Chinese/English) manual in 15 sections, including an
  agent-facing chapter with hard rules, verification steps and the code-change protocol.

## 2. 会话工作记录 / Session records — `session-20261127-watchdog/`

| 文件 / File | 内容 / Content |
|---|---|
| `00-INDEX.md` | 会话索引、硬性约束、一句话现状 / session index, hard constraints, one-line status |
| `01-STATUS.md` | 做到哪一步、验证过什么、实测数据 / what was done and measured |
| `02-WORKLOG.md` | 时间线工作日志，含每次改动的原因 / chronological work log with rationale |
| `03-TODO.md` | 待办与改进计划（P1/P2/P3）/ TODO and roadmap |
| `04-HANDOFF.md` | 交接文档：环境事实、文件地图、函数地图、踩坑清单、禁区 / handoff for the next agent |

> ⚠️ **快照说明 / Snapshot notice**
> 这些是 2026-11-27 的**发布快照**。编写期间的工作副本位于
> `D:\exper\_session_20261127_watchdog\`（其中 `00-INDEX.md` 为最新版）。
> 两者内容如有差异，以仓库内快照为准交付，以工作副本为准继续编辑；
> 更新时请把工作副本重新复制到本目录并提交。
>
> These files are a **publish snapshot** dated 2026-11-27. The working copies live in
> `D:\exper\_session_20261127_watchdog\`. When they diverge, this folder is what ships and
> the working copy is what gets edited — re-copy and commit to refresh.

## 3. 不发布的内容 / Not published

`logs\`、`state\` 不入库：`state\clash_core.yaml` 与 `state\sakura_core_cfg.json` 含
**节点明文凭据**。详见 `../.gitignore`。

`logs\` and `state\` are excluded: the two cache files contain **plaintext node
credentials**. See `../.gitignore`.
