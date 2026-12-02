# EXP-081 核心时序收敛 Wave 2（SMIC 12nm 真实 DC：`EXU` / `ISU` / `LSU` 切链与 `l2_bank` / `l3_slice` 实宏摸底）

- **日期**：2026-12-02
- **状态**：**已合入 `main`**（`trace-model` `85a01ca`、`rtl` `63f2375`）
- **工艺口径**：SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT + LVT`，Synopsys DC `W-2024.09-SP2` `dc-ultra-fast`，`0.50 ns / unc 0.03 ns / io 0.05 ns`，17 颗 VMC 真实 SRAM/RF 宏）

## 1. 目标与动机

在 `EXP-080` 完成后端 Wave 1a + 存储 Wave 1c 与全芯片 17 颗 SMIC 12nm 真实 SRAM 宏接入后，真实 SMIC 12nm DC（`dc-ultra-fast`）暴露出核内三大时序瓶颈：
1. **`exu`（`0.91 ns / 48 级`，~1.10 GHz）**：顶路径集中在 `fp_fma_core`（4 拍）与 `fp_fcvt_core`（单拍组合）；
2. **`isu`（`1.01 ns`，~990 MHz）**：顶路径集中在每槽 4 路 9-bit `match_cancel` CAM、`grant_free` 组合扣减与 `flush_br` 64-bit `u_br_cnt` 归约；
3. **`lsu`（`1.08 ns / 38 级`，~925 MHz）**：顶路径集中在 `L2b → g_l2w[0..3].u_wk → lp_ldq`、132 份 `extract_data`、MMIO `unc_busy` 环路，以及多处 `rotl64`/`rotr64`/`<< count`/64b `popcount` 硬件反模式；
4. 同步对 `l2_bank`（17 颗实宏）与 `l3_slice`（33 颗实宏 + 2-cycle MCP）完成真实 SMIC 12nm DC 摸底，确认下一轮存储子系统优化方向。

## 2. 核心改动（零实验开关，三仓严格对齐）

### 2.1 `EXU`（+16.7% Fmax，48 → 18 级）
- **`fp_fma_core.sv` 4→6 拍拆分**（`trace-model/include/config.h` `CFG_FP_FMA_LAT 5→7`，`ttg_cfg_pkg.sv` `FP_FMA_LAT = 6`）：S0 译码 + 4 路 27×27 部分积 → S1 106b 求和 + C 对齐 → S2 163b 加减 → S3 163b CLZ/规格化 → S4 次正规/舍入/打包；
- **`fp_fcvt_core.sv` 2 拍流水化**（复用既有 `FP_MISC_LAT = 2`，0 延迟/0 IPC 变化），`fp_pipe_unit.sv` 与 `tb/fp_synth/fp_synth_check*` 同步适配，**2,349,995 向量 0 差异**；
- **`isu_pkg.sv` 参数化 `FP_PORT_SLOTS = FP_FMA_LAT + 1 = 7`**（替换硬编码 `5`），`isu_wake_src.sv` / `isu.sv` 同步。

### 2.2 `ISU`（+16.1% Fmax）
- **4 路 9-bit `match_cancel` CAM → 2 级 4-bit 槽位掩码**：`isu_iq_store.sv` / `isu.sv` / `back_top.sv` / `lsu.sv` / `lp_core.sv` / `lp_wake.sv` 每槽寄存 `spec*_t1_q`/`spec*_t2_q`，取消时与 4 路 `lsu2iss_cancel_valid` 按位与即可判定（0 周期变化）；
- **`grant_free_q` 延后 1 拍 + `flush_br_q` 寄存态 popcount**：`isu_iq.sv` 将 `grant_free` 扣减延后 1 拍（对齐 `trace-model` `IssueQueue::grant_free_prev_`），并将 `flush_br` 的 64-bit `u_br_cnt` 改为下拍 `flush_br_q` 对寄存态 `slot_valid` 计数（附 SVA 等价断言）。

### 2.3 `LSU`（+10.2% Fmax，38 → 35 级，TNS −19.9%，面积 −6.8%）
- **0 周期三连优化**：`lp_ms.sv` 去 `rotr64` 改 `head_ge_q` 拆分；`lp_cam.sv` 改 `head_ge_q & alive_w`；`lp_ldq_ent.sv` 132 份 `extract_data` 下移至 `lp_wb.sv` 4 个写回口；
- **切掉 `g_l2w[0..3].u_wk`**：L2 本拍刚停车的 load 改在下拍由寄存 `LS_RPW` 唤醒（`lp_ldq.sv` / `lp_ldq_ent.sv` / `lp_wk.sv` + ABA 安全 `older_n` + `pa_v`/`data_v`/`sc_ok` 电平兜底），同步将 `PL12_TLB_MISS` 直转 `L2_RDY`（`lp_l2.sv`，bloom 重放 `cause = RC_DC`），`trace-model` `LsuPipeRequests.cpp` / `LsuPipeWriteback.cpp` 严格对齐；
- **解耦 MMIO 环路**：`lp_unc.sv` 导出 `unc_valid_q` 接 `lp_core.sv`，`mmio_store_issue` 改为检查 `!cur_.uncached_unit.valid`；
- **全模块清零 `rotl64`/`rotr64`/`<< count`/64b `popcount`（0 周期变化）**：`lp_ptr.sv` 新增寄存 64-bit `alive_q`/`cmt_q`（附 SVA 等价断言）+ 4 路译码 `ev_ret` + `head_ge_q` 拆分 `mispred`；`lp_stq.sv` 改 `head_ge_q` 拆分；`lp_out.sv` 改 8-bit `ld_free_v` 计数。

## 3. SMIC 12nm 真实 DC 综合结果（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `0.50 ns`）

| 模块 (`mode`) | EXP-080 基线 (Crit / WNS / 面积) | **EXP-081 (Crit / WNS / 面积)** | 逻辑级数 | 估算 Fmax / 关键变化 |
| --- | ---: | ---: | ---: | --- |
| **`exu`** (`none`) | `0.91 ns` / `−0.49 ns` / — | **`0.78 ns` / `−0.36 ns` / `76.86k µm²`** | `48 → 18` | **~1.28–1.30 GHz (+16.7%)**；reg2reg `−0.35 ns`，`fp_fma_core` / `fp_fcvt_core` 全退顶路径 |
| **`isu`** (`none`) | `1.01 ns` / `−0.57 ns` / — | **`0.88 ns` / `−0.43 ns` / `175.43k µm²`** | — | **~1.14–1.15 GHz (+16.1%)**；4 路 9b `match_cancel` CAM 与 `u_br_cnt` 全消 |
| **`lsu`** (`none`) | `1.08 ns` / `−0.65 ns` / `290.9k µm²` | **`0.91 ns` / `−0.54 ns` / `271.0k µm²`** | `38 → 35` | **~1.02–1.10 GHz (+10.2%)**；TNS `−20,382 → −16,322`（**−19.9%**），面积 **−6.8%** |
| **`l2_bank`** (`real` 17 宏) | — | **`0.75 ns` / `−0.31 ns` / L+FF `43.0k` + 宏 `381.3k`** | `8` | **~1.33+ GHz**（未加 2-cycle MCP 即已超 1.33 GHz） |
| **`l3_slice`** (`real` 33 宏) | — | 宏 2-cycle MCP `1.31/2 = 0.655 ns`；单周期控制 `0.99 ns` (`−0.69 ns`) | `32` | 33 颗 SRAM 宏在 2-cycle MCP 下达 **1.53 GHz**；暴露单周期控制瓶颈 `s3_q[addr][10] → Data SRAM ADR`（~860 MHz，留待下轮加 1 拍请求寄存） |

## 4. 性能与全量验证

- **SPEC06 INT 386/386（2 GHz，`PMU=1`，`spec_tma_weighted.py --strict` 0 违例）**：
  - Geomean IPC：**`2.3501 → 2.3440`（`−0.26%`）**，`Ret −0.1 pp (34.6%)`、`BadSp −0.0 pp (18.7%)`、`FE +0.1 pp (23.5%)`、`BE +0.1 pp (23.2%)`；
  - 以仅 `−0.26%` IPC 代价，换取 `exu +16.7%`、`isu +16.1%`、`lsu +10.2%` 真实 SMIC 12nm DC Fmax 提升（且 `lsu` 面积再降 `−6.8%`）。
- **固定基准（`trace-model` 默认配置，零环境变量）**：
  - `dhrystone.bin`：`83,683`（IPC `3.0874`，`−0.33%`）
  - `coremark.bin`：`251,593`（IPC `2.5114`，`+2.81%`）
  - `memory-stress-small.bin`：`219,731`（IPC `4.7725`，`−0.13%`）
- **三仓正确性与对齐门禁**：
  - `trace-model`：`comb_graph.py --check` 0 违例（22 模块 43 相位）；`run_gate.sh` **62/62 PASS**、`PF_ENABLE=0` **62/62 PASS**、`run_gate_c.sh` **68/68 PASS**；
  - `rtl`：`make cfg` 172 常量 0 差；全仓 `lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 警告/0 错误；`fp_synth_check.sh` **2,349,995 向量 0 差**；`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS（0 FM 差、0 SVA、0 周期差）**；
  - `compute-node`/`compute-node` 集群 8 线程静态 `core_tb` **Linux 26 窗对齐**：**26/26 PASS、0 FAIL、132,600,054 指令 0 FM 差、PT/UP 100% 逐拍全等**。
