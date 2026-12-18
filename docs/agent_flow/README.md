# AI-Huma 多 Agent 协作与评审流程

> 角色分工：**Owner**（负责人，定方向并审批 `Ready-to-Merge`）· **Coordinator**（AGY 主对话，保持轻上下文，只管派活、调用 `Reviewer` 与汇报）· **Worker**（Gemini 20x 并行子代理：`explorer` / `rtl` / `merger`，在独立 worktree 执行任务）· **Reviewer**（Codex Plus 只读评审官，遵循 `APPROVE-with-nits` 宪章把守关键放行闸门）。

## 1. 组件清单

| 文件 | 职责 |
|---|---|
| [REVIEW_POLICY.md](REVIEW_POLICY.md) | `Reviewer`（Codex）防御性审查宪章（关键路径红线、面积适度放宽、1RW 底线、`Fast-Track` 5 条硬准入） |
| [verdict_schema.json](verdict_schema.json) | `codex exec --output-schema` 强制结构化 JSON 裁决契约 |
| [../READY_TO_MERGE.md](../READY_TO_MERGE.md) | `Ready-to-Merge` 待批队列（所有改周期/微架构改动经 `Reviewer` G3 放行后入队待 `Owner` 批复） |
| 本地集群调度脚本（未入库） | 集群节点互斥锁（`sim` vs `synth` 互斥、大综合独占、全集群 DC 并发上限）与一键远程门禁调度，见 [scripts/agent_flow/README.md](../../scripts/agent_flow/README.md) |
| `scripts/agent_flow/packet_builder.py` | 从 git diff（含完整内嵌 unified diff 与候选 SHA 核验）、DC QoR/`--extra-qor`/`paths_top.json`（含具体起终点）、SPEC06 与门禁日志直采客观证据生成自包含 `review_packet.md` |
| `scripts/agent_flow/call_codex_review.sh` | 只读调用 `codex exec -s read-only`（通过 `CODEX_BIN` 或 `local.env` 解析路径），含串行锁、2 轮熔断与限额优雅挂起 |

## 2. 配套 SMIC 12nm 高速真实 DC 综合路径

| 场景 | 脚本路径 | 耗时 | 用途 |
|---|---|---|---|
| **粗筛 / 面积** | `rtl/scripts/fast_ppa.sh --tier 0\|1` | 秒级 ~ 5 min | SRAM 宏估算、面积裁剪、≥10 级大跨度快筛（**不用于精细关键路径判据**） |
| **边界抽取** | `rtl/scripts/extract_char.tcl` + `extract_paths.tcl` | ~2 min | 从紧约束基线 `.ddc` 导出单块/跨边界 Cluster 的真实 `*_char.tcl` 与白盒热点 JSON |
| **Tier 2c（日常主力）** | `rtl/scripts/fast_ppa.sh --tier 2c`（`run_tier2c_dc_local.sh`，**4 核标准 `compile_ultra`，不加 `--fast`**） | 5–35 min（4 核可并行 4 路） | 仅重编脏子模块/Cluster，强制 `CHAR_TCL_MISSES=0`，同约束 Apples-to-Apples 对比关键路径 |
| **Tier 2b（全局拼装）** | `rtl/scripts/fast_ppa.sh --tier 2b --base-ddc ... --replace ... --pt-only` | **~3 min** | 通用 `.ddc` 换血拼装 + PrimeTime CCS 全局 STA，作为 `Reviewer` G3 关键路径放行依据 |
| **Nightly 签核** | 全量 `dc-ultra`（带 `set_ungroup false` 子模块接缝） | 夜间后台 | 每日兜底全核签核，并刷新次日基线 `.ddc` 与 `*_char.tcl` |

## 3. 协作架构图（Coordinator 中心化调度）

```mermaid
flowchart TD
    O["Owner (负责人)：定方向 / 批复 Ready-to-Merge"]
    CO["Coordinator (AGY 主对话)：轻上下文，只管派活、送审、汇报"]
    W["Worker ×N (Gemini 20x)：explorer / rtl / merger，独立 worktree 执行"]
    R{"Reviewer (Codex Plus 只读)：packet_builder 直采证据 -> JSON 裁决"}
    FT["Fast-Track：0-cycle 纯增益 -> 派 merger Worker 串行合入本地 main"]
    YM["Ready-to-Merge：改周期/微架构 -> 写入 READY_TO_MERGE.md"]

    O <-->|"极简汇报 / 下达方向"| CO
    CO -->|"1. 派活 / 转发 Blocker 返工"| W
    W -->|"2. 干完交 5 行结单 (路径+指标)"| CO
    CO -->|"3. 统一调 Reviewer 送审 (控额度/2轮熔断)"| R
    R -->|"REVISE (打回整改)"| CO
    R -->|"APPROVE (Fast-Track)"| FT
    R -->|"APPROVE (Ready-to-Merge)"| YM
    FT -. "一行战报" .-> O
    YM -. "等你拍板" .-> O
```

> **核心纪律（为什么由 `Coordinator` 统一调用 `Reviewer`，而不让 `Worker` 自己调）**：
> 1. **防遗忘与防失控**：`Worker` 干完调试上下文已较满，容易漏调 `Reviewer` 或反复送审耗尽 Plus 额度；
> 2. **保持 `Coordinator` 轻上下文**：`Coordinator` 不直接读大段 RTL 或长日志；`Worker` 仅回 5 行结单（分支/worktree、改了啥、门禁日志路径、DC 报告路径、3 个自查风险点），由 `packet_builder.py` 直接从磁盘直采证据打包，`Coordinator` 只收 10 行 JSON 裁决；
> 3. **额度与熔断统一管控**：`Coordinator` 控串行队列、单关最多 2 轮返工（超轮 `exit 76` 升级 `Owner`），必要时先派短命免费预审 `Worker` 扫低级错误再送 `Reviewer`。

