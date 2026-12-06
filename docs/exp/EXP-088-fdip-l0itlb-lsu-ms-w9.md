# EXP-088：核心时序收敛 Wave 9（`icache_itlb` FDIP 改查 8 项 L0 ITLB 去 64 项 peek CAM + `lsu` 0-cycle `lp_ent_ms` 并行旁路）

- **日期**：2026-12-06
- **分支 / 合入**：`exp/timing-w9` → 合入 `main`（零实验开关）
- **背景**：EXP-087（Wave 8）将 `bpu` 压至 `−0.37 ns / 0.98 ns` 后，`front_top` 顶层 Top 10 全部暴露为 `u_icache/u_fdip/qh_q → u_itlb/u_core/g_peek.g_p[0].u_pk_lookup`（64:1×70b L1 ITLB peek mux，`−0.78 ns / 1.39 ns`）；同期 `lsu`（`−0.34 ns / 0.95 ns`）Top 6 为 `lp_cam → dec_a → u_ms(st3→st4v) → st_q` 与 `pl2b_q[cand] → sq[64] → u_ms → vio_smdp`。

## 1. 先行 SPEC06 386 点 IPC 代价探索

在独立 worktree（`exp/w9-eval`）上对比三组候选方案（SPEC06 INT 386 点，`PMU=1`，基线 `EXP-087` `2.3263`）：

| 方案 | 改动 | 点数 | Geomean IPC | vs EXP-087 | 决策 |
|---|---|---:|---:|---:|---|
| **1A (`FDIP_L0_ITLB`)** | FDIP Sv39 下改查 8 项 L0 ITLB，删 64 项 L1 peek 端口 | 386/386 (`--strict`) | **`2.3260`** | **`−0.01%`** | **采纳**（几乎零 IPC 代价 + 净省面积） |
| **1B (`FDIP_PEEK_2CYC`)** | FDIP 仍查 64 项 L1 ITLB，流水化 2 拍 | 378/386（同点） | `2.3741` vs `2.3739` | `+0.01%` | 不采纳（不如 1A 干净且不省面积） |
| **2-1 (`LSU_L2B_PIPE`)** | `L2b` STLF confirm/forward 输出打 1 拍 | 386/386 (`--strict`) | `2.3227` | `−0.16%` | 不采纳（2-0 切完后 `L2b` 已退出 Top 6） |

## 2. 落地两刀（零实验开关，三仓严格对齐）

1. **1A（`icache_itlb.sv` + `trace-model/front-end/icache/icache_top.cpp`）**：
   - Sv39 启用（`satp[63:60]==8 && priv!=3`）时，FDIP `peek_fdip_*` 直接查 8 项 `l0_v_q/l0_vpn_q/l0_ppn_q`（`l0_clear` 时返回 miss）；裸机/M-mode 保持恒等直通。
   - `icache_itlb.sv` 将 `u_core` 参数由 `NPEEK(1)` 缩为 **`NPEEK(0)`**，整块删除 `tlb_mmu_core` 内 64-entry peek CAM 与 64:1×70b mux。
2. **2-0（纯 RTL 0-cycle：`lp_ent_ms.sv` + `lp_ldq_ent.sv`）**：
   - 当 `l2_ok || rs_ok` 时，`st_q` 必为 `LS_PIPE` 或 `LS_DCW`，此时 `wb_go == 0`、`st3 != LS_SPD`、`dfr == 0`、`rel == 0`，故 `u_ms` 恒有 `st4v === st3`。
   - 将 `lp_ent_ms` 改为基于仅依赖 `st_q`/`mm_go` 的 `st1` 并行计算 `st4v_ms` 与 `vio_raw`，仅在输出端用 `vio_block` 门控 `vio_new` 并以 `(l2_ok || rs_ok) ? st3 : st4v_ms` 旁路；同时将 `lp_ldq_ent.sv` 中 `kill` 去掉 `st7 != LS_EMPTY` 串行依赖（0 周期变化）。

## 3. SMIC 12nm 1.5 GHz (`0.667 ns`, `dc-ultra-fast`) DC 实测

| 模块 | 版本 | WNS (ns) | CPL (ns) | TNS (ns) | Violating Paths | Design Area (µm²) |
|---|---|---:|---:|---:|---:|---:|
| `front_top` (`real`) | `w8c` (`EXP-087`) | `−0.78` | `1.39` | `−62,346` | `115,527` | `928,231` |
| **`front_top` (`real`)** | **`w9` (`EXP-088`)** | **`−0.77`** | **`1.34` (−50 ps)** | **`−60,703` (−2.6%)** | **`113,678` (−1,849)** | **`925,400` (−2,831 µm²)** |
| `lsu` (`none`) | `w8c` (`EXP-087`) | `−0.34` | `0.95` | `−6,551` | `35,259` | `266,976` |
| **`lsu` (`none`)** | **`w9` (`EXP-088`)** | `−0.34` | `0.96` | `−6,597` | **`34,947` (−312)** | **`266,548` (−428 µm²)** |

- `front_top`：原 Top 10 `u_fdip/qh_q → u_itlb/u_pk_lookup` **100% 清除**，净省 `2,831 µm²`；新露出 Top 10 为 `u_fetch_buf/u_inst_fifo/head_q → u_pred_path/u_pd/pd_nb_pc_q`（`−0.77 ns`）。
- `lsu`：原 Top 6 `u_cam → u_ms → st_q` 与 `pl2b_q → u_ms → vio_smdp` **全部退出 Top 6**，净省 `428 µm²`；新 Top 6 为 `u_rp` replay pick、`u_cam→spec_lo_tag`、`u_wk→result`、`u_wk→mdp_fb` 四路均衡在 `−0.34 ns`（无需再花 `−0.16%` 上 `LSU_L2B_PIPE`）。

## 4. 全套验证

- **SPEC06 INT 386/386**（2 GHz, `PMU=1`, `--strict` 0 违例）：Geomean IPC **`2.3263 → 2.3260 (−0.01%)`**（`Ret/BadSp/FE/BE` 均 `±0.0 pp`）。
- **`trace-model`**：`comb_graph.py --check` 0 违例；`run_gate` **62/62**、关预取 **62/62**、`run_gate_c` **68/68**（大程序 0 周期变化）。
- **`rtl`**：`make cfg` 172 常量 0 差；全仓 `lint.sh`（41 目录 + `lint_chip`/`lint_soc`）0 告警；`fm_gate` **78/78 PASS**（0 SVA、0 FM、与 `trace-model` 0 周期差；`ref_cycles.txt` 仅更新 `rvc_cross_page 3576→3575` 与 `sv39_priv_itlb 3729→3727`）；`soc_gate` **10/10 PASS**。
- **Linux 26 窗（`out_w9_26w`，`compute-node/09` 8 线程 `core_tb` + `SOC_TB_FM=1`）**：**26/26 PASS**（0 FAIL，PT/UP 指纹 100% 全等）。
