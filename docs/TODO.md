# 待办事项

全项目唯一的待办清单。每条写清为什么、做到什么算完；做完删掉，在 [LOG.md](LOG.md) 里留一行。（2026-11-23 阶段性清理：删除 EXP-029..061 已完成/已取代的条目，收敛为当前有效待办。）风险（验证缺口、变异存活）记在 [rtl/docs/08-risk-register.md](../rtl/docs/08-risk-register.md)，不在这里重复。

## 进行中：`exp/fe-2ahead`（单套 3-block ahead BPU + 64 KiB 两级 ICache，含 SRAM 复位清零与去 `-Wno-UNOPTFLAT`）

现状、各项完成情况和剩余工作（全量 `lint.sh`、文档与流程、集群上的 SPEC / Linux / 综合）只记在交接文档 [exp/WIP-fe-2ahead-handoff.md](exp/WIP-fe-2ahead-handoff.md)；合入 main 时把结论写进 `EXP-074` 并删掉本节。

## 待做：TSMC 28nm DC 时序收敛（第六轮目标：无黑盒真实 SRAM 整核提频 + 后端 `Issue/RegRead` 拆拍 + 大存储体宏重构）

权威口径：**Synopsys DC `W-2024.09-SP2` + TSMC 28nm HPC+（`ssg0p81v125c`, 12T SVT+LVT, `compile_ultra`）**，**全面禁用 `SRAM_BLACKBOX`、统一采用 `SYNTH_TSMC28_SRAM` 真实 TSMC 28nm SRAM 宏时序/面积签核**；日常快速迭代统一使用四层 PPA 入口 `rtl/scripts/fast_ppa.sh`（Tier 0 秒级 SRAM 估算 + Tier 1 `Yosys+PT` 提速 `14×–49×` + Tier 2a/2b DC 快速与 `.ddc` 增量拼装，详见 [rtl/docs/09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) §15–23 与 [exp/EXP-071-fast-ppa-eval.md](exp/EXP-071-fast-ppa-eval.md)）。
- **前五轮已完成**：EXP-062..065（全核 23 模块单模块突破 ≥1.12 GHz）+ EXP-068（`rob_ptr` 冲刷，`idu` 2.70 GHz）+ EXP-069（全核 100% 严格同步 1R1W/1RW SRAM 化，三后端模块净省 `1.97 mm²`）+ **EXP-070（Unified FTQ-64 删 `ptab_bypass` + LSU/DTLB `paddr_p1/m1` 消除 `back_top` 1.24 ns 往返链 + Clean BPU v11 + 同页双取 + A1/A2/B1 切链 + 零黑盒真实 TSMC 28nm SRAM 综合：`bpu` 156 真实宏达 `877 MHz` / +83%、纯逻辑面积 −59.1%）**。
- **下一阶段待攻克瓶颈按优先级排序**：

