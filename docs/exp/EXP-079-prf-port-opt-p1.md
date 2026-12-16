# EXP-079：PRF 读写端口 Phase 1 收敛（`STD 3→2` / `IQ_STD 16→24` / `AMO→STD0` / `FP→INT→17`）与 `mem_axi` ICache 响应修补

- 日期：2026-12-02
- 分支与合入提交：
  - `trace-model`：`exp/prf-p1` → 已合入 `main`（[`2197f4f`](../../trace-model/include/config.h)）
  - `rtl`：`rtl/prf-p1` → 已合入 `main`（[`f76de18`](../../rtl/rtl/backend/prf/prf.sv)，另前置修复 `mem_axi` ICache 读响应寄存 [`c5f9d48`](../../rtl/rtl/core/core_tile/core_tile_mem.sv)）
  - 总仓库：已合入 `main`（本文件所在提交），状态见 [EXPLORATION.md](../EXPLORATION.md)、[MAIN_RECORDS.md](../MAIN_RECORDS.md)、[TIMING.md](../TIMING.md)、[PMU.md](../PMU.md) 与 [TODO.md](../TODO.md)

## 1. 动机与问题定位

此前 8 宽整数/浮点乱序核（`ISSUE_WIDTH = 19`）的物理寄存器堆读取/写回口长期按端口全功能分配，其中整数 PRF（256×64b）多达 **27 读 13 写**、浮点 PRF（96×64b）**12 读 6 写**，在 Yosys/SMIC 12nm FF-array 口径下仅 `prf` 单模块面积就达 `291,646.71 µm²`：
1. **`STD` 口冗余**：原本设置 3 个 `STD` 发射口（port 11..13、`IQ_STD = 16`），但多数整数周期 store data 吞吐远低于 3/拍；减少 1 个 `STD` 口（3→2）并用节省出的少量面积把 `IQ_STD` 从 `16` 扩至 `24` 吸收突发 store，可在仅掉约 `0.1%~0.2%` IPC 的前提下直接削减整数 src2 与浮点 src2 各 1 个 PRF 读口、以及 1 条写回通道与发射槽。
2. **`STD1` 无需 `AMO` / INT `src1`**：所有原子指令（`AMO*`）均需在 `STD` 读 `src1` 并经 `sdu` 内 `AMO ALU` 计算，而 `AMO` 发射频率极低；把 `AMO` 固定绑定至 `STD0`（port 11），`STD1`（port 12）即可去除整数 `src1` PRF 读口、旁路和 `sdu` 内核外 `AMO` 数据通路（`sdu #(.HAS_AMO(i == 0))`，`STD1` 退化为纯 `src2` 直通）。
3. **`FP→INT` 固定绑定末口 `17`**：仅有极少数 `FP→INT`（`fclass`/`fcmp`/`fmv.x.w/d`/`fcvt.w/l` 等，`dest_en && !dest_fp`）写整数寄存器，原本所有浮点端口都在整数 WB 旁路与整数 PRF 写口占用通路；将其收敛到最后一个 `FMISC` 端口（port 17，原 18 随 `ISSUE_WIDTH 19→18` 变为 17），可把整数写回/WB 旁路宽度 `INT_WL` 由 `13` 压至 `11`（`WB_FP_BASE + 1`）。
4. **验证对比的 STD 简化实验**：同步验证过 STD 去快速唤醒（改为 EX 唤醒或 WB 唤醒），确认在 SPEC06 386 点上分别损失 `−1.36%` 与 `−2.16%`，远高于 Phase 1 Option A 的 `−0.17%`，因此不采纳去快速唤醒。

## 2. Phase 1 Option A 架构与 RTL 改动

### 2.1 `trace-model`（`2197f4f`）
- [include/config.h](../../trace-model/include/config.h)：`CFG_STD_PORTS` `3 → 2`，`CFG_STD_IQ_SIZE` `16 → 24`。自动派生：`ISSUE_WIDTH 19 → 18`、`TOTAL_FU_COUNT 28 → 27`、`ROB_WB_WIDTH 21 → 20`、`WB_LANES 14 → 13`。
- [back-end/include/IssueQueue.h](../../trace-model/back-end/include/IssueQueue.h)：新增 `port_uop_allowed()`，禁止 `AMO` 发射到 `STD1`（仅允许 `STD0`）、禁止 `FP→INT`（`dest_en && !dest_fp`）发射到非末口 FP（仅允许末口 port 17）。

