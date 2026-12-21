# EXP-117：Wave 5 `1.00 GHz+` 四轨时序消墙、载荷瘦身与严格 Linux 26 窗收口

- **日期**：2026-12-21
- **状态**：已合入 `main` 并推送（2026-12-21，叠加在 Bundle A `d076033` 与 `verilator-speedup` `0ea5233` 之上）
- **分支 / 提交**：
  - `rtl`：`rtl/wave5-1ghz`（`1a01a23`，整合 `W5-A` `6307c76` / `W5-B` `c8fc6f4` / `W5-C` `1812a9d` / `W5-D` `470fed1`）→ 合入 `rtl/main` `fd4e0f9`
  - `trace-model`：`exp/wave5-1ghz`（`7fcdaf7`，仅 `W5-D` `MemSubSystem/include/DataPrefetcher.h`）→ 合入 `trace-model/main` `9fd108f`（刷新基线与 `PROJECT.md` → **`d30844d`**）
  - `function-model`：0 代码改动（`FM_REV=18982de` 不变）
- **前置参考**：[EXP-116](EXP-116-wave4-4e-1ghz-prf-recf.md)（Wave 4/4E `main @ 8d9fbae / 8a90296`）

## 1. 目标与四轨结构改动

在不损失 IPC 与不碰 `1RW` SRAM 红线的前提下，并行拆解 Wave 4 后残余 `1.00 GHz` 关键路径并完成 `F4/F6/F10/F14/F15/F16` 载荷瘦身：

1. **`W5-A`（前端 `ftq_ibuf` / `inst_fifo` / `front_head_fix` / `bpu`，严格 0-cycle）**：
   - `ftq_bpu.sv`（`W5-3`）16-FF `train_mask_cur_q` 缓存；`ftq_pc.sv`（`F4`）`ftq_pc_ent_t` `161b → 111b`（38b Sv39 + 旁路非规范高位寄存器）。
   - `ibuf.sv` / `inst_fifo.sv` / `front_head_fix.sv`（`W5-8`）均衡二叉树合并、轻量 `decode_br_kind_fast` 与纯 FF `comp_kind`。
   - `bpu`（`W5-7` R2 + `F16`）`bpu_loop_hw.sv` 4 项 S3 旁路预计算与 5 级并行前缀 `inc28`/`dec28`、`bpu_s2_late_eval.sv` 3 级 Kogge-Stone `csa_sign9`；`F16` 瘦身 `ck_slim_t` / `u_rf_rec`（`519b → 501b`）。
2. **`W5-B`（后端 `prf` / `dispatch` / `isu` / `ren`，严格 0-cycle）**：
   - `prf`（`W5-2` + `W5-4` + `F14`）域分离 `lsu_byp_*_v`、扁平独立 OR 树解耦 `fu_data`/`lsu_data`、`prf_bank_arb` 并行化 `ALU12`/`AGU5`、`F14a/b/c` 砍冗余 256-FF `ld_fres_q` 与死写回载荷。
   - `dispatch`（`W5-6`）解耦 `we_lo/hi` 与 `head_dec_q`、3 级 `MUX2` 树、`ALL_VALID` 前置。
   - `isu`（`W5-9` + `F10`）按 IQ 定制载荷瘦身（`-2,432` 目标活跃 FF、`const-0` `spec2/3`/`rf_rr_q`、`lookup_int_map` 2 级化）。
   - `ren`（`W5-5`）预计算 `win16_byp` 与 `ge_hold` 温度计掩码、去重复 `s1_wr_oh`。
3. **`W5-C`（`lsu` 消墙 + `F6/F15` 瘦身，严格 0-cycle）**：
   - `lp_ldq_ent.sv` / `lp_core.sv`（`W5-1`）解耦 `rs_raw_we` 与 64 项 `lp_cam` `l2_ok`、`wbd_l2a` 直取寄存态 `pl12_q`；`lp_wb.sv`（`W5-2`）去死分支并由 `l3_data_q` 直存 64b 缺页 VA。
   - `lp_stq_ent.sv` / `lp_cam.sv`（`W5-11`）预选 `tl_pa_hi_mux`、`lp_cam` 4×16 分组去冗余 `[11:3]` 与 `byte_mask15`。
   - Bundle C `F6/F15` 内部瘦身（`lp_ldq_ent` `vaddr[63:39]` 暂存 `f_q.result`、`lp_stq_ent`/`lp_rawq`/`lp_l2` 压缩，`pl2b_q → pl2b_o`）。
