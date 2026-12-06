# EXP-089：核心时序收敛 Wave 10（`INST_FIFO_DEPTH` 16→4 + `front_head_fix` 代数消元 + `front_pd_info` `flush` 后置，`front_top` 突破 `1.00 ns`）

- **日期**：2026-12-06
- **分支 / 合入**：`exp/timing-w10` → 合入 `main`（零实验开关）
- **背景**：EXP-088（Wave 9）清除 `u_icache/u_fdip → u_itlb/u_pk_lookup` 后，`front_top` 顶层 Top 10 全部暴露为 `u_fetch_buf/u_inst_fifo/head_q[base] → u_pred_path/u_head_fix → u_pred_path/u_pd/pd_nb_pc_q`（`1.34 ns / WNS −0.77 ns`）。拆解路径后发现其中 `0.59 ns` 耗在 `front_head_fix` 逐槽 16×64b PC 比较与 `u_s2_inv`/`u_s2_up16`（Unified FTQ-64 下恒等于单次基址比较），另有 `~0.25 ns` 耗在 `front_pd_info` `nb_req` 把来自 `u_checker` 的迟到 `flush` 串在 `u_nb`/`u_nb_pc` 之前；同时 16 项 `inst_fifo` 与后端 `ibuf` 缓冲重叠严重。

## 1. 三项改动（零实验开关，三仓严格对齐）

1. **`INST_FIFO_DEPTH` `16 → 4`**（`trace-model/front-end/config/frontend_feature_config.h`、`make cfg` → `ttg_cfg_pkg.sv`、`front_fetch_buf.sv` 宽度参数化）：
   - `inst_fifo` 缩减 75%（省 ~4,500 FF、16:1→4:1 mux），仍足以无停顿吸收 ICache 2-in-flight（稳态 `size=1 + f1_inflight=1 < 4`），且后端满时减少无用错路取指与 ICache 污染。
2. **`front_head_fix.sv` 0-cycle 代数消元**：
   - 利用 `s1_pc[i] = inst_e.base + 2*i` 与 `pd_pc[i] = pd_base_pc + 2*i`（mod $2^{64}$），`s1_pc[i] == pd_pc[i]` 对所有 `i` 成立当且仅当 `base_eq = (inst_e.base == pd_base_pc)`；
   - 彻底删除 16×64b 比较器、4 级 `cut_mask` 前缀或、`u_s2_inv`、`u_s2_up16`、`u_end_pc` 及 `group_end_pc` 的 64b `+2` 加法器（直接复用 `T=0` 预计算的 `s1_last_oh`、`s1_up16`、`s1_last_pc_p2`）。
3. **`front_pd_info.sv` 0-cycle `flush` 后置**：
   - 将 `u_checker` 输出的迟到 `flush` 移至 `u_nb`（16 路 `ttg_first_set`）与 `u_nb_pc`（16:1×64b mux）之后（与 Wave 8 的 `u_tk` 对齐）。

## 2. SMIC 12nm 1.5 GHz (`0.667 ns`, `dc-ultra-fast`, `real` SRAM) DC 实测

| 版本 | WNS (ns) | CPL (ns) | TNS (ns) | Violating Paths | Design Area (µm²) |
|---|---:|---:|---:|---:|---:|
| `w8c` (`EXP-087`) | `−0.78` | `1.39` | `−62,346` | `115,527` | `928,231` |
| `w9` (`EXP-088`) | `−0.77` | `1.34` | `−60,703` | `113,678` | `925,400` |
| **`w10` (`EXP-089`)** | **`−0.37` (+400 ps!)** | **`0.98` (−360 ps, +36.7% Fmax)** | **`−31,433` (−48.2%!)** | **`107,563` (−6,115)** | **`920,043` (−5,357 µm²)** |

- **`front_top` 整块突破 `1.00 ns`**，与独立 `bpu`（`−0.37 ns / 0.98 ns`）完全拉平，且快过 `dcache`（`−0.41 ns / 1.03 ns`）；`icache`、`inst_fifo`、`front_head_fix`、`front_pd_info` 全部退出顶路径。
- 至此全核所有主模块全部收敛至 **`~1.0 GHz`（SSG 0.72V −40℃ 12nm 9T RVT+LVT 真实宏，无 ULVT）** 同一档位。

## 3. 全套验证

- **SPEC06 INT 386/386**（2 GHz, `PMU=1`, `--strict` 0 违例）：Geomean IPC **`2.3260 → 2.3280 (+0.08%)`**（`BadSp −0.1 pp`、`iMPKI 0.22→0.21`、`L1dMPKI 29.0→28.8`，性能反而微涨）。
- **`trace-model`**：`comb_graph.py --check` 0 违例；`run_gate` **62/62**、关预取 **62/62**、`run_gate_c` **68/68**（刷新基线）。
- **`rtl`**：`make cfg` 172 常量 0 差；全仓 `lint.sh`（41 目录 + `lint_chip`/`lint_soc`）0 告警；`fm_gate` **78/78 PASS**（0 SVA、0 FM、与 `trace-model` 0 周期差）；`soc_gate` PASS。
- **Linux 26 窗（`out_w10_26w`，`compute-node/09` 8 线程 `core_tb` + `SOC_TB_FM=1`）**：**26/26 PASS**（0 FAIL，PT/UP 指纹 100% 全等）。
