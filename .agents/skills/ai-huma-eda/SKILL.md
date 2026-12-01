---
name: ai-huma-eda
description: >-
  Use this skill whenever running large-scale tests, SPEC06 evaluations, multi-config DSE,
  long RTL/Linux simulations, or Yosys/DC synthesis on the eda compute cluster from the
  iprc-jump dev machine, or when building static binaries for eda nodes.
---

# eda 集群

权威说明见 [docs/SERVER.md](../../../docs/SERVER.md)（机器、NFS 目录、编译、SPEC、Linux、综合）。要点：

1. **多节点高并发扇出（能拆必拆，禁止单节点排队）**：只在 `eda-04` ~ `eda-10` 跑重任务（`144C`/`72C`/五台 `256C`）；`login-inband` 只中转；`iprc-jump` 只编打包与轻量门禁。起任务前用 SERVER.md 第 4 节命令一次探明所有节点负载和空闲内存，按机器空闲核数与内存同时扇出到多台节点后台并行，同时可在 `iprc-jump` 上并发跑 lint / 文档 / 小门禁以掩盖等待时间：
   - **SPEC06 386 点 / 多配置 DSE**：把 `jobs95.txt` 拆片或把多个对比配置分摊到 3–6 台空闲 `eda` 节点同时跑，最慢的点（`mcf` / `gcc`，按每进程约 3 GB 算）排在最前，单节点用 `xargs -P 32~64` 吃满。
   - **RTL Linux 26 窗对齐**：将 `SEGS`（如 `s01..s09`、`s10..s18`、`s19..s26`）拆给 3–4 台空闲 `eda` 节点同时跑；`core_tb` 必开 8 线程（`CORE_VOPT="--threads 8"` + `-Wl,--whole-archive -lpthread -Wl,--no-whole-archive -latomic`）。
   - **多模块 Yosys / DC 综合**：每个模块（以及新旧基线对照）分别投递到不同空闲 `eda` 节点并行（遵守单节点规则：大模块一次 1 个、小模块最多 2 个并行，综合绝不与 Verilator 同机混跑防 OOM）。
2. **给 `eda` 的二进制**：`-march=x86-64-v3 -mtune=generic` + 静态链接（SERVER.md 第 3 节）；`eda` 的 Python 是 3.6。
3. **SPEC**：先查已有结果；带 `PMU=1`；`DS3_CONFIG` 必传，`DS3_OUT` 用节点本地 `/tmp` 并每个 worker 独立；结果写回 NFS `spec06_rv64gc/tm/res_<tag>/`；算分按 SERVER.md 第 4 节（调和加权 CPI、几何平均）。
4. **长时间任务**用 `setsid nohup ... &` 在各目标节点后台并发启动，短间隔统一轮询或汇总状态，不要串行等待单个节点或占着终端。
5. **综合**：Yosys 用 NFS 上的 oss-cad-suite，DC / PrimeTime 用 `/eda-tools`；同一节点不和 Verilator 同时跑，综合最多 2 个并行、大模块一次 1 个。
