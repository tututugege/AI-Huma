# Ready-to-Merge 待批队列

> **分流规则（详见 [WORKFLOW.md](WORKFLOW.md) §8 与 [agent_flow/README.md](agent_flow/README.md)）**：
> - **`Fast-Track`**：严格 0-cycle 变化 + 纯增益（关键路径不退化）+ `Reviewer`（Codex）G3 `APPROVE` 且 `fast_track_eligible: true` → `Servant` 派 `merger` Worker 串行复验后合入本地 `main`（不自动 `git push`）。
> - **`Ready-to-Merge`（本表）**：任何改变周期/IPC、微架构行为或存在权衡的改动，在通过全量门禁 + `Reviewer` G3 `APPROVE` 后入队此处，等 `Master` 拍板后再合入 `main`。

## 待审批候选

*(当前无待审批候选。)*

## 已处理记录

本文件仅作为**待批活跃队列**维护，合入后归档于：
- 里程碑基线：[MAIN_RECORDS.md](MAIN_RECORDS.md)
- 实验正文：[EXPLORATION.md](EXPLORATION.md) 与 [exp/](exp/README.md)
- 完整提交历史：`git log`（早期提交流水归档见 [archive/AI_HUMA_LOG.md](archive/AI_HUMA_LOG.md)）
