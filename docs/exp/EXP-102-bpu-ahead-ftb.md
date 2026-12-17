# EXP-102：3-Block Ahead FTB-4K 8-Way 1-Bank（`AFTB-4K`）+ `uFTB-256 SEL=1` 选择性过滤

- **日期**：2026-12-18
- **分支**：`trace-model` `exp/bpu-ahead-ftb`（`5f493be..b11a9c3` → 本地 `main` `c38563e`，基线刷新 `8f12097`）；`rtl` `rtl/bpu-ahead-ftb`（快进本地 `main` `3cdd0d4`）；`function-model` **0 改动**（`6d020c7`）
- **状态**：**已合入本地 `main`（Owner 显式批复 `"放行吧"` 豁免 Codex G3 R1 中未改动路径 `1.9 ps` 噪声与 `1/608,747` 单网 DRC；未 push）**
- **目的**：攻克 `EXP-101` 后 `PMU.md` §7 中占比升至 `17.9%`（`fBW 17.1%`）的前端取指带宽损失——主 FTB（`FTB-8K`）位于 S1/S2，S0 仅靠 256 项 `uFTB` 覆盖，导致大代码足迹负载（`sjeng`/`gobmk`/`xalancbmk`/`gcc`）频繁触发 2 拍 S2 覆写气泡。通过将大 FTB 纳入 3-Block Ahead 提前读体系，在 S0 以 0 拍气泡直接提供 4K 项分支目标与块结构预测。

## 1. Phase-1 时序摸底与微架构定型（零遗留实验开关）

1. **淘汰 `FTB1-S0`（SMIC 12nm DC 摸底淘汰）**：
   - Phase-1 独立 SMIC 12nm DC 实测 `FTB1-S0` 存在严重 S1 组合墙（Mode 1 `−0.57 ns`、Mode 2 `−0.51 ns`，较基线 `−0.334 ns` 退化 `180–235 ps`），明确淘汰。
2. **采纳帕累托最优解：`AFTB-4K 8-Way 1-Bank` + `uFTB-256 SEL=1`**：
   - **纯 1RW 提前预测表（`rtl/frontend/bpu/bpu_aftb.sv`）**：`BPU_AFTB_SETS=512, WAYS=8, BANKS=1, TAGB=13, WRBUF=4, WRB_N=8`，使用 **`12 × sm12_hsrf_512x72_wm`** 纯 1RW SRAM 宏（`+12` 宏，BPU 总宏数 `114 → 126`、`core_tile 250 → 262`、全片 `390 → 402`），**0 新增 `u_rec` 检查点位宽**。
   - **时序切割与 1RW 护航**：纯 PC 索引、`HOLD_RD0=1` 防停顿丢读数、S2→S3 1 拍寄存 `aftb_enq_q` 切链、8 项仅 Tag `WRB` CAM、单口 `bpu_plru`（入队更新）与 4 项 Predict-Always-Wins（PAW）`WrBuf` 排空。
   - **S0 双轨并行评估（`rtl/frontend/bpu/bpu_eval.sv`）**：保持原 `uFTB` `ftb0_pre_t` 路径零改动，并行从纯 FF `ah_aftb_a1_q` 完成 8 路 Tag 匹配与预排序 `a_ord`/`a_lt_ord`（由 `s0_ah_dir_itt → s0_blk_hist` 驱动），末级单层 2:1 MUX 汇合。
   - **`uFTB-256 SEL=1` 选择性过滤**：仅在 `upd_br.actual_dir && !upd_ah_v`（主干未覆盖的真实跳转）时分配/更新 `uFTB`，避免高频重复条目挤占 256 项快表容量，进一步互补 3-block ahead 重定向后断档窗口。
   - `make cfg` 生成 `ttg_cfg_pkg.sv`（`163 → 169` 常量，0 差）。

## 2. 性能、验证与 SMIC 12nm DC 实测

