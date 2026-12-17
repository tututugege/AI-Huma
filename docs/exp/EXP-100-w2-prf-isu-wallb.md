# EXP-100：Wave 2A（`P0-3` Wall B）断开 `prf2iss_rf_cancel → isu` 组合链与零 XOR Sklansky `prf_bank_arb`

- **日期**：2026-12-17
- **分支**：`trace-model` `exp/w2-prf-isu`（`7dad2ea` → 本地 `main` `9f838ee`，组合基线 `5ee8e17`）；`rtl` `rtl/w2-prf-isu`（`202077b` → 本地 `main` `6d8c592`，组合 `ref_cycles` `a58b801`）；`function-model` **0 改动**
- **状态**：**已合入本地 `main`（`RTM-008`，Codex G3 功能/等价/1RW 全过 + Owner 预授权随 Wave 2 合并并由 16C 顶层 DC 终验）**
- **目的**：彻底消灭 `core_tile` 头号硬底 **Wall B（`1.45 ns` / 59 级：`iss_rr → prf_bank_arb(rf_cancel) → isu_wb_gate / div_busy_eff / isu_fp_gate → IQ_INT* select → fast_wake`）**，同时优化 `prf_bank_arb` 本身组合深度。

## 1. 核心改动

### 1.1 断开 `prf2iss_rf_cancel` 同拍回送 `isu` 预选门控（`Isu.{h,cpp}` + `isu.sv` / `isu_wb_gate.sv` / `isu_fp_gate.sv`）
- **根因**：RR 级 `prf_bank_arb` 判定 4-Bank 读冲突后生成 `prf2iss_rf_cancel`（16b），原设计在同拍组合回送 `isu_wb_gate`/`isu_fp_gate`（经 `spec_rf_q`）与 `div_busy_eff`，再串联进 `cls_free → IQ_INT* 选口 → fast_wake`，在 `core_tile` 中拉出 59 级 `1.45 ns` 跨模块长链。
- **解耦方案**：
  - 删除 `wb_gate` / `fp_gate` 中的 `spec_rf_q` 与 `prf2iss_rf_cancel` 组合早释放，仅对极罕见的 MUL/I2F 读库冲突保守延后 1–2 拍释放写回占槽；`div_busy_eff` 同样移除组合 `rf_cancel[1]`。
  - **防死锁保证**：在时钟沿次态 `calc_latency_next()` / `div_keep → div_busy_q/D` 中保留 `!(div_rf_park_q && prf2iss_rf_cancel[1])`，确保因读库冲突被停泊重发的 DIV 在下拍正确清零 `div_busy_q` 绝不死锁。
  - 保留已寄存的 `lsu2iss_cancel_valid` 喂给三组门控，零影响 Load 重放恢复延迟。

### 1.2 `prf_bank_arb.sv` 零 XOR Sklansky 前缀树重构（严格 0-cycle）
- 用零 XOR 温度计 `K=3` Sklansky 并行前缀树与直出 `req_ok` 替代原串行前缀计数链，大幅压缩 `prf_bank_arb` 自身延迟与面积（与原版逐拍 100% 位级等价）。
- 同步新增 `rtl/tests/w2_prf_isu_eq/` 并更新 `rtl/docs/modules/{isu,prf}.md`；`make cfg` 0 差（零遗留实验开关）。

## 2. 性能、验证与 SMIC 12nm DC 实测

