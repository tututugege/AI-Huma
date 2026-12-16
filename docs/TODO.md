# 待办事项

全项目唯一的待办清单。每条写清为什么、做到什么算完；做完删掉，在 [LOG.md](LOG.md) 里留一行。（2026-11-23 阶段性清理：删除 EXP-029..061 已完成/已取代的条目，收敛为当前有效待办。）风险（验证缺口、变异存活）记在 [rtl/docs/08-risk-register.md](../rtl/docs/08-risk-register.md)，不在这里重复。

## 待做：SMIC 12nm DC 时序收敛（整核 1.3–1.5+ GHz 提频）

权威口径：自 2026-12-01（EXP-077）起默认切换为 **Synopsys DC `W-2024.09-SP2` + SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT+LVT`，`SMIC12_ULVT=0`，`compile_ultra`；VMC 真实 SRAM 宏库见 `$SMIC12_PDK_DIR/memory-compiler-guide`）**；日常快速迭代统一使用四层 PPA 入口 `rtl/scripts/fast_ppa.sh`（Tier 0 秒级 SRAM 估算 + Tier 1 `Yosys SMIC12 LVT + PrimeTime CCS STA` + Tier 2a/2b DC 快速与 `.ddc` 增量拼装，详见 [rtl/docs/09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) §15–23 与 [exp/EXP-071-fast-ppa-eval.md](exp/EXP-071-fast-ppa-eval.md)）。
- **已完成阶段**：EXP-062..075（TSMC 28nm 多轮收敛 + 全核 1RW SRAM 化 + `ISS→RR` 拆拍）+ EXP-076..079（三级全真 1RW Cache + 512 项 Store Sets + PRF Phase 1 收敛）+ **EXP-080..093（SMIC 12nm 9T + 17 颗 VMC 真实 SRAM 宏 + Wave 1–12 连续收敛 + EXP-091 LSU 拆表 `−16.1%` + EXP-092 分 Bank INT PRF 6 模块净省 `−28.0% / −175.8k µm²` + EXP-093 全核 100% 纯 1RW 大 SRAM 化 / L3 去 11 级空移位链省 `22,880 FFs` / `rob −0.09 ns` / `tlb_mmu −0.12 ns` / SPEC06 `+1.22%` 至 `2.3560`）** + **`RTM-001`（`rob` 纯 0-cycle 关键路径、边界输出锥与蝶形/桶形入队重构，Tier 2c `reg2reg +160 ps` / WNS `+7.6 ps`，`u_rob` 退出 `back_top` Top-100 `12→0`）** + **`RTM-002`（`tlb_mmu` DTLB+ITLB 纯 0-cycle 组合重构，DTLB `u_dtlb +110 ps / −9.08%`，ITLB `u_core +220 ps / −8.15%`，全核净省 `−3,318 µm²`）** + **`FT-001`（`l2_bank` 纯 0-cycle 队首预寄存、零加法器候选级联与 `s2_tag_fwd_q` 重构，Tier 2c WNS `+105.2 ps` / `reg2reg +200 ps`，4-bank 拼装 `mem_top` WNS `+2.8 ps` / TNS `−12.5%` / `g_bank` 退出 Top-100 `97→0`）** + **`RTM-003`（`ren` 纯 0-cycle 5 路组合与边界负载重构，Tier 2c WNS `+82.6 ps` / 级数 `22→11` / TNS `−24.7%` / 0 DRC，`back_top` TNS `+2,584 ns` / `u_ren` reg2reg `+79.1 ps`）**。
- **下一阶段待攻克瓶颈**：

| 方向 / 模块 | 当前状态与关键路径线索 | 优化方向 / 做完标准 |
|---|---|---|
| **Core 真实 SMIC 12nm DC 提频攻坚（1.3–1.5+ GHz）** | **首批 3 路整改已全部合入本地 `main`（2026-12-16，`trace-model @ a7ee730`、`rtl @ 19498a2`）**：① **`RTM-006 / EXP-095`（Wave 1A 0-cycle）**修复 `TEST1=0` SDC 假半拍 bug（实测 `core_tile.ddc` `+180 ps`）+ `lp_ptr`（`+220 ps`）+ `fp_div_core`（退出 `exu` Top-100）；② **`RTM-005 / EXP-096`（Wave 1B）**切 `l2_bingo_agt`（`+270 ps`）与 `l3_stream_pf`（CPL `1.10→0.05 ns`）；③ **`RTM-004 / EXP-097`（ISU 并行选择）**拆 `IQ_MEM(64)` 为 `2×20 LD + 1×24 STA`（`isu reg2reg +40 ps`、净省 `−8.7k µm²`） | ① 以修复后的 `TEST1=0` SDC 重跑干净 `core_tile` + `l3_subsys` 权威 16C DC 基线并抽取新 `*_char.tcl`；② 攻剩余真硬底：**Wall B `iss_rr → prf_bank_arb(rf_cancel) → isu_wb_gate`（P0-3，~1.45 ns）**、`TEST1=0` 后 `dcache_s2 → lsu/u_stq[rwait]` 剩余链（P1-1）、`ftq_ibuf` 空旁路（P1-2）与 `lp_rawq`/`exu↔prf`（P2-1）；③ 评估 `SMIC12_ULVT=1`（~29% 逻辑提速、无需重编 SRAM）及进入阶段 1 P&R 摸底 |

## 待做：验证与对齐

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **接入 RISC-V 官方合规套件（ACT）与特权/中断对抗 Fuzzer（[PRIV_SPEC_HARDENING.md](PRIV_SPEC_HARDENING.md) Wave 3）** | 常规 Linux / SPEC06 / 普通随机程序存在合规偏置，难以撞出越权 CSR、WARL 保留编码、随机 `medeleg`/`mideleg` 及 `D09` 类跨拍精准中断窗口漏洞 | ① 接入 `riscv-arch-test`（ACT）及完整 `rv64mi/si/ui/um/ua/uf/ud/uc` 测试集，提供 `function-model` ↔ 原生 Spike ↔ `rtl/core_tb` 一键回归脚本并明确平台排除清单（如 PMP）；② 在 `rtl/tools/fuzz/` 新增 `priv_adversarial` Profile（含逐拍扫偏移异步中断注入），开 `sva_csr` 跑过 500/500 seed |
| **`core_top` 新增 `ifdef RVFI` 8 宽标准退休观测口（[PRIV_SPEC_HARDENING.md](PRIV_SPEC_HARDENING.md) Wave 4）** | 为未来接入 `riscv-formal`、商业 Formal 工具或平滑切换 Sail/Spike 权威参考模型提供标准解耦观测口，默认关闭对综合网表 0 影响 | 在 `core_top` 实现 `NRET=COMMIT_WIDTH=8` 的 `` `ifdef RVFI `` 退休信号组（含 `rvfi_csr_*`），补 Verilator `RVFI=1` 编译与提交流校验 smoke test |
| **LR/SC 遇异步中断的保留位对齐（R-7 根因）** | `lp_rsv.sv` 在 `sc` 推测执行时即通过 `sc_clr` 清零 `rsv_valid_q`，若随后异步中断冲刷未提交的 `sc`，`mret` 重执时 RTL 返回 1（保留失效），而 `function-model` 在 `refcpu_take_forced_interrupt` 未清 `reserve_valid` 返回 0，引发 Difftest 分歧（即 `08-risk-register.md` R-7 悬案） | 统一三仓口径：中断/异常冲刷时 RTL 与 `function-model` 同步清保留位（或 `sc_clr` 推迟至提交/非推测态），并用 `lr.d`/`sc.d` + 高频中断回归验证通过 |
| **逐条对比补全 AMO store 比较**（rtl V-12 剩余） | `SOC_TB_FM_STRICT=1` 已补齐 MMIO/跨字 store 数据及 18 个架构 CSR + 特权级对比（78/78 + 152/152 通过），仅剩 AMO 指令写回数据与字节使能未纳入 store 比较 | `tb/core/fm_check.h` 补齐 AMO 写回数据与字节使能对比，严格门禁通过 |
| **收敛 RTL vs `trace-model` 在 120/386 SPEC06 点上的对称周期微差异** | 全量 386/386 SPEC06 INT（10M+10M + 逐条 FM，~77.2 亿指令）已 **0 fail / 0 FM diff 全通**，12 项基准 geomean **`+0.00%`**，266/386（68.9%）实现 0-cycle 完全对齐；剩余 120 点（主要为 `458.sjeng` 0/27、`471.omnetpp` 1/25、`483.xalancbmk` 25/34）呈对称 `±` 周期微差（最大单点 `2.65%`） | 抽 1 个 `458.sjeng` 点做 commit-trace 定位首个分歧周期，确认原因并决定是否对齐至 386/386 0-cycle |
| 检查点窗口比 PMU 区间（`PMU_CMP=1`） | 检查点恢复程序在 RTL 与模型上耗时不同，按绝对周期切 PMU 区间会错位（从复位 140M 周期 Linux 完整启动已于 2026-12-01 EXP-075 实测全绿：1.257 亿指令 0 FM 差、279/279 PMU 区间一级事件全等） | 两边在恢复结束处对齐计数，`PMU_CMP=1` 通过 |
| 补齐剩余覆盖缺口、形式等价（CEC）与 toggle 覆盖率 | 已补 `rtl/sva/` 20 个功能覆盖点（100% 命中）、152 官方 `riscv-tests`、定向短测试（行覆盖 `96.44%` 时为 8 个，`programs/directed/` 现有 15 个）及 RV64GC Fuzzer；`ifdef SYNTHESIS` 两套写法已做形式等价（`rtl/docs/06-equivalence-policy.md` 第 4 节）；尚缺：① `lp_ovl`/`front_fetch_buf` 等降深度模块的 Yosys CEC / 等价测试；② 集群全量 `--coverage-toggle`（`SOC_COV=all`）与 26 窗 Linux 下的 `SOC_SVA=1` 回归；③ `dcache_resp` `fwd_st`/`fwd_st_full` 与 `lp_ldq_ent` `L2_WBP` 覆盖 | 接入 Yosys CEC 形式等价并上 `eda` 集群跑 `SOC_COV=all` + 夜间万级 seed Fuzzer 扫雷 |
| 扩大 gate（加入 `float_test` / `memory-stress` 等长程序） | 现有 78 个 gate 程序最长仅 ~41 万周期 | `float_test` 及更长定向程序进入常规门禁 |
| **扩展评测集与 F/D 性能标定（PolyBench / SPEC06-FP / SPEC17-Rate）** | 原有 386 点仅为 SPEC06 INT，缺少浮点与现代工作负载标定；**当前在途（2026-12-16）**：静态 RV64GCB + `gfortran 13.3` 工具链与 **PolyBench/C FP64 10/10** 已就绪跑通 `trace-model`；**SPEC06-FP 17/17 + SPEC17-Rate 23/23** 全部静态编过，正在 `eda` 集群并行生成原生 v5 `.gz` 切片（`525.x264_r` 已出首批 18 点） | 收齐 SPEC06-FP 17/17 与 SPEC17-Rate 23/23 的 `jobs95*.txt` 切片与 `trace-model` 基线 IPC，记入基准文档并用于标定 FP 队列/延迟/STD 数据口 |

