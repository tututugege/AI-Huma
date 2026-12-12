# Ready-to-Merge 待批队列

> **分流规则（详见 [WORKFLOW.md](WORKFLOW.md) 第 9 节与 [agent_flow/README.md](agent_flow/README.md)）**：
> - **`Fast-Track`**：严格 0-cycle 变化 + 纯增益（关键路径不退化）+ `Reviewer`（Codex）G3 `APPROVE` 且 `fast_track_eligible: true` → `Coordinator` 派 `merger` Worker 串行 rebase 复验后直接合入本地 `main`（不自动 `git push`），记入 [MAIN_RECORDS.md](MAIN_RECORDS.md) 与 [LOG.md](LOG.md)。
> - **`Ready-to-Merge`（本表）**：任何改变周期/IPC、微架构行为或存在权衡的改动，在通过全量门禁 + `Reviewer` G3 `APPROVE` 后入队此处，等 `Owner` 拍板后再合入 `main`。

## 待审批候选

*(当前无待审批候选。)*

## 已处理记录

*(合并或放弃后从上表移至此处，保留一行索引；最终权威数据归档于 [MAIN_RECORDS.md](MAIN_RECORDS.md) 或 [EXPLORATION.md](EXPLORATION.md)。)*

| 编号 | EXP / 分支 | 摘要 | SPEC06 386 变化 | SMIC 12nm 关键路径 (WNS/CPL) | 面积变化 | 处理结果与 Commit SHA | 呈批件路径 |
|---|---|---|---|---|---|---|---|
| **RTM-002** | `rtl/tlb-0cyc`（原 `0b45bbc`，已 squash 合入 `rtl/main`） | 严格 0-cycle `tlb_mmu`（DTLB+ITLB 共享 `tlb_mmu_core`）组合重构：在途不变量解耦 `a_req_raw`、`refill_end=early_refill`、共享 ASID、双路 `u_lane` | 0-cycle（TM/FM 0 改动，`eq_test` 600k 拍+故障注入，`fm_gate` 78/78 0 周期差 + XINIT，Linux 26/26 PT/UP 全等；`compute-node` `rob+tlb_mmu` 组合复验全绿） | **`back_top` Tier 2c (`CHAR_TCL_MISSES=0`)**: WNS `-0.6076→-0.6054 ns` (+2.2 ps)，内部 `reg2reg` `-0.50→-0.40 ns` (+100 ps)；**`back_top` PT**: `u_dtlb` `+110 ps`、直通 `-25.9%`、全局 TNS `+925.5 ns`（未改动 `pf_page_vpn[12]` `--pt-only` 边界电容噪声 `-0.7 ps`）；**`front_top` 三方 PT**: 全局 WNS/CPL 逐位持平 `-0.3034/0.9072 ns`、`u_core` **`+220 ps`**、TNS `+855.6 ns` | DTLB **`-9.08%`** (`-2,418 µm²`)；ITLB **`-8.15%`** (`-900 µm²`，Cells `-19.9%`)；全核净省 **`-3,318 µm²`** | **已合入本地 `main`（Owner 批准，2026-12-12）**：`rtl/main` `5a435b7`（与 `0b45bbc` 8 改动文件逐字节一致，`compute-node` 组合复验 `doc_lint/lint/fm_gate` 0 错），总仓同步见 [MAIN_RECORDS.md](MAIN_RECORDS.md) 与 [LOG.md](LOG.md) | `tmp/review_tlb_mmu/review_packet_r2.md` |
| **RTM-001** | `rtl/rob-0cyc`（原 `6bb7b36`，已 squash 合入 `rtl/main`） | 严格 0-cycle `rob` 组合重构 + 边界输出锥修复 + 蝶形/桶形入队网络（`u_rob` 退出 `back_top` Top-100 `12→0`） | 0-cycle（TM/FM 0 改动，`fm_gate` 78/78 0 周期差，Linux 26/26 PT/UP 全等） | **Tier 2c (`CHAR_TCL_MISSES=0`)**: WNS `-0.5891→-0.5815 ns` (+7.6 ps)，内部 `reg2reg` `-0.50→-0.34 ns` (+160 ps)；**Tier 2b `--pt-only` (`back_top`)**: WNS `-0.6123→-0.6123 ns` (0.0 ps)、CPL `1.2191→1.2191 ns`、TNS `+402.71 ns`、DRC `7→6` | `rob` Leaf Cells `-1.27%`，Area `+1.03%`（`+425.8 µm²`，占 `back_top` `+0.06%`） | **已合入本地 `main`（Owner 批准，2026-12-12）**：`rtl/main` `b7fe7e1`（与 `6bb7b36` 逐字节一致），总仓同步见 [MAIN_RECORDS.md](MAIN_RECORDS.md) 与 [LOG.md](LOG.md) | `tmp/review_rob/review_packet_r2.md` |
