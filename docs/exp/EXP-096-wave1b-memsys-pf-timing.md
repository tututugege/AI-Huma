# EXP-096：Wave 1B MemSys 预取器时序切链（`l3_stream_pf` 两级 Step B + `l2_bingo_agt` 驱逐入口打拍）

- **日期**：2026-12-16
- **分支**：`trace-model` `exp/memsys-pf-w1`（`0d33fbe` → 本地 `main` `3aae7ad`）；`rtl` `rtl/memsys-pf-w1`（`5bb32e0` → 本地 `main` `67b8fbd`）；`function-model` **0 改动**
- **状态**：**已合入本地 `main`（`RTM-005`，Codex G3 R1 `APPROVE` + Owner 批准）**
- **目的**：彻底消除 `l3_subsys`（`100/100` Top-100 全落 `u_pf`）与 `core_tile`（`l2_bank → l2_bingo_agt` `1.44 ns`）两处存储子系统预取器时序墙，同时保持零 IPC 损失。

## 1. 核心改动

### 1.1 `P0-4` `l3_stream_pf`（`AXI_L3.{h,cpp}` + `l3_stream_pf.sv`）
- 将 Step B（在寄存输入 `trn_{v,line,miss}_q` 之后）拆为两级精确流水：
  - **S1（Lookup & Hazard Squash）**：32 项并行窄增量 CAM（`t_hi ± 1` + 6b `dlo`，补 `t_hi_nz`/`t_hi_nmax` 边界防回绕保护）+ `ttg_first_set(32)`，寄存 `s2_{v,hit_any,hit_idx,hit_oh,hit_pos,step_m,line}_q`；当 S2 正更新同项或同行时压制 S1 包（`s1_haz_same_ent || s1_haz_same_line`）。
  - **S2（Update & Victim Pick）**：基于纯 FF `ent_q[*].v` 与 `plru_q` 选牺牲项、单共享 `plru_touch` 并行合入 `ent_d`（Step B-S2 优先于 Step A），带 4 条 SVA 护航。

### 1.2 `P0-2` `l2_bingo_agt`（`BingoHw.h` + `l2_bingo_agt.sv`）
- 入口驱逐信号打 1 拍寄存（`evict_v_q` + 20b `evict_reg_q`，同步清零），直接切断 `0.51 ns` 跨边界 `l2_bank/s2_tag_fwd_q → l2_cache 4-bank fold → l2_bingo_agt` 发射锥。
- 利用 AGT/FT 区域唯一且互斥不变量（全由 SVA 护航），彻底消除全部 3 组 32b CAM `ttg_first_set` 优先编码器，改用并行 `ttg_onehot_mux` 与纯 FF 驱逐前 `a_vict` + 驱逐后 `pr_cmt_v` 双提交防重。

### 1.3 验证与文档
- 新增 `rtl/tests/memsys_pf_w1_eq/`（100,132 拍 `{sim+SVA, -DSYNTHESIS}` + 3×2 故障注入全部 `rc=1` 捕获）；同步更新 `rtl/docs/modules/{l2_cache,l3_cache}.md`；`make cfg` 0 差（零新配置常量、零遗留实验开关）。

## 2. 性能与 SMIC 12nm DC 实测

- **独立分支 SPEC06 INT 386/386（`0d33fbe` vs `bb035c7`，2 GHz, `PMU=1`）**：Geomean IPC **`2.3487 → 2.3491 (+0.02%)`**，0 失败；`PF_ENABLE=0` 62/62 严格 0 周期差。（与 `EXP-097` 合批后的最终 `main` 386/386 数据与 TMA 详见 [EXP-097](EXP-097-isu-par-sel-split-iqmem.md) 与 [PMU.md](../PMU.md) §7。）
- **SMIC 12nm 9T Tier 2c 标准 `compile_ultra`（`RVT+LVT`, `ULVT=0`, `CHAR_TCL_MISSES=0`, `0/0` DRC）**：

| 模块 | 时钟 / Char 来源 | Base (`5f18feb`) WNS / CPL / TNS | New (`5bb32e0`) WNS / CPL / TNS | 面积变化 |
|---|---|---|---|---|
| **`l2_bingo_agt`** | `0.667 ns` (`core_tile`) | `-0.69 ns` / `0.80 ns` (42 lv) / `-3,541.25 ns` | **`-0.42 ns` (+270 ps)** / **`0.42 ns` (16 lv, -47.5%)** / **`-2,188.99 ns` (-38.2%)** | `+542.82 µm²` (`+4.6%`, 占 `core_tile` `+0.015%`) |
| **`l3_stream_pf`** | `1.000 ns` (`l3_subsys`) | `-0.16 ns` / `1.10 ns` (50 lv) / `-91.16 ns` | **`-0.12 ns` (+40 ps)** / **`0.05 ns` (1 lv, -1.05 ns)** / **`-3.30 ns` (-96.4%)** | **`-403.00 µm²` (-5.6%)** |

- 两块合计净面积仅 `+140 µm²`，彻底扫除 `l3_subsys` 全部 Top-100 与 `core_tile` `u_bingo/u_agt` 时序墙。