## 待做：微架构与 RTL 设计演进

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **BPU 饱和命中免训练（Train-Skip）+ FTQ 8 路 Commit 读口压缩至 1–2 路** | 实测 `core_tile` 中 `ftq_pc` 面积 `26.6k µm²`（组合逻辑 `17.5k µm²` 含 8 路 commit 窗口与 64b 加法）且 `back_top → front_top` 拖出 `>1,100` 根 commit PC/target/meta 跨界宽总线，真实硬件唯一消费者仅是 BPU 训练；但每拍 8 条提交指令平均仅 ~1 条分支，且其中 ~70%–85% 在预测时已处于高置信度饱和态，FTB1/ExTAGE/BackTAGE 仍无条件拉写口抢 1RW 带宽与耗电（目前仅 SC 做了 `sc_need_upd` 过滤） | ① 在 `trace-model` SPEC06 386 上实测两条方案：A（零污染）：预测 S2/S3 预标 `1-bit can_skip_if_correct` 存 FTQ，BRU 仅在 `mispred \|\| !can_skip` 时置 `need_train`，在 FTQ 退休 / ROB 出口压缩至 **1–2 路**读 `ftq_pc`/`ftq_meta` 送 `u_brq`；B（激进）：BRU 2 路执行完直接过滤入队（对比直接写回污染 vs 小型 `rob_idx` BOB）；② 量化 IPC、BPU 1RW 写次数降幅（为缩 FTB1/TAGE bank 数铺路）及 `ftq_pc` / 跨界走线面积收益，择优落 RTL（顺带评估长期让 TAGE 训练不依赖 FTB 槽位） |
| **BPU 统一 S3 多周期预测器收尾（SC 8 宏 + BackTAGE 4t + 直址 LoopPredHw + Skew-TAGE）** | **在途（2026-12-16）**：已通过全量 386 点实测否决 S4-hold（`−1.04%`）/S4-sel-hold（`+0.01%`）及旧 `rtl/bpu-sc-slim`（`+54` 碎宏）；采用 **S0-rd → S1-latch → S2-pureFF → S3-patch** 统一方案（`exp/bpu-s3-g2 @ 1266aaa`，SPEC06 386 **`+2.44%+`**、12/12 全正、仅 `+19` 宽 1RW 宏 `95→114`，`LoopPredHw` 直址 64 项 0 CAM、`SC` 3 级 RMW 0 WRBypass CAM），RTL 分支 `rtl/bpu-late-s3 @ 3445d1b` 正在跑最终 12nm DC 与全量 G3 门禁 | 完成 `3445d1b` 全量门禁与 12nm DC（WNS 追平/优于基线），通过 Codex G3 签核入队 `READY_TO_MERGE.md` 并合入 `main` |
| **3-block ahead 的覆盖与 uFTB 容量** | 模型临时计数（2026-11-29，Linux 冷启动窗口）：17–35% 的块在 S0 拿不到 3-block ahead 读数（重定向后两块），每块 S2 覆盖率最高 14%，其中 82–96% 发生在 S0 uFTB 未命中时；uFTB 256 → 1024 / 4096 项，s04 周期 −2.4% / −3.8%，其他窗口约 0，dhrystone 反而 +0.85%（原因未查）。现有 PMU 的 `FEO_LOSS_OVR_*` 恒为 0，看不到这部分代价 | 把"S0 是否有 3-block ahead 读数、按原因分类的覆盖、`self0` 使用"做成 PMU 事件；在 SPEC 386 点（带预热）上量 uFTB 容量和"重定向后也有读数"的理想情况；收益够再在 2-block ahead SRAM 快表和 S1 级中等表（覆盖只付 1 拍）之间选；顺带量 `self0` 与 3-block ahead 表项同组争 2 路的冲突 |
| **主 FTB 改成提前索引（Seznec two-block ahead BTB）** | Seznec 等 ASPLOS 1996 / INRIA RR-2825 第 5.2、6 节：BTB 和方向表都用两块之前的信息索引，地址生成拆成 IAG1（读表）/ IAG2（选择）两级，A→C、B→D 两条链交替，大表可以放进地址生成流水而不靠小快表。现行设计只有 TAGE / ITT 提前读，块里有哪些分支仍靠 S0 的 256 项 uFTB，大部分覆盖由此而来 | 模型里试：表项索引键 = 前一块地址 + 末尾分支位置 + 转移类型（T 跳转 / N 不跳或无分支 / R 返回），同一前驱最多两项（AaT、AaN），4 路组相联；返回用 Second Address Stack 记"返回后那一块"的分支；与"加大 uFTB""两级流水"比 SPEC 收益和面积 |
| **重定向后的提前读数断档：把重启所需信息存进检查点** | 现行重定向后头两块拿不到 3-block ahead 读数，只能靠 uFTB 猜、S2 用 `self0` 补救（Linux 窗口 17–35% 的块）。Seznec RR-2825 第 6 节：乱序单取指下把"没走的那条路"（AaT / AaN）和当时的方向预测存进分支检查点，误预测后不增加代价 | 评估在 `rf_rec` 检查点里加存重启后头两块需要的提前信息（TAGE / ITT 行，或能直接算出这两块的信息）的收益与检查点宽度代价；先量 "重定向后也有读数" 的理想情况 |
| **每拍两块（Zen 5 式）的前提** | 同一套"提前几块"要么换带宽，要么换时序：Seznec 第 5 节的双取指用法（brainiac）是 A 预测 C、B 预测 D、一拍出两个地址，图 4 里读表加选择在一拍内完成，不掩盖 SRAM 延迟；第 6 节的单取指用法（speed demon）才是用提前来掩盖读表延迟，即现行设计的目的。Zen 5 的 "2-ahead" 是前一种：两条每拍 32 B 的取指管线各喂一个 4 宽译码簇、op cache 双口、L1 BTB 16K 项、每拍两个跳转（AMD 未公开内部流水级数）。两者都要就是"每拍两块 + 4-block ahead"，索引更旧、重定向后断档 4 块。论文实验（SPEC92、理想 I-cache）：8 宽下每拍两块比一块快 20–40%，三块以上无收益；EXP-049 实测 `FE_PAIR` 只有 +0.9% | 顺序：先把快速闭环里的表做大（上两行），再加宽取指与译码（两个独立取指口、两个 4 宽译码簇），最后才是 BPU 每拍两块；动手前先在模型里量"每拍两块、预测全对"的上限。EXP-051 的 2-taken 旧实现（同页、B 口读第二块）已在清理 C 删除，按新结构重做 |
| **DCache S1/S2 随 `rob_ptr` 冲刷并移除 LDQ `epoch`** | 当前靠 per-port `epoch` 过滤在飞 DCache 陈旧响应（已在 `lp_core.sv`/`lp_ldq.sv` 补齐），后续若扩大 LDQ/重发深度需担心 `epoch` 位宽回绕 | DCache S1/S2 流水级携带 9-bit `rob_ptr` 并在 `flush_br`/`flush_all` 时直接作废年轻查询，移除 LDQ `epoch` 字段与比较逻辑，通过全量门禁与 SPEC06 回归 |
| **独立 64B Store Buffer（SBuffer）** | EXP-024 的 STQ 内分组 write buffer 仍占着 STQ 项等响应；`EXP-078` 已在模型上完成全量 386 点评估（RTL 时序加固口径 `safe_d1 +0.76%`，`403.gcc +10.38%`） | 按需决定是否落 RTL：独立 64B 整行+字节掩码 SBuffer，提交即释放 STQ、按阈值排空、load 查 STQ > SBuffer > DCache |
| **访存依赖 PMU 计数器补齐**（原“后端 TMA 刷新与访存依赖计数器”） | `docs/PMU.md` 第 7 节已同步至 EXP-093 全量 386/386 点 `PMU=1` 数据；但 PMU 仍缺少访存违例次数、load 因等待表而等的周期、“等了但其实不冲突”的次数，访存依赖预测的损失看不出来 | 加这几个事件（模型先做，RTL 按 PMU 分工决定），并补入 `pmu_events.def` 与 `pmu_report.py` |
| **PRF 写口分 Bank / 定制 RF 宏（Phase 3，可选）** | **Phase 1（EXP-079）与 Phase 2（EXP-092）已完成**：`EXP-092` 砍 64 项 `IQ_BR` 并落地 RR 级 `4-Bank × 3R/bank` 分 Bank INT PRF（12 个 `64:1` 读口 + 纯 FF `wbbyp` + 2D 预译码），真实 DC `prf` 面积 `173.85k → 113.27k µm²`（**−34.85%**）、CPL `0.69 ns`（快于 `isu`），6 模块 Tier 1 净省 **−28.03%（−175.8k µm²）**，SPEC06 386 仅 `−0.36%`。读口砍半后 `u_write_arb`（`256 × 11:1` 写 mux，**`34.36k µm²` / 占 `prf` 30.3%**）成为 `prf` 第一大面积项 | 若继续压后端面积或迁移至真多口 SRAM/RF 宏，可探索写口 `4-Bank × 2W/bank` + WB 级小型 per-bank skid buffer（预计再省 `~20–24k µm²`），先用 `trace-model` 在 SPEC06 386 上量写冲突率与 skid 深度 |
| **后端的理想上限实验（排优先级用）** | 后端方向候选多（值预测 LVP、更多预取器；访存依赖预测已在 EXP-077 完成上限测量与 512 项 Store Sets 落地），没有统一的上限数据；模型的 trace bridge 有每条 load 的真实值，做理想实验便宜 | 在模型里各做一个理想版本并在 SPEC 上比：L1 缺失 load 的完美值预测；完美预取（或 L1 缺失全变命中）。LVP 预测错要冲刷（28–52 周期），需 99% 以上置信度，重点看指针追逐型（mcf、omnetpp）；常规步长/空间预取器已有 Berti + BOP/Bingo（EXP-043/048），剩余收益主要在不规则访存（时间相关一类预取器）。按上限排序后再定做哪个 |
| **AMO 改为 DCache 内读改写（AMOALU）** | 当前 AMO 拆成 LOAD + STA + STD 同占 LDQ/STQ | AMO 仅占 STQ，队头排空 ROB 后发 DCache 读改写，删除 dispatch AMO 双写口特例 |
| LLC 旁路写/部分行写 miss | LLC 旁路写/部分行写仅留断言（`front_stall` 与 EXP-028 `bpu_upd_free` 死线已于 EXP-093 删除） | 补定向/随机流量测试 |
| PMU 软件可见性（CSR 接入）与过期测试修复 | RTL PMU 计数器块尚未实例化接 CSR；`tests/pmu/pmu_tb.cpp`（`NUM_EV=52`）与 `core_tb.cpp`（`kPmuEv=51`）落后于当前 66 事件 | 决定是否开放 CSR；更新 PMU 测试；补齐二级 TMA 事件 |
| **SoC v2：SD 卡存储控制器（`soc_ocsdc`）+ `Zicbom` Cache 一致性 + JTAG Debug** | SoC v1 已打通真实双层 Full-AXI4、BootROM、SRAM、CLINT、PLIC、UART、SysCtrl；从外部非易失介质（SD 卡）经 DMA 搬运 OpenSBI/Linux 到 DDR 需要 SD/DMA 控制器以及软件可控 Cache 刷洗/失效（`cbo.clean`/`cbo.inval`） | 接入 SD/DMA 主口至 Tier-1 System Xbar，补齐 `Zicbom` 指令或在无硬件一致性下完成软件维护，`soc_gate.sh` 补 SD 卡启动回归 |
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
  - `ptw_walk` 静默截断 >32 位 PPN，模型 `exit(2)`；路由号 RTL 4 位、模型 32 位。
  - ROB 独立算 F/D `fs_*`/`fflags`（模型从 bridge 取）。

