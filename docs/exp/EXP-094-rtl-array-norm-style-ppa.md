# EXP-094：RTL 数组规范化 + P0–P2 编码/可验证性规范重构与全核 4-State 复位扫表

- **日期**：2026-12-13
- **分支**：`rtl` `rtl/array-norm`（合入 `main`）；`trace-model` `exp/rtl-style-norm`（合入 `main`）；`function-model` 未动
- **状态**：**已合入 `main`**
- **目的**：
  1. 响应 Verimod 形式等价证明需求，消除全仓多维端口与内部 2D+ unpacked 数组、拆分 `icache_tag_bank` 存储叶节点，根除隐式 `$mul` / `$shift` / `$shiftx` 与多写口展开爆炸；
  2. 全量落地《Huma RTL 编码与可验证性风格指南》（P0–P2）：全局共享 `ttg_rst_sweep` 复位扫表广播、消除 4-state X-态死锁与千项单周期异步复位、删除 `prf_write_arb` 16.6 kb 宽总线、宽移位 FIFO 改零移位 Ring Buffer、收敛全部 6 处非算术 `` `ifdef SYNTHESIS `` 分叉、提取 `rob_bank.sv`、以及按 Owner 要求同步对齐 `trace-model`（L2 ICache 双环队列 + Berti 共享读口）并重刷三顶层 SMIC 12nm 完整 DC/PT 基线。

## 1. 核心改动

### 1.1 RTL（`rtl` `00fa62c..2f1a3a2`，123 files）
- **数组规范化与存储叶拆分**：抽出 1D `icache_tag_bank.sv`，全仓消除所有 2D+ 端口及内部 unpacked 数组；`ftq_bpu.sv` 保持 4-state 动态位选并新增 `tests/array_norm_eq/run.sh`（`ftq_bpu` 4-state + `icache_arr` 100k 周期 + 故障注入）。
- **P0-1 零幽灵 `$mul` / `$shift`**：消除 `tlb_mmu_pkg::compose_paddr`、`ptw_walk_engine`、`l2_cache`（`b*6` 移位加）、`l2_bingo_agt`（5-bit 移位）、`dcache_{pkg,mshr,wb,swb}` 与 `icache_{arr,ctl,swap}` 的动态乘/移位切片；Yosys `slang` 审计确认全目标模块 0 `$mul` / 0 `$shift` / 0 `$shiftx`。
- **P0-2 + P1-1 全局 4-State 复位扫表与单写口 SRAM**：`ttg_sram_pkg.sv` 定义 `SRAM_SWEEP_AW=13`，`ttg_rst_sweep.sv` 输出 `sw_addr_o` 并沿 `soc_crg → chip_top/soc_top → core_top → front/back/mem/axi` 广播至所有 `ttg_sram_1rw`/`1r1w`、`bpu_plru`、`l2_bingo_pht`（根除未复位 `sw_q` 4-state X 死锁与单拍千项复位环）；`ttg_sram_1rw/1r1w` 收敛为单写口 `bit_mask`；撤销 `bpu_uftb`/`ptw_walk_l2tlb` 36k 载荷异步复位；`dcache_arr`（`-88.2%` cells）与 `lp_wake`（`-58.6%` cells）改同组定向合并写。
- **P0-3 / P2-3 去宽总线与并归写回**：删除 `prf_write_arb.sv`（消除 16,640-bit 跨模块总线，窄写口直连 `prf_regfile.sv`）；`dispatch_busy_table`（`-55.5%` cells）、`isu_wake_bus`、`lp_core`（`stq_bloom_d`）改预译码并行 `|`；`ren_arch_cnt` 改同标签合并稀疏写回；`dcache_wb` 改预展开整行位掩码扁平写回（去 3 层嵌套循环）；`l3_slice` 删 `rout_d` 整表写回改定向写；`rob_core` 抽出 8-bank `rob_bank.sv`。
- **P0-4 + P2-1/2/4 零移位 Ring Buffer & 组合收敛**：`l2_cache`（`ic_dem_q`/`ic_pf_q` 双环 + `up_r_q`/`up_b_q`）、`l2_pfq`、`l3_cache`、`l3_slice`、`dcache_pf_berti_hist`（共享单 1344-bit 读口）、`soc_axi_downsizer*`、`soc_axi_xbar_wr` 全面改零移位环形队列，清零 `soc_axi_xbar_{rd,wr}` 的 `% NM`/`% NS_TOT`；`bpu_ftb_brq` 改 Sklansky 并行前缀入队并去掉载荷复位；收敛全部 6 处非算术 `` `ifdef SYNTHESIS `` 分叉（`ttg_pick_k`、`ttg_onehot_mux`、`ttg_first_set`、`ttg_popcount`、`front_head_fix`、`bpu_hist_vec`）；打包 `isu_age_matrix`/`lp_rawq`/`lp_ldmeta`/`bpu_spec` 内部表；同步更新 `rtl/docs/01-rtl-coding-standard.md` 与 5 份模块文档。