4. **`W5-D`（`dcache` 0-cycle + `dcache_pf` 冷路径 1-cycle）**：
   - `dcache_s1.sv` / `dcache_arr.sv` 拆解 `is_p3_probe`/`retry_first`/`is_new_ld`、`|req_b0` 替换 `grant` 判忙、均衡 4×64:1 读树（切断 `ld_req_va → pf_sel` 顶墙）。
   - `dcache_pf_berti_hist.sv`（`F1→F2` 1 拍）与 `dcache_pf_tstride.sv`（`S1a→S1b` 1 拍，无气泡零前递），同步镜像至 `trace-model` `DataPrefetcher.h`。

## 2. 严格 `linux26` 抓获并根治的 4 项真实缺陷

1. **`60c087b`（`W5-B` `isu_iq_store.sv`）**：`g_sva_sta` 对 `fsw`/`fsd`（`src2_en=0, src2_fp=1`）误报断言；将 `!src2_fp` 修正为 `!src2_en`。
2. **`b905a5b`（`W5-A` `F16` `bpu*.sv`）**：38b `sv39_pack` 截断非规范推测 PC（`s08`/`s16` `0xffff0a00ffffff04`）引发每 3 拍 `pd_flush`；在 `blk_pipe_t`/`s3_slim_blk_t`/`s3_pred_t` 恢复完整 64b `base` 与 `next`（`+156` 非关键 FF）。
3. **`152ebd8`（`W5-C` `lp_ldq_ent.sv`）**：`s20` 报 `f_q.result overwritten while !f_q.pa_v`（陈旧 `dcache` 响应撞上同 epoch 新分配 `!pa_v` L1 load）；将 `LS_PIPE` 分支门控为纯 FF `(l2_ok && !l2_is_b && f_q.pa_v)`。
4. **`1a01a23`（`W5-A` `bpu_s2_late_eval.sv`）**：`s02` 于 `UP bin 2259` 出现 1 次分歧（`!s2_lp[k].hit` 与 `!lp_upd_c.t[k].valid` 在 `after_win=1` 槽位不等价）；恢复 `!lp_upd_c.t[k].valid`。

## 3. 单模块 12nm PDK Tier 2c DC 汇总（`ULVT=0`, 标准 `compile_ultra`, `0.667 ns`）

