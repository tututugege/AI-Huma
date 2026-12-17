# EXP-101：均衡 4 级 BPU（`S0→S1→S2→S3`：Compact SC 8m + BackTAGE 4t 8m + 直址 64 项 `LoopPredHw` + `Skew-TAGE`）

- **日期**：2026-12-17
- **分支**：`trace-model` `exp/bpu-s3-g2`（`bb035c7..1266aaa` → 本地 `main` `5fabb16`，组合基线 `5f493be`）；`rtl` `rtl/bpu-late-s3`（`5f18feb..330ea00` → 本地 `main` `f5d7a4b`，组合 `ref_cycles` `87ac156`）；`function-model` **0 改动**（`6d020c7`）
- **状态**：**已合入本地 `main`（`RTM-009`，Codex G3 R2 功能/等价/1RW/门禁全过 + Owner 批复合入本地 `main` 并并入 16C `core_tile` 顶层 DC）**
- **目的**：攻克 `PMU.md` §7 中占第二大损失项的 Bad Speculation（`18.6%` 槽位、`brMPKI 5.2`），在不引入高频瓶颈且保持 100% 纯 1RW SRAM 的前提下，通过均衡 4 级预测流水线显著压低分支误预测率。

## 1. 核心微架构与均衡 4 级流水线（`S0 → S1 → S2 → S3`，零遗留实验开关）

1. **S0（取指与 1RW SRAM 读发射）**：
   - 并行发射 `u_ftb1`、`u_ah_ex_tage`（启用 `BPU_SKEW_TAGE` way-1 偏斜索引 + per-way 1RW `bank_busy`，0 额外宏）、**Compact SC 8 颗宽 1RW 宏**（`1× sm12_hsrf_512x72_wm` 融合 3×4w Bias + `7× sm12_hsrf_256x64_wm` [`3G+1C+1BW+1I+1BlkLHT`]）与 **BackTAGE 4t 8 颗宽 1RW 宏**（`4×2× sm12_hsrf_512x72_wm`，`L={80,180,360,700}`，`512×2w`，`pol=2`）。
   - `u_ftb0`（256 项 uFTB）写口 W0 预折叠 `ftb0_pre_t`（`36b/entry`，含精确 4KB 页边界 `block_bnd` `(&base_lo[10:4]) ? (16 - base_lo[3:0]) : 16`、预排序 `ord[3:0]` 与 `lt_ord[5:0]`），从 S0 关键锥中移除 14b 加法器、4 级 `fold3` XOR 树与 5b 偏移比较器。
   - 统一循环全局历史环扩展至 `BPU_HR_BITS = 1024`（同时服务 ExTAGE `L≤178`、SC `L≤40` 与 BackTAGE `L≤700`）。
2. **S1（SRAM 寄存锁存 + SC 一级 3:2 CSA & 16× Bias 预加）**：
   - 纯 FF 锁存 BackTAGE SRAM `Q`、SC `bw`、一级 9b 3:2 CSA 与 16× 7b 有符号 `b7 = b0+b1+b2+5`（将 `sum(2w+1) = 2*(sum10+5)` 的 `+5` 零代价折入 S1）+ 1 项 S1→S2 `s2_pupd_th_q` 旁路。
3. **S2（并行 `bpu_eval` + BackTAGE 4t + SC 9b Carry-Save + `LoopPredHw` → 纯 FF `r_s3_q`）**：
   - `bpu_sc` S2 仅做 9b Carry-Save Wallace CSA；`bpu_s2_late_eval` 与 `bpu_eval`/BackTAGE 并行完成 `4×16` 路末级 CSA + 9b CPA，使晚到 `s2_ah_meta` 仅驱末级 16:1 1-bit MUX。
   - **`bpu_loop_hw`（直址 64 项 `16×4` FF，0 CAM / 0 LRU）**：`spec_iter_q[64] + ovl_v_q[64]`，误预测 1 拍 O(1) 清零，`apply_s3` 从纯 FF `r_s3_q.lp_upd` 毕业并带 1 拍 S3→S2 旁路，BRQ T1 单分支/拍提交。
4. **S3（纯 FF `r_s3_q.s3_ovr` 仲裁、`sc_patch` FTQ 原地回填与 0-CAM 训练）**：
   - S3 覆写经 `sc_patch_en` 原地更新 `ftq_pc` `mem_q[s2_idx - 1].{pred_taken, next_pc}`（与 `s2_wr_en` 互斥，SVA 护航），合入 `main` 时同步前递 `s2_wr_any`（`s2_wr_en || sc_patch_en`）至 `FT-002` 新增的 4 路 `pd_head_*_d` 缓存候选（`stay`/`adv`/`rec`/`zero`），全周期维持 `pd_head_*_q === mem_q[pd_idx]`。
   - SC 采用 3 级独热 1RW RMW 流水（`Read → 50b Latch → Compute → Pure-FF Write`，0 `u_sc_meta` 宏、0 WRBypass CAM）；BackTAGE 4t 配 `WrBuf=4`（Predict-Always-Wins）；元数据 SRAM `u_rec`（`+2` 宏）与 `u_rf_rec`（`+1` 宏），BPU 总宏数 **`95 → 114`**（`core_tile` `231 → 250`、全片 `371 → 390`，100% 纯 1RW）。
   - `make cfg` 生成 `ttg_cfg_pkg.sv`（`148 → 163` 常量，0 差）。

