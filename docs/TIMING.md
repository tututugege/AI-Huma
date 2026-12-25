# 时序计分板

> **当前 `main` 状态摘要（2026-12-25，Wave 7 五轨 `W7-A/B2/C/D/E` + Wave 7.5 三轨 `W7.5-A/B/C` + 批次 2 ISA/RVA22-23 合规包已合入本地 `main`；`function-model @ 290d9ac`、`trace-model @ 2c09e90`、`rtl @ 2a2a7dc`）**：**Wave 6 16C `core_tile` 顶层 DC（`19c350d`, `14.76h`, `260` 宏, `64` MCP, `ULVT=0`）**收于 `Cell Area 3,843,720.5 µm² (3.844 mm², −3,303 µm²)`、`WNS −0.47 ns (−0.4659 ns, +24 ps) / CPL 1.08 ns (882.7 MHz) / TNS −146,148.9 ns (−6.1%)`、3 DRC 网，`exu_fu`/`bpu`/260 宏均 `0/100` 退出 Top-100；同网表 PrimeTime 16C 原位 `size_cell`（放开 `ULVT`）实测 **`1.000 ns`（`1.00 GHz`）0 违例闭合（`CPL 0.94 ns`, `+0.11%` 面积）**，`0.900 ns` 达 **`1.087 GHz`**（`CPL 0.85 ns`, `WNS −0.02 ns`），1.5 GHz 深流水性能账见 [EXP-119](exp/EXP-119-1p5g-deep-pipe-eval.md) 与 [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md)。**Wave 7 五轨严格 0-cycle 消墙（`759cfba`）**已击破 Wave 6 `ULVT=0` 全部主墙与 PT `0.900 ns` #0 41 级 ROB 硬墙（均基于 Wave 6 `*_char.tcl` `ULVT=0` 正式 Tier 2c DC）：`W7-A` `dcache +20 ps / 0 DRC`、`W7-B/B2` `lsu TNS −21.9%`、`W7-C` `prf TNS −64.2% / 内部 r2r 0.69 ns / 0 DRC`、`W7-D` `front_top +40 ps / TNS −18.0% / −786 µm² / 0 DRC`、`W7-E` `rob #0 41 级硬墙拆平 ~−420 ps / TNS −43.9% / 0 DRC`。**Wave 7.5 三轨严格 0-cycle 消墙（`d71e767`）**继续清零次生热点并净省 **`−5,067 µm²`**：① **`W7.5-A` `dcache`**（`dcache_wb` 56-FF 8×8 年龄矩阵 + 4×16b 切片 mux + `dcache_s2_ld`/`dcache_resp` 65 ps 根旁路 + `dcache_s1` 切链）：**WNS `−0.45→−0.44 ns`（`+10 ps`）、r2r `1.05→0.99 ns`（`−60 ps`）、TNS `+812 ns`、`−640 µm²`**，`u_wb` `22→14` 级、`ld_req→u_swb` Top-100 `68→0`；② **`W7.5-B` `exu`**（RR 预译码 `add_sh_lo/hi` + 共享 64b 加法器 `add_cout` 砍 18×64b 比较器 + 后置 2:1 `add_res`/WB mux + `alu_bitcnt` + 0-hold `slot_q`）：**`alu_ctl_q→exe2prf` `0.97→0.74–0.78 ns`（`−190~230 ps`）、WNS `−0.51→−0.47 ns`（`+40 ps`）、r2r `+10 ps`、TNS `−5.88%`、`−1,009 µm²`（`−1.81%`）、`0/0/0` DRC**；③ **`W7.5-C` `ftq_ibuf` + `idu`**（`idu` 3b+3b 窗口+3 级前缀 AND、`ibuf` 预寄存 `head_line_oh_q`/`head_rot_oh_q`/`is_empty_q`/`buf_valid_q` + 1 门 `pop07_oh`、`ftq_ptr`/`ftq_pc` 纯 FF 64b `bpu_ptr_oh_q` 线旋转）：**`idu` WNS `−0.567→−0.444 ns`（`+123 ps`, CPL `−110 ps`, `0/0` DRC）、`ftq_ibuf` r2r `1.046→0.972 ns`（`+70 ps`）、`W1-Launch +248 ps`、`−3,418 µm²`（`−6.5%`）、`0/0` DRC**。**批次 2 合批模块 4C Tier 2c DC（`ULVT=0`, `CHAR_TCL_MISSES=0`）全部 `0/0` DRC 零回归**：`idu` CPL `0.21 ns`（`1,061.7 µm²`）、`csr` CPL `0.06 ns`（`2,577.3 µm²`）、`rob` CPL `0.15 ns`（`40,229.5 µm²`）。**Wave 7 16C `core_tile` 顶层 DC（`759cfba`, `ULVT=0`, `260` 宏, `64` MCP）正在集群进入延迟终优（10.6h 处已至 `WNS −0.43 ns [+40 ps vs Wave 6] / TNS −139.5k / 3.845 mm²`），完跑后回填。**下方各节为历史里程碑快照（含已于 `e694fda` 退役拆分为 `core_tile` + `l3_subsys` 的旧 `mem_top` 记录）。

## EXP-085 ~ EXP-093 核心时序收敛 Wave 6–12、LSU 拆表、分 Bank PRF 与审计清理（12nm 商用工艺 9T，历史快照）

权威工艺口径：**12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，`ULVT=0`，商用 DC `dc-ultra-fast`，`0.667 ns (1.5 GHz)` 或 `0.50 ns` / `unc 0.03 ns` / `io 0.05 ns`，`real` SRAM，`DC_LINK_STATUS=1`）**。

