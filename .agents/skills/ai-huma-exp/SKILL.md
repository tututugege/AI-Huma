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
4. **开关关闭**：三套门禁与 `linux_check.sh` 并发跑，门禁周期全不变：

```bash
bash scripts/run_gate.sh build/simulator results/gate 12 &
PF_ENABLE=0 BASELINE=results/baseline/baseline_nopf.csv bash scripts/run_gate.sh build/simulator results/gate_nopf 12 &
bash scripts/run_gate_c.sh build/simulator results/gate_c 12 &
wait
```

5. **开关开启**：difftest 全 Success；改了时序 / 访存 / 前端行为并发跑 `scripts/linux_check.sh <模拟器> <镜像>`（可与上方 `C` 门禁或 `run_gate` 同时跑）。
6. **SPEC 与多配置 DSE（集群多节点并发）**：用 [ai-huma-eda](../ai-huma-eda/SKILL.md) 在 `compute-node` 跨多节点同时扇出跑（先抽样，再全量 386 点 `jobs95.txt`；多个消融/参数变体分节点并行跑，禁止单机单配置串行干等），带 `PMU=1`；`main` 的基线先查记录不重跑。
7. **写记录**：`docs/exp/EXP-<编号>-<简称>.md` + `EXPLORATION.md` 索引行（问题、开关和默认值、模型近似、负载、结果表含 TMA、结论和风险、复现命令）；LOG 写一行"未合入"。
