# 待办事项

全项目唯一的待办清单。每条写清为什么、做到什么算完；做完删掉，在 [LOG.md](LOG.md) 里留一行。（2026-11-23 阶段性清理：删除 EXP-029..061 已完成/已取代的条目，收敛为当前有效待办。）风险（验证缺口、变异存活）记在 [rtl/docs/08-risk-register.md](../rtl/docs/08-risk-register.md)，不在这里重复。

## 待做：SMIC 12nm DC 时序收敛（整核 1.3–1.5+ GHz 提频）

权威口径：自 2026-12-01（EXP-077）起默认切换为 **Synopsys DC `W-2024.09-SP2` + SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT+LVT`，`SMIC12_ULVT=0`，`compile_ultra` + VMC 真实 SRAM 宏库）**；日常快速迭代统一使用四层 PPA 入口 `rtl/scripts/fast_ppa.sh`（Tier 0 秒级 SRAM 估算 + Tier 1 `Yosys SMIC12 LVT + PrimeTime CCS STA` + Tier 2a/2b DC 快速与 `.ddc` 增量拼装，详见 [rtl/docs/09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) §15–23 与 [exp/EXP-071-fast-ppa-eval.md](exp/EXP-071-fast-ppa-eval.md)）。
- **已完成阶段**：EXP-062..075（TSMC 28nm 多轮收敛 + 全核 1RW SRAM 化 + `ISS→RR` 拆拍）+ EXP-076..079（三级全真 1RW Cache + 512 项 Store Sets + PRF Phase 1 收敛）+ **EXP-080..094（SMIC 12nm 9T + VMC 真实 SRAM 宏 + Wave 1–12 连续收敛 + LSU 拆表 + 分 Bank INT PRF + 100% 纯 1RW 大 SRAM + RTL 数组规范化）** + **`RTM-001..003` & `FT-001`（`rob`/`tlb_mmu`/`l2_bank`/`ren` 纯 0-cycle）** + **`EXP-095..101`（Wave 1 + Wave 2 + 均衡 4 级 BPU `S0→S3`，`l3_subsys` 1.0 GHz 0-viol 闭合、`core_tile` 原 6 大硬墙 100% 退出 Top-100）** + **`EXP-102..105`（`AFTB-4K` + `Timely-Berti` + `Smart-uFTB` `bpu +20.5 ps / −17.3k µm² / 0 DRC` + `Micro-WCB Opt-4B` `dcache +81.5 ps / 40→38 宏 / −27.3k µm²` & `lsu +4.1 ps / 0 DRC`，全片收敛至 `400` 颗纯 1RW 宏、`core_tile 260` 宏 / `~3.87 mm²`）**。
- **下一阶段待攻克瓶颈（1.0 GHz 零盲区 16 墙审计与 Wave 3/4 路线图）**：

| 方向 / 模块 | 当前状态与关键路径线索 | 优化方向 / 做完标准 |
|---|---|---|
| **Core `1.0 GHz` 提频攻坚（`ULVT=0` 零违例闭合 → Wave 5 选配 `ULVT=1` 冲 `1.25 GHz`）** | 基于 `87ac156` 16C `core_tile.ddc`（`WNS −0.8073 ns` / `CPL 1.4137 ns` / `~693 MHz`）已完成**全核零盲区 16 墙审计（`W1–W16`）**：① 全片 1RW SRAM 宏 `t_CK2Q = 0.335–0.407 ns`（64 颗 L2 Data 2c MCP `+0.537 ns` MET），**零 SRAM 物理底板**；② `l3_subsys` 已在 `1.000 ns` 100% 闭合（`WNS 0.00 ns` / `CPL 0.94 ns`）；③ 纯切 `SMIC12_ULVT=1`（实测 `ULVT/LVT = 0.752`）仅能推至 `~870 MHz`，必须先靠 RTL 拆平 `W1–W16`（合计预计 SPEC06 IPC 代价仅 `~0.10–0.15%`）；④ `EXP-104/105` 已提前减压 `bpu`（`−0.3156 ns`, `0/0` DRC）、`dcache`（`−0.7384 ns`, `38` 宏）与 `lsu`（`−0.7903 ns`, `0/0/0` DRC）并刷新归档主干模块 DC 基线 | **分三波并行推进（每波 4 条无文件重叠并行轨道）**：<br/>• **Wave 3（打掉全部 `−0.81..−0.79 ns` 访存/前端/LSU 顶棚墙，`~693 → ~800–830 MHz`）**：**W3-A `icache`**（`W1/W11/W12`：`invalidate` 与 `dc_req_valid` 解耦、`k1_mrr` 纯 FF 去 `hit` 泄露、`icache_fdip` 1 拍 `pk_hit_q`）；**W3-B `l2_cache`**（`W4/W16b`：`l2_bank→bop/bingo` 寄存 `ev_trig_q` + `l2_bop` 两级化 + 解耦 `l2_bid` Step 2.4 与 Step 6.1/6.2）；**W3-C `dcache+mem_route+ptw`**（`W5/W13/W16c/W3b`：预寄存 `st_swb_full`/`pick_oh`、`dcache_mshr` 去 `acc_e`/`rel_nf`、寄存 `dcache→ptw` 与 `fill→u_pf`、简化 `ptw` STLB 仲裁）；**W3-D `lsu+dtlb+exu`**（`W2/W3a/W9b/W10/W16a`：`dtlb→ptw` 寄存、DTLB 预存 `is_mmio`、`lp_l1` 并行化、寄存 `rawq vio_req_q` 与 `is_wb_q`、解耦 `mispred→rdy9`、单级 Radix-4 `div_core` + KS `mul_core`）。<br/>• **Wave 4（打掉后端控制与前送交付墙，闭合 `ULVT=0 ≥ 1.00 GHz`）**：**W4-A `prf+isu`**（`W6`）；**W4-B `dispatch+lp_mdp`**（`W14`）；**W4-C `rob+ren+ftq_ptr`**（`W8`）；**W4-D `front_head_fix+inst_fifo+ftq_pc+ibuf`**（`W7/W9a/W15`）。<br/>• **Wave 5（`1.20–1.30 GHz` 签核）**：Wave 3+4 合齐后单跑 1 次权威 16C `core_tile` DC（`ULVT=0` 确认 `≥1.00 GHz`），再叠加关键路径 `<5%` 选择性 `SMIC12_ULVT=1` 冲 `1.25 GHz` 并进入阶段 1 P&R 摸底 <br/>**（2026-12-18 实测更新，见 [EXP-106](exp/EXP-106-wave3-1ghz-timing.md)）** Wave 3 四路已在分支 `exp/wave3-1ghz` / `rtl/wave3-1ghz` 完成局部验墙（多个模块独立综合进入 `0.5~0.65 ns`）和集成门禁（`fm_gate 78/78`、Linux 26/26 等），但 SPEC06 `-0.95%`（`mcf -4.02%`），远超上文 `0.10~0.15%` 的预估，**尚未归因、未合入 `main`**。下一步：先只跑 `mcf/astar/omnetpp/xalancbmk` 归因（W3a 的 DTLB miss 多等一拍、W13B 的 `dcache→ptw` 响应多一拍为主要嫌疑）并做挽回，再决定合入方式，之后进 Wave 4，最后整核 Top DC |

## 待做：验证与对齐

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **接入 RISC-V 官方合规套件（ACT）与特权/中断对抗 Fuzzer（[PRIV_SPEC_HARDENING.md](PRIV_SPEC_HARDENING.md) Wave 3）** | 常规 Linux / SPEC06 / 普通随机程序存在合规偏置，难以撞出越权 CSR、WARL 保留编码、随机 `medeleg`/`mideleg` 及 `D09` 类跨拍精准中断窗口漏洞 | ① 接入 `riscv-arch-test`（ACT）及完整 `rv64mi/si/ui/um/ua/uf/ud/uc` 测试集，提供 `function-model` ↔ 原生 Spike ↔ `rtl/core_tb` 一键回归脚本并明确平台排除清单（如 PMP）；② 在 `rtl/tools/fuzz/` 新增 `priv_adversarial` Profile（含逐拍扫偏移异步中断注入），开 `sva_csr` 跑过 500/500 seed |
| **`core_top` 新增 `ifdef RVFI` 8 宽标准退休观测口（[PRIV_SPEC_HARDENING.md](PRIV_SPEC_HARDENING.md) Wave 4）** | 为未来接入 `riscv-formal`、商业 Formal 工具或平滑切换 Sail/Spike 权威参考模型提供标准解耦观测口，默认关闭对综合网表 0 影响 | 在 `core_top` 实现 `NRET=COMMIT_WIDTH=8` 的 `` `ifdef RVFI `` 退休信号组（含 `rvfi_csr_*`），补 Verilator `RVFI=1` 编译与提交流校验 smoke test |
| **LR/SC 遇异步中断的保留位对齐（R-7 根因）** | `lp_rsv.sv` 在 `sc` 推测执行时即通过 `sc_clr` 清零 `rsv_valid_q`，若随后异步中断冲刷未提交的 `sc`，`mret` 重执时 RTL 返回 1（保留失效），而 `function-model` 在 `refcpu_take_forced_interrupt` 未清 `reserve_valid` 返回 0，引发 Difftest 分歧（即 `08-risk-register.md` R-7 悬案） | 统一三仓口径：中断/异常冲刷时 RTL 与 `function-model` 同步清保留位（或 `sc_clr` 推迟至提交/非推测态），并用 `lr.d`/`sc.d` + 高频中断回归验证通过 |
| **逐条对比补全 AMO store 比较**（rtl V-12 剩余） | `SOC_TB_FM_STRICT=1` 已补齐 MMIO/跨字 store 数据及 18 个架构 CSR + 特权级对比（78/78 + 152/152 通过），仅剩 AMO 指令写回数据与字节使能未纳入 store 比较 | `tb/core/fm_check.h` 补齐 AMO 写回数据与字节使能对比，严格门禁通过 |
| **收敛 RTL vs `trace-model` 在 120/386 SPEC06 点上的对称周期微差异** | 全量 386/386 SPEC06 INT（10M+10M + 逐条 FM，~77.2 亿指令）已 **0 fail / 0 FM diff 全通**，12 项基准 geomean **`+0.00%`**，266/386（68.9%）实现 0-cycle 完全对齐；剩余 120 点（主要为 `458.sjeng` 0/27、`471.omnetpp` 1/25、`483.xalancbmk` 25/34）呈对称 `±` 周期微差（最大单点 `2.65%`） | 抽 1 个 `458.sjeng` 点做 commit-trace 定位首个分歧周期，确认原因并决定是否对齐至 386/386 0-cycle |
| 检查点窗口比 PMU 区间（`PMU_CMP=1`） | 检查点恢复程序在 RTL 与模型上耗时不同，按绝对周期切 PMU 区间会错位（从复位 140M 周期 Linux 完整启动已于 2026-12-01 EXP-075 实测全绿：1.257 亿指令 0 FM 差、279/279 PMU 区间一级事件全等） | 两边在恢复结束处对齐计数，`PMU_CMP=1` 通过 |
| 补齐剩余覆盖缺口、形式等价（CEC）与 toggle 覆盖率 | 已补 `rtl/sva/` 20 个功能覆盖点（100% 命中）、152 官方 `riscv-tests`、定向短测试（行覆盖 `96.44%` 时为 8 个，`programs/directed/` 现有 15 个）及 RV64GC Fuzzer；`ifdef SYNTHESIS` 两套写法已做形式等价（`rtl/docs/06-equivalence-policy.md` 第 4 节）；尚缺：① `front_fetch_buf` 等降深度模块的 Yosys CEC / 等价测试；② 集群全量 `--coverage-toggle`（`SOC_COV=all`）与 26 窗 Linux 下的 `SOC_SVA=1` 回归；③ `dcache_resp` `fwd_st`/`fwd_st_full` 与 `lp_ldq_ent` `L2_WBP` 覆盖 | 接入 Yosys CEC 形式等价并上远程计算集群跑 `SOC_COV=all` + 夜间万级 seed Fuzzer 扫雷 |
| 扩大 gate（加入 `float_test` / `memory-stress` 等长程序） | 现有 78 个 gate 程序最长仅 ~41 万周期 | `float_test` 及更长定向程序进入常规门禁 |
| **扩展评测集与 F/D 性能标定（`SPEC06-FP` 尾项收口）** | **PolyBench/C FP64 `10/10` 与 `SPEC17-Rate` `23/23`（INT-Rate 124 点 + FP-Rate 170 点）已全部就绪并投入日常评测**；当前仅剩 **`SPEC06-FP` 最后 `3/17` 个基准**的原生 v5 `.gz` 切片正在集群收口 | 收齐 `SPEC06-FP` 剩余 `3/17` 基准的 `jobs95*.txt` 切片与 `trace-model` 基线 IPC，记入基准文档并用于标定 FP 队列/延迟/STD 数据口 |
| **探索 Lean 4 形式化协议规格与 AI 证明闭环（试点）** | Markdown 文档易有自然语言留白与漂移，动态仿真也难穷举多事件同拍并发 corner case；Lean 4 可为 AI 协作提供零幻觉数学门禁，但应分层落地（Lean 证抽象协议不变量、SVA 桥接真实 RTL），避免引入第四套全核周期模型与 Spec-to-RTL 断层 | ① 选 1 个高并发协议试点（优先 LSU Forwarding/Replay/LR-SC 或 Rename/FreeList/ROB 冲刷恢复），用 Lean 4 写出可执行规格并完成零 `sorry`/零未审 `axiom` 不变量证明；② 落地至少一项联动：导出边界测试向量反打 `function-model`/`rtl`，或将证明过的不变量下沉为对应 RTL 的 SVA 断言；③ 输出证明维护成本与 ROI 结论，决定是否推广 |

