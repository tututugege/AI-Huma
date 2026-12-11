# Ready-to-Merge 待批队列

> **分流规则（详见 [WORKFLOW.md](WORKFLOW.md) 第 9 节与 [agent_flow/README.md](agent_flow/README.md)）**：
> - **`Fast-Track`**：严格 0-cycle 变化 + 纯增益（关键路径不退化）+ `Reviewer`（Codex）G3 `APPROVE` 且 `fast_track_eligible: true` → `Coordinator` 派 `merger` Worker 串行 rebase 复验后直接合入本地 `main`（不自动 `git push`），记入 [MAIN_RECORDS.md](MAIN_RECORDS.md) 与 [LOG.md](LOG.md)。
> - **`Ready-to-Merge`（本表）**：任何改变周期/IPC、微架构行为或存在权衡的改动，在通过全量门禁 + `Reviewer` G3 `APPROVE` 后入队此处，等 `Owner` 拍板后再合入 `main`。

## 待审批候选

| 编号 | EXP / 分支 | 摘要 | SPEC06 386 变化 | SMIC 12nm 关键路径 (WNS/CPL) | 面积变化 | Reviewer G3 结论与备注 | 呈批件路径 |
|---|---|---|---|---|---|---|---|
| *(暂无待审批项)* | — | — | — | — | — | — | — |

## 已处理记录

*(合并或放弃后从上表移至此处，保留一行索引；最终权威数据归档于 [MAIN_RECORDS.md](MAIN_RECORDS.md) 或 [EXPLORATION.md](EXPLORATION.md)。)*