### 2.2 `rtl`（`f76de18` 与前置 `c5f9d48`）
- [ttg_cfg_pkg.sv](../../rtl/rtl/common/ttg_cfg_pkg.sv)：经 `make cfg` 生成 172 个常量，与实验分支逐字节一致。
- [isu_iq.sv](../../rtl/rtl/backend/isu/isu_iq.sv)：新增 `PORT_NO_AMO`（port 12 `STD1` 屏蔽 `is_atomic`）与 `PORT_NO_F2I`（port 15/16 `FP0..1` 屏蔽 `dest_en && !dest_fp`），在入队预译码 `slot_cap_q` 阶段完成门控（[isu.md](../../rtl/docs/modules/isu.md)）。
- [prf.sv](../../rtl/rtl/backend/prf/prf.sv)：整数读口 `27R → 24R`（`STD` 减口去 2R、`STD1` 去 INT `src1` 1R）、整数写口与 WB 旁路 `13W → 11W`（`INT_WL = WB_FP_BASE + 1`）、浮点读口 `12R → 11R`（[prf.md](../../rtl/docs/modules/prf.md)）。
- [sdu.sv](../../rtl/rtl/backend/exu_fu/sdu.sv) & [exu.sv](../../rtl/rtl/backend/back_top/exu.sv)：`sdu` 参数化 `HAS_AMO`（`exu` 中例化为 `sdu #(.HAS_AMO(i == 0))`），`STD1` 成为纯 `src2` 直通（[exu_fu.md](../../rtl/docs/modules/exu_fu.md)）。
- **前置 `mem_axi` Bugfix（[`c5f9d48`](../../rtl/rtl/core/core_tile/core_tile_mem.sv)）**：Linux 检查点 `s15_inst75000000`（周期 `2,904,719`）检出当 `l2_cache` `ic_switch_hold_q` 置 `suppress_ic=1` 强迫组合线 `ax_rd_resp_data[0] = 512'd0` 而 `ad_resp_valid[0]` 仍为 1 时，未寄存的 ICache 读数据被清零；于 [mem_axi.sv](../../rtl/rtl/core/core_tile/core_tile_mem.sv) 增加 `ic_resp_data_q` 锁存，与 `axi_cpu_port_adapter`（`CLEAR_ON_POP=1`）及模型 `SimCpu::icache_port_regs_seq()` 对齐（[mem_top.md](../../rtl/docs/modules/mem_top.md)）。

## 3. SPEC06 INT 全量 386/386 点性能评估（2 GHz，`PMU=1`）

### 3.1 5 组探索配置对比（`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_prf_p1_*`，相对 `EXP-077` `2.3621`）

| 配置目录 | 说明 | 386 点通过 / `--strict` 违例 | Geomean IPC | 相对 `EXP-077` |
| --- | --- | :---: | ---: | ---: |
| `res_rtl_ss512_386` | `EXP-077` 基线（`STD 3`, `IQ_STD 16`, INT `27R/13W`, FP `12R`） | `386/386` / 0 违例 | `2.3621` | `0.00%` |
| `res_prf_p1_iq16` | Phase 1 Option A（保持 `IQ_STD 16`） | `386/386` / 0 违例 | `2.3532` | `−0.38%` |
| **`res_prf_p1_iq24`** | **Phase 1 Option A 采纳版（`IQ_STD 16→24`）** | **`386/386` / 0 违例** | **`2.3581`** | **`−0.17%`** |
| `res_prf_p1_iq32` | Phase 1 Option A（`IQ_STD 32`） | `386/386` / 0 违例 | `2.3586` | `−0.15%` |
| `res_prf_p1_exwk32` | 额外验证：`STD` 改 EX 唤醒 + `IQ_STD 32`（未采纳） | `386/386` / 0 违例 | `2.3301` | `−1.36%` |
| `res_prf_p1_wbwk32` | 额外验证：`STD` 改 WB 唤醒 + `IQ_STD 32`（未采纳） | `386/386` / 0 违例 | `2.3111` | `−2.16%` |

### 3.2 采纳版（`res_prf_p1_iq24`）12 基准加权明细（TMA 见 [PMU.md](../PMU.md) §7）

| Benchmark | `EXP-077` IPC | `EXP-079` IPC | 变化 |
| --- | ---: | ---: | ---: |
| `400.perlbench` | `3.8787` | `3.8700` | `−0.23%` |
| `401.bzip2` | `2.8104` | `2.8051` | `−0.19%` |
| `403.gcc` | `2.4910` | `2.4803` | `−0.43%` |
| `429.mcf` | `0.5887` | `0.5866` | `−0.35%` |
| `445.gobmk` | `2.4337` | `2.4231` | `−0.44%` |
| `456.hmmer` | `6.3046` | `6.4105` | `+1.68%` |
| `458.sjeng` | `2.5741` | `2.5780` | `+0.15%` |
| `462.libquantum` | `2.2350` | `2.2301` | `−0.22%` |
| `464.h264ref` | `5.0255` | `4.9207` | `−2.09%` |
| `471.omnetpp` | `1.1793` | `1.1800` | `+0.06%` |
| `473.astar` | `1.4083` | `1.4082` | `−0.01%` |
| `483.xalancbmk` | `2.5626` | `2.5638` | `+0.05%` |
| **Geomean** | **`2.3621`** | **`2.3581`** | **`−0.17%`** |