## 4. 标准闸门流转（精简防重口径）

1. **G0（纯 `explorer` Worker，0 次 `Reviewer` 消耗）**：多 worktree 跑 TMA + 论文调研 + Oracle 理想上限，收益不够直接写负面 `EXP-xxx` 归档。
2. **G2（`Reviewer` 铁关：准不准动 RTL）**：`explorer` 完成硬件忠实 `trace-model` + **1 次** SPEC06 386（若 G1 已无开关实测可直接复用）+ 时序早筛 → `Coordinator` 跑 `packet_builder.py --gate G2` → `call_codex_review.sh --gate G2`。*(纯 0-cycle 或纯时序切拍优化跳过 G2 直进阶段 3。)*
3. **G3（两段式防重放：`先代码/等价快审，后单侧重 DC`）**：
   - **Stage 1（代码、等价与 3–5 分钟子模块局部 DC 快检）**：`rtl` Worker 在独立分支本地 commit，跑完 `doc_lint`、`lint`、改动子模块独立等价对拍+故障注入、`fm_gate 78/78` 与 **3–5 分钟改动子模块独立 DC**（证明新逻辑/目标墙达标）→ `Coordinator` 先调 **30 秒 Codex 代码/等价快审**，提前拦截角落 bug 或漏测，避免白跑 1–2 小时大模块 DC！
   - **Stage 2（复用基线、只跑单侧 `*_new` 大模块 DC）**：`main` 各大模块权威 Tier 2c DC 结果固定归档在 `$CLUSTER_DATA_DIR/dc_baselines/main_blocks/<block>/`（含 `MANIFEST.md`、`*_char.tcl`、`qor.rpt`、`paths_top.json`、`timing_summary.txt`）。**严禁 Worker 重复综合 `*_base`**——直接复用同约束归档基线、**仅跑 1 次 `*_new`**，再送 Codex G3 终审：
     - `verdict == APPROVE && fast_track_eligible == true` → 派 `merger` Worker 串行 rebase 复验，走 **`Fast-Track`** 合入本地 `main`（不自动 `git push`）；
     - `verdict == APPROVE && fast_track_eligible == false` → 写入 [../READY_TO_MERGE.md](../READY_TO_MERGE.md) 等 `Owner` 批复；
     - `verdict == REVISE` → `Coordinator` 将 `blockers` 转发原 `Worker` 整改，最多再审 1 轮（第 2 轮仍不过熔断升级 `Owner`）。
   - **SPEC06 386 全量次数硬红线**：
     - 微架构增益改动：G2 跑 **1 次** + 合入 `main` 后按批次统一刷新 **1 次**；R2 仅修角落 bug 且 `ref_cycles 78/78` 零变化时 **0 次重跑 SPEC06**；
     - 纯 0-cycle 优化：**0 次 SPEC06**；
     - 冷路径时序切拍（如 Wave 3/4）：单模块开发期 **0 次 SPEC06**，合入波次集成支后统一跑 **1 次**。

## 5. 多模块波次合批模式（Wave-Batched Flow，适用于 0-cycle 与冷路径时序波次）

当同一波次存在多个**正交模块**优化（含纯 0-cycle 重构或冷路径 1-cycle 时序切拍，如 1.0 GHz 提频 Wave 3/4）时，彻底杜绝每个模块重复跑 `*_base` DC、Linux 26 窗、SPEC06 386 与整顶层 DC，采用**开发期局部验墙 + 合批后一次全量签核**模式：

1. **开发期并行（各模块独立 worktree，快速局部验证）**：
   - 先查基线 `*_char.tcl` 与 `tmp/timing_1ghz_audit/report.md` 锁定精确墙与晚到外部输入端口；
   - **局部验证四件套**：① 定向等价对拍（`tests/<mod>_*eq` + 故障注入）与 `doc_lint`/`lint`；② `fm_gate 78/78`（与本分支 `ref_cycles.txt` 0 差）+ `soc_gate`；③ **3–5 分钟改动子模块独立 DC + 逐墙 STA 核查**（证明本模块每堵目标墙 `< 0.90 ns`）；④ 如需模块级 Tier 2c，**严格复用 `$CLUSTER_DATA_DIR/dc_baselines/main_blocks/` 基线、只跑 `*_new`**（不跑 `*_base`、不跑重复 Linux 26 窗、不跑重复 SPEC06 386、绝不跑整核 Top DC）；
   - 先过 **30 秒 Codex 代码/等价快审**，再收尾模块局部验证。
2. **波次合批与一次性整核验证**：
   - 本波次全部正交模块局部达标后，统一合入同一波次集成支（`exp/wave-<N>` + `rtl/wave-<N>`）；
   - **仅跑 1 遍**整核全套门禁：`doc_lint` + 全仓 `lint` + `fm_gate 78/78` + `soc_gate` + 3 机分片 **`linux26`** + **1 次合并版 SPEC06 386**；
   - **待全部目标波次合齐后，仅跑 1 遍权威 16C 整核 Top DC（`core_tile`）**并刷新 `$CLUSTER_DATA_DIR/dc_baselines/main_blocks/` 归档。
3. **收益**：单模块 DC 耗时减半（省掉 100% `*_base` 重编）、消灭 Codex 返工导致的重型 DC 浪费、将 SPEC06 与 Linux 26 窗重复次数从 3–4 次压至 1 次。
