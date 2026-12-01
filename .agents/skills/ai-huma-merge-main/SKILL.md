---
name: ai-huma-merge-main
description: >-
  Use this skill when preparing to merge an experimental branch into main across function-model,
  trace-model, and rtl: cleaning up adopted switches, regenerating baselines/ref_cycles,
  running the merge gates, and updating MAIN_RECORDS.md, LOG.md, EXPLORATION.md, and TODO.md.
---

# 合入 main

规则见 [docs/WORKFLOW.md](../../../docs/WORKFLOW.md) 第 1、6、8 节。**三个仓库一起合；没有用户明确要求不提交、不推送。**

1. **只合结论**：实验插桩和脚本留在 `exp/` 分支。分支引入的每个开关，另一个取值没人用就写死并删掉（模型和 RTL 同步）。确认模型默认配置 = RTL 配置，`make cfg` 生成的 `ttg_cfg_pkg.sv` 与实验时的逐字节相同。
2. **新基线和参考周期**（只走这两个入口）：trace-model `scripts/write_baseline.sh`（并更新 `docs/PROJECT.md` 的大程序标准周期），rtl `scripts/regen_refs.sh`。
3. **在提交后的代码上跑 WORKFLOW 8.1 的全部检查**：lint、`fm_gate`、单元测试、模型门禁（62 / 关预取 62 / C 68）、`comb_graph.py --check`、结构改动的等价检查、Linux 26 窗、改到模块的快速综合（时序变差写明原因）、改了模型时序时 SPEC06 386 点（`PMU=1`，并用 `trace-model/scripts/pmu/spec_tma_weighted.py --strict` 出表校验槽位恒等式 0 违例）。
4. **文档**（同一个合入提交里）：`MAIN_RECORDS.md` 一行 + "变化"一节；改了模型时序并跑完 SPEC06 时同步刷新 `docs/PMU.md` 第 7 节（由 `spec_tma_weighted.py` 直接生成，`doc_lint.py` 自动校验与最新 `MAIN_RECORDS.md` SPEC 记录的 `EXP-xxx` 一致）；`EXPLORATION.md` 状态改"已合入"；`TODO.md` 删完成项；`LOG.md` 每个 commit 一行；README、`GEMINI.md`、skills、受影响的模块文档和 `ENV_VARS.md` 里的过时说法；`python3 scripts/doc_lint.py`。
5. 子仓库快进合入 `main`，总仓库更新子模块指针，等用户确认后再提交和推送。
