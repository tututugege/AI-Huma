---
name: ai-huma-exp
description: >-
  Use this skill when designing, implementing, or evaluating a microarchitecture or performance
  experiment in trace-model, checking comb scheduling contracts, or writing an EXP-xxx record.
---

# 架构探索（trace-model）

规则见 [docs/WORKFLOW.md](../../../docs/WORKFLOW.md) 第 4、5 节。

1. **先查重**：[docs/EXPLORATION.md](../../../docs/EXPLORATION.md) 索引、`docs/exp/`、[docs/TODO.md](../../../docs/TODO.md)，包括负面结论。
2. **建分支**：从 `main` 切 `exp/<名字>`（并行工作用 `git worktree add ../trace-model-<名字> -b exp/<名字>`）。实验默认关闭（`CFG_*` 宏或环境变量）。
3. **改了模块接口或 comb 阶段**：`python3 scripts/comb/gen_top_order.py --write`，再 `python3 scripts/comb/comb_graph.py --check`（约定见 `trace-model/docs/SCHEDULING.md`）。
4. **开关关闭**：门禁周期全不变。

```bash
bash scripts/run_gate.sh build/simulator results/gate
PF_ENABLE=0 BASELINE=results/baseline/baseline_nopf.csv bash scripts/run_gate.sh build/simulator results/gate_nopf
bash scripts/run_gate_c.sh build/simulator results/gate_c
```

5. **开关开启**：difftest 全 Success；改了时序 / 访存 / 前端行为跑 `scripts/linux_check.sh <模拟器> <镜像>`。
6. **SPEC**：用 `ai-huma-eda` 在集群跑（先抽样，再 386 点 `jobs95.txt`），带 `PMU=1`；`main` 的基线先查记录不重跑。
7. **写记录**：`docs/exp/EXP-<编号>-<简称>.md` + `EXPLORATION.md` 索引行（问题、开关和默认值、模型近似、负载、结果表含 TMA、结论和风险、复现命令）；LOG 写一行"未合入"。