| 轨道 / 模块 | 对比基线 | `WNS` / `r2r` 变化 | `TNS` 变化 | 面积 / FF 变化 | DRC |
| --- | --- | --- | --- | --- | --- |
| `W5-A` `ftq_ibuf` | `8a90296` | `-0.49 → -0.47 ns`（**`+20 ps`**, r2r **`+70 ps`**） | **`-20.5%`** | **`-15.5%`**（`58.0k → 49.0k µm²`, **`-3,118` FF**） | `0/0` |
| `W5-A` `bpu` (`r2`) | `8a90296` | `-0.42 → -0.41 ns`（**`+10 ps`**） | **`-613 ns`** | `-1,771 µm²`（**`-856` FF**） | `0` port miss |
| `W5-A` `front_top` (`r2`) | `w4a_fe_dc` | `-0.44 → -0.42 ns`（**`+20 ps`**） | **`-729 ns`** | `-2,850 µm²`（**`-871` FF**） | — |
| `W5-B` `prf` (`v2`) | `w4e_rec_f_dc` | `-0.76 → -0.70 ns`（**`+60 ps`**, CPL **`-160 ps`**） | `+1.0%` | `+0.33%`（**`-313` FF**） | `0/0` |
| `W5-B` `dispatch` | `w4b_be_dc` | `-0.52 → -0.48 ns`（**`+40 ps`**, r2r `+20 ps`） | `-0.9%` | `+1.10%`（`4,462` FF） | `0/0` |
| `W5-B` `isu` | `w4b_be_dc` | `-0.49 → -0.51 ns`（in2reg） | **`-5.97%`** | **`-4.68%`**（`108.2k → 103.1k µm²`, **`-1,492` FF**） | `0/0` |
| `W5-B` `ren` | `w4d_rob_dc` | `-0.47 → -0.48 ns`（r2r **`+20 ps`**） | **`-7.17%`** | `-0.40%` | `0/0` |
| `W5-C` `lsu` (`r3`) | `w4c_lsu_dc` | `u_cam→f_q` 清零、`l3_data_q→wb` `0.14 ns MET`（`in_del` 主导） | **`+367.3 ns`** | **`-4.01%`**（`198.2k → 190.3k µm²`, **`-2,083` FF**） | **`0/0/0`** |
| `W5-D` `dcache_pf` | `w4c_lsu_dc` | `-0.28 → -0.25 ns`（**`+30 ps`**） | **`-10.3%`** | `-0.25%`（`u_tstride -6.6%`） | `0/0` |
| `W5-D` `dcache` | `w4c_lsu_dc` | `ld_req_va`/`fill_r_line_q` 顶墙清零（ext `1.05 ns` 主导） | **`-9.2%`** | `+0.12%` | `2/0` |

> **16C `core_tile` 顶层 DC**：基于合批初版 `0fe16b1` 已在 `compute-node` 运行（`wave5_core_tile_dc`，PID `2995091`），出最终报告后补录至 `docs/MAIN_RECORDS.md` 与 `docs/TIMING.md`。

## 4. 性能（SPECint2006，0 退化）

- **老 `GCC 13 -O2`（386/386，`PMU=1`，`--strict` 0 违例）**：Geomean IPC `2.5207 →` **`2.5206`（`−0.00%`）**，**`16.200 /GHz`**（`@ 2 GHz: 32.40`）。
- **新 `GCC 15 + Zicond + jemalloc`（446/446，`PMU=1`，`--strict` 0 违例）**：Geomean IPC `2.4667 →` **`2.4663`（`−0.02%`）**，**`17.999 /GHz`**（`@ 2 GHz: 36.00`）。

## 5. 全量验证

- `W5` 分支（`1a01a23 / 7fcdaf7`）：`lint 0`、`fm_gate 78/78`（0 周期差）、`rv64uf/ud/ua 42/42`、`soc_gate 10/10`、严格 **`linux26 26/26`**（`s01..s26` `PASS=26 FAIL=0 SVA_ERR=0`，`tmp/w5_integ_full_gates/linux26_w5_26of26.log`）、全部四轨等价与故障注入套件全绿。
- 合入 `main` 叠加 `Bundle A` + `verilator-speedup` + 4 仓文档清理复验（`FM 1d5df82` / `TM d30844d` / `RTL fd4e0f9`）：
  - `trace-model`（`compute-node`）：`comb_graph.py --check`（22 模块 43 相位 0 违例）、`write_baseline.sh` 刷新 `baseline.csv`（62/0 NA，5 项预取微移）、`baseline_nopf.csv`（62/0 NA，**0 差**）、`baseline_c.csv`（68/0 NA，4 项预取微移）、`priv-spec` **3/3 PASS**、`tm_cycles.sh` **78/78 与 `rtl/scripts/ref_cycles.txt` 严格 0 周期差**；大程序 `77,530 (3.332) / 212,283 (2.977) / 242,370 (4.327)`。
  - `rtl`（`compute-node`）：`make cfg` 0 差、`check_csr_consistency.py 13/13`、`lint.sh`（42 目录 + `lint_chip` + `lint_soc`）0 告警/0 错误、8T Clang ThinLTO + `OPT_SLOW=-Os` `core_tb` 构建 `279s`、**`fm_gate.sh`（`47s`）`PASS 78  FAIL 0  SKIP 0`，`0` 周期差**。
