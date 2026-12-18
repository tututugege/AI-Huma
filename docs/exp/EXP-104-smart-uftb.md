# EXP-104：Smart-uFTB Area-Saver（Compact 2-Slot `uFTB-256` `32×8w` + `AFTB_PRIO` + `EXCL3` + `C1→W1` 在途旁路）

- **日期**：2026-12-18
- **分支**：`trace-model` `exp/bpu-smart-uftb-g2`（`81b9681` → `main` `d2f972e`，与 `EXP-105` 同批基线刷新 `eeee561`）；`rtl` `rtl/bpu-smart-uftb`（`b7a60e9` → `main` `5501fe1`，组合 `ref_cycles` `ec650f6`）；`function-model` **0 改动**（`6d020c7`）
- **状态**：**已合入本地 `main`（Owner 批复 `"合入吧"`，G3 Round 2 独立只读评审签发 `APPROVE`、`timing_audit=PASS`、`blockers=0`，零遗留 `getenv` 实验开关；未推送）**
- **目的**：在 `EXP-102` 合入 `AFTB-4K 8w 1-Bank` 后，稳态多分支块已主要由 4-slot `AFTB` 命中，原 `64×4w` 4-slot 触发器 `uFTB-256`（`55.1k µm²`）存在显著触发器与面积冗余。本实验将 `uFTB-256` 重构为 **Compact 2-Slot `32×8w` + `AFTB_PRIO=1` + `EXCL3` 4 档 2-bit SRRIP**，在保持几乎全部 `AFTB-G2` 性能（`−0.04%`）的同时，同步改善 `bpu` 关键路径并削减 **17.3k µm² / 13,268 FFs**。

## 1. 微架构与硬件实现（零遗留实验开关）

1. **Compact 2-Slot `32×8w` 组织（`BPU_FTB0_SETS=32`, `WAYS=8`, `TAGB=13`）**：
   - 将原 `64×4w` 4-slot `uFTB` 重组为 `32×8w` Compact 2-Slot（1 个条件分支槽 + 1 个 tail/cond2 槽，携带 `1b bias`、`2b orig_slot` 与 `13b tag`，保持双射 `w18 = base[18:1]`），使每项触发器位宽大幅压缩，并配合 8 路提高冷块相联度。
2. **`AFTB_PRIO=1` 双轨优先级翻转 + 1 拍延迟 `EXCL3` 2-bit SRRIP**：
   - S0 评估优先级翻转为 `AFTB > uFTB`（`AFTB_PRIO=1`），稳态多分支块直接命中 4-slot `AFTB`，Compact 2-Slot `uFTB` 专注 `ah_cold` / `AFTB` 未命中冷块。
   - 新增 S0→S1 延迟 1 拍的 `EXCL3` 4 档 2-bit SRRIP 替换策略（保护 `rrpv==0`、`ah_cold` 插入 `0`、`fastfill` 插入 `2`），零 `getenv` 开关。
3. **G3 R1 阻塞闭环：`bpu_uftb.sv` 与 `BPU_pipe.h` 1:1 `C1→W1` 在途旁路**：
   - 在 `bpu_uftb.sv` Stage C0 中按精确 `C1→W1` 顺序旁路在途 `uftb_c1_q`/`uftb_w1_q`（`valid`/`tag`/`s0,s1 valid+offset`）后再做 tag 匹配、2-bit 槽清除掩码与 `any_rem`/`kill_way` 计算；在 Stage W0 中屏蔽在途部分 `C1` 已清除槽位，并在 `BPU_pipe.h`（`get_eff_ent`/`ex_buf`）1:1 镜像。
   - 验证所有部分清除下 `carried` 与 `ftb0_pre_t` 不变式成立（`clr_off==0` 清全部 `offset==0` 槽并置 `carried<=0`；`clr_off!=0` 保持 `carried` 与存活槽 `f_lo/carry/off_in_rng` 不变）。
   - `tests/bpu_btbx_eq/` 升级为**独立 4-slot 体系结构 `btbx_pay_t` 黄金模型**（4-bit 原始槽掩码 `gc_smask[3:0]` + `unpack_uftb_to_4slot()`），新增 4 组定向并发冒险测试（`orig_slot` 重排、同路换 tag/驱逐、部分清除与背靠背 `C1+C0` 零僵尸项、W0 见在途 `C1`）及变异故障注入 `FI_C0_NOBYP`（注入即在 `dirA_verify` 捕获）。

## 2. 性能、SMIC 12nm DC 与全量验证实测

### 2.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）
- **独立分支复验（`81b9681` vs `EXP-102 8f12097`）**：归档结果 `res_smart_uftb_g2`（`386/386 fail=0`）
  - **Geomean IPC = `2.4382`**（相对 `EXP-101 main C0 2.3972` **`+1.71%`**，相对 `EXP-102 AFTB-G2 2.4392` 仅 **`−0.04%`**，7/12 基准正/平；局部敏感点：`471.omnetpp −0.32%`、`445.gobmk −0.27%`、`403.gcc −0.19%`）。
