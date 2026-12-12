# AI-Huma 多 Agent 协作与评审流程

> 角色分工：**Owner**（负责人，定方向并审批 `Ready-to-Merge`）· **Coordinator**（AGY 主对话，保持轻上下文，只管派活、调用 `Reviewer` 与汇报）· **Worker**（Gemini 20x 并行子代理：`explorer` / `rtl` / `merger`，在独立 worktree 执行任务）· **Reviewer**（Codex Plus 只读评审官，遵循 `APPROVE-with-nits` 宪章把守关键放行闸门）。

## 1. 组件清单

| 文件 | 职责 |
|---|---|
| [REVIEW_POLICY.md](REVIEW_POLICY.md) | `Reviewer`（Codex）防御性审查宪章（关键路径红线、面积适度放宽、1RW 底线、`Fast-Track` 5 条硬准入） |
| [verdict_schema.json](verdict_schema.json) | `codex exec --output-schema` 强制结构化 JSON 裁决契约 |
| [../READY_TO_MERGE.md](../READY_TO_MERGE.md) | `Ready-to-Merge` 待批队列（所有改周期/微架构改动经 `Reviewer` G3 放行后入队待 `Owner` 批复） |
| `scripts/agent_flow/eda_lock.sh` | NFS 集群节点互斥锁（`sim` vs `synth` 互斥、大综合独占、全集群 DC 并发上限、自动挑空闲节点与 `--exclude` 分片） |
| `scripts/agent_flow/eda_run_gate.sh` | 一键 256 核 `eda` 远程门禁入口（`doc_lint` / `lint` / 8 线程 46.7s `fm_gate` / 3 机分片 `linux26`，自动加锁与清 `/tmp`），详见 [scripts/agent_flow/README.md](../../scripts/agent_flow/README.md) |
| `scripts/agent_flow/packet_builder.py` | 从 git diff（含完整内嵌 unified diff 与候选 SHA 核验）、DC QoR/`--extra-qor`/`paths_top.json`（含具体起终点）、SPEC06 与门禁日志直采客观证据生成自包含 `review_packet.md` |
| `scripts/agent_flow/call_codex_review.sh` | 只读调用 `/home/houruyao/.local/bin/codex exec -s read-only`，含串行锁、2 轮熔断与限额优雅挂起 |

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

## 4. 标准闸门流转

1. **G0（纯 `explorer` Worker，0 次 `Reviewer` 消耗）**：多 worktree 跑 TMA + 论文调研 + Oracle 理想上限，收益不够直接写负面 `EXP-xxx` 归档。
2. **G2（`Reviewer` 铁关：准不准动 RTL）**：`explorer` 完成硬件忠实 `trace-model` + SPEC06 386 + 时序早筛 → `Coordinator` 跑 `packet_builder.py --gate G2` → `call_codex_review.sh --gate G2`。*(纯 0-cycle RTL 优化跳过 G2 直进阶段 3。)*
3. **G3（`Reviewer` 终审：`Fast-Track` vs `Ready-to-Merge`）**：`rtl` Worker 先在独立实验分支（`rtl/*` / `exp/*`）做本地 commit 绑定候选 SHA（含新增测试脚本，严禁动 `main` 或 `push`），并在 `eda` 集群并行跑完全门禁（编译/`lint`/`eq_test`/`fm_gate`/Linux 26 窗）+ Tier 2c/2b 真 DC（关键路径不退化）→ `Coordinator` 跑 `packet_builder.py --gate G3`（内嵌完整 diff 与所有日志/QoR）→ `call_codex_review.sh --gate G3`：
   - `verdict == APPROVE && fast_track_eligible == true` → 派 `merger` Worker 串行 rebase 复验，走 **`Fast-Track`** 合入本地 `main`（不自动 `git push`）；
   - `verdict == APPROVE && fast_track_eligible == false` → 写入 [../READY_TO_MERGE.md](../READY_TO_MERGE.md) 等 `Owner` 批复；
   - `verdict == REVISE` → `Coordinator` 将 `blockers` 转发原 `Worker` 整改，最多再审 1 轮（第 2 轮仍不过熔断升级 `Owner`）。

## 5. 多模块波次合批模式（Wave-Batched Flow，避免重复跑整核门禁）

当同一波次存在多个**正交纯 0-cycle 模块**优化（如同属后端或存储子系统的互不重叠模块）时，为避免每个模块反复触发整核 `lint` / `fm_gate` / Linux 26 窗与顶层 PT 拼装造成时间叠加，采用**开发期轻门禁并行 + 合批后一次全量签核**模式：

1. **开发期并行（各模块独立 worktree，零整核重跑）**：
   - 先查基线 `*_char.tcl` 识别所有晚到外部输入端口（避免改动后再返工下推晚到信号）；
   - 单模块只跑定向等价对拍（`tests/<mod>_*eq` + 故障注入）+ 单目录 `scripts/lint.sh <mod_dir>`（常规与 `-DSYNTHESIS`）；
   - 复用共享基线 `.ddc` 与既有 `*_char.tcl`，单跑 New 侧 Tier 2c DC（4 核标准 `compile_ultra` + DRC）核验单模块 WNS/TNS/面积。
2. **波次合批与一次性整核验证**：
   - 全部模块完成开发后，统一合入同一波次分支（如 `rtl/wave-<N>`）；
   - **仅跑 1 遍**整核 `scripts/agent_flow/eda_run_gate.sh`（全仓 `doc_lint` + `lint` + 8 线程 `fm_gate` + 3 机分片 `linux26`）；
   - **仅跑 1 遍**联合 `--replace` 顶层 Tier 2b `--pt-only` 拼装（一次替换同顶层多个子模块 `.ddc`，验证全局 WNS/CPL/TNS 与跨模块接缝交互）；
   - 打包 **1 次** `packet_builder.py --gate G3` 交 `Reviewer`（Codex）终审后整批合入 `main`。
3. **收益**：将 4 模块串行/重复全门禁与多轮拼装的累计耗时压缩至约 **45 分钟**，同时完整保留单模块等价证明、整核功能/周期对齐与顶层 PrimeTime CCS 签核红线。
