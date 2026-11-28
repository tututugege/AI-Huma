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
3. **验证**（`dev-host` 上先 `export PATH="$HOME/rv64spec/verilator_src/bin:$PATH"`）：

```bash
cd rtl && bash scripts/lint.sh && bash scripts/lint_chip.sh && bash scripts/lint_soc.sh
bash scripts/build_progs.sh
SOC_FM=1 CORE_OUT=$PWD/build/core_fm bash tb/core/build.sh
bash scripts/fm_gate.sh $PWD/build/core_fm/obj/core_tb $PWD/build/gate   # 全部通过，周期与 ref_cycles.txt 0 处不同
```

   - 新行为：`rtl/programs/directed/` 补短程序并确认旧实现会失败。
   - 改写组合逻辑结构：形式证明，或在 `rtl/tests/<名字>/` 写新旧并排随机对比（植入一个错误确认能抓到）。
   - 动到复位 / SRAM：随机上电门禁（WORKFLOW 3.2）。
   - 行为改动：Linux 26 窗 `scripts/linux_segments_cmp.sh`（服务器上并行）；分叉用 `FPR` / `FPR_DUMP`、`drill_pmu.sh`、`SOC_TB_VCD` + `vcd_query.py` 定位。
   - 改了逻辑：按模块跑快速综合 `scripts/fast_ppa.sh --tier 1 --mod <模块> --host compute-node`；时序变差要写明是哪个机制带来的（WORKFLOW 8.1）。
4. **提交前按 WORKFLOW 7.3 核对文档**，文档和 RTL 同一个提交，说明里写验证结果和"文档已核对：<模块>.md"。