### 2.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）
- **独立分支（`7dad2ea` vs `res_main_comb_44f5e3c`）**：Geomean IPC `2.3409 → 2.3404`（`−0.02%`，386/386 PASS、252/386 逐拍一致）。
- **Wave 2 组合 `main`（`5ee8e17` = `EXP-098` + `EXP-099` + `EXP-100`，`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_main_w2_comb/`）**：
  - **386/386 PASS（0 失败，386/386 PMU 槽位恒等式 0 违例）**，224/386 周期逐拍全等。
  - **Geomean IPC：`2.3409 → 2.3405`（`−0.02%`）**；四类 TMA 全部 `±0.0 pp`（`Ret 34.4%`、`BadSp 18.6%`、`FE 17.3%`、`BE 29.7%`），完整 12 基准 TMA 表已同步至 [PMU.md](../PMU.md) §7。
  - 分基准变化：`400.perlbench +0.02%`、`401.bzip2 +0.00%`、`403.gcc −0.13%`、`429.mcf −0.00%`、`445.gobmk +0.02%`、`456.hmmer −0.00%`、`458.sjeng +0.01%`、`462.libquantum +0.00%`、`464.h264ref −0.07%`、`471.omnetpp −0.03%`、`473.astar −0.04%`、`483.xalancbmk −0.00%`。
  - 大程序：`dhrystone` **`81,842 → 80,938`（IPC `3.192`, `−1.10%`）**、`coremark` `237,741 → 243,530`（IPC `2.595`, `+2.44%`）、`memory-stress-small` `229,673 → 229,673`（IPC `4.566`, `0.00%`）。

### 2.2 全量门禁（独立分支 `202077b`/`7dad2ea` + Wave 2 组合 `a58b801`/`5ee8e17`）
- `tests/w2_prf_isu_eq`（`sim` + `-DSYNTHESIS`）：200k `prf_bank_arb` + 100k `isu_wb_gate` + 100k `isu_fp_gate` + 3 项整核 `isu` + 4/4 故障注入 `rc=1` 捕获。
- Wave 2 组合全量门禁：TM `comb_graph` 0 违例（22 模块 43 相位）、`run_gate 62/62`、`PF_ENABLE=0 62/62`、`run_gate_c 68/68`、`priv-spec 20/20`（D01–D19 + D17_HW + D09 `corrupt=0`）、`linux_check`（`rv64 login:`，0 oops/panic）；RTL `check_csr_consistency 13/13`、`make cfg` 148 常量 0 差、`doc_lint=0`、`lint.sh`（42 目录+chip+soc，常规 & `-DSYNTHESIS`）0 告警、`fm_gate`（8T `SOC_FM+SVA+ASSERT+XINIT`）**78/78 PASS（0 周期差）**、`soc_gate` w64 **8/8 PASS**、Linux **26/26 窗 PT/UP 100% 逐拍全等**。

### 2.3 SMIC 12nm 9T DC A/B（`TEST1=0, RME=0`, `RVT+LVT`, `ULVT=0`, `CHAR_TCL_MISSES=0`, `0/0` DRC）

| 模块 / 路径 | Base (`19498a2`) | New (`202077b`) | 变化 |
|---|---:|---:|---|
| **独立 `prf_bank_arb`（4C）** | CPL `0.47 ns` | **CPL `0.35 ns`** | **`−120 ps` (`−25.5%`)**，Area **`−4.58%`**，`0/0` DRC |
| **独立 `isu_wb_gate` / `isu_fp_gate`** | — | Slack `+0.07 / +0.00 ns` MET | Area **`−8.0%` / `−7.9%`**，`0/0` DRC |
| **`isu` Tier 2c（8C）Wall B 路径** | `rf_cancel → cls_free` (`-0.59 ns`) | **0 路径（100% 消除）** | `cls_free` 起点退回寄存 `lsu2iss_cancel_valid`（`1.16→1.13 ns`） |
| **`isu` Tier 2c TNS / Area / DRC** | `-12,113 ns` / `119,434 µm²` | **`-11,639 ns` / `117,986 µm²` / `0/0`** | TNS **`+474.5 ns (−3.9%)`**、面积 **`−1,448 µm²`（`−8,008` cells）** |
| **`prf` Tier 2c（8C, `cr=0.25`）** | `5,455 µm²` | **`5,358 µm²` / `0/0`** | **`prf2iss_rf_cancel[0..12]` 快 `−10..−110 ps`**、面积 **`−98 µm²`** |

*(注：旧 `5f18feb` char 冻结边界上的未改动 `dis2iss[2204]` / `exe2prf[0]` 噪声已由 Owner 预授权合并后以全新 `TEST1=0` 16C `core_tile` 顶层 DC 实测终验。)*
