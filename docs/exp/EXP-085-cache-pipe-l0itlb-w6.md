# EXP-085：核心时序收敛 Wave 6（`dcache` S2→S3 miss-only MSHR 流水 + `icache` 8 项 PLRU L0 ITLB）

- **日期**：2026-12-04
- **状态**：已合入 `main`（`trace-model` `d726097`、`rtl` `c126972`）
- **目标**：针对 Wave 5（[EXP-084](EXP-084-core-timing-w5-smic12.md)）全核 17/17 1.5 GHz（`0.667 ns`）SMIC 12nm DC 审计暴露的两堵缓存硬墙——`dcache`（`−0.59 ns / 1.20 ns`）与 `icache`（`−0.40 ns / 0.96 ns`），在极低 IPC 代价（`< 0.15%`）下切断各自的顶层组合关键路径。

## 1. 根因分析与方案选型（SPEC06 386 点消融）

1. **`icache`（`0.96 ns`）**：瓶颈并非 PIPT Tag 比较本身（仅 `0.13 ns`），而是 64 项 L1 ITLB CAM（`0.51 ns`）与 Tag 比较/FSM 串联在同一拍。
   - 固定 3 级流水（`ICACHE_ITLB_PIPE=1`）虽能切开路径，但每次重定向都 +1 拍，SPEC06 386 点损失 **`−1.02%`**（`BadSp +0.7 pp`）。
   - 改用 **8 项 PLRU L0 ITLB**：Sv39 启用时（`satp[63:60]==8 && priv!=3`）先查 8 项小表（命中 0 额外周期返回 `ppn_valid/ppn`），L0 缺失才当拍查 64 项 L1 `tlb_mmu_core` 并返回 `ppn_valid=0`（停顿 1 拍），L1 命中/故障在时钟沿回填 L0/1 项 `l0_fault_v_q`；裸机/M-mode 直接旁路；彻底将 64 项 L1 ITLB 与 `icache_arr`/`icache_ctl` 解耦。
2. **`dcache`（`1.20 ns`）**：PA 来自前端 LSU DTLB，Tag 命中路径本身仅 `0.47 ns`（已 1.5–2.0 GHz MET）；真正瓶颈是 S2 缺失后同拍串联 `u_mshr/u_alloc → 512b store merge → mdata_q`（`+0.74 ns`）。
   - 改用 **S2→S3 miss-only MSHR 流水（`pipe_*_q`）**：仅缺失请求打 1 拍进 S3 分配/合并，L1D 命中 0 额外延迟；`free` 保守扣减 `popcount(pipe_valid_q)`，`find_hit` 并行查主表与 `pipe_*_q`（支持预取提升），`fr_valid` 在 `pipe_*_q` 含同行请求时延后 1 拍释放填充以确保 store 合并字节不丢。

### SPEC06 INT 386 点消融对比（2 GHz，`PMU=1`，`--strict` 0 违例，基线 `EXP-082` `2.3417`）

| 方案 | 有效点 | Geomean IPC（同点集基线 → 新方案） | ΔIPC | Ret | BadSp | FE (`fLat`) | BE |
|---|---:|---|---:|---:|---:|---:|---:|
| `DCACHE_MSHR_PIPE=1` | 385/386 | `2.3449 → 2.3439` | `−0.04%` | 0.0 pp | 0.0 pp | 0.0 pp (`0.6→0.6`) | 0.0 pp |
| `ICACHE_ITLB_PIPE=1`（弃用） | 386/386 | `2.3417 → 2.3179` | `−1.02%` | −0.4 pp | +0.7 pp | 0.0 pp (`0.6→0.7`) | −0.3 pp |
| `ICACHE_L0_ITLB=4` | 363/386 | `2.4327 → 2.4283` | `−0.18%` | −0.1 pp | −0.1 pp | +0.3 pp (`0.6→1.0`) | −0.1 pp |
| `ICACHE_L0_ITLB=8` | 384/386 | `2.3545 → 2.3531` | `−0.06%` | −0.0 pp | −0.0 pp | +0.1 pp (`0.6→0.8`) | −0.1 pp |
| **最终合入组合（`DC MSHR pipe + L0 ITLB=8`）** | **386/386** | **`2.3417 → 2.3388`** | **`−0.12%`** | **−0.0 pp** | **+0.0 pp** | **+0.0 pp (`0.6→0.8`)** | **−0.0 pp** |

## 2. SMIC 12nm 1.5 GHz（`0.667 ns`, `dc-ultra-fast`, `real` SRAM）DC 实测

| 模块 | Wave 5 基线 WNS / CPL / 面积 | Wave 6 WNS / CPL / 面积 | 变化与新顶路径 |
|---|---|---|---|
| **`icache`** | `−0.40 ns` / `0.96 ns` (`1.04 GHz`) / `169.8k µm²` | **`−0.19 ns` / `0.77 ns` (`1.30 GHz`) / `171.9k µm²`** | **WNS `+0.21 ns`（砍半）、Fmax `+25%`、TNS `−10,600→−4,788`（−55%）、面积仅 `+1.2%`**；64 项 L1 ITLB 彻底退出取指主路径，剩余 `−0.18 ns` 为 `u_arr` Block-B Tag→SRAM (`0.75 ns`) 与 `u_fdip` peek L1 ITLB (`0.79 ns`) |
| **`dcache`** | `−0.59 ns` / `1.20 ns` (`0.83 GHz`) / `273.2k µm²` | `−0.63 ns` / `1.13 ns` (`0.88 GHz`) / `277.1k µm²` | 原 `Tag SRAM → u_hit → mreq_en → u_alloc → mdata_q` 彻底跌出前十；露出下层两堵独立旧墙：① `u_pf/u_hist/srchq_q → srch_r_uniq_q`（`1.23 ns / −0.62 ns`）；② `u_mshr/fr_valid (0.51 ns) → u_s1 ↔ u_swb → u_data_sram/ADR`（`1.18 ns / −0.62 ns`），留待 Wave 7 集中攻克 |

## 3. 验证清单

- `trace-model`（`d726097`，零实验开关）：`comb_graph.py --check` 0 违例（22 模块 43 相位）；`run_gate` **62/62**、`PF_ENABLE=0` **62/62**、`run_gate_c` **68/68**；大程序 `dhrystone 83,927 (−0.22%)` / `coremark 250,290 (+0.35%)` / `memory-stress-small 221,890 (+0.74%)`；SPEC06 INT **386/386**（`PMU=1`, `--strict` 0 违例）`2.3417 → 2.3388 (−0.12%)`。
- `rtl`（`c126972`）：`make cfg` 172 常量 0 差；`scripts/lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 告警；`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS（0 SVA、0 周期差）**；`soc_gate.sh --skip-lint --skip-w128` **8/8 PASS**；`compute-node/08/09` 8 线程静态 `core_tb` **Linux 26/26 窗（132.60M 条 Sv39 指令）PASS、0 SVA、100% PT/UP 指纹全等**。