| 轮次 | 模块 (`mode`) | 改前 (WNS / CPL / 面积) | **改后终值 (WNS / CPL / TNS / 面积)** | 关键变化说明 |
| --- | --- | ---: | ---: | --- |
| **[EXP-093](exp/EXP-093-audit-1rw-bpu-l3-4c-clean.md)** | **`l3_slice`** (`real`+MCP, `0.50ns`) / **`rob`** (`real`) / **`tlb_mmu`** (`none`) / **`dcache`** (`real` 40 宏) | `l3_slice` `−0.37 ns` / `3,408.9k`；`rob` `−0.13 ns` / `56.5k`；`dcache` `−0.41 ns` / `1.03 ns` / `278.6k` | **`l3_slice` `−0.37 ns` / `1.32 ns` (5 级) / `3,403.0k`**；**`rob` `−0.09 ns` (+40 ps) / `0.70 ns` / `54.6k` (−3.4%)**；**`tlb_mmu` `−0.12 ns` / `0.73 ns` / `28.2k`**；**`dcache` `−0.38 ns` (+30 ps) / `0.98 ns` / `−16,526` / `278.7k`** | L3 去 11 级空移位链零时序退化，4 slice 省 **22,880 FFs / −23.7k µm²**；`rob` 删 `bpu_upd_free`/9×`popcount` **+40 ps & −1.9k**；`tlb_mmu` 6 查表口去 `first_set` 全退顶路径；`dcache` 3A `swb` 优化**正式破 `1.00 ns`**（`bpu`/`lsu` 尾段收官中） |
| **[EXP-092](exp/EXP-092-br-merge-banked-prf.md)** | **`prf`** (`none`, **DC `0.50ns`**) + 6 模块 (`T1`) | DC `prf_base` `0.00` / `0.37 ns` / `173.9k µm²`；`p2b` `−0.45` / `0.87 ns` / `112.7k` | **DC `prf` `−0.32 ns` / `0.69 ns`（29 级）/ `−2,120` / `113.3k µm²`（−34.9%）**；T1 6 模块 **`627.2k → 451.4k µm²`（−28.0% / −175.8k）** | 砍 `IQ_BR` 并入 `IQ_INT0/1` + RR 级 `4-Bank × 3R/bank` 分 Bank INT PRF + 4 项零 IPC 损失时序优化（纯 FF `wbbyp` + 全局去重 + 2D 预译码 `8:1→8:1` `prf_regfile` + 内联 `prf_bypass`），`prf` 较 `p2b` 缩短 **−180 ps** 已快于 `isu`（`0.73–0.82 ns`），零位图 `isu` 面积 `188.4k→153.5k`（−18.5%） |
| **[EXP-091](exp/EXP-091-lsu-split-rq24-rawq64.md)** | **`lsu`** (`none`, **DC `0.667ns`**) / `exu_ctrl` / `isu` / `rob` | DC `w11b` `−0.35 ns` / `0.96 ns` / `−6,677` / `266.9k µm²` | **DC `v2` `−0.51 ns` / `1.12 ns` / `217.4k` (−18.6%) → `v3` `−0.47 ns` / `1.08 ns` / `−10,187` / `217.2k` (−18.6%) → `v4` (`13a34f4` 终值) `−0.32 ns` (+30 ps vs `w11b`) / `0.93 ns` (37 级) / `−6,508` (−2.5%) / `217.4k µm²` (−18.5%, −49.5k)** | `ldmeta[64]+ReplayQueue[24]+RawQueue[64]` + v3/v4 纯 0-cycle RTL 优化（Kogge-Stone `has_older_unk`、`64→16\|FF\|16→1`、`pl12_q` 随路预寄存 + 纯 FF `owns_raw` + 4 口 `port_kill` + `lp_wbuf` 复用 `head_ge_q`），较 v2 追回 **`+190 ps` / TNS −41.7%**，WNS/TNS/面积全面反超拆表前 `w11b`（Top 10 全平 `0.92–0.93 ns`，Hold 0） |
| **[EXP-090](exp/EXP-090-core-timing-w12-ptr-clean.md) (W12)** | **`front_top`** (`real`, 105 宏) | `−0.37 ns` / `0.98 ns` / `920.0k µm²` | **`−0.39 ns`** / **`0.99 ns`** / `−32,865` / **`938.9k µm²`** | `icache_arr` 拆 16×`256×140` + `f1_byp_line_q` 去 `invalidate`，**I-Cache 100% 退出 Top 6（0/6）**；同步落地 4 环形队列去 `count_q`、`lsu` `l2_ok`/`rs_ok` 旁路、`l2_bingo_pht` 捕获与 `rob→ren` 1 拍流水（*历史备注：当时在跑的 `mem_top`/`back_top` 中，`mem_top` 已于 `e694fda` 退役拆分为 `core_tile` + `l3_subsys`*） |
| **[EXP-089](exp/EXP-089-front-top-sub1ns-w10.md) (W10)** | **`front_top`** (`real`) | `−0.77 ns` / `1.34 ns` / `925.4k µm²` | **`−0.37 ns`** / **`0.98 ns`** / **`−31,433` (−48.2%)** / **`920.0k µm²` (−5.4k)** | `INST_FIFO_DEPTH 16→4` + `front_head_fix` 代数消元 + `front_pd_info` `flush` 后置，**`front_top` WNS +400 ps、正式破 `1.00 ns`** 并追平独立 `bpu` |
| **[EXP-088](exp/EXP-088-fdip-l0itlb-lsu-ms-w9.md) (W9)** | **`front_top`** (`real`) / **`lsu`** (`none`) | `front_top` `1.39 ns` / `lsu` `267.0k µm²` | `front_top` **`1.34 ns` (`−0.77 ns`, `−2.8k`)**；`lsu` **`−0.34 ns` (`266.5k`)** | FDIP 改查 8 项 L0 ITLB（`u_pk_lookup` 100% 清除）+ `lsu` `lp_ent_ms` 0-cycle 旁路退出 Top 6 |
| **[EXP-087](exp/EXP-087-bpu-fe-timing-w8-12nm-PDK.md) (W8)** | **`bpu`** (`real`) | `−0.62 ns` / `1.23 ns` / `735.4k µm²` | **`−0.37 ns`** / **`0.98 ns`** / **`−20,286` (−42.2%)** / `737.3k µm²` | `bpu` 7 刀 0-cycle + `u_ftb0` 写 1 拍寄存，**`bpu` 破 `1.00 ns`（Fmax +26%）** |
| **[EXP-086](exp/EXP-086-dcache-timing-w7-12nm-PDK.md) (W7)** | **`dcache`** (`real`, 40 宏) | `−0.63 ns` / `1.13 ns` / `277.0k µm²` | **`−0.41 ns`** / **`1.03 ns`** / **`−17,453` (−33.5%)** / `278.6k µm²` | `swb`/`mshr`/`resp`/`s1`/`pf` 10 刀齐切，四子域压平至 `1.01–1.03 ns` |
| **[EXP-085](exp/EXP-085-cache-pipe-l0itlb-w6.md) (W6)** | **`icache`** (`real`) / **`dcache`** (`real`) | `icache` `−0.40 ns` (`0.96 ns`) / `dcache` `1.20 ns` | `icache` **`−0.19 ns` (`0.77 ns` / 1.30 GHz, TNS −55%)**；`dcache` **`1.13 ns`** | `icache` 8 项 PLRU L0 ITLB（Fmax +25%）+ `dcache` S2→S3 miss-only MSHR 流水 |