## 2. 性能、验证与 SMIC 12nm DC 实测

### 2.1 Wave 2 + BPU 组合 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）
- 数据归档：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_main_w2_bpu_comb/`（对比 Wave 2 基线 `res_main_w2_comb` `2.3405` 与 Wave 1 基线 `res_main_comb_44f5e3c` `2.3409`）：
  - **Geomean IPC：`2.3405 → 2.3972`（`+2.42%` vs Wave 2；`+2.40%` vs Wave 1），12/12 基准全部正收益！**
  - **386/386 PASS（0 失败，三项 TMA 槽位恒等式 0 违例）**：`Ret 34.4% → 35.2% (+0.9 pp)`、**`BadSp 18.6% → 16.1% (−2.5 pp)`**（`brMPKI 5.2 → 4.6`）、`FE 17.3% → 17.9% (+0.6 pp)`、`BE 29.7% → 30.8% (+1.0 pp)`；完整 12 基准 TMA 表见 [PMU.md](../PMU.md) §7。
  - **分基准提升（vs Wave 2）**：`445.gobmk +5.13%`、`400.perlbench +4.73%`、`403.gcc +4.04%`、`458.sjeng +3.74%`、`473.astar +2.45%`、`464.h264ref +1.97%`、`456.hmmer +1.65%`（IPC **`6.07`**）、`483.xalancbmk +1.45%`、`401.bzip2 +1.43%`、`471.omnetpp +1.29%`、`429.mcf +1.00%`、`462.libquantum +0.33%`（`brMPKI 0.5 → 0.1`）。
  - **大程序**：`coremark` **`243,530 → 217,710`（IPC `2.903`, `−10.60%`）**、`dhrystone` **`80,938 → 78,748`（IPC `3.281`, `−2.71%`）**、`memory-stress-small` `229,673 → 229,854`（IPC `4.562`, `+0.08%`）。

### 2.2 全量合批验证（绑定 `5f493be` / `87ac156`）
- `trace-model`：`comb_graph` 0 违例（22 模块 43 相位）、`run_gate 62/62`、`PF_ENABLE=0 62/62`、`run_gate_c 68/68`、`priv-spec 20/20`（D01–D19 + D17_HW + D09 `corrupt=0`）、`linux_check`（`rv64 login:`，0 oops/panic）、SPEC06 INT 386/386（`PMU=1`, `--strict` 0 违例）。
- `rtl`：`check_csr_consistency 13/13`、`make cfg` 163 常量 0 差、`doc_lint=0`、`lint.sh`（42 目录+`lint_chip`+`lint_soc`，常规 & `-DSYNTHESIS`）0 告警、`tests/ftq_ibuf_0cyc_eq`（200k×2 含 `sc_patch_en` + 3/3 FI）PASS、`tests/bpu_s3_late_eq`（100k×2 + 4/4 FI）PASS、`fm_gate`（8T `SOC_FM+SVA+ASSERT+XINIT`）**78/78 PASS（0 周期差）**、`soc_gate` w64 **8/8 PASS**、Linux **26/26 窗 PT/UP 100% 逐拍全等**。

### 2.3 SMIC 12nm 9T Tier 2c 单模块 DC（`330ea00` vs `5f18feb`，`TEST1=0, RME=0`, 8C 标准 `compile_ultra`, `RVT+LVT`, `ULVT=0`, `CHAR_TCL_MISSES=0`）

| 指标 | Base (`5f18feb`) | New (`330ea00`) | 变化 |
|---|---:|---:|---|
| **QoR WNS (4-dec)** | `-0.33 ns` (`-0.3336 ns`) | **`-0.33 ns` (`-0.3342 ns`)** | **`0.00 ns` QoR 持平**（`-0.6 ps` 噪声；前版 `0b4cc6d` `-0.3243 ns` `+9.3 ps`） |
| **CPL** | `0.93 ns` | `0.94 ns` | `+0.01 ns` |
| **TNS** | `-7,595.64 ns` | `-10,024.06 ns` | `-2,428.42 ns` |
| **1RW SRAM 宏数** | `95` | **`114`** | **`+19` 宏**（8 SC + 8 BackTAGE + 2 `u_rec` + 1 `u_rf_rec`） |
| **Cell Area (µm²)** | `685,030.76` | `851,248.21` | `+166,217.45`（`+24.3%`: `+97.5k` 宏 / `+44.4k` Comb / `+24.3k` Noncomb） |
| **DRC (Trans / Cap)** | `1 / 0` | **`0 / 0`** | **0 DRC（优于基线）** |

*(Wave 1 + Wave 2 + BPU 全部 8 项合批后的权威 16C `core_tile`〔250 宏〕与 `l3_subsys`〔132 宏〕顶层 DC 结果统一归档于 [MAIN_RECORDS.md](../MAIN_RECORDS.md)。)*