| 方向 / 模块 | 当前状态与关键路径线索 | 优化方向 / 做完标准 |
|---|---|---|
| **EXP-073 后端切分的集群验证** | EXP-073（`iss_rr_reg` 两拍切分、L1 推测唤醒、WBP v2 + 预寄存 SC、`fp_fma_core` 4 拍与 Dispatch/IQ/LSU 切链）已合入 `main`，本地 `fm_gate 77/77` + `fuzz 50/50` + 模型 `62+62+68` + Linux `login:` 全通；集群上的数据还没有 | 集群统一跑前后端 Tier 1 / TSMC 28nm DC、全量 386 点 SPEC06 INT（`PMU=1`）、8 线程 `core_tb` Linux 26 窗与 `soc_gate.sh --linux`，确认 Fmax 与 IPC（与 fe-2ahead 的服务器长测一起做，命令见交接文档） |
| **大存储体物理 SRAM 宏重构与无黑盒整核 DC 签核** | 无黑盒真实 TSMC 28nm SRAM 综合暴露的面积/布线放大里，ICache 阵列形状（fe-2ahead 改为 `16 × 1024×32` 宏）和 BPU 8-bank 切分（fe-2ahead 单套预测器后 `front_top` 共 116 颗宏，主 FTB 2 bank、TAGE 4 bank、ITT 2 bank）已在 `exp/fe-2ahead` 处理；剩下：`axi_llc` 4 MiB 数据/标签用 1R1W 翻倍面积；`prf` 多读写口 FF 占比高 | ① `axi_llc` 数据/标签评估 1R1W→1RW；② 剩余 CAM 瘦身（PRF 见"PRF 读写口裁剪"一行）；③ 完成 `back_top` / `mem_top` / `core_top` 零黑盒真实 SRAM 28nm DC 签核 |
| **前端无黑盒 `front_top` 进一步冲 1.0+ GHz** | fe-2ahead（单套 3-block ahead BPU + 64 KiB 两级 ICache）Tier 1（`clk 0.65 ns`）：`front_top` `WNS −1.82 ns`、64 级，第一关键路径已离开 `icache`，落在 BPU：`u_ftb1.u_wrb.rd_key → bk_addr → u_ftb1` SRAM 地址；本地 ASAP7 时序优先映射（2026-11-29）`front_top` 最差 2,668 ps / 64 级，是提交侧更新架构历史（`base_pc` → `bpu_spec` 的 `arch_ex_fh`，8 条提交串行压缩 + 可变移位折叠），`bpu` 最差是训练写（见下一节"BPU 训练更新路径太长"） | 切开训练写与提交侧历史更新这两条更新路径（先做周期不变的修整，再评估加一拍），重测 `bpu` / `front_top`；预测闭环（S0）单独量一次深度 |

## 待做：验证与对齐

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **LR/SC 遇异步中断的保留位对齐（R-7 根因）** | `lp_rsv.sv` 在 `sc` 推测执行时即通过 `sc_clr` 清零 `rsv_valid_q`，若随后异步中断冲刷未提交的 `sc`，`mret` 重执时 RTL 返回 1（保留失效），而 `function-model` 在 `refcpu_take_forced_interrupt` 未清 `reserve_valid` 返回 0，引发 Difftest 分歧（即 `08-risk-register.md` R-7 悬案） | 统一三仓口径：中断/异常冲刷时 RTL 与 `function-model` 同步清保留位（或 `sc_clr` 推迟至提交/非推测态），并用 `lr.d`/`sc.d` + 高频中断回归验证通过 |
| **逐条对比补全 AMO store 比较**（rtl V-12 剩余） | `SOC_TB_FM_STRICT=1` 已补齐 MMIO/跨字 store 数据及 18 个架构 CSR + 特权级对比（77/77 + 152/152 通过），仅剩 AMO 指令写回数据与字节使能未纳入 store 比较 | `tb/core/fm_check.h` 补齐 AMO 写回数据与字节使能对比，严格门禁通过 |
| **收敛 RTL vs `trace-model` 在 120/386 SPEC06 点上的对称周期微差异** | 全量 386/386 SPEC06 INT（10M+10M + 逐条 FM，~77.2 亿指令）已 **0 fail / 0 FM diff 全通**，12 项基准 geomean **`+0.00%`**，266/386（68.9%）实现 0-cycle 完全对齐；剩余 120 点（主要为 `458.sjeng` 0/27、`471.omnetpp` 1/25、`483.xalancbmk` 25/34）呈对称 `±` 周期微差（最大单点 `2.65%`） | 抽 1 个 `458.sjeng` 点做 commit-trace 定位首个分歧周期，确认原因并决定是否对齐至 386/386 0-cycle |
| **从复位 140M 周期 Linux 全程 RTL vs 模型对齐** | EXP-040 时期在 3000–3050 万周期起出现 PMU 区间偏差（+0.29%），近期合入均用 26 段检查点验证，尚未在最新 `main` 跑完整复位对比 | 在 `eda` 跑 8 线程静态 `core_tb` 从复位到 `rv64 login:`，确认逐条 0 不一致并排查是否仍有区间分歧 |
| 检查点窗口比 PMU 区间（`PMU_CMP=1`） | 检查点恢复程序在 RTL 与模型上耗时不同，按绝对周期切 PMU 区间会错位 | 两边在恢复结束处对齐计数，`PMU_CMP=1` 通过 |
| 补齐剩余覆盖缺口、形式等价（CEC）与 toggle 覆盖率 | 已补 `rtl/sva/` 20 个功能覆盖点（100% 命中）、152 官方 `riscv-tests`、定向短测试（行覆盖 `96.44%` 时为 8 个，`programs/directed/` 现有 15 个）及 RV64GC Fuzzer；`ifdef SYNTHESIS` 两套写法已做形式等价（`rtl/docs/06-equivalence-policy.md` 第 4 节）；尚缺：① `lp_ovl`/`front_fetch_buf` 等降深度模块的 Yosys CEC / 等价测试；② 集群全量 `--coverage-toggle`（`SOC_COV=all`）与 26 窗 Linux 下的 `SOC_SVA=1` 回归；③ `dcache_resp` `fwd_st`/`fwd_st_full` 与 `lp_ldq_ent` `L2_WBP` 覆盖 | 接入 Yosys CEC 形式等价并上 `eda` 集群跑 `SOC_COV=all` + 夜间万级 seed Fuzzer 扫雷 |
| 扩大 gate（加入 `float_test` / `memory-stress` 等长程序） | 现有 77 个 gate 程序最长仅 ~31 万周期 | `float_test` 及更长定向程序进入常规门禁 |
| F/D 性能标定（SPECfp / PolyBench） | 当前 386 点均为 SPEC06 INT，FP 队列大小/延迟/STD FP 数据口尚未在浮点大负载上标定 | 建 rv64gc SPECfp 或 PolyBench 评测并标定 FP 后端参数 |

