# EXP-087：核心时序收敛 Wave 8（`bpu` + 前端预译码 8 刀，`bpu` 压破 `1.00 ns` 至 `−0.37 ns / 0.98 ns`）

- **日期**：2026-12-06
- **分支 / 提交**：已合入 `main`（`trace-model` `eae5164`、`rtl` `4400de4`，零实验开关，三仓逐拍对齐）
- **基线**：`EXP-086`（Wave 7 `main`：`trace-model` `5d956e1`、`rtl` `066851b`，SPEC06 INT 386 点 `geomean_ipc = 2.3274`，SMIC 12nm 1.5 GHz `bpu` `WNS -0.62 ns / CPL 1.23 ns / TNS -35,075 / 面积 735.4k µm²`，`front_top` `WNS -0.84 ns / CPL 1.44 ns`）

## 1. 背景与目标

Wave 7（`EXP-086`）将 `dcache` 压平至 `−0.41 ns / 1.03 ns` 后，`bpu`（`−0.62 ns / 1.23 ns`）与 `front_top`（`−0.84 ns / 1.44 ns`）成为全核最长的第一硬墙。本轮（Wave 8a → 8b → 8c）共实施 8 刀（其中 **7 刀为纯 RTL 0-cycle**，仅 1 刀为 `u_ftb0` 写口 1 拍寄存），将 `bpu` 压破 `1.00 ns` 至 **`−0.37 ns / 0.98 ns`**（反超 `dcache`、与 `lsu −0.34 ns` 齐平），并同步将 `u_bpu` 与 `front_head_fix → predecode_checker → front_pd_info` 双双清出 `front_top` Top 10。

## 2. 改动明细（共 8 刀，零实验开关）

| 批次 | 模块（RTL / 模型） | 改动 | 周期 / IPC 影响 |
|---|---|---|---|
| **8a-1** | `bpu_eval.sv` | S0 复用 S2 `T=0` 预计算表（`s0_pc_off` / `s0_hsym_pc_off` / `s0_ras_*`）+ 并行 4 槽评估，切断 `u_ftb0` 后 64b 加法与 `hsym_of` XOR 树 | 0-cycle |
| **8a-2** | `bpu_uftb.sv` | S0 读口由 4 路串行 `if (!rd_hit && ...)` 改为并行 `rd_w_match` + `ttg_first_set` + `ttg_onehot_mux #(.N(4))` | 0-cycle |
| **8a-3** | `bpu_spec.sv` | `u_n1_ck` 脱离晚到的 `h_mode`/`ovr`，直接对 FF 态 `hist_restore(spec_q, h_ck)` 并行折叠，末尾仅留 2:1 mux 接 `ovr` | 0-cycle |
| **8a-4** | `bpu_ftb_arrays.sv` + `BpuFtb.h` / `BPU_pipe.h` | `u_ftb0` 写口新增 1 拍流水寄存器 `uftb_wr_*_q`（与 `tage_update_v_q` 对齐），将 `u_ftb1 → u_ftb0` `1.23 ns` 拆成 `0.66 + 0.55 ns` | −0.05% SPEC06 IPC |
| **8b-5** | `bpu.sv` | `u_rf_rec` SRAM 后的 64 位减法 `rf_pc - sv39_unpack(rf_rc.base)` 改为 `T=0` 38 位 Sv39 预计算相等比较 | 0-cycle |
| **8b-6** | `bpu_cmd.sv` + `bpu_spec.sv` | `hr_ck`/`rr_ck` 不再等 `rep_ok`（仅按 `pd_restore` 选择），`bpu_spec` 并行计算 `s_d1_ck`/`s_d1_ar`，`rep_ok` 仅驱动末尾 2:1 mux | 0-cycle |
| **8c-7** | `bpu_ftb_brq.sv` | `u_rec` SRAM 后的 64 位 `block_bnd`/双比较/减法改为 27b 同页相等 + 11b 页内半字差；`train_t1_*_q` 使能改由 `if (do_pop)` 驱动，消除 1,000+ FF 扇出 | 0-cycle |
| **8c-8** | `front_head_fix.sv` + `front_pd_info.sv` | `front_head_fix` 在 `T=0` 预计算 `s1_pc_p2`/`s1_pc_p4` 并随 `s2_last_oh` 并行 mux（消除 `u_s2_lpc` 后 64b `+2/+4` 加法器）；`front_pd_info` 把 `flush` 移至 `u_tk`/`u_rop1`/`u_rval1` 之后 | 0-cycle |