## 待做：代码卫生、生成器与文档债

- **清理过期平台头文件副本**：`ttg_cfg_pkg.sv` 已收敛为仅导出 148 个 RTL 活跃常量并去掉 `lint_off UNUSEDPARAM`；尚余 `rtl/tb/core/platform/include/config.h` 旧副本待核对清理。
- **死代码与过期注释清理**：`rob.sv` `pf_inst` 有一路恒 0；LLC `hz_wctx`/`hz_wresp`；`mem_axi` 读主口 2（`UNCORE_LSU_R`，接死但仍计入 `NR = 4`，删掉会改轮询顺序，留到改互连时做）；`fp_pkg` 的 rv32 注释；`core_top.sv` 头注释还写"8->16 lane widening"、`core_front2back` 做 no-taken cut（都已不成立）；`axi_cpu_port_chan` / `mem_top` 的"16 tick"注释要按现行分频核对。（`lsu_pipe.sv`、`tests/tlb_par`、`tlb_mmu_pkg` rv32 残留、`ptw_walk` L1/L2 命名、"14 wake channels" 已在 2026-11-28/29 清理中处理；`exu.sv` 的"27 FUs"核对后是对的。）
- **可选架构清理**：`RealLsu` 3 个 SSA 展开文件手写化。
- **RTL 文档补全**：全模块压到 ≤100 层后补齐 `rtl/docs/DEPTH_OPT.md`，清理各 `rtl/docs/modules/*.md` 末尾的“未核对”项，核对 `pmu`/`common` 的 `area` 字段。
- **未决定是否合入的历史探索**：`exp/sdip`（EXP-026），如需重启须在当前 `main`（2 GHz 口径）上重测。（原 EXP-025 循环预测器已以直址 64 项 `LoopPredHw` 重构进当前 `rtl/bpu-late-s3`。）
