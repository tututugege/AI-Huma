---
name: ai-huma-eda
description: >-
  Use this skill whenever running large-scale tests, SPEC06 evaluations, multi-config DSE,
  long RTL/Linux simulations, or Yosys/DC synthesis on the eda compute cluster from the
  iprc-jump dev machine, or when building static binaries for eda nodes.
---

# eda 集群

权威说明见 [docs/SERVER.md](../../../docs/SERVER.md)（机器、NFS 目录、编译、SPEC、Linux、综合）。要点：

1. **只在 `eda-04` ~ `eda-10` 跑重任务**；`login-inband` 只中转；`iprc-jump` 只编译和打包。起任务前用 SERVER.md 第 4 节的命令查各节点负载和空闲内存，在不 OOM 的前提下多发、跨节点平摊，最慢的点（`mcf`）排前面。
2. **给 `eda` 的二进制**：`-march=x86-64-v3 -mtune=generic` + 静态链接（SERVER.md 第 3 节）；`eda` 的 Python 是 3.6。
3. **SPEC**：先查已有结果；带 `PMU=1`；`DS3_CONFIG` 必传，`DS3_OUT` 用节点本地 `/tmp` 并每个 worker 独立；结果写回 NFS `spec06_rv64gc/tm/res_<tag>/`；算分按 SERVER.md 第 4 节（调和加权 CPI、几何平均）。
4. **长时间任务**用 `setsid nohup ... &` 后台跑，短间隔查进度，不要一直占着终端。
5. **综合**：Yosys 用 NFS 上的 oss-cad-suite，DC / PrimeTime 用 `/eda-tools`；同一节点不和 Verilator 同时跑，综合最多 2 个并行、大模块一次 1 个。
