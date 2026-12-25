# 待办事项

全项目唯一的待办清单。每条写清为什么、做到什么算完；做完删掉，在 [LOG.md](LOG.md) 里留一行。（2026-11-23 阶段性清理：删除 EXP-029..061 已完成/已取代的条目，收敛为当前有效待办。）风险（验证缺口、变异存活）记在 [rtl/docs/08-risk-register.md](../rtl/docs/08-risk-register.md)，不在这里重复。

## 待做：12nm 商用工艺 DC 时序收敛（整核 1.3–1.5+ GHz 提频）

权威口径：自 2026-12-01（EXP-077）起默认切换为 **商用综合工具（`compile_ultra`）+ 12nm 商用工艺（9T，`RVT+LVT`，`ULVT=0`，真实 1RW SRAM 宏库）**；日常快速迭代统一使用四层 PPA 入口 `rtl/scripts/fast_ppa.sh`（Tier 0 秒级 SRAM 估算 + Tier 1 `Yosys 12nm LVT + PrimeTime CCS STA` + Tier 2a/2b DC 快速与 `.ddc` 增量拼装，详见 [rtl/docs/09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) §15–23 与 [exp/EXP-071-fast-ppa-eval.md](exp/EXP-071-fast-ppa-eval.md)）。
- **已完成阶段**：EXP-062..075（28nm 历史工艺多轮收敛 + 全核 1RW SRAM 化 + `ISS→RR` 拆拍）+ EXP-076..079（三级全真 1RW Cache + 512 项 Store Sets + PRF Phase 1 收敛）+ **EXP-080..094（12nm 商用工艺 9T + 真实 1RW SRAM 宏 + Wave 1–12 连续收敛 + LSU 拆表 + 分 Bank INT PRF + 100% 纯 1RW 大 SRAM + RTL 数组规范化）** + **`RTM-001..003` & `FT-001`（`rob`/`tlb_mmu`/`l2_bank`/`ren` 纯 0-cycle）** + **`EXP-095..101`（Wave 1 + Wave 2 + 均衡 4 级 BPU `S0→S3`，`l3_subsys` 1.0 GHz 0-viol 闭合、`core_tile` 原 6 大硬墙 100% 退出 Top-100）** + **`EXP-102..105`（`AFTB-4K` + `Timely-Berti` + `Smart-uFTB` + `Micro-WCB Opt-4B`，全片收敛至 `400` 颗纯 1RW 宏、`core_tile 260` 宏 / `~3.87 mm²`）** + **`EXP-106` / `EXP-109` / `Zicond`（Wave 3 + Wave 3E `2048` 项 L2 STLB + `32` 项 PWC + DTLB 4 槽队列 + `ftq_tp8` + `Zicond`，`core_tile` WNS `−0.48 ns` / `~900 MHz`）** + **`EXP-116`（Wave 4 + Wave 4E `Rec-F` `4B×4R` INT PRF + `s19`/`s10`/`core_tb` 修复）** + **`exp/tm-speedup` + `verilator-speedup`（`0ea5233`）+ RTL Bundle A（`d076033`）** + **`EXP-117`（Wave 5 `W5-A/B/C/D` 四轨消墙 + `F4/F6/F10/F14/F15/F16` 瘦身 + 4 项严格 Linux 修复，SPEC06 INT `2.5206` / `16.200 /GHz`，GCC15+Zicond `2.4663` / `17.999 /GHz`）**。
- **下一阶段待攻克瓶颈（1.0 GHz 零盲区 16 墙审计与 Wave 3/4 路线图）**：

