# EXP-076：三级 Cache 层次（1 MiB 4-bank 1RW L2 + 16 MiB 4-slice 1RW SRRIP L3 + PTW 迁往 L2）与 L1D 8-bank 字交错真 1RW + SWB

- **日期**：2026-12-01
- **分支 / 工作区**：
  - `trace-model`：`main` `2b7a52a`（合自 `exp/l2-l3-hier`，基于 `954c652`）
  - `rtl`：`main` `7194d16`（合自 `rtl/l2-l3-hier`，基于 `e11e9de`）
- **状态**：**全栈完成（模型 + RTL + Linux 26/26 + Tier 1 28nm PPA），已合入 `main`（2026-12-01）**

---

## 1. 背景与问题诊断

对现有两级层次（64 KiB L1I/L1D → 4 MiB 单体 LLC）的微架构与综合报告复盘暴露出五处根源问题：
1. **SRAM 宏规格失配与面积浪费**：现有 4 MiB LLC 使用大量小容量 HS LVT 宏（1,184 颗，`18.13 mm²`），且 L1D 使用假双口 `ttg_sram_1r1w`（实际由 1RW 拼凑并带 4× padding）。
2. **4 MiB LLC 延迟偏乐观且串行化**：`CONFIG_AXI_LLC_LOOKUP_LATENCY = 3`（端到端 load-to-use 约 15–17 拍），且单引擎查表无分体并行，多 miss 并发下成为带宽瓶颈。
3. **16 路并行数据读功耗高**：未采用 Serial Tag-then-Data 单路数据读。
4. **PTW 与 ICache 争抢 L1D P3**：页表遍历每次都挤占 L1D Load 3 口并污染 L1D。
5. **16-bank 行交错 L1D**：同一 64 B 行内多条 Load/Store 落在同一 bank，易发生同行 bank 冲突。

---

## 2. 探索架构设计（面向 RTL 1:1 映射）

在 `trace-model-l2l3`（默认关闭，0-diff 保持与 `main` `954c652` 逐周期完全一致）中实现硬件忠实版三级模型与 L1D 旋钮：
- **私有 L2（`AXI_L2`）**：1 MiB，8-way，4-bank（512 set/bank，适配 512 深度 6T 1RW SRAM 零 padding），每 bank 独立无停顿 Serial Tag-then-Data 1RW 流水线（`tag_lat=2, data_lat=3`，建模 `enforce_1rw_data` 冲突）；S0 信用仲裁 `Refill > Write > PTW > Demand > Prefetch`；每 bank 预留 `ptw_res_mshr=1`、`pf_res_mshr=2`（6 MSHR + 4 VQD / bank）；内置 BOP + Bingo 4KB 预取器（仅 DCache demand 训练）；独立 MMIO 旁路与 256-bit AXI4 下游口。
- **共享 L3/LLC（`AXI_L3`）**：16 MiB，16-way，4-slice（4096 set/slice，高密度 6T 1RW SP 宏），可逆 XOR slice 哈希，Serial Tag-then-Data 1RW 流水线（2 GHz 现实延迟 `tag_lat=3, data_lat=5, resp_extra_lat=10`，端到端 load-to-use 约 37–40 拍）；支持 NINE vs Victim/Mostly-Exclusive（`L3_VICTIM=0|1`）、DRRIP vs SRRIP（`L3_REPL`）及 32 项双向 Stream 预取器（`L3_PF=0|1`）。
- **PTW 直连 L2（`PTW_L2=1`）**：新增 `MASTER_PTW_R = 2`，`MemRouteBlock` 将 PTW 读请求零额外气泡直发 L2，彻底解除对 L1D P3 的干扰与污染。
- **L1D 1RW 与分体探索旋钮**：`DCACHE_BANKS=4|8|16`、`DCACHE_1RW=0|1`、`DCACHE_WORD_BANK=0|1`（按行内 64-bit word `addr[5:3]` 8-bank 分体；64B fill 占满 8 bank 1 拍）、`DCACHE_SWB=8`（8 项 Load 优先 Store 写合并缓冲：同 `(set, bank)` 合并、空闲 bank 免费刷入 1RW SRAM、仅满时抢占）。

---

## 3. 正确性验证