## EXP-084 核心时序收敛 Wave 5（`dcache` / `l2_bank` / `rob` / `ren` 0-cycle 优化）与全核 17/17 模块 1.5 GHz 审计

权威工艺口径：**12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，商用 DC `dc-ultra-fast`，`0.667 ns (1.5 GHz) / unc 0.03 ns / io 0.05 ns`）**，详见 [EXP-084](exp/EXP-084-core-timing-w5-12nm-PDK.md)。

| 模块 (`mode`) | 1.5 GHz 审计基线 (WNS / CPL / 级数 / TNS) | **EXP-084 Wave 5 终值 (WNS / CPL / 级数 / TNS / 面积)** | 关键变化说明 |
| --- | ---: | ---: | --- |
| **`ren`** (`none`) | `−0.25 ns` / `0.86 ns` / 43 / `−3,439` | **`−0.15 ns`** / **`0.76 ns`** / **38** / **`−1,698` (−51%)** / `52.6k µm²` | `elim_q` 预寄存，3 级指针跳跃移出 S2 主链；新顶路径 `u_fp/u_fl/head_q → u_rat/spec_q` |
| **`rob`** (`real`) | `−0.19 ns` / `0.79 ns` / 36 / `−456.9` | **`−0.13 ns`** / **`0.74 ns`** / **31** / **`−110.0` (−76%)** / **`56.5k µm²`** | `rd_onehot_q` 预寄存 + `commit_valid` 后去 `+m_fire` 加法器；新顶路径 `rd_onehot_q → trap_val_q` |
| **`l2_bank`** (`real`, 17 宏 + MCP) | `−0.16 ns` / `0.76 ns` / 37 / `−1,405` | **`−0.14 ns`** / **`0.75 ns`** / 38 / **`−944` (−33%)** / `423.5k µm²` | 随路 `ref_wcnt/need_vqd` + `dp_rout_cnt_q` + 4 条零移位环形队列；新顶路径 `rd_head_q → rd_q_q` |
| **`dcache`** (`real`, 40 宏) | `−0.66 ns` / `1.27 ns` / 47 / `−27,091` | **`−0.59 ns`** / **`1.20 ns`** / **43** / **`−25,283`** / **`273.2k µm²` (−1.8%)** | WB 平行查找 + 注册 `valid_q/lt_head_q/tail_q` 消除 `count/head+j`；新顶路径 `u_s1/slot_addr_q → u_mshr/mdata_q` |

全核 17/17 模块 1.5 GHz 审计另补齐 `lsu`（`−0.34 ns / 0.95 ns / 40 级 / 267.0k µm²`）与 `front_top`（`−0.84 ns / 1.44 ns / 49 级 / 925.5k µm²`，纯 BPU 瓶颈 `prev_base_q → u_spec/spec_q[ring]`）；其余 7 模块（`idu`/`prf`/`ftq_ibuf`/`dispatch`/`tlb_mmu`/`ptw_walk`/`l3_slice(MCP)`）WNS 均在 `0.00 ~ −0.09 ns`。

## EXP-083 核心时序收敛 Wave 4（`l3_slice` 冲 1.46–1.53 GHz + `EXU` `clmul` 迁入 3 拍 MUL / RR 拍选数预译码 + `ttg_popcount` 扁平 CSA）

权威工艺口径：**12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，商用 DC `dc-ultra-fast`，`0.50 ns / unc 0.03 ns / io 0.05 ns`）**，详见 [EXP-083](exp/EXP-083-core-timing-w4-12nm-PDK.md)。

