# EXP-116：Wave 4（W4-A/B/C/D 时序攻坚）+ Wave 4E（`Rec-F` `4B×4R` INT PRF 挽回）+ `s19`/`s10`/`core_tb` 修复

**状态：已合入本地 `main`（2026-12-21，未推送）**。由 Master 显式批复（`"先合入吧"`，覆盖 Codex G3 Round 2 仅剩 3 项纯 `TIMING` 对照口径触发的 `exit 76` 熔断；功能、仿真、Linux 26/26 与 9/9 等价测试 100% 全绿），剩余 `1.00 GHz+` 物理墙由 Wave 5 四路（`W5-A/B/C/D`）闭环。

## 1. 背景与轨道内容

Wave 3（[EXP-106](EXP-106-wave3-1ghz-timing.md)）将 `core_tile` 推进至 `WNS -0.48 ns / CPL 1.10 ns (~900 MHz)`。Wave 4 针对暴露出的后端与前端关键路径分四路推进，随后通过 Wave 4E 完整挽回并反超 W4-B 引起的 IPC 回退：

| 轨道 | 模块 | 核心改动 |
|---|---|---|
| **W4-A** | `ftq_ibuf`、`inst_fifo`、`front_head_fix`、`bpu` | W4-1/W4-2/W4-9/W4-10 纯 0-cycle 前端与 FTQ 切链（消除 `comm_ptr_q`、`bpu→ftq_ibuf`、`u_loop→S3` 等关键锥） |
| **W4-B** | `dispatch`、`isu`、`prf` | W4-3/W4-7：`dispatch`/`isu` 0-cycle 切链（消除 `cancel→dis2iss`、`u_wake_src→iss_awake`）；初版去掉跨 uop PRF Bank 去重导致 `-1.90%` SPEC06 回退（`PRF_BANK_CANCEL` 暴涨 `6.3×`） |
| **W4-C** | `lsu`、`dcache_pf` | W4-4/W4-5/W4-6：`gen_best_q`、`xans_r_q` 1 拍缓冲、`l2a_sw > l2b_w` 唤醒优先级解耦、`lp_stq_ent`/`lp_rawq`/`lp_wake` 切链 |
| **W4-D** | `rob`、`ren` | W4-8：`rob` `head_incomplete_q` 1 拍寄存广播、`ren_log` 并行预读与 1 拍 FP 空闲表回收（`fp_reclaim_q`） |
| **W4-E（`Rec-F`）** | `prf`、`config.h` | **INT PRF 由 `4B×3R` 升至 `4B×4R`（16 个 `64:1` 读 mux）+ 分区低深度去重（共 17 个 8b 比较器，较 `main` `171` 个减 90%：ALU/BRU 仅同 uop 6 个，AGU5 10 个最大 4 路 OR，STD2 1 个）+ `K==4` 零 XOR 单调温度计 Sklansky 前缀树** |

### 严格 Linux 26 窗门禁暴露并根治的 4 项问题

1. **`s19` DTLB `fault_pending` 活锁（TM & RTL 1:1 修复）**：年轻推测 LOAD 申请未映射栈页（`PTE=0` 硬缺页）后 `fault_pending` 槽保留 `LOAD` 类型，ROB 队头 STORE 因 Wave 3E `same_ctx` 不匹配拿到 `RETRY`，Pass 2 又立即驱逐该槽位引发活锁。修复：新增 `fault_hard_q`（硬缺页匹配同 `(vpn, satp)` 任意访存）、Sv39 `LOAD => STORE` 权限蕴含（保护 `403.gcc` COW 防线）、每槽 `slot_is_pf_q` 与 63 拍 `fp_age_q` 宽限窗，并附 `tests/tlb_mmu_dtlb_livelock`（`5/5 PASS`）。
2. **`tb/core/core_tb.cpp:436-440` 过期 `ftb_br_upd_t` 位偏移（`main` 遗留）**：修复 `EXP-109`（`ab50221`）删掉 `alt_pred`/`pcpn` 后未同步解包导致的 4b `FPR UP` 哈希偏移（补 `pcpn=4u`）。
3. **`linux_segments_cmp.sh` 与 `eda_run_gate.sh` 静默假通过（`main` 遗留）**：显式导出 `PMU_EVENTS_DEF` 并严格校验 `tm_rc` 与 `align_check.py` 退出码。
4. **`s10` `bpu.sv:227` `replay_read` 缺少 `&& !s3_ovr_ff`（`main` 遗留）**：消除 `replay_pending_q` 与 `s3_ovr_ff` 同拍竞争阻塞 AFTB WrBuf 排空导致的 bin 2484 分歧。

## 2. 性能结果