- **与 `EXP-105`（Micro-WCB）组合合入 `main` 终测（`42dc21d` vs `EXP-103 d21963c`）**：归档结果 `res_main_exp104_105_uftb_wcb`（`386/386 fail=0`, `--strict` 0 违例）
  - **Geomean IPC：`2.4705 → 2.4837`（`+0.54%`，9/12 正/平！）**，官方 SPECint2006 `/GHz` 分数 **`15.877 → 15.962 /GHz`（2 GHz 总分 `31.92`）**；详见 [PMU.md](../PMU.md) §7。

### 2.2 SMIC 12nm 9T Formal Tier 2c A/B DC（`bpu`, 8C 标准 `compile_ultra` + DRC, `0.667 ns`, `RVT+LVT`, `ULVT=0`, `TEST1=0/RME=0`, `real` SRAM, `bpu_char_s3.tcl`, `CHAR_TCL_MISSES=0`）

| 指标 | BASE (`3cdd0d4`) | NEW R2 (`b7a60e9`) | 变化 |
|---|---:|---:|---|
| `CHAR_TCL_MISSES` | `0` | **`0`** | `0` |
| **WNS (`clk`, 4 位 / QoR)** | `−0.3361 ns` (`−0.34`) | **`−0.3156 ns` (`−0.32`)** | **`+20.5 ps` 变快** |
| **CPL (`clk`)** | `0.9442 ns` (`49` 级) | **`0.9212 ns` (`20` 级)** | **`−23.0 ps` 变快** |
| **TNS (`clk`)** | `−11,690.33 ns` | **`−11,106.32 ns`** | **`+584.01 ns` (`−5.0%`)** |
| **违例路径数** | `54,394` | **`48,771`** | **`−5,623` (`−10.3%`)** |
| **Max Trans / Cap DRC** | `1 / 1` | **`0 / 0`** | **全清零** |
| **Leaf Cell 数** | `592,916` | **`542,928`** | **`−49,988` (`−8.4%`)** |
| **Sequential Cells (FF)** | `91,732` | **`78,464`** | **`−13,268` (`−14.5%`)** |
| **Stdcell Logic+FF 面积** | `199,874.7 µm²` | **`182,552.0 µm²`** | **`−17,322.7 µm²` (`−8.7%`)** |
| **Macro 面积（`126` 颗纯 1RW）** | `738,205.9 µm²` | `738,205.9 µm²` | `0.0 µm²` |
| **Total `bpu` Cell 面积** | `938,080.5 µm²` | **`920,757.8 µm²`** | **`−17,322.7 µm²` (`−1.85%`)** |
| **`u_arrays/u_ftb0` 面积** | `55,139.7 µm²` | **`38,047.8 µm²`** | **`−17,091.9 µm²` (`−31.0%`)** |

- 关键路径：原 `bpu_base` #1（`−0.3361 ns`, `pc_q_reg[7] → u_ftb0 → u_eval → u_sc_hist`）提速 **`+22.7 ps`** 至 `−0.3134 ns`；新 #1 退回未改动 `u_rf_rec` SRAM（`−0.3156 ns`）。

### 2.3 验证与 G3 评审记录风险（`risks_to_record`）
- **门禁**：分支（`81b9681`/`b7a60e9`）与组合 `main` 全量验证全绿：`comb_graph` 0 违例、`run_gate 62/62` + `PF=0 62/62` + `run_gate_c 68/68` + `priv-spec 20/20` + `linux_check`、`check_csr_consistency 13/13`、`make cfg` 173 常量 0 差、`doc_lint=0`、`lint.sh`（42 目录+`lint_chip`+`lint_soc`）0 告警、`bpu_aftb_eq`/`bpu_btbx_eq`（含 4-slot 黄金模型 + `FI_C0_NOBYP`）/`bpu_s3_late_eq` 全 PASS、`fm_gate 78/78`（0 周期差）、`soc_gate 11/11`、3 机 Linux `26/26` 窗 PT/UP 100% 全等（`ALIGN_BAD=0`）。
- **已记录评审风险（来自 `tmp/smart_uftb_g3/codex_g3/G3_r2_verdict.json`）**：
  1. 新增 C0 `C1→W1` 旁路将 `u_arrays/uftb_clr_w18_q → u_arrays/u_ftb0/c1_woh_q` 推至 Top#4（`−0.3146 ns`, 31 级, 12 条路径），距新 `bpu` WNS（`−0.3156 ns`）仅 1 ps（仍快于基线 WNS `+21.5 ps`）；后续压低 `bpu` WNS 至 `< −0.30 ns` 时须关注 C0 旁路深度。
  2. `bpu` 绝对 WNS 仍为 `−0.3156 ns`（最差路径位于未改动 `u_rf_rec 256×140 SRAM → u_spec/rp_q_reg[tosw][4]`），留待统一 BPU 时序收敛。
  3. 独立分支 SPEC06 INT 386 相对 `AFTB-G2` 微调 `−0.04%`，局部敏感基准为 `471.omnetpp (−0.32%)`、`445.gobmk (−0.27%)`、`403.gcc (−0.19%)`。
  4. 轻微 NIT（在 `bpu` 内不可达）：`bpu_uftb.sv:247-248` 在 `!wr_is_ah_cold && wr_is_fastfill` 的 RRPV 分支省略了 `&& wr_has_taken`，依赖上游不变量 `wr_is_fastfill => wr_has_taken`（由 `bpu_ftb_arrays.sv:322-323` 与 `BPU_pipe.h:1503-1511` 共同保证）。
