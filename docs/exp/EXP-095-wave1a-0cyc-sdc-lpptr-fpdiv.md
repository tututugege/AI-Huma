# EXP-095：Wave 1A 纯 0-Cycle RTL 时序三合一（SMIC 12nm `TEST1=0` SDC 修复 + `lp_ptr` 并行重构 + `fp_div_core` S0/S1 切链）

- **日期**：2026-12-16
- **分支**：`rtl` `rtl/wave1-0cyc`（`2fb1b7f`，合入本地 `rtl/main` `93586ac`）；`trace-model` / `function-model` **0 改动**
- **状态**：**已合入本地 `main`（`RTM-006`，Codex G3 Rebuttal `APPROVE` + Owner 批准）**
- **目的**：攻克 `core_tile` 16C DC 基线（`5f18feb`）暴露的 3 项零 IPC 代价硬瓶颈：① `TEST1=0`/`RME=0` 缺失导致 231 颗 SRAM 宏误走 `+333 ps` 下降沿测试弧（`P0-0`）；② `rob→lsu/u_ptr/stq_free_q` 55 级组合墙（`P0-1`，Wall D）；③ `exu` `fp_div_core` accept 拍 54 级归一化墙（`P1-3`，Wall E）。

## 1. 核心改动（`rtl` `93586ac`，16 files）

1. **`P0-0` SMIC 12nm `TEST1=0` / `RME=0` SDC 修复**：
   - 在 `rtl/scripts/{extract_char.tcl,run_tier1_yosys_pt.sh,run_tier2_dc_fast.sh,run_tier2b_dc_inc.sh,run_tier2c_dc_local.sh}` 与 `rtl/synth/sdc/chip_pr_template.sdc` 中统一增加 `sizeof_collection` 保护的 `set_case_analysis 0`（覆盖 `sram_cfg[test1]`、`sram_cfg[rme]`、`sram_cfg[0]`、`sram_cfg[1]`、`dft_scan_en`、`dft_test_mode`）及 `sram_cfg[rm]` `set_false_path`，消除非 SRAM 模块告警并恢复正常 `!RME & !LS & !TEST1` 上升沿任务弧。
   - 对现有 `5f18feb core_tile.ddc` 只读 STA 实测：`u_dcache Tag SRAM → u_lsu/u_stq[rwait]` 由下降沿 `0.33+0.20 → 1.44 ns (WNS -0.84 ns)` 瞬时恢复至上升沿 `0.00+0.35 → 1.26 ns (WNS -0.66 ns)`（**`+180 ps`**）。
2. **`P0-1` `rtl/backend/lsu/lp_ptr.sv` 3 路并行重构（严格 0-cycle）**：
   - 纯 FF 预取 `wbd_win[0..7]` + 并行前缀与 `wbd_pfx` + `ttg_popcount`；`cm_stq_idx[0..7]` 仅进入每口单 6-bit 比较器生成 `first_ok`（带 `ifndef SYNTHESIS` SVA 校验连续提交不变量），`cm_go[s]` 由纯 FF `commit_ptr + 0..7` 直接译码（消 512 个 6b 比较器与 8×64:1 mux）。
   - `stq_free_d` / `tail_tag_d` 拆为 `norm` / `flush` / `mispred` 3 路并行计算（`norm` 路完全脱离 `rob_commit_*` / `flush` / `mispred`，用 1 门 `al_oh[4:0]` 驱动 5 路 `ttg_onehot_mux`）。
   - 同步新增 `tests/lp_ptr_0cyc_eq/` 并更新 `rtl/docs/modules/lsu.md`。
3. **`P1-3` `rtl/backend/exu_fu/fp_div_core.sv` S0/S1 0-cycle 切链**：
   - 仅增 1-bit `prep_q`（严格保持 `11/13/19/23` 拍执行延迟不变）：S0（`accept` 拍）仅做译码、特殊值判断、并行 `clz64` 与无偏指数计算并复用 `rem_q/dvs_q/quo_q` 暂存；S1（首 `run` 拍）完成纯 FF 52b 桶形移位、并行预对齐及单级并行 Radix-4 首位商 `(q0, q1, q2)` 计算，随后接 `8/17` 迭代（`fdiv`）或 `9/18` 迭代（`fsqrt`）。
   - 同步新增 `tests/fp_div_0cyc_eq/` 并更新 `rtl/docs/modules/exu_fu.md`。

## 2. 验证与 SMIC 12nm DC 实测

- **严格 0-cycle 功能与等价门禁（绑定 `2fb1b7f`，合入 `rtl/main` 后随三波合批再验）**：
  - `lp_ptr_0cyc_eq`（200k 拍 × `{sim+SVA, -DSYNTHESIS}` + 3/3 故障注入 `rc=1`）、`fp_div_0cyc_eq`（38,684 次操作 + 2,557 次中途中止 × `{sim, -DSYNTHESIS}` + 3/3 故障注入 `rc=1`）、`fp_synth_check`（2,349,995 次 0 差）全绿。
  - `doc_lint=0`、`lint=0`、`fm_gate 78/78`（0 周期差）、`soc_gate 8/8`、Linux `26/26`（142.4M 指令 PT/UP 全等）。
- **SMIC 12nm 9T Tier 2c 标准 `compile_ultra`（`0.667 ns`, `RVT+LVT`, `ULVT=0`, `CHAR_TCL_MISSES=0`）**：

| 模块 | 版本 | WNS (ns) | Reg2Reg WNS (ns) | TNS (ns) | Cell Area (µm²) | DRC (Trans/Cap) |
|---|---|---:|---:|---:|---:|---|
| **`lsu`** | Base (`5f18feb`) | `-0.8159` | `-0.80` | `-26,379.35` | `198,733.26` | `0 / 0` |
| **`lsu`** | **New (`2fb1b7f`)** | **`-0.8136` (+2.3 ps)** | **`-0.79` (+10 ps)** | **`-25,649.21` (-2.77%)** | **`198,717.91` (-15.3)** | `1 / 1`*（未改动 `u_rawq`/`u_ldmeta` `-0.00` 舍入噪声，`u_ptr` 0/0） |
| **`exu`** | Base (`5f18feb`) | `-0.9345` | `-0.83` | `-5,544.34` | `53,068.56` | `0 / 0` |
| **`exu`** | **New (`2fb1b7f`)** | **`-0.9219` (+12.6 ps)** | **`-0.82` (+10 ps)** | **`-5,540.28`** | **`52,939.01` (-129.6)** | **`0 / 0`** |
| **独立 `lp_ptr`** | Base → New | `-0.25 → -0.03` (**+220 ps**) | CPL `0.81 → 0.63` (-180 ps) | `-3.80 → -1.07` (-71.8%) | `1,824 → 1,963` | **`0 / 0`** |
| **独立 `fp_div_core`** | Base → New | `-0.16 → -0.21` (`fsrc1` 退 Top-10) | CPL `0.78 → 0.82` | `-25.64 → -38.93` | **`3,649 → 3,201` (-12.3%)** | **`0 / 0`** |

- 改造后 `u_ptr` 与 `fp_div_core` 均完全退出 `lsu`/`exu` Top-100 关键路径。
