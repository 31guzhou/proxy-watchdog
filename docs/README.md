# 文档目录 / docs

本目录存放**随项目一起发布的文档快照**。

This directory holds **documentation snapshots published together with the project**.

> 仓库 / Repository: `https://github.com/31guzhou/proxy-watchdog`（**公开 / public**）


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

> ⚠️ **维护说明 / Maintenance note**
> 本目录就是**唯一有效版本**，直接用 `提交推送.cmd` 提交即可。
> 2026-12-05 起 `提交推送.cmd` **不再从 `D:\exper\_session_20261127_watchdog` 同步**，
> 那个目录是 2026-11-27 时期的旧工作副本，已停用；如遇内容不一致，一律以本目录为准。
>
> This folder is **the only authoritative copy**; commit it with `提交推送.cmd`.
> Since 2026-12-05 the launcher **no longer syncs** from
> `D:\exper\_session_20261127_watchdog` (a legacy working copy from 2026-11-27).
> If they ever diverge, this folder wins.

## 3. 不发布的内容 / Not published

`logs\`、`state\` 不入库：`state\clash_core.yaml` 与 `state\sakura_core_cfg.json` 含
**节点明文凭据**。详见 `../.gitignore`。

`logs\` and `state\` are excluded: the two cache files contain **plaintext node
credentials**. See `../.gitignore`.