## 待做：微架构与 RTL 设计演进

| 事项 | 为什么 | 做完的标准 |
|---|---|---|
| **后端窗口 G1：压缩 ROB `256×2` + `PRF=384` + `FTQ=96/128`** | [EXP-107](exp/EXP-107-be-window-g0.md) G0 显示 `FTQ=64` 限制了 `ROB>256`，压缩 ROB 等效约 428 项且不改 `rob_idx` 位宽，`PRF=384` 卡在 9 位索引内；扩 `IQ_LD/IQ_STA`、`MSHR`、`STQ` 不划算 | 用 4 组配置（`C-ROB 256×2` Policy 2 / 3 × `FTQ=96/128`）跑 SPEC06 386 + SPEC17 INT 124 定版，通过 G2 后再落 RTL；RTL 必须 uop 粒度提交；与 Wave 4 的 `rob` 退休切拍、`ftq_pc` 头缓存一起规划 |
| **Verilator `core_tb` 批处理仿真（`K=8`）与 `trace-model` 加 `-flto`** | 实测 `core_tb` 热代码 11 MiB，宿主机 Frontend Bound 55–82%；用后处理脚本按相位批处理 `K` 个实例，16 核集群吞吐 `3.0×~3.8×`（bit-exact 已验证），完整 PGO 仅 `1.68×`；`trace-model` 热代码 1 MiB 装得进 L2，批处理反而慢 `6.6%~16.3%`，但 `-flto` 快 `5.4%` | 把批处理接入 `linux26`、RTL SPEC 与 `fm_gate` 分桶（约 300 行，不改 RTL）；`trace-model` 构建加 `-flto`；可选 `CORE_PGO=1` |
| **BPU 饱和命中免训练（Train-Skip）+ FTQ 8 路 Commit 读口压缩至 1–2 路** | 实测 `core_tile` 中 `ftq_pc` 面积 `26.6k µm²`（组合逻辑 `17.5k µm²` 含 8 路 commit 窗口与 64b 加法）且 `back_top → front_top` 拖出 `>1,100` 根 commit PC/target/meta 跨界宽总线，真实硬件唯一消费者仅是 BPU 训练；但每拍 8 条提交指令平均仅 ~1 条分支，且其中 ~70%–85% 在预测时已处于高置信度饱和态，FTB1/ExTAGE/BackTAGE 仍无条件拉写口抢 1RW 带宽与耗电（目前仅 SC 做了 `sc_need_upd` 过滤） | ① 在 `trace-model` SPEC06 386 上实测两条方案：A（零污染）：预测 S2/S3 预标 `1-bit can_skip_if_correct` 存 FTQ，BRU 仅在 `mispred \|\| !can_skip` 时置 `need_train`，在 FTQ 退休 / ROB 出口压缩至 **1–2 路**读 `ftq_pc`/`ftq_meta` 送 `u_brq`；B（激进）：BRU 2 路执行完直接过滤入队（对比直接写回污染 vs 小型 `rob_idx` BOB）；② 量化 IPC、BPU 1RW 写次数降幅（为缩 FTB1/TAGE bank 数铺路）及 `ftq_pc` / 跨界走线面积收益，择优落 RTL（顺带评估长期让 TAGE 训练不依赖 FTB 槽位） |
| **重定向后的提前读数断档：把重启所需信息存进检查点** | `EXP-102`（AFTB-4K）与 `EXP-104`（Smart-uFTB Compact 2-Slot `32×8w` + `EXCL3`）已大幅补齐稳态与冷块的 S0 预测，但重定向后头两块仍拿不到 3-block ahead 读数，只能靠 uFTB 猜、S2 用 `self0` 补救。Seznec RR-2825 第 6 节：乱序单取指下把"没走的那条路"（AaT / AaN）和当时的方向预测存进分支检查点，误预测后不增加代价 | 评估在 `rf_rec` 检查点里加存重启后头两块需要的提前信息（TAGE / ITT 行，或能直接算出这两块的信息）的收益与检查点宽度代价；先量 "重定向后也有读数" 的理想情况 |
| **每拍两块（Zen 5 式）的前提** | 同一套"提前几块"要么换带宽，要么换时序：Seznec 第 5 节的双取指用法（brainiac）是 A 预测 C、B 预测 D、一拍出两个地址，图 4 里读表加选择在一拍内完成，不掩盖 SRAM 延迟；第 6 节的单取指用法（speed demon）才是用提前来掩盖读表延迟，即现行设计的目的。Zen 5 的 "2-ahead" 是前一种：两条每拍 32 B 的取指管线各喂一个 4 宽译码簇、op cache 双口、L1 BTB 16K 项、每拍两个跳转（AMD 未公开内部流水级数）。两者都要就是"每拍两块 + 4-block ahead"，索引更旧、重定向后断档 4 块。论文实验（SPEC92、理想 I-cache）：8 宽下每拍两块比一块快 20–40%，三块以上无收益；EXP-049 实测 `FE_PAIR` 只有 +0.9% | 顺序：先评估重定向重启断档（上一行），再加宽取指与译码（两个独立取指口、两个 4 宽译码簇），最后才是 BPU 每拍两块；动手前先在模型里量"每拍两块、预测全对"的上限。EXP-051 的 2-taken 旧实现（同页、B 口读第二块）已在清理 C 删除，按新结构重做 |
| **DCache S1/S2 随 `rob_ptr` 冲刷并移除 LDQ `epoch`** | 当前靠 per-port `epoch` 过滤在飞 DCache 陈旧响应（已在 `lp_core.sv`/`lp_ldq.sv` 补齐），后续若扩大 LDQ/重发深度需担心 `epoch` 位宽回绕 | DCache S1/S2 流水级携带 9-bit `rob_ptr` 并在 `flush_br`/`flush_all` 时直接作废年轻查询，移除 LDQ `epoch` 字段与比较逻辑，通过全量门禁与 SPEC06 回归 |
| **访存依赖 PMU 计数器补齐**（原“后端 TMA 刷新与访存依赖计数器”） | `docs/PMU.md` 第 7 节已同步至当前 `main` 全量 386/386 点 `PMU=1` 数据；但 PMU 仍缺少访存违例次数、load 因等待表而等的周期、“等了但其实不冲突”的次数，访存依赖预测的损失看不出来 | 加这几个事件（模型先做，RTL 按 PMU 分工决定），并补入 `pmu_events.def` 与 `pmu_report.py` |
| **PRF 写口分 Bank / 定制 RF 宏（Phase 3，可选）** | **Phase 1（EXP-079）与 Phase 2（EXP-092）已完成**：`EXP-092` 砍 64 项 `IQ_BR` 并落地 RR 级 `4-Bank × 3R/bank` 分 Bank INT PRF（12 个 `64:1` 读口 + 纯 FF `wbbyp` + 2D 预译码），真实 DC `prf` 面积 `173.85k → 113.27k µm²`（**−34.85%**）、CPL `0.69 ns`（快于 `isu`），6 模块 Tier 1 净省 **−28.03%（−175.8k µm²）**，SPEC06 386 仅 `−0.36%`。读口砍半后 `u_write_arb`（`256 × 11:1` 写 mux，**`34.36k µm²` / 占 `prf` 30.3%**）成为 `prf` 第一大面积项 | 若继续压后端面积或迁移至真多口 SRAM/RF 宏，可探索写口 `4-Bank × 2W/bank` + WB 级小型 per-bank skid buffer（预计再省 `~20–24k µm²`），先用 `trace-model` 在 SPEC06 386 上量写冲突率与 skid 深度 |
| **后端的理想上限实验（排优先级用）** | 后端方向候选多（值预测 LVP、更多预取器；访存依赖预测已在 EXP-077 完成上限测量与 512 项 Store Sets 落地），没有统一的上限数据；模型的 trace bridge 有每条 load 的真实值，做理想实验便宜 | 在模型里各做一个理想版本并在 SPEC 上比：L1 缺失 load 的完美值预测；完美预取（或 L1 缺失全变命中）。LVP 预测错要冲刷（28–52 周期），需 99% 以上置信度，重点看指针追逐型（mcf、omnetpp）；常规步长/空间预取器已有 Timely-Berti + BOP/Bingo（EXP-043/048/103），剩余收益主要在不规则访存（时间相关一类预取器）。按上限排序后再定做哪个 |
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