- **组合依赖契约**：`comb_graph.py --check` & `gen_top_order.py --check` 通过（22 模块 / 43 相位 / 0 违约 / 0 冒险，`SimCpu::cycle()` 零改动）。
- **默认关闭态 0-diff 门禁**：`run_gate.sh` **62/62**、`PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68** 全部 0 周期差 PASS。
- **裸机全量回归**：`CACHE_HIER=1` / `L3_VICTIM=1` / `DCACHE_BANKS=8 DCACHE_1RW=1` / `PTW_L2=1` 四组均 **130/130 PASS**（0 失败）。
- **Linux 完整启动（`linux_check.sh`，90M 拍上限）**：`CACHE_HIER=1`（NINE）、`CACHE_HIER=1 L3_VICTIM=1`（Victim）、`CACHE_HIER=1 DCACHE_BANKS=8 DCACHE_1RW=1` 三组全部启动至 `rv64 login:`（`login=1 oops/panic=0`）。
  - 联调期间捕获并修复了两处硬件级死锁：① L2/L3 下游 `VQD(WAIT_AW)` 与 `MSHR(WAIT_AR)` 同行互等闭环；② `MASTER_ICACHE` 满 8 个 demand txid 时 FDIP 响应（`id>=8`）队头阻塞 demand 响应（`id<8`）的 HoL 死锁（采用两拍无竞争 `ic_switch_hold_` 安全切换机制解决）。

---

## 4. SPEC06 INT 386/386 全量 DSE 结果（2 GHz，PMU=1，0 失败）

结果路径：`/nfs_global/S/houruyao/spec06_rv64gc/tm/res_l2l3_*_386/`。

### 4.1 第一轮：包容关系、L3 替换策略、L3 预取与行分体 1RW L1D（385 公共点 / 386 完整点）

| 配置 | GEOMEAN IPC | vs `base` | 关键现象与结论 |
| --- | ---: | ---: | --- |
| `l2l3_base`（`main` `954c652`） | **2.0160** | — | 2 级 4 MiB 乐观 LLC 基线（vs `f2ff40a` `-0.56%`） |
| `l2l3_nine`（1M L2 + 16M DRRIP NINE L3 + PTW→L2） | **2.2524** | **+11.53%** | L2 PTW 命中 **92.2%**（20.85M/22.61M）；`mcf +60.9%`、`gcc +52.2%`、`omnetpp +23.8%`、`xalancbmk +22.2%` |
| `l2l3_victim`（同上 + `L3_VICTIM=1`） | 2.2431 | +11.06% | 落后 NINE `-0.47%` 且多出 **77.0M** L2→L3 clean victim 写回（L3 写流量 5.3×、1RW 停顿 2.5×）→ **淘汰** |
| `l2l3_srrip`（同 NINE + `L3_REPL=srrip`） | **2.2871** | **+13.24%** | 领先 DRRIP **+1.54%**（`libquantum` 从 `-12.97%` 翻正至 `+4.08%`，DRRIP BIP 过早驱逐流式行）且 RTL 更简 → **采纳** |
| `l2l3_l3pf`（同 NINE + `L3_PF=1`） | **2.3088** | **+14.32%** | 32 项双向 Stream 预取（准确率 62.4%）将 L3→DDR miss 砍半（36.7M→19.2M），额外 `+2.50%` → **采纳** |
| `l2l3_l1d8b1rw`（同 NINE + 8b 行分体 1RW L1D） | 2.1494 | +6.42% | `456.hmmer` 暴跌 **`-27.93%`**（同行 Load/Store 撞同一 line-bank）→ **淘汰行分体 1RW** |

### 4.2 第二轮：最优三级收口（`SRRIP + L3_PF=1`）与 L1D 字交错真 1RW + 8 项 SWB（全量 386/386）

| Benchmark | `base` | `r2_best` (16b 1R1W, vs base) | `8b1r1w` (vs R2) | `w8b1rw` (vs R2) | **`w8b+swb` (vs R2)** |
| --- | ---: | ---: | ---: | ---: | ---: |
| `400.perlbench` | 3.4579 | 3.6095 (+4.39%) | 3.5811 (-0.79%) | 3.5746 (-0.97%) | **3.6387 (+0.81%)** |
| `401.bzip2` | 2.4819 | 2.5762 (+3.80%) | 2.5572 (-0.74%) | 2.5924 (+0.63%) | **2.6137 (+1.45%)** |
| `403.gcc` | 1.7375 | 2.7540 (+58.50%) | 2.7486 (-0.20%) | 2.7115 (-1.54%) | 2.6918 (-2.26%) |
| `429.mcf` | 0.3881 | 0.6318 (+62.78%) | 0.6249 (-1.09%) | 0.6287 (-0.49%) | 0.6302 (-0.26%) |
| `445.gobmk` | 2.3517 | 2.3895 (+1.61%) | 2.3771 (-0.52%) | 2.3988 (+0.39%) | **2.4192 (+1.24%)** |
| `456.hmmer` | 6.4285 | 6.4691 (+0.63%) | 6.2536 (-3.33%) | 5.2708 (-18.52%) | **6.3303 (-2.15%)** |
| `458.sjeng` | 2.6214 | 2.5501 (-2.72%) | 2.5371 (-0.51%) | 2.5510 (+0.04%) | **2.5691 (+0.75%)** |
| `462.libquantum` | 1.7936 | 2.0418 (+13.84%) | 2.0420 (+0.01%) | 2.1722 (+6.39%) | **2.1831 (+6.92%)** |
| `464.h264ref` | 4.4788 | 4.6428 (+3.66%) | 4.5177 (-2.69%) | 4.9091 (+5.74%) | **4.9974 (+7.64%)** |
| `471.omnetpp` | 0.9407 | 1.1529 (+22.56%) | 1.1522 (-0.06%) | 1.1578 (+0.42%) | **1.1612 (+0.72%)** |
| `473.astar` | 1.2303 | 1.3496 (+9.70%) | 1.3348 (-1.10%) | 1.3629 (+0.98%) | **1.3693 (+1.45%)** |
| `483.xalancbmk` | 2.1136 | 2.5705 (+21.61%) | 2.5505 (-0.78%) | 2.6059 (+1.38%) | **2.6114 (+1.59%)** |
| **GEOMEAN vs R2** | 2.0160 | **2.3189 (+15.03%)** | 2.2961 (-0.99%) | 2.3037 (-0.66%) | **2.3526 (+1.45%)** |
| **GEOMEAN vs BASE** | **2.0160** | **2.3189 (+15.03%)** | 2.2961 (+13.89%) | 2.3037 (+14.27%) | **2.3526 (+16.70%)** |

---

## 5. 定型结论（RTL 落地规格）

- **L1D（64 KiB, 8-way）**：改为 **8-bank × 64-bit 按行内 `addr[5:3]` 字交错的真 6T 1RW SRAM** + **8 项 Load 优先 Store 写合并缓冲（SWB）**——消除假 1R1W 与 4× padding，bank 减半且性能反超 16-bank 1R1W **+1.45%**。
- **PTW**：独立 `MASTER_PTW_R = 2` 直连私有 L2（脱离 L1D P3）。
- **私有 L2（1 MiB, 8-way, 4-bank）**：真 6T 1RW（512 set/bank 零 padding）、Serial Tag→Data（tag=2, data=3）、NINE、SRRIP、6 MSHR + 4 VQD / bank（PTW 预留 1）、内置 BOP + Bingo 4KB（仅 DCache 训练）。
- **共享 L3（16 MiB, 16-way, 4-slice）**：真 6T 1RW HD SP 宏（4096 set/slice）、Serial Tag→Data（tag=3, data=5，总命中 ~37–40 拍）、XOR slice 哈希、**NINE**、**SRRIP**、**32 项双向 Stream 预取器**、8 MSHR + 8 VQD / slice。
- **整机收益**：SPEC06 INT 386/386 2 GHz 几何平均 IPC **`2.0160 → 2.3526 (+16.70%)`**；固定大程序（零环境变量默认态）：`dhrystone` **`93,757` (IPC 2.756, `−9.23%`)**、`coremark` **`255,064` (IPC 2.477, `−12.45%`)**、`memory-stress-small` **`218,716` (IPC 4.795, `−31.06%`)**。

---

## 6. RTL 落地、全量验证与 TSMC 28nm Tier 1 PPA

### 6.1 RTL 实现与开关清理
- **全片零 `ttg_sram_1r1w` 残留**：
  - `rtl/memsys/dcache/`：删除旧 `dcache_bank.sv`，`dcache_arr.sv` 重构为 8-bank `addr[5:3]` 字交错真 6T 1RW（32×`256×64` Data + 8×`256×72` 副本 Tag = **40 颗真宏**），新增 `dcache_swb.sv`（8 项 Load 优先 Store 写合并缓冲）。
  - `rtl/memsys/mem_route/` & `mem_top/`：PTW 改为 P3 仅查找一致性探测（零 L1D 污染），缺失当拍零气泡经 `MASTER_PTW_R = 2` 直连私有 L2。
  - `rtl/memsys/l2_cache/` & `l3_cache/` & `axi_subsys/`：删除旧单引擎 `axi_interconnect/`（9 文件）与 `axi_llc/`（24 文件），新增 1 MiB 4-bank 真 1RW 私有 L2（含 BOP+Bingo、ICache `ic_switch_hold`、2-cycle 脏受害行写回）与 16 MiB 4-slice 真 1RW 共享 L3（XOR slice、NINE、SRRIP、32 项静态并行 CAM 双向 Stream 预取器）。
- **`trace-model` 默认对齐与既有 Bug 修复**：
  - 删除全部 `CACHE_HIER` / `PTW_L2` / `DCACHE_*` / `L2_*` / `L3_*` 实验开关，使 EXP-076 三级全真 1RW 配置成为唯一零环境变量默认态（`PF_ENABLE=0` 同步关 L1D/L2/L3 预取器）。
  - 联调 Linux 26 窗 `s02`/`s13` 时定位并修复一处既有 `trace-model` Bug：ICache 取指/重填快照（`icache_top.cpp` ×2、`trace_hook.h`、`MemRouteBlock.cpp`）此前调用投机 `tbhook::mem_read()` 而非 `tbhook::mem_read_committed()`，导致错路投机 store 在重填瞬间污染 `.text` 指令行。修复后 77/77 参考周期不变且 `s02`/`s13` 100% 归零对齐。

### 6.2 三仓对齐与全套门禁结果
- **`trace-model`**（零环境变量）：`comb_graph.py --check`（22 模块 / 43 相位 / 0 隐患）、`run_gate.sh` **62/62**、`PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68** 全通。
- **`rtl`**：`gen_cfg.sh`（169 常量 0 差）、全仓 `lint.sh`（41 目录）+ `lint_chip.sh` + `lint_soc.sh` 均 **0 警告/0 错误**；`fm_gate.sh`（`SOC_FM=1 SOC_ASSERT=1`）**77/77 PASS（0 FM、0 SVA、0 周期差）**；`soc_gate.sh`（w64 + w128）**11/11 PASS**。
- **Linux 26 窗整核对齐（`eda-07`，8 线程静态 `core_tb`，每窗 400 万周期）**：**26/26 PASS、0 FAIL**，累计 **`142,119,344` 条指令**逐条对拍 `function-model` **0 不一致**，26 窗全部 PT/UP 指纹 100% 逐拍全等（`/nfs_global/S/houruyao/linux_ckpt_rv64gc/l2l3_p3/out_26w/summary.txt`）。

