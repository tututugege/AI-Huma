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
4. **文档**（同一个合入提交里）：`MAIN_RECORDS.md` 一行 + "变化"一节；改了模型时序并跑完 SPEC06 时同步刷新 `docs/PMU.md` 第 7 节（由 `spec_tma_weighted.py` 直接生成，`doc_lint.py` 自动校验与最新 `MAIN_RECORDS.md` SPEC 记录的 `EXP-xxx` 一致）以及根目录 `README.md` 的 `## 性能基准（SPECint2006）` 跑分表；`EXPLORATION.md` 状态改"已合入"；`TODO.md` 删完成项；`LOG.md` 每个 commit 一行；`GEMINI.md`、skills、受影响的模块文档和 `ENV_VARS.md` 里的过时说法；`python3 scripts/doc_lint.py`。
5. 子仓库快进合入 `main`，总仓库更新子模块指针，等用户确认后再提交和推送。

## 并行加速与去重流水线（必遵，禁止无谓串行重跑）

1. **Lint 绝不重复跑**：无参 `bash scripts/lint.sh`（默认按核数自适应 `min(nproc/2, 16)` 并发，可用 `LINT_JOBS=16` 显式指定）内部已经并发执行 `lint_chip.sh` + `lint_soc.sh` + 全 41 个模块目录。**跑过无参 `lint.sh` 后，严禁再手跑 `lint_chip.sh` / `lint_soc.sh`**；若后续还要跑 `soc_gate.sh`，**必带 `--skip-lint`** 跳过重复的 `lint_soc.sh`。
2. **复用已验重任务**：`diff -rq` 确认待合入 `main` 代码与分支逐字节完全一致、且基于当前上游 `main` 已跑过 SPEC06 386 点 / Linux 26 窗 / 12nm 商用工艺 Tier 1 快速综合时，直接复用数据与已编译二进制，禁止机械重跑。
3. **阶段一并发（`trace-model` 与 `rtl` 同时推进）**：
   - `trace-model` 侧：`make -j16` 后，同批后台并发跑默认 `write_baseline.sh`（脚本默认已自适应并发 `min(nproc/2, 16)`，等价验证默认 62 项，**不再串行重跑同口径 `run_gate.sh`**）、`PF_ENABLE=0` 门禁、`run_gate_c.sh`、`linux_check.sh` 与 `bash rtl/scripts/regen_refs.sh`（`tm_cycles.sh` 同已自适应并发）。
   - `rtl` 侧（与上面同时）：`make cfg` 对齐后，直接并发启动无参 `bash scripts/lint.sh` 与 `core_tb` 编译（`tb/core/build.sh` 与 `tb/soc/build.sh` 已自动将 `CORE_OUT`/`SOC_OUT` 规范为绝对路径；注意控制总核数避免 OOM）。
4. **阶段二并发（本机门禁 + `eda` 多节点并行扇出）**：
   - 本机：`bash scripts/fm_gate.sh build/core_fm/obj/core_tb build/gate`（默认并发已自适应 `min(nproc/2, 16)`，可传 `JOBS=16`）。
   - 仅当改动涉及 `memsys` / `soc` / `chip_top` 或用户要求全片验证时才跑 `soc_gate.sh`（脚本已自动把相对 `outdir` 转为绝对路径）：前面已跑过无参 `lint.sh` 时必加 `--skip-lint`，未改 AXI4 位宽转换加 `--skip-w128`，已编过可加 `--reuse-build`，且可与 `fm_gate.sh` 并发执行（两者总并发控制在本机 32T 内）。
   - 若需补跑 SPEC06 386 点、Linux 26 窗或多模块 Tier 1 快速综合，扇出到多台空闲计算节点**并行跑**，与本机编译/文档工作完全重叠（同节点不混跑 Verilator 与综合）。
5. **文档与门禁重叠**：等待本机/集群门禁期间同步撰写 `docs/exp/EXP-xxx.md`、`MAIN_RECORDS.md`、根目录 `README.md`（`## 性能基准（SPECint2006）`）、`PMU.md` §7、`TIMING.md`、`TODO.md`、`EXPLORATION.md`、`LOG.md`；门禁退出 0 后回填 commit SHA 并立刻执行 `python3 scripts/doc_lint.py`。
