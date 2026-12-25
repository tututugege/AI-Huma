# 时序计分板（12nm 商用工艺 9T）

> **口径**：商用综合工具标准 `compile_ultra` + 12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，默认 `ULVT=0`，全真 1RW SRAM 宏）。
> **更新规则**：仅在整核 Top DC 签核或波次合批刷新基线时更新本表；早期 `EXP-074 ~ EXP-093` 历史快照见 [archive/TIMING_HISTORY.md](archive/TIMING_HISTORY.md)。

## 1. 顶层物理分区权威签核（16C DC + PT）

| 顶层分区 | 基线版本 | 目标时钟 | 宏数 (1RW) | WNS / CPL (`ULVT=0`) | TNS | Cell Area | DRC | 备注 |
|---|---|---:|---:|---|---:|---:|---|---|
| **`l3_subsys`** | `87ac156` (`L3_ASYNC_EN=1`) | `1.000 ns` (1.0 GHz) | 132 (全 2c MCP) | **`0.00 ns` / `0.94 ns`** | `0.00 ns` | `13.649 mm²` | 0 Trans / 3 Cap | 1.0 GHz 0 违例闭合 |
| **`core_tile`** | Wave 6 (`19c350d`, `EXT_MMIO_EN=1`) | `0.667 ns` (1.5 GHz) | 260 (64 L2 MCP) | **`−0.47 ns` / `1.08 ns`** (`883 MHz`) | `−146,149 ns` | `3.844 mm²` | 3 nets | `exu_fu`/`bpu`/260 宏全退 Top-100；PT 原位 `ULVT` ECO 实现 **`1.00 GHz` 0 违例**（`+0.11%` 面积）与 `1.087 GHz`（`WNS −0.02 ns`） |
| **`core_tile`** | Wave 7 (`759cfba`, 在途终优) | `0.667 ns` (1.5 GHz) | 260 (64 L2 MCP) | 10.6h 中间值 **`−0.43 ns`** (`+40 ps`) | `−139,500 ns` | `3.845 mm²` | 待收口 | 完跑后刷新 `dc_baselines/main_blocks/` |

## 2. 最新单模块 Tier 2c DC 基线（Wave 7 + Wave 7.5 + 批次 2）

均基于 Wave 6 `*_char.tcl`（`CHAR_TCL_MISSES=0`，4C/8C 标准 `compile_ultra`，`ULVT=0`）：

| 波次 / 批次 | 模块 | 关键时序变化 | TNS / 面积 / DRC | 主要改动 |
|---|---|---|---|---|
| **Wave 7** (`759cfba`) | `dcache` | WNS `−0.47 → −0.45 ns` (`+20 ps`) | `0/0` DRC | `pf` 纯 FF `dup_t0/t1` + S2 `valid_q/pf_q` + `tstride` 并行前缀 |
| **Wave 7** (`759cfba`) | `lsu` | r2r `−0.49 → −0.48 ns` | TNS `−21.9%` (`+3,450 ns`) | `lp_cam`/`lp_out`/`lp_ptr`/`lp_wcb`/`lp_ldq` 四大旧墙清零 |
| **Wave 7** (`759cfba`) | `prf` + `iss_rr` | 内部 r2r **`0.69 ns`** | TNS `−64.2%`, `0/0/0` DRC | `iss_rr` 预寄存 + `prf_bypass` 2 级 mux + RR 预读 `lp_ldmeta` |
| **Wave 7** (`759cfba`) | `front_top` | WNS `−0.47 → −0.43 ns` (`+40 ps`) | TNS `−18.0%`, `−786 µm²`, `0/0` DRC | 共享纯 FF `base±1` + 22b 折叠目标加法 + 并行 `seq_neq` |
| **Wave 7** (`759cfba`) | `rob` | #0 41 级硬墙拆平 **`~−420 ps`** | TNS `−43.9%`, `0` DRC | `dispatch` 连续前缀不变量去蝶形压缩器 + 纯 FF `tb_oh_q` 旋转 |
| **Wave 7.5** (`d71e767`) | `dcache` | WNS `−0.45 → −0.44 ns` (`+10 ps`), r2r `−60 ps` | TNS `+812 ns`, `−640 µm²` | `dcache_wb` 56-FF 年龄矩阵 + 根旁路，`ld_req→u_swb` Top-100 `68→0` |
| **Wave 7.5** (`d71e767`) | `exu` | WNS `−0.51 → −0.47 ns` (`+40 ps`), `alu −190~230 ps` | TNS `−5.88%`, `−1,009 µm²`, `0/0/0` DRC | 共享 64b 加法器砍 18×64b 比较器 + 后置 2:1 mux |
| **Wave 7.5** (`d71e767`) | `ftq_ibuf` + `idu` | `idu +123 ps` (`−0.444 ns`), `ftq_ibuf` r2r `+70 ps` | `−3,418 µm²`, `0/0` DRC | `idu` 3b+3b 前缀 AND、`ibuf`/`ftq_ptr` 纯 FF 线旋转 |
| **批次 2** (`2a2a7dc`) | `idu` / `csr` / `rob` | CPL `0.21` / `0.06` / `0.15 ns`（0 回归） | `1,062` / `2,577` / `40,230 µm²`, 全 `0/0` DRC | ISA Tier-1 + RVA22/23 轻量 9 扩展（`NREG=28 / NENT=39`） |

## 3. 1.5 GHz 深流水性能账参考

详见 [EXP-119](exp/EXP-119-1p5g-deep-pipe-eval.md) 与 [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md)（GCC15+Zicond 446/446 全量实测）：低代价三刀（`FU+1`/`去 ibuf 旁路`/`Ren+1`）合计仅 `−1.6%` IPC；含精确 `FASTLD` 的 1.5 GHz 全栈组合（`Stack-2-FastLd`）IPC `−7.26%`，乘 1.5 GHz 总分 `17.98 → 25.01`（`+39.1%`）。