| 模块 (`mode`) | EXP-081/082 DC 基线 | **EXP-083 真实 DC 终值** | 级数 | 关键变化说明 |
| --- | ---: | ---: | ---: | --- |
| **`l3_slice`** (**`real`**, 33 宏 + 2-cycle MCP) | 控制 `0.99 ns` / `−0.69 ns`（~860 MHz） | 宏 MCP `1.31/2 = 0.655 ns` / **`WNS −0.37 ns`（~1.46–1.53 GHz）** / `3,408.9k µm²` | **`32 → 5`** | **Fmax +70%**！`dreq_q` + `dp_rout_cnt_q` + `ref_wcnt` + `wr_q` 环形缓冲彻底消除全部单周期控制瓶颈，前十全回归物理 SRAM 宏输出 |
| **`exu`** (`none`) | `0.78 ns` / `−0.36 ns` / `76.86k µm²` | **`WNS −0.34 ns`（~1.30+ GHz）** / **`61.03k µm²`（−20.6%）** | `18 → 17` | 面积直降 **−15.8k µm²（−20.6%）**，6 路 `g_alu` 全退顶路径（`clmul` 迁入 2 路 3 拍 `mul_core` + RR 拍选数/预译码 + `ttg_popcount` 扁平 3:2 CSA 树） |

## EXP-082 核心时序收敛 Wave 3（`l3_slice` Data 请求寄存 + `ISU` 并行 `select`/`cancel` 与 9b 快速唤醒 + `LSU` 五墙齐切）

权威工艺口径：**12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，商用 DC `dc-ultra-fast`，`0.50 ns / unc 0.03 ns / io 0.05 ns`）**，详见 [EXP-082](exp/EXP-082-core-timing-w3-12nm-PDK.md)。

| 模块 (`mode`) | EXP-081 DC 基线 (Crit / WNS / 面积) | **EXP-082 真实 DC 终值 (Crit / WNS / TNS / 面积)** | 关键变化说明 |
| --- | ---: | ---: | --- |
| **`l3_slice`** (**`real`**, 33 宏) | 宏 2-cycle MCP `1.53 GHz`；控制 `0.99 ns` (`−0.69 ns`) | 宏 MCP `1.31/2 = 0.655 ns` (**1.53 GHz**) / 面积 **`3,405.7k µm²`** | `dreq_q` 彻底消除 `s3_q → 32-macro Data SRAM` 瓶颈；新露出 S0 credit 控制链 `s2_q.mshr_slot → avail_rout → u_tag_ram/ADR`（未加 MCP 编译 `1.11 ns`，待下轮切链+带 MCP 重跑） |
| **`isu`** (`none`) | `0.88 ns` / `−0.43 ns` / `175.43k µm²` | **`0.73 ns`** (r2r `0.82 ns`) / **`−0.40 ns`** / `−9,855` / **`177.02k µm²`** | **WNS `+0.03 ns`（~1.19–1.22 GHz）**；并行 `select`/`cancel` + 9b `u_read_fw` 使 INT ALU IQ 链彻底退出前十，新顶路径移至 64 项 MEM IQ（`0.73 ns`）与 BR IQ（`0.82–0.83 ns`） |
| **`lsu`** (`none`) | `0.91 ns` / `−0.54 ns` / `−16,322` / `271.0k µm²` | **`0.95 ns`** / **`−0.53 ns`** / **`−15,667` (−4.0%)** / **`268.88k µm²`** | **WNS `+0.01 ns`、TNS `−4.0%`、面积 `−2.1k µm²`**；切掉的 `lp_ptr`/`lp_unc`/`lp_mdp`/`lp_cam` 4 道墙全部退出前十，露出 `u_ldq→u_rp`/`lp_ldq_ent`/`u_ptr→u_drain`/`pl2b→u_ldq` 4 道 `0.95–0.96 ns` 新墙 |

## EXP-081 核心时序收敛 Wave 2（12nm 商用工艺 真实 DC：`EXU` / `ISU` / `LSU` 与 `l2_bank` / `l3_slice` 实宏摸底）

权威工艺口径：**12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，商用 DC `dc-ultra-fast`，`0.50 ns / unc 0.03 ns / io 0.05 ns`）**，详见 [EXP-081](exp/EXP-081-core-timing-w2-12nm-PDK.md)。

| 模块 (`mode`) | EXP-080 DC 基线 (Crit / WNS / 面积) | **EXP-081 真实 DC (Crit / WNS / 面积)** | 级数 | 估算 Fmax / 关键变化说明 |
| --- | ---: | ---: | ---: | --- |
| **`exu`** (`none`) | `0.91 ns` / `−0.49 ns` / — | **`0.78 ns` / `−0.36 ns` / `76.86k µm²`** | `48 → 18` | **~1.28–1.30 GHz (+16.7%)**；reg2reg `−0.35 ns`，`fp_fma_core` 6 拍 + `fp_fcvt_core` 2 拍流水双退顶路径 |
| **`isu`** (`none`) | `1.01 ns` / `−0.57 ns` / — | **`0.88 ns` / `−0.43 ns` / `175.43k µm²`** | — | **~1.14–1.15 GHz (+16.1%)**；4 路 9b `match_cancel` CAM 换 4b 槽位掩码 + `grant_free_q` / `flush_br_q` 消 64b `u_br_cnt` |
| **`lsu`** (`none`) | `1.08 ns` / `−0.65 ns` / `290.9k µm²` | **`0.91 ns` / `−0.54 ns` / `271.0k µm²`** | `38 → 35` | **~1.02–1.10 GHz (+10.2%)**；TNS **`−20,382 → −16,322` (−19.9%)**，面积 **−6.8%**；切 `g_l2w.u_wk` / 132×`extract_data` / MMIO 环 / 全清 `rotl64`/`rotr64`/`<< count`/64b `popcount` |
| **`l2_bank`** (**`real`**, 17 宏) | — | **`0.75 ns` / `−0.31 ns` / L+FF `43.0k` + 宏 `381.3k`** | `8` | **~1.33+ GHz**（未加 2-cycle MCP 即达 1.33+ GHz） |
| **`l3_slice`** (**`real`**, 33 宏) | — | 宏 2-cycle MCP `1.31/2 = 0.655 ns`；单周期控制 `0.99 ns` (`−0.69 ns`) | `32` | 33 颗 SRAM 宏 2-cycle MCP 达 **1.53 GHz**；暴露单周期控制瓶颈 `s3_q[addr][10] → Data SRAM ADR`（~860 MHz，留待下轮加 1 拍请求寄存） |