## 待做：微架构与 RTL 设计演进

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **BPU 训练更新路径太长（T1 一拍串了三段）** | 本地 yosys + ASAP7 RVT TT 时序优先映射（SRAM 黑盒、无线负载，2026-11-29）：`bpu` 最差组合路径 2,146 ps / 57 级，起点 `u_ftb1.u_wrb.rd_key`，终点 `u_ah_ex_tage` 的 bank 写数据。同一拍里依次做：主 FTB 写旁路查找（8 项优先级链，命中后又多比一次标签）→ `ftb_upsert_branch` 算槽号 `slot_idx` / `slot_ctr` → 按槽号选 TAGE 元数据、6 表写旁路查找、provider / 分配决策 → 按 `{upd_sl, way}` 移位拼 128 位写数据；`tbl_wr_mask` 还回到 `bpu_ftb_arrays` 的读写仲裁。根子是 TAGE 计数器按 FTB 槽位存，必须等 FTB 合并出槽号 | ① 周期不变的修整：写旁路查找改并行 + 独热选择、删多余的标签比较、槽号移位改独热选择、写使能与读仲裁解耦，重量 `bpu`；② 模型里试把训练拆成 T1（FTB 合并）/ T2（TAGE、ITT 更新，背靠背靠写旁路前递），看 SPEC 影响，可接受再改 RTL；③ 长期：TAGE 不依赖 FTB 槽位（用预测时元数据里的槽号，或按块内偏移组织） |
| **3-block ahead 的覆盖与 uFTB 容量** | 模型临时计数（2026-11-29，Linux 冷启动窗口）：17–35% 的块在 S0 拿不到 3-block ahead 读数（重定向后两块），每块 S2 覆盖率最高 14%，其中 82–96% 发生在 S0 uFTB 未命中时；uFTB 256 → 1024 / 4096 项，s04 周期 −2.4% / −3.8%，其他窗口约 0，dhrystone 反而 +0.85%（原因未查）。现有 PMU 的 `FEO_LOSS_OVR_*` 恒为 0，看不到这部分代价 | 把"S0 是否有 3-block ahead 读数、按原因分类的覆盖、`self0` 使用"做成 PMU 事件；在 SPEC 386 点（带预热）上量 uFTB 容量和"重定向后也有读数"的理想情况；收益够再在 2-block ahead SRAM 快表和 S1 级中等表（覆盖只付 1 拍）之间选；顺带量 `self0` 与 3-block ahead 表项同组争 2 路的冲突 |
| **BPU 改两级流水（S0 快猜，S1 判定，覆盖 1 拍）** | 现行 S0 → S1 → S2 里 S1 只发主 FTB 的读地址：旧设计 S2 还有一套 TAGE / ITT 要在 S1 读，fe-2ahead 删掉后这一拍没有理由存在。主 FTB 用 `pc_q` 在 S0 发读、`self0` 的 A0 读本来就在 S0 发起，S1 就能拿到两份数据做最终判定，这一拍的内容和现在的 S2 相同（SRAM 出数据 + 比较 + 判定），时序不变，覆盖从 2 拍降到 1 拍 | 模型里把 `MAIN_LAT` 改成 1（主 FTB 读与 1RW 读写仲裁提前到 S0，SRAM 每拍都读、不让晚到信号控使能），在 SPEC 上比三组：现行 3 级 + 3-block ahead；2 级 + 3-block ahead；2 级 + 2-block ahead（S0 闭环里有一次 SRAM 访问，要配合目标工艺 SRAM 宏的访问时间判断能否接受）；只把 SRAM 输出先打一拍、判定仍在 S2 的版本周期不变，可单独当时序优化做 |
| **主 FTB 改成提前索引（Seznec two-block ahead BTB）** | Seznec 等 ASPLOS 1996 / INRIA RR-2825 第 5.2、6 节：BTB 和方向表都用两块之前的信息索引，地址生成拆成 IAG1（读表）/ IAG2（选择）两级，A→C、B→D 两条链交替，大表可以放进地址生成流水而不靠小快表。现行设计只有 TAGE / ITT 提前读，块里有哪些分支仍靠 S0 的 256 项 uFTB，大部分覆盖由此而来 | 模型里试：表项索引键 = 前一块地址 + 末尾分支位置 + 转移类型（T 跳转 / N 不跳或无分支 / R 返回），同一前驱最多两项（AaT、AaN），4 路组相联；返回用 Second Address Stack 记"返回后那一块"的分支；与"加大 uFTB""两级流水"比 SPEC 收益和面积 |
| **重定向后的提前读数断档：把重启所需信息存进检查点** | 现行重定向后头两块拿不到 3-block ahead 读数，只能靠 uFTB 猜、S2 用 `self0` 补救（Linux 窗口 17–35% 的块）。Seznec RR-2825 第 6 节：乱序单取指下把"没走的那条路"（AaT / AaN）和当时的方向预测存进分支检查点，误预测后不增加代价 | 评估在 `rf_rec` 检查点里加存重启后头两块需要的提前信息（TAGE / ITT 行，或能直接算出这两块的信息）的收益与检查点宽度代价；先量 "重定向后也有读数" 的理想情况 |
| **每拍两块（Zen 5 式）的前提** | 同一套"提前几块"要么换带宽，要么换时序：Seznec 第 5 节的双取指用法（brainiac）是 A 预测 C、B 预测 D、一拍出两个地址，图 4 里读表加选择在一拍内完成，不掩盖 SRAM 延迟；第 6 节的单取指用法（speed demon）才是用提前来掩盖读表延迟，即现行设计的目的。Zen 5 的 "2-ahead" 是前一种：两条每拍 32 B 的取指管线各喂一个 4 宽译码簇、op cache 双口、L1 BTB 16K 项、每拍两个跳转（AMD 未公开内部流水级数）。两者都要就是"每拍两块 + 4-block ahead"，索引更旧、重定向后断档 4 块。论文实验（SPEC92、理想 I-cache）：8 宽下每拍两块比一块快 20–40%，三块以上无收益；EXP-049 实测 `FE_PAIR` 只有 +0.9% | 顺序：先把快速闭环里的表做大（上两行），再加宽取指与译码（两个独立取指口、两个 4 宽译码簇），最后才是 BPU 每拍两块；动手前先在模型里量"每拍两块、预测全对"的上限。EXP-051 的 2-taken 旧实现（同页、B 口读第二块）已在清理 C 删除，按新结构重做 |
| **DCache S1/S2 随 `rob_ptr` 冲刷并移除 LDQ `epoch`** | 当前靠 per-port `epoch` 过滤在飞 DCache 陈旧响应（已在 `lp_core.sv`/`lp_ldq.sv` 补齐），后续若扩大 LDQ/重发深度需担心 `epoch` 位宽回绕 | DCache S1/S2 流水级携带 9-bit `rob_ptr` 并在 `flush_br`/`flush_all` 时直接作废年轻查询，移除 LDQ `epoch` 字段与比较逻辑，通过全量门禁与 SPEC06 回归 |
| **访存违例改为从违例 load 本身冲刷重取** | 当前违例 load 在 LSU 重执行后第二次写回（占 PRF 写口且增加 `lp_wb`/`MsData.h` `early_clean` 复杂度） | 违例 load 随冲刷从自身 PC 重取，第二次写回不占 PRF 写口；删除 `MsData.h` `early_clean` 补丁；SPEC06 量化净收益，模型与 RTL 同步对齐 |
| **香山式独立 SBuffer** | EXP-024 的 STQ 内分组 write buffer 仍占着 STQ 项等响应 | 独立 64B 整行+字节掩码 SBuffer，提交即释放 STQ、按阈值排空、load 查 STQ > SBuffer > DCache；全量 SPEC06 量化收益后再做 RTL |
| **后端 TMA 刷新与访存依赖计数器** | `docs/PMU.md` 第 7 节的 SPEC TMA 是 2026-11-07 的（之后 ROB/PRF 256、写缓冲、IQ/LSU 改动都没反映）；PMU 没有访存违例次数、load 因等待表而等的周期、"等了但其实不冲突"的次数，访存依赖预测的损失看不出来 | 加这几个事件（模型先做，RTL 按 PMU 分工决定）；用服务器上 `PMU=1` 的 SPEC 386 点重出 TMA 表，更新 `PMU.md` 第 7 节 |
| **访存层次：核实延迟，加私有 L2，定 L2 / L3 的包含策略** | 现在没有私有 L2，L1D 64 KB / L1I 64 KB 直连共享 4 MiB LLC，模型 `CONFIG_AXI_LLC_LOOKUP_LATENCY` 3 拍，L1 缺失、LLC 命中的端到端 load 延迟没核对过；目标 7nm，私有 L2 0.5–1 MB 常见约 12–15 拍、共享 L3 约 40–70 拍（Zen 4 L2 1 MB 约 14 拍、L3 约 50 拍；Golden Cove L2 1.25 MB 约 15 拍，公开近似值）。偏短会让预取、值预测、窗口相关的结论偏乐观。延迟由 SRAM 读出 + 线延迟（MB 级阵列在 7nm 占大头）+ 互连跳数与排队 + 跨时钟域组成。包含策略的取舍：包含（外层兼作嗅探过滤器、`fence.i` / DMA 一致性简单，代价是重复和 back-invalidation）、排斥 / victim（有效容量最大，代价是干净行换出也要写外层）、NINE（另配目录 / 嗅探过滤器）；按"所有核的 L2 总量 ÷ L3"选：以 L3 16 MB、L2 1 MB、L1D 64 KB + L1I 32 KB 为例，L2 对 L1 重复约 9%，选包含（或只包含 L1D）；L3 对 L2：1 核 6% 包含或 NINE 都可，2–4 核 NINE + 嗅探过滤器，8 核以上 victim / 大体排斥（AMD）或 NINE + 目录（Intel Skylake-SP 起） | ① 写指针追逐微基准（随机链表、访问范围从 KB 扫到百 MB，同 lmbench `lat_mem_rd`），在模型和 RTL 上量出 L1 / LLC / DRAM 的 load-to-use 拍数；② 用 SRAM 编译器数据手册或 CACTI 估目标工艺下 L2 / L3 的拍数，并对照同工艺同频率的公开设计；③ 模型里加私有 L2（先 1 MB、包含 L1），LLC 做 NINE 或 victim，SPEC 上把 L2 / LLC 延迟各扫几档（例如 LLC 20 / 35 / 50 拍）看结论敏感度；④ 定下来后再改 RTL（单核先不做嗅探过滤器，扩多核时再加） |
| **加 L2 后页表遍历（PTW）的访存通路** | 现在 L2 TLB（1024 项）和 PWC（16 项）都缺失时，遍历器经 `mem_route` 借 L1D 的 P3 口读 PTE：P3 与 ICache 探测共用且 ICache 优先；L1D 缺失时和普通 load 一样分配 / 合并 16 项 L1D MSHR（满了只能重发），没有为遍历器预留；PTE 会占 L1D 容量；一次只走一个遍历 | 加私有 L2 后评估遍历器改走 L2（不污染 L1D、不抢 L1 端口），并做三件事：L2 MSHR 给遍历预留一两项或提高优先级（被 TLB 缺失卡住的 load 都在等它，防饿死）；同一行在取时合并；页表访问不训练普通预取器。若保留走 L1D，至少给遍历器在 L1D MSHR 上加预留或优先级。量化后再定 |
| **PRF 读写口裁剪** | 整数 PRF 256 项 × 64 位、**27 读 10 写**（读：ALU 6×2 + 物理 AGU 5×1 + STD 3×2 + BR 2×2；写：6 ALU + 4 load），浮点 PRF 96 项 × 64 位、12 读，全用触发器实现（`prf.sv`，见 `rtl/docs/modules/prf.md`）。多端口寄存器堆每 bit 面积约随端口总数平方增长，每个读口都是几百选一的 64 位选择器；本地 ASAP7 综合 `back_top` 时 ABC 跑了 1 小时以上，PRF 是主要原因之一（2026-11-29）。真实芯片的 PRF 是定制多端口单元或锁存器阵列，不会用这么多口的触发器堆 | ① 先量：在 RTL 或模型里统计每拍真正读寄存器堆的次数（扣掉旁路、立即数、无源操作数）和每拍写回数，在 SPEC 上看平均 / 99 分位 / 最大值；② 按从易到难评估：STD 读口（store 数据不急，可晚一拍或经仲裁共用；核对为何每个 STD 口配 2 个读口）、BR 读口与 ALU 共用、发射时读口仲裁（物理读口定 12–16 个，读口不够推迟一拍）、按两个 INT 簇（IQ_INT / IQ_INT1）复制寄存器堆（每份读口减半、写口不变）、写口（load 写回与 ALU 共用或限每拍 load 写回数）；另两类做法：按源个数分发射队列（只收"最多一个寄存器源"指令的口只配 1 个读口，如 `addi`/`slli`/`lui`/`auipc`/`jalr`；单独用只省 3 个读口，要防负载不平衡，单源指令应能溢出到双源队列；先在 SPEC 上数 0/1/2 源指令占比和"发射时实际要读寄存器"的源个数）；读口调度（读口少于口数×2 时谁能读）：前提是发射时知道哪个源走旁路（ISU 已算出 `src1_byp`/`src2_byp`，无旁路的才读 PRF），做法有选择时按读口额度仲裁（前缀累加，加深唤醒-选择闭环，可做成每两口共享 3 读口的局部仲裁）、RR 拍仲裁读不到就撤回重发（选择闭环不变，复用推测唤醒的取消机制，倾向先试这个，落在 `iss_rr_reg` 那一级）、两个源分两拍读（Kim / Lipasti half-price）、分 bank 加冲突仲裁、寄存器缓存；③ 定目标（如每份不超过 16 读 8 写），模型里在 `Isu` 选择或 RR 阶段加读口 / 写口额度（统计不走旁路的源个数），比较固定绑定、按源个数分队列、RR 拍仲裁撤回在 12 / 16 / 20 个读口下的 SPEC IPC 损失和撤回次数，再改 RTL；评估面积和时序时 PRF 当黑盒、用寄存器堆模型（CACTI 或目标工艺编译器数据）估，其余逻辑照常综合 |
| **访存依赖预测重新评估（store set）** | 现行是 64 项（`CFG_LSU_MDP_BITS` 6）粘滞 1 位等待表、每 2000 周期清零。EXP-019（2026-11-08，30 点，预热 1M）里 store set 最好 +4.65% 低于等待表 +5.30%，但可能是测法问题：store set 只试了 20000 及以上的清零周期（等待表最优在 2000），不清零最差 +2.80% 说明集合合并污染严重；实现只有 SSIT 没有 LFST、索引 `pc >> 2`（RVC 下 2 字节对齐指令会撞）、集合号不回收；每次违例只学一对 (load, store)，与多条 store 冲突的 load 要违例多次（每次 28–52 周期），短预热下更吃亏；从没量过完美依赖预测的上限；实验早于 ROB/PRF 256 等改动 | 先量"完美访存依赖预测"相对等待表的上限；上限够大再做带 LFST 的完整 store set（2 字节对齐索引，清零周期从 2000 起扫，长预热），与等待表在同一清零周期下对比 SPEC |
| **后端的理想上限实验（排优先级用）** | 后端方向候选多（访存依赖、值预测 LVP、更多预取器），没有统一的上限数据；模型的 trace bridge 有每条 load 的真实值，做理想实验便宜 | 在模型里各做一个理想版本并在 SPEC 上比：完美访存依赖预测；L1 缺失 load 的完美值预测；完美预取（或 L1 缺失全变命中）。LVP 预测错要冲刷（28–52 周期），需 99% 以上置信度，重点看指针追逐型（mcf、omnetpp）；常规步长/空间预取器已有 Berti + BOP/Bingo（EXP-043/048），剩余收益主要在不规则访存（时间相关一类预取器）。按上限排序后再定做哪个 |
| **AMO 改为 DCache 内读改写（AMOALU）** | 当前 AMO 拆成 LOAD + STA + STD 同占 LDQ/STQ | AMO 仅占 STQ，队头排空 ROB 后发 DCache 读改写，删除 dispatch AMO 双写口特例 |
| 分支密集短循环 BPU 更新额度优化（EXP-028 遗留） | 紧凑 ROB 为防 BPU 更新队列溢出而限流提交，导致少量分支密集短循环变慢 | 额度不足时不挡提交、仅丢弃已饱和且预测正确的分支更新；模型与 RTL 同步 |
| `front_stall` 接回 & LLC 旁路写/部分行写 miss | `core_top` `front_stall` 写死 0；LLC 旁路写/部分行写仅留断言 | 接回并补定向/随机流量测试 |
| PMU 软件可见性（CSR 接入）与过期测试修复 | RTL PMU 计数器块尚未实例化接 CSR；`tests/pmu/pmu_tb.cpp`（`NUM_EV=52`）与 `core_tb.cpp`（`kPmuEv=51`）落后于当前 66 事件 | 决定是否开放 CSR；更新 PMU 测试；补齐二级 TMA 事件 |
| **SoC v2：SD 卡存储控制器（`soc_ocsdc`）+ `Zicbom` Cache 一致性 + JTAG Debug** | SoC v1 已打通真实双层 Full-AXI4、BootROM、SRAM、CLINT、PLIC、UART、SysCtrl；从外部非易失介质（SD 卡）经 DMA 搬运 OpenSBI/Linux 到 DDR 需要 SD/DMA 控制器以及软件可控 Cache 刷洗/失效（`cbo.clean`/`cbo.inval`） | 接入 SD/DMA 主口至 Tier-1 System Xbar，补齐 `Zicbom` 指令或在无硬件一致性下完成软件维护，`soc_gate.sh` 补 SD 卡启动回归 |
| 仿真速度双版本评估（`` `ifdef SYNTHESIS ``） | 已有 `mul_core`、公共原语、FPU 走双版本；其余低深度模块尚未 profile | `--prof-cfuncs` 定位最慢模块，只对热点补快速仿真路径与等价测试 |

## 已知 trace-model vs RTL 细微差异（备忘，待按需收敛）

- **全量 386 点 SPEC06 INT（10M warmup + 10M ROI）RTL vs `trace-model` 对齐实测（2026-11-26，`exp/verify-spec386`）**：
  - 386/386 架构正确性 **0 fail / 0 FM diff**（累计 ~77.2 亿条指令逐条比对），12 项基准 geomean **`+0.00%`**，**266/386（68.9%）实现 2000 万指令后 0-cycle 完全一致**。
  - 分基准精确 0-cycle 统计：`456.hmmer` **23/23 (100%)**、`462.libquantum` **36/36 (100%)**、`464.h264ref` **35/35 (100%)**、`473.astar` **26/26 (100%)**、`429.mcf` 37/45（`−0.04%`，最大单点 `0.41%`）、`400.perlbench` 20/24（`−0.00%`，`0.26%`）、`445.gobmk` 23/29（`−0.03%`，`0.19%`）、`401.bzip2` 26/48（`−0.05%`，`0.71%`）、`403.gcc` 14/34（`+0.00%`，`0.34%`）、`483.xalancbmk` 25/34（`+0.36%`，`1.89%`）、`471.omnetpp` 1/25（`−0.14%`，`2.65%`）、`458.sjeng` 0/27（`−0.05%`，`1.09%`）。
  - 访存/计算密集基准均 100% 0-cycle 对齐；剩余 120 点集中于高分支误预测/间接跳转负载（`sjeng`/`omnetpp`/`xalancbmk`），呈对称 `±` 波动（geomean 抵消为 `+0.00%`）。
  - 同期修复 `trace-model` `PerfCount::perf_reset()` 漏清 `cycle_base`（`--restore-stub` 重复扣减 ~25k 周期），修复后 12 项基准真实 2 GHz 分数回调 `−0.78%`，消除原先 RTL 相对 TM 稳定偏慢 ~1%~2% 的假象。
- **变延迟 Early-out DIV 错路操作数差 & Linux `s19` 既有微差（2026-11-23 EXP-061）**：① wrong-path 上 `trace-model` 无操作数事实（固定 2 拍），RTL 用寄存器堆脏值算 `clz`（2..17 拍），极少数误预测解析前完成的错路 DIV 可能在 Port 1 `wb_next` 阻塞差 1 拍；② 26 窗 Linux 检查点 26/26 0 FM 不一致、25/26 PT/UP 全等，仅 `s19` 在 `cyc=2372697`（距最近 DIV 17,548 拍）存在 1 处与 EXP-052 `s17` / EXP-056 `s02` 同类的既有错路陷入边界微差。
- **其余静态小差异（EXP-044 盘点）**：
  - `prf_awake` 在写回级唤醒所有 load；模型跳过 `early_woken`。
  - CSR 异常优先级：RTL 非法指令先于断点，模型相反；`mstatus` 输出无 SD 位（19 vs 22 个 CSR）。
  - `peripheral_axi_fmt` 对 lb/lh/lw 做 64 位符号扩展，模型 `extract_read_data` 对高 32 位零扩展。
  - `ptw_walk` 静默截断 >32 位 PPN，模型 `exit(2)`；路由号 RTL 4 位、模型 32 位。
  - ROB 独立算 F/D `fs_*`/`fflags`（模型从 bridge 取）。

## 待做：代码卫生、生成器与文档债

- **配置包只导出 RTL 用到的常量**：`make cfg` 的输出与提交的 `ttg_cfg_pkg.sv` 已逐字节一致（2026-11-28 核对），死常量也删了一批（182 → 169）；剩下约 30 个常量 RTL 不读、只有模型用（如 `MAX_BR_NUM`、`CSR_NUM`、MMIO 地址），`tb/core/platform/include/config.h` 是旧副本（`MAX_BR_NUM` 64 vs 32）。给 `gen_cfg_pkg.py` 加导出名单或在模型侧区分，并删掉过期的平台头文件副本。
- **死代码与过期注释清理**：`rob.sv` `pf_inst` 有一路恒 0；LLC `hz_wctx`/`hz_wresp`；`mem_axi` 读主口 2（`UNCORE_LSU_R`，接死但仍计入 `NR = 4`，删掉会改轮询顺序，留到改互连时做）；`fp_pkg` 的 rv32 注释；`core_top.sv` 头注释还写"8->16 lane widening"、`core_front2back` 做 no-taken cut（都已不成立）；`axi_cpu_port_chan` / `mem_top` 的"16 tick"注释要按现行分频核对。（`lsu_pipe.sv`、`tests/tlb_par`、`tlb_mmu_pkg` rv32 残留、`ptw_walk` L1/L2 命名、"14 wake channels" 已在 2026-11-28/29 清理中处理；`exu.sv` 的"27 FUs"核对后是对的。）
- **可选架构清理**：`RealLsu` 3 个 SSA 展开文件手写化。
- **RTL 文档补全**：全模块压到 ≤100 层后补齐 `rtl/docs/DEPTH_OPT.md`，清理各 `rtl/docs/modules/*.md` 末尾的“未核对”项，核对 `pmu`/`common` 的 `area` 字段。
- **未决定是否合入的历史探索**：循环预测器（EXP-025，`BPO_LOOP` 及其代码已于 2026-11-16 删除，重启要重新实现）、`exp/sdip`（EXP-026），如需重启须在当前 `main`（2 GHz 口径）上重测。