- **老 SPEC06 INT 386/386（`PMU=1`，`--strict` 0 违例，2 GHz）**：
  - `main (40c768d)`：**`2.5186 IPC`（`16.187 /GHz`）**
  - Wave 4 未挽回（`f1a598f`）：`2.4708 IPC`（`-1.90%`）
  - Wave 4E 备选 `Rec-B`（`4B×4R` 零跨 uop CAM）：`2.5136 IPC`（`-0.20%` vs `main`）
  - **Wave 4E 定案 `Rec-F`（`4B×4R + AGU5/STD2`）**：**`2.5207 IPC`（`+0.08%` vs `main`，`+2.02%` vs Wave 4，`16.201 /GHz`）**；`PRF_BANK_CANCEL` 由 `176.3M`（Wave 4）/ `28.0M`（`main`）降至 **`19.9M`**（`-88.7%` vs Wave 4 / `-29.0%` vs `main`）；`456.hmmer` 达 **`6.2408`（`+2.59%`）**。
- **新 GCC 15.3 + B-glibc 2.41 + `-O3 -flto` + `jemalloc` + `Zicond` SPEC06 INT 446/446（`PMU=1`，0 违例）**：
  - `main (40c768d)`：`2.4650 IPC`（`17.990 /GHz`） → **`Rec-F (a135ed8)`：`2.4667 IPC`（`+0.07%`），`18.002 /GHz`（首次突破 `18/GHz`）**，`456.hmmer +2.13%`（`6.3726`）。

## 3. 正确性门禁与 12nm PDK DC 实测

- **全量功能与等价门禁**：`comb_graph.py --check` 0 违例、合入后 `trace-model`（`exp/tm-speedup` + `Wave 4/4E`）与 `rtl/scripts/ref_cycles.txt` **78/78 严格 0 周期差**、`run_gate 62/62`、`PF=0 62/62`、`run_gate_c 68/68`、`priv-spec 20/20`、`linux_check`（200M `login=1, oops/panic=0`）、`check_csr_consistency 13/13`、`make cfg` 175 常量 0 差、`doc_lint 0`、`lint.sh 0`、`fm_gate 78/78`（0 差）、`soc_gate` DDR64+DDR128（`8/8 + 5/5`）、**严格 Linux `26/26` 窗 PT/UP 100% 全等（含 `s19` 与 `s10`）**、**9/9 等价测试套件 + 24/24 故障注入全捕获**（含闭环 `w4b_dis_isu_eq`、`tlb_mmu_dtlb_livelock 5/5`）。
- **12nm PDK Tier 2c DC（`ULVT=0`，标准 `compile_ultra` + DRC，`0.667 ns`）**：
  - `bpu`（含 `bpu.sv:227`，`CHAR_TCL_MISSES=0`）：`-0.4261 → -0.4236 ns`（**`+2.5 ps`**），`CPL 1.03 → 0.61`，`0 DRC`；
  - `ftq_ibuf`（`0` 缺失）：`-0.6075 → -0.4927 ns`（**`+114.8 ps`**，`W4-1` 清零），`0 DRC`；
  - `front_top`：`-0.48 → -0.44 ns`（**`+40 ps`**），`0 DRC`；
  - `rob`（`0` 缺失）：`-0.5017 → -0.4573 ns`（**`+44.4 ps`**），`-163 µm²`，`0 DRC`；
  - `ren`（`0` 缺失）：`-0.48 → -0.4746 ns`（**`+5.4 ps`**），`TNS -33.3%`，`0 DRC`；
  - `dcache_pf`：`-0.34 → -0.28 ns`（**`+60 ps`**），`-1,559 µm²`，`0 DRC`；`dcache`：`-0.48 → -0.4650 ns`（**`+15 ps`**），`TNS -17.6%`（Top-25 `0/25` `u_pf`），`0 DRC`；
  - `lsu`：`TNS -20.3%`，`-4.2k µm²`，Top-20 `0/20` W4-5/6（余 untouched `agu→mmu_vaddr` `OPT-1720`）；
  - `isu`：`TNS -20.8%`，`-7.8k µm²`，`0 DRC`（`ext_in=0.97 ns`）；
  - `dispatch`（`0` 缺失）：`-0.5124 → -0.5213 ns`（untouched `busy_table` `OPT-1720` 噪声，`CPL=0.26` 持平，`cancel→dis2iss` 清零），`0 DRC`；
  - `prf`（同约束 `prf_char_nocons.tcl`，`0` 缺失）：W4-B `-0.7059 ns (1 DRC)` → **`Rec-F -0.6786 ns (+27.3 ps, 0 DRC)`**；零 `OPT-1720` `prf_char_1p20.tcl` 下 `main` 与 `Rec-F` 均为 **`0.00 ns / TNS 0.00`**（`Rec-F` 面积 `86.0k` vs `main 83.1k µm²`）；
  - `tlb_mmu`：`0.00 ns` MET，`23,537.7 µm²`，`0 DRC`。
- **G3 熔断与放行说明**：Codex G3 Round 2（`tmp/codex_g3_wave4_4e/G3_r2_verdict.json`）仅对 `prf`/`dispatch`/`lsu`/`dcache` 的 `OPT-1720` 与对照口径提出 3 项纯 `TIMING` 阻塞触发 `exit 76` 熔断；Master 批复 `"先合入吧"`，先合入本地 `main` 以解锁 Verilator 加速与 Bundle A，剩余 `1.00 GHz+` 物理墙由 Wave 5 整体收口。