| 方向 / 模块 | 当前状态与关键路径线索 | 优化方向 / 做完标准 |
|---|---|---|
| **Core `1.0 GHz` 提频攻坚（`ULVT=0` 零违例闭合 → Wave 5 选配 `ULVT=1` 冲 `1.25 GHz`）** | 基于 `87ac156` 16C `core_tile.ddc`（`WNS −0.8073 ns` / `CPL 1.4137 ns` / `~693 MHz`）已完成**全核零盲区 16 墙审计（`W1–W16`）**：① 全片 1RW SRAM 宏 `t_CK2Q = 0.335–0.407 ns`（64 颗 L2 Data 2c MCP `+0.537 ns` MET），**零 SRAM 物理底板**；② `l3_subsys` 已在 `1.000 ns` 100% 闭合（`WNS 0.00 ns` / `CPL 0.94 ns`）；③ 纯切 `ULVT=1`（实测 `ULVT/LVT = 0.752`）仅能推至 `~870 MHz`，必须先靠 RTL 拆平 `W1–W16`（合计预计 SPEC06 IPC 代价仅 `~0.10–0.15%`）；④ `EXP-104/105` 已提前减压 `bpu`（`−0.3156 ns`, `0/0` DRC）、`dcache`（`−0.7384 ns`, `38` 宏）与 `lsu`（`−0.7903 ns`, `0/0/0` DRC）并刷新归档主干模块 DC 基线 | **分三波并行推进（每波 4 条无文件重叠并行轨道）**：<br/>• **Wave 3（打掉全部 `−0.81..−0.79 ns` 访存/前端/LSU 顶棚墙，`~693 → ~800–830 MHz`）**：**W3-A `icache`**（`W1/W11/W12`：`invalidate` 与 `dc_req_valid` 解耦、`k1_mrr` 纯 FF 去 `hit` 泄露、`icache_fdip` 1 拍 `pk_hit_q`）；**W3-B `l2_cache`**（`W4/W16b`：`l2_bank→bop/bingo` 寄存 `ev_trig_q` + `l2_bop` 两级化 + 解耦 `l2_bid` Step 2.4 与 Step 6.1/6.2）；**W3-C `dcache+mem_route+ptw`**（`W5/W13/W16c/W3b`：预寄存 `st_swb_full`/`pick_oh`、`dcache_mshr` 去 `acc_e`/`rel_nf`、寄存 `dcache→ptw` 与 `fill→u_pf`、简化 `ptw` STLB 仲裁）；**W3-D `lsu+dtlb+exu`**（`W2/W3a/W9b/W10/W16a`：`dtlb→ptw` 寄存、DTLB 预存 `is_mmio`、`lp_l1` 并行化、寄存 `rawq vio_req_q` 与 `is_wb_q`、解耦 `mispred→rdy9`、单级 Radix-4 `div_core` + KS `mul_core`）。<br/>• **Wave 4（打掉后端控制与前送交付墙，闭合 `ULVT=0 ≥ 1.00 GHz`）**：**W4-A `prf+isu`**（`W6`）；**W4-B `dispatch+lp_mdp`**（`W14`）；**W4-C `rob+ren+ftq_ptr`**（`W8`）；**W4-D `front_head_fix+inst_fifo+ftq_pc+ibuf`**（`W7/W9a/W15`）。<br/>• **Wave 5（`1.20–1.30 GHz` 签核）**：Wave 3+4 合齐后单跑 1 次权威 16C `core_tile` DC（`ULVT=0` 确认 `≥1.00 GHz`），再叠加关键路径 `<5%` 选择性 `ULVT=1` 冲 `1.25 GHz` 并进入阶段 1 P&R 摸底 <br/>**（2026-12-21 实测更新，见 [EXP-106](exp/EXP-106-wave3-1ghz-timing.md)、[EXP-116](exp/EXP-116-wave4-4e-1ghz-prf-recf.md) 与 [EXP-117](exp/EXP-117-wave5-1ghz-timing.md)）** **Wave 3/3E + `EXP-109` + `Zicond` + Wave 4/4E + `exp/tm-speedup` + `verilator-speedup`（`0ea5233`）+ RTL Bundle A（`d076033`）+ Wave 5（`W5-A/B/C/D` + `F4/F6/F10/F14/F15/F16` 瘦身 + 4 项严格 Linux 修复）均已合入 `main` 并推送**：老 SPEC06 INT 386/386 **`2.5206`（`16.200 分/GHz`，`−0.00%`）**、新 GCC 15 + Zicond 446/446 **`2.4663`（`17.999 分/GHz`，`−0.02%`）**、`fm_gate 78/78`（0 差）、严格 Linux `26/26` 全等；Wave 5 四轨单模块 DC 全面提速瘦身（`ftq_ibuf +20 ps / −15.5%`、`bpu +10 ps`、`front_top +20 ps`、`prf +60 ps / CPL −160 ps`、`dispatch +40 ps`、`isu TNS −6.0% / −4.68%`、`ren r2r +20 ps / TNS −7.2%`、`lsu u_cam断链 / −4.01%`、`dcache_pf +30 ps`、`dcache TNS −9.2%`）。**16C `core_tile` Top DC（基于 `0fe16b1`）已完跑（`3.847 mm²`, `0/0/0` DRC, `WNS −0.49 ns`, 260 宏 `0/100` 退出 Top-100），Wave 6（`19c350d`）16C `core_tile` Top DC 已收于 `WNS −0.47 ns / CPL 1.08 ns (883 MHz) / 3.844 mm²`，同网表 PrimeTime 原位 `ULVT` ECO 实现 `1.000 ns (1.00 GHz)` 0 违例闭合（`+0.11%` 面积）与 `1.087 GHz`（`WNS −0.02 ns`）；2026-12-25 Wave 7 五轨（`W7-A/B2/C/D/E`, `rtl @ 759cfba`）与 Wave 7.5 三轨（`W7.5-A/B/C`, `dcache +10 ps/r2r −60 ps`、`exu +40 ps/alu −190~230 ps`、`idu +123 ps`/`ftq_ibuf r2r +70 ps`, 三轨净省 `−5,067 µm²`, `rtl @ d71e767`）严格 0-cycle 消墙已合入本地 `main`，Wave 7 16C `core_tile` Top DC（`ULVT=0`）正于集群收口（8.3h 已至 `WNS −0.45 ns / TNS −94.4k [−35.4%]`），出数后结合 [EXP-119](exp/EXP-119-1p5g-deep-pipe-eval.md) / [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 决定是否启动 Wave 8 深流水冲 `1.3–1.5 GHz`**。 |

## 待做：验证与对齐

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **RVA22 / RVA23 中轻标量扩展包（Tier 2 剩余）** | 2026-12-25 批次 2 已三仓合齐 ISA Tier-1（`Ssstrict`/`FS==0`/RVC `mtval`/`cause=4/6` 非对齐/`V-12` AMO）及 RVA22/23 轻量 9 扩展（`menvcfg`/`senvcfg`、`Sstc`/`stimecmp`、`Zicntr`、`Zcb`、`Zimop`/`Zcmop`、`Zawrs`、`Svinval`，OpenSBI 识别 `Priv v1.12` + `time,sstc`），且已闭环 `` `ifdef RVFI `` 8 宽退休口、`act_gate` 三方合规门禁（164/164）、`priv_adversarial` 500 种子 Fuzzer、`SOC_COV=all`（93.92% 行 / 90.27% 分支 / 74.91% 翻转）、`V-1` `458.sjeng` 0-cycle 对齐、`A-5` 外设旁路读锁存修复与 `SPEC06-FP` 17/17 权威基线（`337/337` 点 Geomean IPC `1.8084` / `9.948 分/GHz`）；剩余中轻 RVA22/23 扩展按需推进 | 后续按需落地：`Zicbom`+`Zicboz`（协同 SoC v2 SD/DMA）、`Zfa`（SPEC FP 友好）、`Zfhmin`、`Zihpm`+`Sscofpmf`（软件暴露现有 66 事件 PMU）、`Svpbmt`；同步按实测逐步开放 `act_gate.sh` 豁免表中的 `A-1`/`Zicntr` 官方测例 |
| 检查点窗口比 PMU 区间（`PMU_CMP=1`） | 检查点恢复程序在 RTL 与模型上耗时不同，按绝对周期切 PMU 区间会错位（从复位 140M 周期 Linux 完整启动已于 2026-12-01 EXP-075 实测全绿：1.257 亿指令 0 FM 差、279/279 PMU 区间一级事件全等） | 两边在恢复结束处对齐计数，`PMU_CMP=1` 通过 |
| 扩大 gate（加入 `float_test` / `memory-stress` 等长程序） | 现有 84 个 gate 程序最长仅 ~41 万周期 | `float_test` 及更长定向程序进入常规门禁 |

## 待做：微架构与 RTL 设计演进

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **后端窗口 G1（协同下一代 BPU/宽 IQ 落 RTL）** | [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 已完成 4 组全量实测（SPEC06 `446/446` `+1.16%~+1.23%`、SPEC17 `124/124` `+1.34%~+1.41%`），定案 **`C-ROB 256×2 (Policy 3) + PRF=384 + FTQ=96`**；但受限于当前固定 `IQ`/`STQ` 顶棚，单打不划算，宜在强 BPU 落地使 `ROB_FULL` 升至 `19.4%` 后协同落 RTL | 随下一代 BPU / 宽 IQ 同步落 RTL（uop 粒度提交、`≤1` store/row）并通过全量门禁与 12nm DC |
| **重定向后的提前读数断档（`rf_rec` 存 AaT/AaN）** | [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 实测理想上限 **`+0.98%`**（`sjeng +4.23%`、`gobmk +3.26%`、`astar +1.15%`、`gcc +0.91%`），是面积性价比最高的前端快赢 | 评估在 `rf_rec` 检查点存 AaT/AaN（Seznec RR-2825 §6）的位宽代价并在模型与 RTL 落地 |
| **每拍两块（Zen 5 式，远期下一代前端）** | [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 实测纯 2-Taken 相对 `IDEAL_BPU` 增量为 **`+3.30%`（`+0.78 /GHz`）**（`perlbench +13.1%`、`sjeng +9.0%`、`gcc +7.9%`，`fBW 11.0%→6.1%`） | 先做重定向断档（上一行）与下一代 BPU（`+31.22%` 上限），再评估双口取指+双 4 宽译码簇 |
| **DCache S1/S2 随 `rob_ptr` 冲刷并移除 LDQ `epoch`** | 当前靠 per-port `epoch` 过滤在飞 DCache 陈旧响应（已在 `lp_core.sv`/`lp_ldq.sv` 补齐），后续若扩大 LDQ/重发深度需担心 `epoch` 位宽回绕 | DCache S1/S2 流水级携带 9-bit `rob_ptr` 并在 `flush_br`/`flush_all` 时直接作废年轻查询，移除 LDQ `epoch` 字段与比较逻辑，通过全量门禁与 SPEC06 回归 |
| **PRF 定制 RF 宏（Phase 3，可选）** | **Phase 1（EXP-079）与 Phase 2（EXP-092）已完成**，`prf` 压至 `106k µm²`；**[EXP-108](exp/EXP-108-prf-wbank-sched.md) 已实测否决写口分 Bank 调度**（SPEC06 384/386：`4W/bank -0.85%`、`3W/bank -2.24%`，`hmmer -5.15%~-7.12%`，面积/IPC 账不划算） | 不再做写口分 Bank 调度；若后期流片阶段需要继续压 `u_regfile`（`63.9k µm²`）面积，直接评估迁移至定制多口 SRAM/RF 宏 |
| **FP PRF 死口裁剪与 `FPRF=160` 分 Bank 读写落地** | [EXP-121](exp/EXP-121-fp-prf-rw-sched.md) 已完成全量评估（14,900+ 仿真 + 49 组 12nm 综合）：① `Port 15 fsrc3` 为死口，裁剪 `11R→10R` 严格 0-cycle 免费省 `-1.48k µm²`；② 旗舰方案 **`FPRF=160 + ISS 预仲裁 2B×4R + 4B×2W_sh_2fpu`** 带来 **`+8.1%` SPEC17-FP / `+9.1%` SPEC06-FP / `+14.8%` PolyBench**，同时比当前 `FPRF=96`（`28.2k µm²`）更小 `~1.5–3.0k µm²`、零收集器、写口 `+65 ps` 裕量 | ① 优先 Fast-Track 清理 `prf.sv` 死口 `Port 15 fsrc3`；② 下一波三仓同步落地 `FPRF=160` + `ISS` 预仲裁 `2B×4R` + `4B×2W_sh_2fpu` 并通过全量门禁与 12nm Tier 2c DC |
| **下一代 IPC 主攻：不规则预取 / 强 BPU / L1D-miss 值预测（LVP）** | [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 已完成五项全量理想上限标定：`IDEAL_L1D +37.14% (24.65/GHz)`、`IDEAL_BPU +31.22% (23.59/GHz)`、`IDEAL_LVP +7.90% (19.40/GHz，吃下 21% 完美 L1D 上限)` | 按上限排序推进具体可实现算法（不规则/指针预取、更强 TAGE-SC-L/神经 SC、高置信 EVES/VTAGE LVP）在 `trace-model` 上做 G0 评测 |
| **AMO 改为 DCache 内读改写（AMOALU）** | 当前 AMO 拆成 LOAD + STA + STD 同占 LDQ/STQ | AMO 仅占 STQ，队头排空 ROB 后发 DCache 读改写，删除 dispatch AMO 双写口特例 |
| PMU 软件可见性（`Zihpm` CSR 接入，可选） | `D-2`（`pmu_ev_cfg.inc` `kPmuEv=66`、`pmu_tb`、`pmu_parity`）与 3 项 MDP PMU 事件已于批次 2 闭环；RTL `mhpmevent3..31`/`mhpmcounter3..31` 尚未接出至软件 CSR | 按需在 `csr` 接入 `Zihpm` 计数与二级 TMA 事件 |
| **SoC v2：SD 卡存储控制器（`soc_ocsdc`）+ `Zicbom` Cache 一致性 + JTAG Debug** | SoC v1 已打通真实双层 Full-AXI4、BootROM、SRAM、CLINT、PLIC、UART、SysCtrl；从外部非易失介质（SD 卡）经 DMA 搬运 OpenSBI/Linux 到 DDR 需要 SD/DMA 控制器以及软件可控 Cache 刷洗/失效（`cbo.clean`/`cbo.inval`） | 接入 SD/DMA 主口至 Tier-1 System Xbar，补齐 `Zicbom` 指令或在无硬件一致性下完成软件维护，`soc_gate.sh` 补 SD 卡启动回归 |
| **RVV 1.0 向量扩展（暂缓，远期候选）** | 对 SPEC06/17 INT 增益很低（~1–4%），主要收益在 SPEC FP（自动向量化 +15–40%+）与 RVA23/AI/HPC 生态；但三仓工程量巨大（VPRF/VPU/VLSU/uop 拆分/`vtype` 推测/精确异常 `vstart`，约增 25–40% 核逻辑面积）且冲击 1.0 GHz 提频收敛（编译选项 GCC 15 + `jemalloc` + `Zicond` 已落地，硬件非对齐与关键路径调度已实测 NO-GO） | 后续若启动：先用 LLVM `-O3 -flto -march=rv64gcv_zvl128b` 在 SPEC06/17 上做指令级自动向量化上限摸底，再决定 `VLEN` 规格与是否将 `function-model` 执行核委托给 Spike/Sail |
| 仿真速度双版本评估（`` `ifdef SYNTHESIS ``） | 已有 `mul_core`、公共原语、FPU 走双版本；其余低深度模块尚未 profile | `--prof-cfuncs` 定位最慢模块，只对热点补快速仿真路径与等价测试 |

## 已知 trace-model vs RTL 细微差异（备忘，待按需收敛）

- **全量 386 点 SPEC06 INT（10M warmup + 10M ROI）RTL vs `trace-model` 对齐实测（2026-11-26，`exp/verify-spec386`）**：
  - 386/386 架构正确性 **0 fail / 0 FM diff**（累计 ~77.2 亿条指令逐条比对），12 项基准 geomean **`+0.00%`**，**266/386（68.9%）实现 2000 万指令后 0-cycle 完全一致**。
  - 分基准精确 0-cycle 统计：`456.hmmer` **23/23 (100%)**、`462.libquantum` **36/36 (100%)**、`464.h264ref` **35/35 (100%)**、`473.astar` **26/26 (100%)**、`429.mcf` 37/45（`−0.04%`，最大单点 `0.41%`）、`400.perlbench` 20/24（`−0.00%`，`0.26%`）、`445.gobmk` 23/29（`−0.03%`，`0.19%`）、`401.bzip2` 26/48（`−0.05%`，`0.71%`）、`403.gcc` 14/34（`+0.00%`，`0.34%`）、`483.xalancbmk` 25/34（`+0.36%`，`1.89%`）、`471.omnetpp` 1/25（`−0.14%`，`2.65%`）、`458.sjeng` 0/27（`−0.05%`，`1.09%`）。
  - 访存/计算密集基准均 100% 0-cycle 对齐；剩余 120 点集中于高分支误预测/间接跳转负载（`sjeng`/`omnetpp`/`xalancbmk`），呈对称 `±` 波动（geomean 抵消为 `+0.00%`）。
  - 同期修复 `trace-model` `PerfCount::perf_reset()` 漏清 `cycle_base`（`--restore-stub` 重复扣减 ~25k 周期），修复后 12 项基准真实 2 GHz 分数回调 `−0.78%`，消除原先 RTL 相对 TM 稳定偏慢 ~1%~2% 的假象。
- **变延迟 Early-out DIV 错路操作数差（2026-11-23 EXP-061）**：wrong-path 上 `trace-model` 无操作数事实（固定 2 拍），RTL 用寄存器堆脏值算 `clz`（2..17 拍），极少数误预测解析前完成的错路 DIV 可能在 Port 1 `wb_next` 阻塞差 1 拍。（注：原 Linux `s19` 25/26 既有微差已消除，当前 `main` 及所有在途分支 26/26 窗 PT/UP 100% 逐拍全等。）
- **其余静态小差异（EXP-044 盘点）**：
  - `prf_awake` 在写回级唤醒所有 load；模型跳过 `early_woken`。
  - CSR 异常优先级：RTL 非法指令先于断点，模型相反（`mstatus.SD` 已于 `D13` / `PRIV_SPEC_HARDENING` 修复）。
  - `peripheral_axi_fmt` 对 lb/lh/lw 做 64 位符号扩展，模型 `extract_read_data` 对高 32 位零扩展。
  - `ptw_walk` 与模型统一对 `>32` 位 PA 报 Page Fault；路由号 RTL 4 位、模型 32 位。
  - ROB 独立算 F/D `fs_*`/`fflags`（模型从 bridge 取）。

## 待做：代码卫生、生成器与文档债

- **清理过期平台头文件副本**：`ttg_cfg_pkg.sv` 已收敛为仅导出 175 个 RTL 活跃常量（加 2 个固定设计常量共 177 个 `localparam`）并去掉 `lint_off UNUSEDPARAM`；尚余 `rtl/tb/core/platform/include/config.h` 旧副本待核对清理。
- **死代码与过期注释清理**：`rob.sv` `pf_inst` 有一路恒 0；LLC `hz_wctx`/`hz_wresp`；`mem_route` 读主口 2（`UNCORE_LSU_R`，接死但仍计入 `NR = 4`，删掉会改轮询顺序，留到改互连时做）；`fp_pkg` 的 rv32 注释；`core_top.sv` 头注释还写"8->16 lane widening"、`core_front2back` 做 no-taken cut（都已不成立）；`axi_cpu_port_chan` / `core_tile` 的"16 tick"注释要按现行分频核对。
- **可选架构清理**：`RealLsu` 3 个 SSA 展开文件手写化。
- **RTL 文档补全**：全模块压到 ≤100 层后补齐 `rtl/docs/DEPTH_OPT.md`，清理各 `rtl/docs/modules/*.md` 末尾的“未核对”项，核对 `pmu`/`common` 的 `area` 字段。
- **未决定是否合入的历史探索**：`exp/sdip`（EXP-026），如需重启须在当前 `main`（2 GHz 口径）上重测。（原 EXP-025 循环预测器已以直址 64 项 `LoopPredHw` 合入 `main`〔`EXP-101`〕。）