### 6.3 TSMC 28nm HPC+ Tier 1 PPA（`SYNTH_TSMC28_SRAM` 真 1RW 宏，`clk=0.50ns`，全 `PT_LINK_STATUS=1`）

| 模块 | 真 1RW 宏数 | Macro 面积 (`µm²`) | Logic+FF (`µm²`) | 总面积 (`mm²`) | FFs | WNS (`ns`) | TNS (`ns`) |
|---|---:|---:|---:|---:|---:|---:|---:|
| **`dcache`**（vs EXP-075 `4.394 mm²` / 576 宏） | **40** (−93.1%) | 343,485 | 629,124 | **0.973** (−77.9%) | 51,815 | `−1.49` | `−47,525` (−61.0%) |
| **`l2_bank`**（256 KiB 单 bank） | **67** | 1,017,262 | 1,709,940 | **2.727** | 21,280 | `−2.97` | `−43,404` |
| **`l3_slice`**（4 MiB 单片） | **1,056** | 16,033,256 | 1,549,333 | **17.583** | 33,972 | `−2.97` | `−252,020` |
| **`l3_stream_pf`**（优化后，−77.5% 面积） | 0 | 0 | 63,525 | **0.064** | 2,020 | `−2.03` | `−3,417` |

详见 `docs/TIMING.md` 与 `rtl/docs/09-synthesis-report.md` §25。

