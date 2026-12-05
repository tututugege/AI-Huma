# EXP-086：核心时序收敛 Wave 7（`dcache` 全模块 10 刀压平至 `1.01–1.03 ns` 底板）

- **日期**：2026-12-05
- **分支 / 提交**：已合入 `main`（`trace-model` `5d956e1`、`rtl` `066851b`，零实验开关，三仓逐拍对齐）
- **基线**：`EXP-085`（Wave 6 `main`：`trace-model` `d726097`、`rtl` `c126972`，SPEC06 INT 386 点 `geomean_ipc = 2.3388`，SMIC 12nm 1.5 GHz `dcache` `WNS -0.63 ns / CPL 1.13 ns / TNS -26,252 / 面积 277.0k µm²`）

## 1. 背景与目标

Wave 6（`EXP-085`）将 `icache` 推进至 `1.30 GHz`（`WNS -0.19 ns`），并将 `dcache` 原 S2 `u_tag_sram → u_hit → u_alloc → mdata_q` 路径彻底清出前十后，`dcache` 成为后端与存储子系统最长的硬墙（`WNS -0.63 ns`）。本轮（Wave 7a → 7b → 7c → 7d）按 SMIC 12nm 1.5 GHz（`0.667 ns`, `dc-ultra-fast`, `real` 40 宏）真实 DC 报告逐层剥离 `dcache` 全部 10 条顶路径，将 `u_swb`、`u_mshr`、`u_resp`、`u_s1`、`u_pf` 四大子域完全拉平至 `1.01–1.03 ns` 底板。

## 2. 改动明细（共 10 刀，零实验开关）

| 批次 | 模块（RTL / 模型） | 改动 | 周期影响 |
|---|---|---|---|
| **7a-1** | `dcache_swb.sv` | `wr_set/wr_way/wr_data/wr_strb` 改由 `pick_oh` 经 `ttg_onehot_mux` 直接驱动（与 `s1_rd_bank_busy` 解耦） | 0-cycle |
| **7a-2** | `dcache_swb.sv` | `st_swb_full` 从 FF `swb_q` 预计算 `preempt_want` 与 `st_swb_full_preempt`，仅留单级 2:1 mux 接 `fill_occupies_bank` | 0-cycle |
| **7a-3** | `dcache_mshr.sv` + `MSHR.cpp` | `fr_valid`/`fr_*` 改由寄存态 `hold_valid_q`/`hold_id_q`/`hold_data_q` 驱动（AXI R 响应 1 拍寄存，切断 `nofill_q/take_h` 直穿 S1/SWB） | +1 拍 L1D miss fill |
| **7a-4** | `dcache_pf_berti_hist.sv` + `DataPrefetcher.h` | Berti 历史搜索拆为两级流水：`H1`（16 路查表 → `h1_*_q`）→ `H2`（16×16 去重） | ~0.00% |
| **7b-5** | `dcache_pf_berti_tab.sv` + `dcache_pf.sv` + `DataPrefetcher.h` | `u_tab` T1 拆为两级：`T1a`（16 项 PC CAM + `cur_dl` 读 → `t1a_*_q`，导出 `tab_busy = t1a_v_q` 反压 `srch_stall`）→ `T1b`（16×16 增量匹配 + `pick_k(16,2)` → `t1_*_q`） | ~0.00% |
| **7b-6** | `dcache_mshr.sv` + `MSHR.cpp` | `exist_oh` 与 `u_alloc` 改用 `valid_a`（消除 `0.54 ns` `hold_id_q → fill_done → rel` 组合环；模型同步将 `fill_resp.done` 释放移至 `req_src` 分配后） | 0-cycle |
| **7b-7** | `dcache_resp.sv` | `fen[i]` 门控为 `!st_valid[i] && stv_q[i]`（附 SVA `g_chk_st_fr`），剪除 `u_tag_sram → u_st/u_rk` 后数学死路径 512b `line_merge_n` | 0-cycle |
| **7c-8** | `dcache_pf_berti_hist.sv` | `pfl_rd_lat` 改用 64 路 `ttg_onehot_mux`（消除 `onehot_to_idx` + 64:1 二进制 mux） | 0-cycle |
| **7c-9** | `dcache_pf.sv` + `DataPrefetcher.h` | `u_gen` 与 `reqq` 16 项去重入队之间新增 1 拍寄存（`push_r_v_q`/`push_r_line_q`/`push_r_llc_q`） | ~0.00% |
| **7d-10** | `dcache_s1.sv` + `RealDcache.cpp` | `fill_occupies_bank` 改为纯 FF `fr_valid \|\| s2f_valid_q`（切断 `s2f_line_q → u_arr/fs_valid → u_fill/fill_valid → u_s1 → u_swb` 0.49 ns 链） | 0.00% |

