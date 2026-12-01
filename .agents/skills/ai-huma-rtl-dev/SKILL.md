---
name: ai-huma-rtl-dev
description: >-
  Use this skill when creating or modifying SystemVerilog modules in rtl/, syncing ttg_cfg_pkg.sv,
  writing RTL equivalence tests or directed tests, running lint/fm_gate/fast synthesis,
  or completing the WORKFLOW 7.3 RTL-to-doc checklist.
---

# RTL 开发（文档先行）

规则见 [docs/WORKFLOW.md](../../../docs/WORKFLOW.md) 第 3.2、3.4、7、8.1 节；编码规范 `rtl/docs/01-rtl-coding-standard.md`。

1. **先改模块文档** `rtl/docs/modules/<模块>.md`：改什么、为什么、对接口 / 结构 / 数据流 / 关键路径的影响。涉及模型行为的先用 `ai-huma-exp` 在 trace-model 量化。核参数只改 `trace-model/include/config.h`，RTL 侧 `make cfg` 重新生成。
2. **改 RTL**，一个提交一件事。
3. **验证与并行提速**（`dev-host` 上先 `export PATH="$HOME/rv64spec/verilator_src/bin:$PATH"`）：
   - **Lint 去重（不要串行重复跑）**：
     - 开发期只测改动模块目录：`bash scripts/lint.sh rtl/<改动模块目录>`。
     - 完整门禁用无参 `bash scripts/lint.sh`（默认按核数自适应 `min(nproc/2, 16)` 并发，**内部已并发跑 `lint_chip.sh` + `lint_soc.sh` + 全 41 目录，跑完禁止再手动重跑 `lint_chip`/`lint_soc`**）。
   - **本机并发编测**：`lint.sh` 与 `core_tb` 编译（以及 `build_progs.sh`）可并发启动；`fm_gate.sh` 与 `lint.sh` 默认并发已自适应 `min(nproc/2, 16)`，`tb/{core,soc}/build.sh` 与 `soc_gate.sh` 已自动规范 `OUT` 为绝对路径：

```bash
cd rtl
bash scripts/lint.sh &
(bash scripts/build_progs.sh && SOC_FM=1 CORE_OUT=build/core_fm bash tb/core/build.sh) &
wait
bash scripts/fm_gate.sh build/core_fm/obj/core_tb build/gate   # 全部通过，周期与 ref_cycles.txt 0 处不同
```

   - **`soc_gate.sh` 注意事项**：仅改动涉及 `memsys`/`soc`/`chip_top` 或需整芯片签核门禁时运行；前面跑过无参 `lint.sh` 时加 `--skip-lint` 跳过重复 `lint_soc`，纯核内改动加 `--skip-w128`，已编过可加 `--reuse-build`。
   - **集群多节点扇出**（见 [ai-huma-eda](../ai-huma-eda/SKILL.md)）：
     - Linux 26 窗 `scripts/linux_segments_cmp.sh`：将 `SEGS` 拆片（如 `s01..s09`、`s10..s18`、`s19..s26`）同时派发到 3–4 台空闲 `compute-node` 并行执行（用 8 线程静态 `core_tb`）；分叉用 `FPR` / `FPR_DUMP`、`drill_pmu.sh`、`SOC_TB_VCD` + `vcd_query.py` 定位。
     - 多模块快速综合 `scripts/fast_ppa.sh --tier 1 --mod <模块> --host compute-node`：改动涉及多个模块（含基线对比）时按模块分发到不同空闲 `eda` 节点同时跑（单节点大模块限 1 个、小模块最多 2 个，且不与 Verilator 同机混跑）；时序变差写明机制原因（WORKFLOW 8.1）。
   - 新行为：`rtl/programs/directed/` 补短程序并确认旧实现会失败；改写组合逻辑结构：形式证明或在 `rtl/tests/<名字>/` 写并排随机对比；动到复位/SRAM：随机上电门禁（WORKFLOW 3.2）。
4. **提交前按 WORKFLOW 7.3 核对文档**，文档和 RTL 同一个提交，说明里写验证结果和"文档已核对：<模块>.md"。