### 1.2 模型对齐（`trace-model` `71a162d` + 基线刷新 `8ad4fef`）
- `AXI_L2.{h,cpp}`：将 `MASTER_ICACHE` `up_r_q` 拆为 `ic_dem_q`（8 项）+ `ic_pf_q`（8 项）双零移位环形队列（Demand > Prefetch 2:1 仲裁 + 1 拍无竞争 `ic_switch_hold_`），并将 bank 回写约束为每拍每目标队列最多 1 次写入（`WR_PORTS=1`）。
- `MemSubSystem/include/DataPrefetcher.h`（`BertiHw`）：H1 检索门控为 `(!trn_v_cur || hset(srchq[0].pc) == hset(trnq[0].pc))`，严格匹配共享单 1344-bit `hist_q` 读口。
- 刷新 `results/baseline/{baseline,baseline_nopf,baseline_c}.csv` 与 `docs/PROJECT.md`（大程序：`dhrystone 83,025 (3.112)`、`coremark 247,069 (2.557)`、`memory-stress-small 229,524 (4.569)`）。

## 2. 性能与全量验证结果

### 2.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `spec_tma_weighted_093.py --strict` 0 违例）
- **Geomean IPC**：`2.3560 (EXP-093) → 2.3550`（**`-0.04%`**），**`15.135 分/GHz`**（2 GHz 约 `30.27`），四类顶层 TMA（`Ret 34.5%` / `BadSp 18.8%` / `FE 24.7%` / `BE 22.0%`）变化全部 `±0.0 pp`。

### 2.2 全套功能与等价门禁（100% 绑定 `2f1a3a2` + `71a162d`）
- `doc_lint.py`：105 活文档 0 错。
- `trace-model`：`comb_graph` 0 违例（22 模块 43 相位）、`run_gate` 62/62、`PF_ENABLE=0` 62/62、`run_gate_c` 68/68。
- `rtl`：`make cfg` 134 常量 0 差、全仓 `lint.sh`（41 目录 + `lint_chip`/`lint_soc`，含 `-DSYNTHESIS`）0 告警、`SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1 SOC_XINIT_UNIQUE=1` `fm_gate` **78/78 PASS（0 周期差）**、`soc_gate`（w64, `--assert`, 含 `soc_reset_boot`）**8/8 PASS**、集群 3 机 **Linux 26/26 窗（132.60M Sv39 指令）PT/UP 100% 逐拍全等、0 FM/SVA 错**。
- **专项等价与 4-State 单元测试（全绿 + 故障注入全检出）**：
  - `tests/array_norm_eq/run.sh`（`ftq_bpu` 4-state + `icache_arr` 100k 周期 + 双故障注入）
  - `ren_arch_cnt`（5 万拍，同标签多端口/净零抵消 + `cyc=1` 故障注入）
  - `lp_wake`（5 万拍，同桶交错训练/饱和边界 0–3 + `cyc=3` 故障注入）
  - `bpu_ftb_brq`（5 万拍，37,593 次 `upd_en` 弹出/前缀入队/回绕/复位 + `cyc=9` 故障注入）
  - `common_prims`（10 万次）、`rob_0cyc_eq`（3 模式 × 2 万拍）、`l2bank_0cyc_eq`（2 模式 × 2 万拍）、4-state `iverilog` 上电 X 态 `ttg_rst_sweep + ttg_sram_1rw/1r1w` 扫表（`4STATE_SRAM_SWEEP_PASS`，0 X bit）。

### 2.3 三顶层 SMIC 12nm 9T 完整 DC + PrimeTime CCS 实测（`0.667ns / unc 0.03ns / io 0.05ns / ULVT=0 / mode=real / 16C compile_ultra`）
| 顶层 | 口径 | WNS (ns) | CPL (ns) | TNS (ns) | Leaf Cells | Cell Area (µm²) | DRC |
|---|---|---:|---:|---:|---:|---:|---:|
| **`front_top`** | `main` (`8bd7caf`) PT | `-0.30` | `0.91` | `-24,176` | `694,601` | `911,623` | 0 |
| | 候选整顶 (`3652070`) PT | `-0.31` | `0.92` | `-24,558` | **`650,233` (-6.4%)** | **`896,519` (-15,104)** | 0 |
| | 候选拼装 (`2f1a3a2`) PT | `-0.39`* | `1.00`* | **`-21,623` (-10.6%)** | `657,615` (-5.3%) | `898,927` (-12,696) | 1 |
| **`back_top`** | `main` (`8bd7caf`) PT | `-0.61` | `1.22` | `-77,839` | `2,345,287` | `702,667` | 2 |
| *(2f1a3a2 0 改动)* | 候选整顶 (`2f1a3a2`) PT | `-0.62` | `1.23` (DC `1.22`) | `-78,054` | `2,356,553` | **`700,323` (-2,344)** | 4 |
| **`mem_top`** | `main` (`8bd7caf`) PT | `-0.69` | `1.29` | `-121,353` | `1,852,824` | `15,781,317` | 3 |
| | 候选整顶 (`3652070`) PT | **`-0.56` (+130 ps)** | **`1.17`** | **`-94,981` (-21.7%)** | **`1,641,052` (-11.4%)** | **`15,761,862` (-19,455)** | 0 |
| | 候选拼装 (`2f1a3a2`) PT | **`-0.63` (+60 ps)** | `1.24` | **`-83,789` (-31.0%)** | `1,667,372` (-10.0%) | `15,769,258` (-12,059) | 0 |

- **全核总收益（三顶层完整 DC 合计）**：Cell Area 净减 **`-36,903 µm²`**，Leaf Cells 净减 **`-244,874`（`-5.0%`）**，整核最差瓶颈由 `mem_top` `-0.69 ns` 改善至 `back_top` `-0.62 ns`（**整核 Fmax 净提升 +70 ps**）。