## 4. SMIC 12nm 9T Tier 1 综合评估（`0.50 ns`, `PT_LINK_STATUS=1`）

同工艺对照报告目录：`$CLUSTER_DATA_DIR/fast_ppa_eval/{smic12_base_3b54312,smic12_prf_p1}/t1_<模块>/`（详细数据见 [09-synthesis-report.md](../../rtl/docs/09-synthesis-report.md) §27 与 [TIMING.md](../TIMING.md)）：

| 模块 (`mode`) | 基线面积 (`µm²`) | `EXP-079` 面积 (`µm²`) | 面积变化 | WNS (`ns`) | TNS (`ns`) | 逻辑级数 |
| --- | ---: | ---: | ---: | --- | --- | :---: |
| `prf` (`none`) | `291,646.71` | `261,266.55` | **−30,380.16 (−10.42%)** | `−0.25 → −0.24` (+0.01) | `−4,776.04 → −4,310.91` | `30 → 20` |
| `isu` (`none`) | `184,043.98` | `188,887.02` | `+4,843.04 (+2.63%)` | `−0.94 → −0.96` (−0.02) | `−16,411.92 → −16,887.54` | `38 → 32` |
| `exu` (`none`) | `82,959.76` | `81,721.51` | **−1,238.25 (−1.49%)** | `−1.70 → −1.57` (+0.13) | `−4,558.98 → −4,434.97` | `71 → 72` |
| **`back_top` (`bb`)** | **`1,170,077.84`** | **`1,138,019.41`** | **−32,058.43 (−2.74%)** | `−1.83 → −1.85` (−0.02) | **`−216,105.31 → −213,439.52`** | `90 → 39` |

- **WORKFLOW §8.1 时序波动接受说明**：`isu` WNS `−0.94 → −0.96 ns`（`−0.02 ns`）源于 `IQ_STD` `16→24` 扩容及 `port_uop_allowed` 发射口预译码屏蔽；`back_top (bb)` WNS `−1.83 → −1.85 ns`（`−0.02 ns`）属 Tier 1 Yosys+PT 黑盒缓冲波动。`prf`（WNS `+0.01 ns` / 级数 `−10`）、`exu`（WNS `+0.13 ns`）与 `back_top` TNS（净改善 `2,665.8 ns`、`Pins 17.56M → 17.03M`、净省 `32,058.43 µm²`）全面受益，接受该波动合入。

## 5. 合入全套门禁验证结果

- **`trace-model`（`2197f4f`，零环境变量）**：
  - `comb_graph.py --check`：`22 modules, 43 phases, 0 contract mismatches, 0 hazards`。
  - `run_gate.sh`：**62/62 PASS**；`PF_ENABLE=0`：**62/62 PASS**；`run_gate_c.sh`：**68/68 PASS**；`linux_check.sh`：启动至 `rv64 login:`（0 Oops/panic）。
  - 2 GHz 大程序：`dhrystone` **`83,042`**（`3.1112`, `−1.05%` vs `83,920`）、`coremark` **`258,004`**（`2.4490`, `+1.16%` vs `255,042`）、`memory-stress-small` **`219,629`**（`4.7747`, `+0.67%` vs `218,164`）。
- **`rtl`（`f76de18`，含 `c5f9d48`）**：
  - `make cfg`：`172` 常量与实验分支 0 差；`diff -rq rtl/ ../rtl-prf-p1/rtl/` 为空；全仓 `lint.sh`（41 目录）+ `lint_chip.sh` + `lint_soc.sh` 0 告警/错误。
  - `SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1 SOC_XINIT_UNIQUE=1` `fm_gate.sh`：**78/78 PASS**（相对 [ref_cycles.txt](../../rtl/scripts/ref_cycles.txt) 0 周期差）。
  - `soc_gate.sh`（`DDR_DATA_W=64/128`）：**11/11 PASS**（`FAIL=0`）。
  - Linux 26 窗对齐（`compute-node/05/08`，共 `132,600,077` 条指令）：**26/26 PASS**，PT/UP 逐拍 100% 全等，0 FM 偏差。
- **后续 Phase 2 规划**（已更新至 [TODO.md](../TODO.md)）：在 Phase 1 `24R/11W` 基础上探索 BRU 并入 INT IQ、基于 `iss_rr_reg` 的 RR 拍读口动态仲裁与取消重发（目标压至 12–16 读口）以及多 bank / 定制寄存器堆替换。