## EXP-080 后端 Wave 1a + 存储子系统 Wave 1c 时序收敛与 12nm 商用工艺 真实 SRAM 宏库

全项目默认工艺为 **12nm 商用工艺 9T（worst-case 低压低温角，`RVT + LVT`，`0.50 ns / unc 0.03 ns / io 0.05 ns`）**，本轮首次接入 商业 SRAM 编译器生成的 **17 颗 12nm LVT 真实 1RW SRAM/RF 宏**（本地 SRAM 库目录，全部 `PT_LINK_STATUS=1`，详见 [EXP-080](exp/EXP-080-be-mem-timing-w1-12nm-PDK-sram.md)）。

### 12nm 商用工艺 Tier 1 / Tier 2a 同工艺新旧对照

| 模块 (`mode`) | `main` 基线 WNS / 面积 | EXP-080 WNS / 面积 | 宏数 / Macro 面积 | 关键变化说明 |
| --- | ---: | ---: | ---: | --- |
| **`back_top`** (`bb`, T1) | `−1.85 ns` / `1,138,019 µm²` | **`−1.79 ns` (+0.06)** / **`1,132,736 µm²`** | bb | 整后端 WNS `+0.06 ns`，面积再降 `−5,283 µm²` |
| **`prf`** (`none`, T1) | `−0.24 ns` / `261,267 µm²` | **`−0.17 ns` (+0.07)** / **`260,993 µm²`** | — | `prf_awake` 切链，WNS `+0.07 ns` |
| **`isu`** (`none`, T1) | `−0.96 ns` / `188,887 µm²` | **`−0.94 ns` (+0.02)** / **`184,604 µm²`** | — | 裁剪 `PORT_NO_F2I` 20 项死 `FP_RAW` 槽 + 切链，面积 `−2.28%` |
| **`ftq_ibuf`** (`none`, T1) | `−0.93 ns` / `89,486 µm²` | **`−0.60 ns` (+0.33)** / **`87,422 µm²`** | — | 读旁路与队首推进解耦，WNS `+0.33 ns` |
| **`lsu`** (`none`, T1) | `−1.36 ns` / `401,720 µm²` | **`−1.27 ns` (+0.09)** / **`400,308 µm²`** | — | TNS `−8.2%` |
| **`lsu`** (`none`, **DC Tier 2a**) | `−0.76 ns` (`1.19 ns`) / `287.3k` | **`−0.65 ns` (`1.08 ns`)** / `290.9k` | — | **真实 DC Fmax `+10%`（~925 MHz），TNS `−14.9%`**；新顶路径 `L2b → lp_ldq`（38 级） |
| **`dcache_swb`** (`none`, T1) | `−1.14 ns` / `56,777 µm²` | **`−0.46 ns` (+0.68)** / **`25,382 µm²`** | — | **0 周期改动：Fmax `+73%`，面积 `−55.3%`** |
| **`l3_stream_pf`** (`none`, T1) | `−2.52 ns` / `20,836 µm²` | **`−1.18 ns` (+1.34)** / **`9,372 µm²`** | — | **Fmax `+81%`，面积 `−55.0%`** |
| **`dcache`** (**`real`**, T1) | `−2.11 ns` / `204,456 µm²` (L+FF) | **`−1.53 ns` (+0.58)** / **`174,448 µm²`** | 40 宏 / `133,595 µm²` | **0 周期改动：Fmax `+29%`，Logic+FF `−14.7%`，TNS `−22.9%`** |
| **`l2_bank`** (**`real`**, T1) | — | **`−1.75 ns`** / **`56,821 µm²`** (L+FF) | 17 宏 / `381,313 µm²` | 99s 完成；2-cycle MCP STA 确认 Data SRAM `Q` 非瓶颈，现卡 `ADR` 扇出 |
| **`l3_slice`** (**`real`**, T1) | — | **`−1.62 ns`** / **`71,807 µm²`** (L+FF) | 33 宏 / `3,348,845 µm²` | 总面积 `3.421 mm²/slice`；2-cycle MCP STA 确认 Tag/Data `Q` 非瓶颈 |

## EXP-079 PRF 读写端口 Phase 1 收敛（12nm 商用工艺 9T Tier 1）

自 `EXP-077` 起全项目默认工艺为 **12nm 商用工艺 9T**（worst-case 低压低温角，`RVT + LVT`，`0.50 ns / unc 0.03 ns / io 0.05 ns`，全部 `PT_LINK_STATUS=1`，详情见 [EXP-079](exp/EXP-079-prf-port-opt-p1.md) 与 [09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) §27）。

### 12nm 商用工艺 Tier 1（Yosys 12nm LVT + PrimeTime CCS STA）同工艺新旧对照

报告归档于计算集群 `$CLUSTER_DATA_DIR/fast_ppa_eval/`（`3b54312` 基线 vs `rtl/prf-p1` 候选）。

