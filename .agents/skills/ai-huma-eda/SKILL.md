---
name: ai-huma-eda
description: >-
  Use this skill whenever running large-scale tests, SPEC06 evaluations, multi-config DSE,
  Verilator builds/lint/eq_test/fm_gate, long RTL/Linux simulations, or Yosys/DC synthesis
  on the eda compute cluster from the iprc-jump dev machine, or when building static binaries for eda nodes.
---

# eda 集群

权威配置、目录与耗时基准见 [docs/SERVER.md](../../../docs/SERVER.md)，一键门禁与集群锁脚本见 [scripts/agent_flow/README.md](../../../scripts/agent_flow/README.md)。核心铁律：

1. **所有重任务统一走 `eda-04`~`eda-10` + `eda_lock.sh`**：`login-inband` 只中转；`iprc-jump` 仅做轻载编辑与调度。所有集群任务须用 `scripts/agent_flow/eda_lock.sh`（`pick` / `acquire` / `release`）加锁并用 `trap` 释放；同一节点绝不混跑 `sim` 与 `synth`，小综合单机 ≤2、大综合独占、全集群 DC ≤4。
2. **RTL 编译与全门禁（首选一键脚本）**：直接调 `bash scripts/agent_flow/eda_run_gate.sh --rtl-dir <worktree> --out-dir <dir> --gates doc_lint,lint,fm_gate,linux26`（自动挑空闲 `sim` 节点、加载 `/nfs_global/S/houruyao/tools/env_verilator.sh` 与 20 GiB 共享 `ccache`、并行跑 `lint` + 8 线程 LPT 46.7s `fm_gate`、轮询分片跑 3 机 Linux 26 窗并自动清 `/tmp` 放锁）。手动调试细节见 `docs/SERVER.md` §3.1。
3. **跨节点/跨机兼容**：`eda-06..10`（Sapphire Rapids）编供 `eda-04..05`（Cascade Lake）复用的二进制须带 `-march=x86-64-v3 -mtune=generic`；若从 `iprc-jump` 跨机编译则须额外 `-static`（多线程加 `-Wl,--whole-archive -lpthread -Wl,--no-whole-archive -latomic`）。`eda` 默认 Python 3.6，`source env_verilator.sh` 后切换至 3.11.18。
4. **SPEC06 / 多配置 DSE**：先查已有结果再跑；必带 `PMU=1` 与 `DS3_CONFIG`，`DS3_OUT` 放节点本地 `/tmp` 并用完删；将 `mcf`/`gcc` 等重程序排前并扇出到 3–6 台 `sim` 节点（`setsid nohup ... &`）；按 `SERVER.md` §4 调和加权 CPI / 几何平均算分。
5. **Yosys / DC / PrimeTime 综合**：统一经 `rtl/scripts/fast_ppa.sh`（默认 SMIC 12nm RVT+LVT，`SMIC12_ULVT=0`）；日常精细时序走 Tier 2c（4 核标准 `compile_ultra` 含 DRC，`CHAR_TCL_MISSES=0`）+ Tier 2b `--pt-only`（~3 min）。