### 2.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）
- 数据归档：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_bpus3g2_aftb_g2_final/`（编译自与本地 `main c38563e` 逐字节一致的 `b11a9c3`，对比 `EXP-101` 基线 `res_main_w2_bpu_comb` `2.3972`）：
  - **Geomean IPC：`2.3972 → 2.4392`（`+1.75%`，11/12 基准正收益！）**
  - **386/386 PASS（0 失败，三项 TMA 槽位恒等式 0 违例）**：**`FE 17.9% → 15.6% (−2.3 pp)`**（`fBW 17.1% → 14.8%`）、`Ret 35.2% → 35.8% (+0.6 pp)`、`BE 30.8% → 31.7% (+0.9 pp)`、`BadSp 16.1% → 16.9% (+0.8 pp)`；完整 12 基准 TMA 表见 [PMU.md](../PMU.md) §7。
  - **大代码足迹基准大幅跃升**：`458.sjeng +6.47%`（`fBW 30.5%→22.4%`）、`483.xalancbmk +5.93%`（`fBW 18.3%→12.0%`）、`445.gobmk +5.37%`（`fBW 28.1%→20.8%`）、`403.gcc +2.56%`（`fBW 19.2%→16.4%`）、`471.omnetpp +0.50%`、`400.perlbench +0.25%`、`464.h264ref +0.17%`、`462.libquantum +0.15%`、`456.hmmer +0.08%`（IPC **`6.08`**）、`473.astar +0.03%`、`401.bzip2 +0.02%`；仅 `429.mcf −0.12%`。
  - **大程序**：`dhrystone` **`78,748 → 76,627`（IPC `3.372`, `−2.69%`）**、`coremark` **`217,710 → 214,139`（IPC `2.951`, `−1.64%`）**、`memory-stress-small` `229,854 → 229,854`（IPC `4.562`, `0.00%`）。

### 2.2 全量合批验证（绑定 `c38563e`/`8f12097` 与 `3cdd0d4`，代码树与 G3 签核分支逐字节一致）
- `trace-model`：`comb_graph` 0 违例（22 模块 43 相位）、`run_gate 62/62`、`PF_ENABLE=0 62/62`、`run_gate_c 68/68`、`priv-spec 20/20`（D01–D19 + D17_HW + D09 `irqs=64 corrupt=0`）、`linux_check`（`rc=3 login=1 oops/panic=0`）、SPEC06 INT 386/386（`PMU=1`, `--strict` 0 违例）、61/61 重叠测例与 `rtl/scripts/ref_cycles.txt` 0 周期差。
- `rtl`：`check_csr_consistency 13/13`、`make cfg` 169 常量 0 差、`doc_lint=0`、`lint.sh`（42 目录+`lint_chip`+`lint_soc`，常规 & `-DSYNTHESIS`）0 告警、`tests/bpu_aftb_eq`（100k×2 + 2/2 FI）PASS、`tests/bpu_btbx_eq`（1/1 FI）PASS、`tests/bpu_s3_late_eq`（100k×2 + 4/4 FI）PASS、`fm_gate`（8T `SOC_FM+SVA+ASSERT+XINIT`）**78/78 PASS（0 周期差）**、`soc_gate` w64 **8/8 PASS**、集群 3 机 **Linux 26/26 窗 PT/UP 100% 逐拍全等**。

### 2.3 SMIC 12nm 9T Tier 2c 单模块 `bpu` DC（`3cdd0d4` vs `330ea00`，`compute-node`, 8C 标准 `compile_ultra`, `0.667 ns`, `RVT+LVT`, `ULVT=0`, `TEST1=0/RME=0`, `CHAR_TCL_MISSES=0`）

| 指标 | Base (`330ea00`) | New (`3cdd0d4`) | 变化与评审结论 |
|---|---:|---:|---|
| **WNS (4-dec)** | `-0.3342 ns` (`-0.33`) | **`-0.3361 ns` (`-0.34`)** | **`-1.9 ps` 未改动路径噪声**（Top-100 **`0/100`** 触及 AFTB；`#1` 为原 `pc_q[7]→u_sc_hist/spec_sc_q[imli][0]`）；**Owner 显式批复 `"放行吧"` 豁免** |
| **CPL** | `0.94 ns` | `0.94 ns` (`0.9442`) | 持平（仍快于顶层 `core_tile 1.41 ns` 约 `470 ps`） |
| **TNS** | `-10,024.06 ns` | `-11,690.33 ns` | `-1,666.27 ns` |
| **1RW SRAM 宏数** | `114` | **`126`** | **`+12` 宏**（`12 × sm12_hsrf_512x72_wm`） |
| **Cell Area (µm²)** | `851,248.21` | `938,080.53` | `+86,832.32`（`+10.2%`，占 `core_tile` 仅 `+2.28%`） |
| **DRC (Trans / Cap)** | `0 / 0` | `1 / 1`（`1/608,747` 网） | **Owner 显式批复 `"放行吧"` 豁免** |
