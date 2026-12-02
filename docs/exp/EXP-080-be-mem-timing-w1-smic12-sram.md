# EXP-080：后端 Wave 1a + 存储子系统 Wave 1c 时序收敛与全芯片 SMIC 12nm 真实 SRAM 宏接入

- **日期**：2026-12-02
- **状态**：**全栈完成并合入 `main`**
- **关联分支/工作树**：`exp/be-timing-w1` + `rtl/be-timing-w1`（Wave 1a）、`exp/mem-timing-w1c` + `rtl/mem-timing-w1c`（Wave 1c + `SYNTH_SMIC12_SRAM`）

## 1. 背景与目标

`EXP-077` 切换默认综合工艺至 **SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT+LVT`）** 并完成 `EXP-079` PRF Phase 1 收敛后，面向 2.0 GHz 目标存在三项高性价比时序与物理实现债务：
1. **后端局部关键链（Wave 1a）**：`ftq_ibuf` 读旁路、`prf` 唤醒译码、`isu` `PORT_NO_F2I` 死槽与迭代唤醒、`lsu` 指针/回放/写回、`exu` 乘除/FP 流水与 `rob` 异常写回仍存在可零/微代价切开的组合长链；
2. **存储子系统控制链与多周期读（Wave 1c）**：`dcache_swb` 3 端口串行合并循环、`l3_stream_pf` 28b 减法器与移位器、`l2_bank` / `l3_slice` S0↔S2 组合环路与大 SRAM 单拍读出成为存储子系统首要时序壁垒；
3. **SMIC 12nm 真实 SRAM 宏缺失**：`ttg_sram_1rw.sv` / `ttg_sram_1r1w.sv` 仍残留旧 `SYNTH_TSMC28_SRAM` 分支，尚未对接 SMIC 12nm VMC 真实 SRAM 宏。

## 2. 核心设计改动

### 2.1 Wave 1a：后端 8 项时序优化 + `PORT_NO_F2I` 剪枝
- **`ftq_ibuf`**：解耦 `ftq_ptr` / `ftq_meta` 读旁路与队首推进链；
- **`prf` / `isu`**：拆分 `prf_awake`、`isu_wake_iter` 唤醒链，并在 `u_wake_int` 裁剪 `EXP-079` `PORT_NO_F2I` 引入的 20 项死 `FP_RAW` 槽位；
- **`lsu`**：切分 `lp_core` / `lp_ptr` / `lp_rp` / `lp_wake` / `lp_wb` 与 `LsuPipeRequests`/`LsuPipeWriteback` 控制链；
- **`exu_ctrl` / `exu_fu` / `rob`**：优化 `mul_core` / `div_core` / `exu_iter_ctl` / `fp_i2f_core` / `fp_pipe_unit` 与 `exu_ctrl_wb_rob` / `rob_core` 写回与异常汇合路径。

### 2.2 Wave 1c：存储子系统 4 项时序优化（模型 + RTL 逐拍对齐）
1. **`dcache_swb.sv`（0 周期改动）**：取消 Step C 3 端口串行合并循环，改为并行 3 端口 `valid_ab` CAM + 3 组两两比较 + `ttg_pick_k(8,3)` + 并行 512b 展开 + 单级 4-way 字节归并；
2. **`l3_stream_pf.sv` + `AXI_L3.cpp`**：训练入口 1 拍寄存 `trn_*_q`、Step A/B 并行只读 `ent_q`（碰撞时 B 优先）、每项预存 `next_line`/`ahead`/`next_ok` 消除 28b 减法器、双 `ttg_first_set(32)` 取代移位器；
3. **`l2_bank.sv` / `l2_cache.sv` + `AXI_L2.cpp`**：1 项寄存 `tag_wr_q` 与纯 FF 前递；Data SRAM **2 拍读保持**（`data_rd_hold_q` + `L2_EV_WAIT_RD → L2_EV_DO_WR` + `VQ_WAIT_DATA`，0 额外延迟，含 SVA `prev_re_q |-> !(re_w || we_w)`）；纯 FF `s2_stalled`/`tag_avail` 与解耦 S0；16 项环形缓冲 `rout_q` 与寄存出站 AR/AW；
4. **`l3_slice.sv` / `l3_cache.sv` + `AXI_L3.cpp`**：同架构解耦 + **Tag SRAM 与 Data SRAM 双 2 拍读保持**（`tag_rd_hold_q` + `data_rd_hold_q`，0 额外延迟，均带 SVA 断言）。

### 2.3 全芯片 SMIC 12nm 真实 SRAM 宏库（`SYNTH_SMIC12_SRAM`）
使用 `compute-node` Synopsys VMC（`/eda-tools/software/synopsys/embedit/W-2024.09-SP1/bin/vmc`）与 `lc_shell` 生成 **17 颗 SMIC 12nm SFe LVT 外围真实 SRAM/RF 宏**（统一 `ssgs_ccw0p72vn40c` 角，存放于 `$CLUSTER_DATA_DIR/smic12_sram_db/`），并替换 `ttg_sram_1rw.sv` / `ttg_sram_1r1w.sv` 中的 `SYNTH_TSMC28_SRAM`：
- **L1D / BPU / Bingo PHT / STLB**：高速 1RW RF（`1p11sasrl128s`）：`256×64_wm`（`3,280.5 µm²`）、`256×72_wm`（`3,577.4 µm²`）、`512×168` 单宏 L2 Tag（`12,283.9 µm²`）、`64×32/64`、`128×64/136`、`256×140`、`512×8/72`；
- **L2 Data / L1I Data / SoC SRAM**：高速 1RW SRAM（`1p11sassl01ms`）：`512×256`（`23,064.3 µm²`）、`1024×256`（`40,578.2 µm²`）、`1024×32/64`；
- **L3 Tag+Meta**：高密度/性能 1RW SRAM（`1p11sadcl02ms`）：单宏 `4096×272`（`129,562.5 µm²`，免 8:1 bank mux）；
- **L3 Data（16 MiB）**：极高密度 1RW SRAM（`1p11sadel02ms`）：`4096×256_wm`（`100,602.6 µm²`，每 way 仅 2 宏，16 MiB 仅 `12.88 mm²`）；
- **1R1W 阵列（ROB / FTQ / BPU REC）**：真双口 1R1W RF（`2p11sacul128s`）：`64×64_wm`（`1,666.2 µm²`）。

## 3. SMIC 12nm 9T PPA 实测（`clk=0.50ns, unc=0.03ns, io=0.05ns`, 全 `PT_LINK_STATUS=1`）

### 3.1 Wave 1a（后端，对标 EXP-079 `main`）

| 模块 | 基线 WNS / 面积 | Wave 1a WNS / 面积 | 变化 |
|---|---|---|---|
| `t1_back_top`（bb） | `-1.85 ns` / `1,138,019 µm²` | **`-1.79 ns`** / **`1,132,736 µm²`** | WNS `+0.06 ns`，面积 `-5,283 µm²` |
| `t1_prf` | `-0.24 ns` / `261,267 µm²` | **`-0.17 ns`** / **`260,993 µm²`** | WNS `+0.07 ns` |
| `t1_isu` | `-0.96 ns` / `188,887 µm²` | **`-0.94 ns`** / **`184,604 µm²`** | WNS `+0.02 ns`，面积 `-2.28%` |
| `t1_ftq_ibuf` | `-0.93 ns` / `89,486 µm²` | **`-0.60 ns`** / **`87,422 µm²`** | WNS `+0.33 ns`，面积 `-2.31%` |
| `t1_lsu` | `-1.36 ns` / `401,720 µm²` | **`-1.27 ns`** / **`400,308 µm²`** | WNS `+0.09 ns`，TNS `-8.2%` |
| **Tier 2a `dc_lsu`** | `-0.76 ns`（`1.19 ns`）/ `287.3k` | **`-0.65 ns`（`1.08 ns`）** / `290.9k` | **Fmax `+10%`，TNS `-14.9%`** |

### 3.2 Wave 1c（存储子系统，含 SMIC 12nm 真实 SRAM 宏）

| 模块 | `main` 基线 WNS / Logic+FF | Wave 1c WNS / Logic+FF | 宏数 / Macro 面积 | 变化 |
|---|---|---|---|---|
| `dcache_swb`（0 周期） | `-1.14 ns` / `56,777 µm²` | **`-0.46 ns`** / **`25,382 µm²`** | 纯逻辑 | **WNS `+0.68 ns`（Fmax `+73%`），面积 `-55.3%`** |
| `l3_stream_pf` | `-2.52 ns` / `20,836 µm²` | **`-1.18 ns`** / **`9,372 µm²`** | 纯逻辑 | **WNS `+1.34 ns`（Fmax `+81%`），面积 `-55.0%`** |
| `dcache`（real SRAM） | `-2.11 ns` / `204,456 µm²` | **`-1.53 ns`** / **`174,448 µm²`** | 40 宏 / `133,595 µm²` | **WNS `+0.58 ns`（Fmax `+29%`），Logic+FF `-14.7%`，TNS `-22.9%`** |
| `l2_bank`（real SRAM） | — | **`-1.75 ns`** / **`56,821 µm²`** | 17 宏 / `381,313 µm²` | 99s 综合完成；2-cycle MCP STA 确认 Data SRAM `Q` 非瓶颈，现卡 `ADR` 扇出 |
| `l3_slice`（real SRAM） | — | **`-1.62 ns`** / **`71,807 µm²`** | 33 宏 / `3,348,845 µm²` | <5 min 完成，总面积 `3.421 mm²/slice`；2-cycle MCP STA 确认 Tag/Data `Q` 非瓶颈 |

## 4. 全量验证与 SPEC06 INT 386/386

- **trace-model**：`comb_graph` 0 违例（22 模块 43 相位）、`run_gate` **62/62**、关预取 **62/62**、`run_gate_c` **68/68**；固定负载 `dhrystone 83,964 (+1.11%)`、`coremark 244,726 (−5.15%)`、`memory-stress-small 220,014 (+0.18%)`。
- **RTL**：`make cfg` 172 常量 0 差、`lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 告警、`SOC_FM=1 SOC_SVA=1` `fm_gate` **78/78 PASS（0 周期差）**、`soc_gate.sh --skip-lint --skip-w128` **8/8 PASS**。
- **集群长测与 SPEC06**：
  - 独立分支实测（`DDR4_8Gb_x8_3200.ini` + `PMU=1`，对标 `res_prf_p1_iq24` `2.3581`）：Wave 1a **`-0.15%`**（386/386）、Wave 1c **`-0.29%`**（386/386），各自 Linux 26/26 窗 PT/UP 100% 全等；
  - 合入合并版（`EXP-080`）：全量 **SPEC06 INT 386/386**（`DDR4_8Gb_x8_3200.ini` + `PMU=1`，`spec_tma_weighted.py --strict` 0 违例）Geomean IPC **`2.3581 → 2.3501 (−0.34%)`**（最差 `-2.7%`，最佳 `+10.1%`），TMA 详表已同步刷新至 [PMU.md](../PMU.md) §7；合并版 Linux 26 窗对齐验证见 `MAIN_RECORDS.md`。