| 模块 (`mode`) | 版本 | 逻辑级数 | Critical Path (`ns`) | WNS (`ns`) | TNS (`ns`) | Leaf Cells | FFs | 总面积 (`µm²`) | 关键变化说明 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| **`prf`** (`none`) | 基线 (`3b54312`) | 30 | 0.67 | `−0.25` | `−4,776.04` | 1,227,216 | 24,196 | 291,646.71 | 12nm 商用工艺 9T 基线 |
| **`prf`** (`none`) | **EXP-079 (`rtl/prf-p1`)** | **20 (−10)** | **0.66** | **`−0.24` (+0.01)** | **`−4,310.91` (−9.7%)** | **1,095,310 (−10.7%)** | **24,068 (−128)** | **261,266.55 (−30,380 / −10.42%)** | INT 读口 `27R→24R` + 写/旁路 `13W→11W` + FP `12R→11R`，面积直降 **10.42%** 且 WNS/TNS 双改善 |
| **`isu`** (`none`) | 基线 (`3b54312`) | 38 | 1.38 | `−0.94` | `−16,411.92` | 731,034 | 31,377 | 184,043.98 | 12nm 商用工艺 9T 基线 |
| **`isu`** (`none`) | **EXP-079 (`rtl/prf-p1`)** | **32 (−6)** | 1.38 | `−0.96` (−0.02) | `−16,887.54` | 752,080 | 32,065 (+688) | 188,887.02 (+4,843 / +2.63%) | `STD` 口 `3→2` 后将 `IQ_STD` 由 `16→24` 扩容（+688 FF）吸收突发 store，面积 +2.63%、WNS 微降 `0.02 ns` |
| **`exu`** (`none`) | 基线 (`3b54312`) | 71 | 2.12 | `−1.70` | `−4,558.98` | 341,003 | 7,652 | 82,959.76 | 12nm 商用工艺 9T 基线 |
| **`exu`** (`none`) | **EXP-079 (`rtl/prf-p1`)** | 72 | **1.99** | **`−1.57` (+0.13)** | **`−4,434.97` (−2.7%)** | **335,167** | **7,421 (−231)** | **81,721.51 (−1,238 / −1.49%)** | 删 `STD2` 槽/写口、`STD1` `HAS_AMO=0` 纯直通与 FP0/1 INT 写通道，WNS 改善 `+0.13 ns` |
| **`back_top`** (`bb`) | 基线 (`3b54312`) | 90 | 2.27 | `−1.83` | `−216,105.31` | 4,762,952 | 181,715 | 1,170,077.84 | 整后端黑盒基线（Pins `17,561,702`） |
| **`back_top`** (`bb`) | **EXP-079 (`rtl/prf-p1`)** | **39** | 2.30 | `−1.85` (−0.02) | **`−213,439.52` (−2,665.8)** | **4,626,238 (−2.87%)** | 181,951 | **1,138,019.41 (−32,058 / −2.74%)** | **整后端净省 `32,058.43 µm²`（−2.74%）**，Pin 数 `17.56M → 17.03M`（`−531,676`），总体 setup TNS 净改善（`2,665.8` ns） |

> **时序波动说明（WORKFLOW §8.1）**：`isu` WNS `−0.94 → −0.96 ns`（`−0.02 ns`）来自 `IQ_STD` `16→24` 扩容与 `port_uop_allowed` 发射端口门槛门控；`back_top (bb)` WNS `−1.83 → −1.85 ns`（`−0.02 ns`）属 Tier 1 Yosys+PT 黑盒缓冲波动。因 `prf` WNS 改善 `+0.01 ns` / 逻辑级数 `−10`、`exu` WNS 改善 `+0.13 ns`、`back_top` TNS 净减 `2,665.8 ns` 且面积净降 `−2.74%`，接受该波动合入，后续由每晚 DC 签核与 Phase 2 继续跟踪收敛。

## EXP-077 LSU Store Sets（512 项 + 4-bit 置信度）+ Post-DTLB 32 位 PA 检查（12nm 商用工艺 9T 新默认工艺）

自本轮起默认工艺由 28nm 历史工艺 切换为 **12nm 商用工艺 9T**（worst-case 低压低温角，标准 `RVT + LVT`，`0.50 ns` 时钟、`0.03 ns` 不确定度、`0.05 ns` I/O 延迟，全部 `PT_LINK_STATUS=1`，详情见 [EXP-077](exp/EXP-077-lsu-store-sets-pa-check.md)）。

### 12nm 商用工艺 Tier 1（Yosys 12nm LVT + PrimeTime CCS STA）同工艺新旧对照

报告归档于计算集群 `$CLUSTER_DATA_DIR/fast_ppa_eval/`（`0504e5d` 基线 vs `rtl/store-set` 候选）。

| 模块 | 版本 | 逻辑级数 | Critical Path (`ns`) | WNS (`ns`) | TNS (`ns`) | FFs | 总面积 (`µm²`) | 关键变化说明 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| **`lsu`** | `main` 基线 (`0504e5d`) | 60 | 1.81 | −1.38 | −29,888 | 34,773 | 339,132 | 12nm 商用工艺 9T 同工艺基线 |
| **`lsu`** | **`rtl/store-set` (EXP-077)** | **59 (−1)** | **1.80** | **−1.36 (+0.02)** | −42,822 | 45,978 | **403,523 (+64.4k / +19.0%)** | **WNS 无退化反优 `+0.02 ns`**；旧 12b 组合违例检查改为 1 拍寄存 Post-DTLB 32b PA（`sta_chk_q`）缩短顶路径，净增 `+0.064 mm²` 换 SPEC06 386 点 `+3.22%` |
| **`lp_mdp`** | `rtl/store-set`（独立） | 34 | 1.09 | −0.65 | −5,133 | 8,389 | 41,133 | 512 项 `ssit_ld` + `ssit_st` + 4-bit 置信度，完全退出 `lsu` 顶路径 |
| **`dispatch`** | `main` 基线 (`0504e5d`) | 33 | 1.16 | −0.73 | −6,056 | 2,272 | 25,718 | 12nm 商用工艺 同工艺基线 |
| **`dispatch`** | **`rtl/store-set` (EXP-077)** | 35 | **1.14** | **−0.72 (+0.01)** | −6,173 | 2,296 | **26,165 (+448 / +1.7%)** | 仅增 store 侧 9-bit `dis2lsu_stq_mdp` 透传（+24 FF），零时序退化 |