## 3. SMIC 12nm 1.5 GHz (`0.667 ns`, `dc-ultra-fast`, `real` SRAM, `DC_LINK_STATUS=1`) 实测演进

| 模块 | 阶段 | WNS | CPL | TNS | 面积 (µm²) | SPEC06 386 点 IPC |
|---|---|---:|---:|---:|---:|---:|
| **`bpu`** | `EXP-086` 基线 | `−0.62 ns` | `1.23 ns` | `−35,075` | `735.4k` | `2.3274` (base) |
| | Wave 8a (4 刀) | `−0.44 ns` | `1.05 ns` | `−24,155` (−31.1%) | `739.3k` (+0.5%) | `2.3263` (−0.05%) |
| | Wave 8b (+2 刀) | `−0.37 ns` | `0.97 ns` | `−20,424` (−41.8%) | `738.0k` (+0.35%) | `2.3263` (−0.05%) |
| | **Wave 8c (+2 刀，合入版)** | **`−0.37 ns`** (+0.25 ns) | **`0.98 ns`** (+26% Fmax) | **`−20,286`** (−42.2%) | **`737.3k`** (+0.26%) | **`2.3263`** (−0.05%) |
| **`front_top`** | `EXP-086` 基线 | `−0.84 ns` | `1.44 ns` | `−66,334` | `925.5k` | — |
| | **Wave 8c（合入版）** | **`−0.78 ns`** | **`1.39 ns`** | **`−62,346`** (−6.0%) | **`928.2k`** (+0.3%) | — |

- **`bpu` Top 10**：原 `u_ftb0 → u_eval`、`u_ftb1 → u_ftb0`、`ovr → u_n1_ck`、`u_rf_rec`、`u_brq` 全部清出前十，剩余三子域（`u_rf_rec → st_q`、`train_t1 → u_wrb`、`r1_q → rp_q`）完全拉平在 `0.97–0.98 ns`。
- **`front_top` Top 10**：原 `u_bpu`（`1.44 ns`）与 `u_head_fix → u_pd`（`1.44 ns`）双双退场；新 Top 10 全部为 `u_icache/u_fdip/qh_q → u_itlb/u_pk_lookup (64:1×70b)`（单测 `dc_icache` 仅 `0.79 ns / −0.18 ns`，受 `front_top` `928k µm²` `top` WLM + `dc-ultra-fast` 放大）。

## 4. 验证记录

- **`trace-model`**：`comb_graph.py --check` 0 违例、`run_gate.sh` **62/62**、`PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68**；大程序 `dhrystone 84,064 (0.00%)`、`coremark 253,888 (+0.03%)`、`memory-stress-small 229,594 (0.00%)`。
- **SPEC06 INT 386/386**（2 GHz, `PMU=1`, `--strict` 0 违例，`/nfs_global/S/houruyao/spec06_rv64gc/tm/res_w8a_bpu`）：`geomean_ipc` **`2.3274 → 2.3263 (−0.05%)`**（`Ret -0.0pp`, `BadSp +0.0pp`, `FE -0.2pp`, `BE +0.2pp`）。
- **`rtl`**：`make cfg` 0 差、全仓 `lint.sh`（41 dirs + `lint_chip` + `lint_soc`）0 告警、`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS（0 SVA，0 周期差）**、`soc_gate.sh`（w64, `--assert`）**8/8 PASS**。
- **Linux 26 窗**（`eda-07/09/10`，8 线程静态 `core_tb`，`/nfs_global/S/houruyao/linux_ckpt_rv64gc/out_w8c_26w`）：**26/26 PASS（0 失败，132.60M Sv39 指令，0 FM 差，PT/UP 100% 逐拍全等）**。