- **清理过期平台头文件副本**：`ttg_cfg_pkg.sv` 已收敛为仅导出 173 个 RTL 活跃常量并去掉 `lint_off UNUSEDPARAM`；尚余 `rtl/tb/core/platform/include/config.h` 旧副本待核对清理。
- **死代码与过期注释清理**：`rob.sv` `pf_inst` 有一路恒 0；LLC `hz_wctx`/`hz_wresp`；`mem_route` 读主口 2（`UNCORE_LSU_R`，接死但仍计入 `NR = 4`，删掉会改轮询顺序，留到改互连时做）；`fp_pkg` 的 rv32 注释；`core_top.sv` 头注释还写"8->16 lane widening"、`core_front2back` 做 no-taken cut（都已不成立）；`axi_cpu_port_chan` / `core_tile` 的"16 tick"注释要按现行分频核对。
- **可选架构清理**：`RealLsu` 3 个 SSA 展开文件手写化。
- **RTL 文档补全**：全模块压到 ≤100 层后补齐 `rtl/docs/DEPTH_OPT.md`，清理各 `rtl/docs/modules/*.md` 末尾的“未核对”项，核对 `pmu`/`common` 的 `area` 字段。
- **未决定是否合入的历史探索**：`exp/sdip`（EXP-026），如需重启须在当前 `main`（2 GHz 口径）上重测。（原 EXP-025 循环预测器已以直址 64 项 `LoopPredHw` 合入 `main`〔`EXP-101`〕。）