> **说明**：12nm 商用工艺 9T（worst-case 低压低温角 + 高密度库，未开 ULVT）在 Tier 1 下单级门延迟约 `~30 ps/级`（比旧 28nm 历史工艺 12T worst-case 角 的 `~20 ps/级` 更紧），而总面积缩小 **3.1×**（`lsu` 28nm `1,250.8k` → 12nm `403.5k µm²`）；同口径 12nm 商用工艺 DC（`dc-ultra-fast`, `RVT+LVT`）对照完成后将补入本节。

## EXP-076 三级全真 6T 1RW Cache 层次 + L1D 8-bank 字交错 1RW + 8 项 SWB

采用与 EXP-074/075 相同的 28nm 历史工艺 真实 1RW SRAM 宏、0.50 ns 时钟、0.03 ns 时钟不确定度、0.05 ns I/O 延迟口径（全片彻底消除 `ttg_sram_1r1w`，全部 `PT_LINK_STATUS=1`，详情见 [EXP-076](exp/EXP-076-l2-l3-hier-and-l1d-1rw.md) 与 [09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) §25）。

### Tier 1（Yosys LVT + 真实 1RW SRAM + PrimeTime STA）结果

| 模块 | 真 1RW 宏数 | Macro 面积 (`µm²`) | Logic+FF (`µm²`) | 总面积 (`mm²`) | FFs | WNS (`ns`) | TNS (`ns`) | 关键变化与退化原因说明 |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| **`dcache`**（EXP-075 基线 → EXP-076） | 576 → **40** | 2,952.7k → **343.5k** | 1,441.4k → **629.1k** | 4.394 → **0.973 (−77.9%)** | 51,815 | −1.19 → **−1.49** | −121,750 → **−47,525 (−61.0%)** | 宏数降 93%、面积降 77.9%、TNS 降 61.0%；WNS 退化 `0.30 ns` 来自新增 8 项 SWB 全相联转发 CAM 与 8-bank 字交错读选择链，后续 DC 轮次重平衡 |
| **`l2_bank`**（256 KiB 单 bank，4× 构成 1 MiB L2） | **67** | 1,017.3k | 1,709.9k | **2.727** | 21,280 | **−2.97** | −43,404 | 取代伪 1R1W `axi_llc`（`19.270 mm²`），零 padding `512×72` 真 1RW 宏 |
| **`l3_slice`**（4 MiB 单片，4× 构成 16 MiB L3） | **1,056** | 16,033.3k | 1,549.3k | **17.583** | 33,972 | **−2.97** | −252,020 | 真 1RW 4096×16 阵列占面积 91.2%，串行 Tag→Data 单路数据读 |
| **`l3_stream_pf`**（优化后） | 0 | 0 | 63.5k | **0.064** | 2,020 | **−2.03** | −3,417 | 静态并行 CAM + 循环优先编码重构，面积较初版 `282.8k` 降 **77.5%** |

## EXP-075 前端 `fe_mega` 与存储子系统 `mem_top` v2 时序优化（历史归档，`mem_top` 已于 `e694fda` 退役）

采用与 EXP-074 相同的 28nm 历史工艺 真实 SRAM 宏、0.50 ns 时钟、0.03 ns 时钟不确定度、0.05 ns I/O 延迟口径（详情见 [EXP-075](exp/EXP-075-fe-mem-timing.md)）。

### Tier 1（Yosys LVT + 真实 SRAM + PrimeTime STA）对照

| 模块 | EXP-074 基线 (`3981436`) | EXP-075 候选 | 逻辑级数变化 | TNS 变化 | 逻辑+FF 面积变化 |
|---|---:|---:|---:|---:|---:|
| `front_top` | −1.48 ns | **−1.38 ns (+0.10)** | 44 → **40** | −102,333 → **−82,100 (−19.8%)** | 988.2k → **950.3k (−3.8%)** |
| `front_top` (`fo8`) | −1.59 ns | **−1.36 ns (+0.23)** | 103 → **89** | −111,862 → **−90,805 (−18.8%)** | 1,258.5k → **1,218.7k (−3.2%)** |
| `dcache` | −1.46 ns | **−1.19 ns (+0.27)** | 55 → **48** | −145,084 → **−121,750 (−16.1%)** | 1,440.9k → 1,441.4k (+0.04%) |
| `axi_subsys` | −2.76 ns | **−2.54 ns (+0.22)** | 170 → **155** | −374,581 → **−125,479 (−66.5%)** | 1,176.9k → **1,138.6k (−3.3%)** |

- `dcache` 新顶路径已下沉至物理 SRAM bank 地址/使能多路器（`acc_line → u_data_sram`，48 级）。
- `axi_subsys` 经 `axi_llc_tables` 读提前寄存（`lk_*_q`）+ 写流水（`tw_q`）与 `wport`/`mshr`/`victim` 解耦后，全部 SRAM 读写违例大幅消失，TNS 降幅达 **−66.5%**；剩余 1 条 `155` 级串行链起点在 `u_mshr.g_ent[4].valid_q`。

### DC 2 GHz 真实 SRAM 实测（`dc-ultra-fast`, 32 核, `0.50 ns / 0.03 ns / 0.05 ns`）

对照组为 EXP-074 全量 `compile_ultra` 基线（`$CLUSTER_DATA_DIR/nightly_fe2ah/out/t3_<模块>/`）；EXP-075 报告目录为 `$CLUSTER_DATA_DIR/fe_opt_1130/dc_fe_mega_2g/` 与 `$CLUSTER_DATA_DIR/mem_opt_1130/dc_mem_v2_2g/`。