## 3. SMIC 12nm 1.5 GHz (`0.667 ns`, `dc-ultra-fast`, `real` 40 宏, `DC_LINK_STATUS=1`) 实测演进

| 阶段 | WNS | CPL | TNS | 面积 (µm²) | SPEC06 386 点 IPC |
|---|---:|---:|---:|---:|---:|
| Wave 6 (`EXP-085`) | `-0.63 ns` | `1.13 ns` | `-26,252` | `277.0k` | `2.3388` (base) |
| Wave 7a (4 刀) | `-0.47 ns` | `1.08 ns` | `-20,368` (−22.4%) | `278.4k` (+0.5%) | `2.3267` (−0.52%) |
| Wave 7b (+3 刀) | `-0.43 ns` | `1.03 ns` | `-17,245` (−34.3%) | `278.8k` (+0.6%) | `2.3268` (−0.51%) |
| Wave 7c (+2 刀) | `-0.43 ns` | `1.03 ns` | `-18,468` (−29.7%) | `277.3k` (+0.1%) | `2.3274` (−0.49%) |
| **Wave 7d (+1 刀，合入版)** | **`-0.41 ns`** | **`1.03 ns`** | **`-17,453` (−33.5%)** | **`278.6k` (+0.6%)** | **`2.3274` (−0.49%)** |

Wave 7d 终版 Top 10 路径均匀分布于四个独立子域（均压平至 `1.01–1.03 ns` / `-0.41 ns`）：`u_swb/valid_q → u_arr/rd_valid_q`、`u_pf/trnq_q → u_pf/u_hist/srchq_q`、`u_mshr/hold_id_q → u_swb/data_q`、`u_s1/s2f_line_q → u_pf/u_hist/srchq_q`。

## 4. 验证记录

- **`trace-model`**：`comb_graph.py --check` 0 违例、`run_gate.sh` **62/62**、`PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68**；大程序 `dhrystone 84,064 (+0.16%)`、`coremark 253,819 (+1.41%)`、`memory-stress-small 229,594 (+3.47%)`。
- **SPEC06 INT 386/386**（2 GHz, `PMU=1`, `--strict` 0 违例，`/nfs_global/S/houruyao/spec06_rv64gc/tm/res_w7d_dcache`）：`geomean_ipc` **`2.3388 → 2.3274 (−0.49%)`**（`Ret -0.1pp`, `BadSp -0.1pp`, `FE +0.1pp`, `BE +0.1pp`），全部代价集中于 7a 的 `hold_valid_q`（L1D miss fill +1 拍），其余 9 刀合计额外代价 `0.00%`。
- **`rtl`**：`make cfg` 0 差、全仓 `lint.sh`（41 dirs + `lint_chip` + `lint_soc`）0 告警、`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS（0 SVA，0 周期差）**、`soc_gate.sh`（w64, `--assert`）**8/8 PASS**。
- **Linux 26 窗**（`eda-07/09/10`，8 线程静态 `core_tb`，`/nfs_global/S/houruyao/linux_ckpt_rv64gc/out_w7d_26w`）：**26/26 PASS（0 失败，132.60M Sv39 指令，0 FM 差，PT/UP 100% 逐拍全等）**。