| 模块 | 基线 WNS / CPL / TNS / 面积 | EXP-075 WNS / CPL / 级数 / TNS / 面积 | 新顶路径（reg→reg） |
|---|---|---|---|
| **`front_top`** | `−0.70 ns` / `1.15 ns` / `−55,487` / `2.435 mm²` | **`−0.68 ns` (+0.02)** / **`1.08 ns`** / `75` 级 / **`−54,930`** / **`2.391 mm²` (−1.81%)** | `inst_fifo/head_q → u_pd/pd_ras_val_q`（BPU 写口与 ICache 均已退出前十） |
| **`mem_top`** | `−1.16 ns` / `1.61 ns` / `−230,530` / `22.783 mm²` | **`−0.68 ns` (+0.48)** / **`1.13 ns`** / **`35` 级** / **`−147,980` (−35.8%)** / `23.007 mm²` | `dcache/u_pf/u_hist → srch_r_uniq_q` & `u_llc/u_lookup → u_bingo/u_agt`（LLC SRAM 与 DCache MSHR/S2 均已退出前十） |
| **`back_top`**（待下轮） | `−0.70 ns` / `1.15 ns` / `59` 级 / `−76,262` / `2.668 mm²` | 本轮未改（下轮目标） | `u_lsu/u_stq[47].wbp → u_rob/trap_val_q[62]`（9/10）与 `u_lsu/pl2b_q → l1_hit_pred_q`（1/10） |

本轮后前/后/存三大子系统在 2 GHz 真实 SRAM DC 下全面齐平于 **`−0.68 ~ −0.70 ns`（`~833–847 MHz`）**，`mem_top` 由全核最大短板（`~602 MHz`）跃升 **+40.7%**。

## EXP-074 单套前瞻 BPU 与 64 KiB ICache

采用 28nm 历史工艺 真实 SRAM、0.50 ns 时钟、0.03 ns 时钟不确定度、0.05 ns I/O 延迟。Tier 1 使用 Yosys 映射和 PrimeTime STA，DC 使用 compile_ultra。两套结果分别比较。负 slack 表示当前约束下有 setup 违例。

### DC 最大延迟路径

下表来自分支快照 `aea8efa`。报告目录为集群 `$CLUSTER_DATA_DIR/nightly_fe2ah/out/t3_<模块>/`，可在 `timing_max.rpt` 查看每级延迟。

| 模块 | 最差 slack (ns) | 起点 → 终点 |
|---|---:|---|
| front_top | −0.70 | BPU 恢复记录 SRAM → 推测折叠历史寄存器 |
| bpu | −0.67 | 恢复记录 SRAM → spec_q.ex_fh |
| icache | −0.65 | ctl.req_valid → FDIP 队列行地址 |
| back_top | −0.70 | LSU 的 STQ[47].wbp → ROB trap_val_q[62] |
| mem_top | −1.16 | LLC valid SRAM → Bingo 队列计数 |
| rob | −0.21 | hb_oh_q[7] → 指令 SRAM 读数据寄存器 |
| isu | −0.35 | FP 唤醒计数 → IQ 源操作数等待位 |

BPU 修复历史的路径在 SRAM 读出后依次判断块范围、选择 checkpoint、计算折叠历史。后续实验可将恢复候选和合法性并算，再于末级选择。ICache 的请求经过 ITLB、跨行地址计算和两次串行 FDIP 查重，可先前算 Block B 地址，再验证并行查重在满队列驱逐、同拍 clear 与双入队时的行为。

### 候选与主线的 Tier 1 对照

集群目录 `$CLUSTER_DATA_DIR/nightly_fe2ah/merge074/` 下，`ppa/` 为 RTL `bd59ecd`，`main_comparison/` 为原主线 `0608c96`。两个版本用了同一套映射脚本、SRAM 宏、库和约束。逻辑级数及 slack 取各自最差路径。

| 模块 | 主线 slack (ns) | 候选 slack (ns) | 主线 → 候选逻辑级数 |
|---|---:|---:|---:|
| bpu | −2.12 | −1.71 | 61 → 56 |
| icache | −1.88 | −1.32 | 63 → 75 |
| ftq_ibuf | −0.49 | −0.60 | 36 → 46 |
| exu_ctrl | −0.04 | −0.04 | 13 → 13 |
| pmu_ev_core | −0.11 | −0.12 | 18 → 19 |

ICache 的最差路径从控制器到数据 SRAM 地址，转移至 FDIP 队列头指针参与的队列更新逻辑。两级取指及跨行预取入队使该控制链的逻辑级数增加 12 级，最差 slack 仍改善 0.56 ns。BPU 的主线起点在 BRQ 记录 SRAM，候选路径经过主 FTB 写旁路读键，终点仍在 FTB SRAM。

PMU 的最差路径从 dispatch 槽有效位到后端停顿计数 `SLOT_BE` 的输出位。按 dispatch 所见的 flush 和分支解析广播限定被杀槽以后，该路径多一级、slack 减少 0.01 ns。本轮保留准确计数；后续若需收短此链，可并行计算各槽的停顿前缀，再汇总槽数。

FTQ 改为单块 PC 记录，删除双块的第二基址、长度和选择逻辑，综合面积由 355,433 降至 270,809（−23.8%）。主线最差路径为 PRF 查询索引输入到 next-PC 输出；候选最差路径在寄存器之间，经过 `bpu_ptr_unused[4]`，映射端点为 `_649112_` → `_649461_`。该模块 WNS 退化 0.11 ns，原先的输入到输出路径也不再代表最差路径。采用单块结构以减少前端存储与选择逻辑；后续优先检查写索引回退计算和分发扇出。报告能确认端点及经过的指针位，尚未将每一级差值归因至具体 RTL 表达式。
