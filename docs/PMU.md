# PMU：性能监控单元（EXP-013，已合入 main 2026-11-07）

分两层，共用一张事件表：

| 层 | 放在哪 | 能做什么 | 不能做什么 |
|---|---|---|---|
| **硬件 PMU** | rtl `rtl/pmu/`（计数器块 + HPM CSR），事件由核内已有信号产生 | 每个事件是“某个信号每拍加几”；64 位计数器；软件能读；顶层 TMA 一、二级只靠这些计数器就能算 | 看不到“是哪条指令”；计数器个数有限（8 个可编程 + cycle/instret） |
| **trace-model 分析层** | trace-model `back-end/Pmu*.cpp`、`scripts/pmu/pmu_report.py` | 同样的计数器（全部同时计）+ 谁堵住了提交的逐 PC 画像、直方图（每拍提交数、ROB/LDQ/STQ 占用、未完成缺失数）、按时间的相位曲线 | 不是硬件，不能随 RTL 上芯片 |

事件表 [trace-model `include/pmu_events.def`](../trace-model/include/pmu_events.def)（2026-11-28：93 个事件，其中 27 个标 `// model-only`，RTL 生成器跳过，所以 RTL 事件总线 `PMU_NUM_EV` = 66；本文最初写的 52 个事件已过时）是**唯一来源**：trace-model 的事件向量、RTL 的 `pmu_ev_pkg.sv`（`rtl/scripts/gen_pmu_pkg.py` 生成）、分析脚本都读它，事件号在三处含义相同。

## 1. 事件与 TMA

槽位 = dispatch 级的 `DECODE_WIDTH`（8）个槽，每拍每个槽恰好落进一个桶（每拍 `PMU=1` 检查这个恒等式，违反次数打印在报告里）：

```
slots = SLOT_FIRE + SLOT_KILLED + SLOT_FE_EMPTY + SLOT_BE   （SLOT_BE = 下面各 SLOT_BE_* 原因之和）
```

- 派发出去的（FIRE）：最终提交的是 Retiring（`INSTRET`），没提交的是 Bad Speculation 里的“错误路径工作”（`FIRE − INSTRET`）。
- 本拍被冲刷/误预测杀掉的有效槽（KILLED），以及重定向之后到第一条指令到达 dispatch 之前的空槽（`FE_RECOV_MISPRED/FLUSH`）也算 Bad Speculation。
- 重命名在等空闲物理寄存器（`SLOT_REN_NOPREG`）或 IDU 在等空闲分支标签（`SLOT_IDU_NOBRTAG`）时的空槽是 **Backend Bound**：指令已经取到，卡在一个要等提交 / 分支解决才释放的后端资源上（Intel 把分配阶段的资源停顿也算后端）。这两个事件属于 `SLOT_FE_EMPTY`（RTL 一级事件看不到原因），优先于 ICache / ITLB / 其他原因判定（2026-11-19 起；之前叫 `SLOT_FE_OTHER_NOPREG / _NOBRTAG`，算在取指带宽里，所以旧报告的 Frontend 偏大，如 SPEC06 均值 48%，其中 16 个百分点是这一项）。
- 其余空槽是 Frontend Bound：ICache 缺失 / ITLB 缺失（取指延迟），其余（取指宽度、taken 分支气泡）是取指带宽。空槽的拆分逐拍检查：`FE_EMPTY = RECOV_* + REN_NOPREG + IDU_NOBRTAG + FE_ICACHE + FE_ITLB + FE_OTHER`。
- 第一个被后端拒绝的槽起，该拍所有剩下的槽都是 Backend Bound（和 Intel 的做法一样），原因取第一个挡住它的资源：ROB 满 / ROB 头是冲刷类指令 / CSR-AMO 串行化 / LDQ 满 / STQ 满 / IQ 满。
- Backend Bound 另有“看 ROB 头”的第二种切法（`SLOT_BE_HEAD_*`）：最老未完成指令是 L1D 缺失的访存、普通访存、非访存，或者头已完成（提交带宽 / ROB 行粒度限制）。访存 = Memory Bound，其余 = Core Bound。

事件分组（完整列表和含义见 .def）：`cyc`/`commit`（INSTRET、按类型提交数、已提交的误预测按 BR/JALR/RET 分）、`slot`（上面的桶）、`flow`（误预测重定向、冲刷分类、恢复中的周期、mov 消除）、`front`（ICache/ITLB）、`mem`（L1D 命中/缺失、未完成缺失数用于 MLP、预取）、`occ`（ROB/LDQ/STQ 占用逐拍累加，平均占用 = 事件/周期）。

## 2. 硬件 PMU（rtl `rtl/pmu/pmu.sv`）

```
事件总线 ev_inc[66][8] ──► mcycle  ┐  +ev[CYCLES]
                          minstret │  +ev[INSTRET]
                          HPM 3..10│  各自 mhpmevent 选一路（66:1 × 8 位）+ 64 位加法器
CSR 口 (addr, wen, wdata, prv) ◄──►  mcountinhibit / mcounteren / mhpmeventN / 计数器高低半 / user 影子
```

- 总线：每个事件一条 `PMU_INC_W`（8）位的通道，值 = 这拍的增量；事件号 = 通道号；`mhpmevent[7:0] = 事件号 + 1`（0 = 不计数，RISC-V 惯例）。
- 标准 CSR 地址：`mcycle/minstret/mhpmcounter3..10`（0xB00/B02/B03..，高半 0xB80..）、`mhpmevent3..10`（0x323..）、`mcountinhibit`（0x320，位 0 CY、位 2 IR、位 3+k HPM k）、`mcounteren`（0x306）、user 只读影子 `cycle/instret/hpmcounter`（0xC00..，非 M 态由 mcounteren 放行）。写和同拍增量冲突时写赢；写 mcountinhibit 之后计数立刻停。
- 没有溢出中断（64 位，用不着）。没有 `time`。
- 面积：每个 HPM 约 64 个触发器 + 8 个事件选择位 + 一个 66:1 的 8 位选择器 + 64 位加法器；整个 PMU（8 个 HPM）约 750 个触发器。**还没综合**，数字是估计。
- 验证：`tests/pmu/run.sh`——对 C++ 模型做 30 万拍随机（随机事件增量、随机 CSR 读写、M/非 M 特权、跨 32 位进位），逐拍比较 hit/illegal/rdata，最后比较全部计数器；`PMU_TB_MUTATE=1` 故意改坏模型，必须报错（已确认能抓到）。lint 干净。

### 状态

`pmu` 计数器块完整、测过；tier 1 事件总线已接进 `core_top`（第 4 节）；**计数器块还没接到 CSR 单元**，所以软件读不到计数值，目前只有测试平台能读事件总线做对齐。

## 3. trace-model 分析层

```bash
PMU=1 build/simulator prog.bin                      # 打印计数器表 + TMA + 衍生指标（MPKI、MLP、占用……）
PMU=1 PMU_OUT=out/dhry PMU_INTERVAL=5000 build/simulator prog.bin   # 另写 4 个 CSV，每 5000 拍一行相位曲线
python3 scripts/pmu/pmu_report.py out/dhry --elf prog.elf           # 谁堵住了提交 / 误预测热点 / 相位
```

- 默认开（2026-11-19 起；`PMU=0` 关掉，关掉时不采样、不打印）；开关与否周期数逐个相同（见第 5 节）。检查点模式只统计测量窗口（预热结束或前门恢复的 mret 处清零）。
- 输出：`<prefix>_events.csv`（全部计数）、`_hist.csv`（直方图）、`_pc.csv`（逐 PC：提交数、做最老未完成指令的周期数、其中等 L1D 缺失的周期数、因它丢掉的 dispatch 槽数、误预测数）、`_series.csv`（区间增量）。
- `pmu_report.py` 把逐 PC 汇总成：堵塞最多的指令（带符号）、按指令类型、按代码页、误预测热点（前 1/5/20 条分支占多少）、相位表、直方图。
- 与旧的 TMA（2026-11-02 随统计套件删除，在 `488efe8^`）的区别：旧版逐项重复计数且口径随便（例如 IQ 是兜底桶）；新版恒等式严格成立、每个事件都是“一个信号每拍加几”、可以原样搬进 RTL。

## 4. RTL 接线：只做简单的一档（tier 1）

分工：**RTL 只做硬件简单、不用大改端口的事件，TMA 一级必须有；二级能顺手就做；“哪个队列满 / 谁堵住 / 逐 PC”这类细粒度只在 trace-model。**

RTL tier 1（`rtl/pmu/pmu_ev_core.sv`，`core_top` 里实例化，事件总线 `pmu_ev_inc` 给测试平台读）共 18 个事件，名单写在 `pmu_events.def` 开头：

| 组 | 事件 | 信号来源 |
|---|---|---|
| 周期/提交 | CYCLES、INSTRET、COMMIT_LOAD/STORE/BRANCH/JUMP、CYC_COMMIT_ZERO/FULL | 提交口的 valid + type（`rob_commit_*`），中断拍不算（新增 `rob_bcast_interrupt` 输出口）；AMO 同时算 load 和 store |
| 重定向 | BR_MISPRED、FLUSH_EXCEPTION、FLUSH_OTHER | `dec_bcast_mispred`（分支解析广播）、`rob_bcast_flush/exception` |
| **TMA 一级** | SLOT_FIRE、SLOT_KILLED、SLOT_FE_EMPTY、SLOT_FE_RECOV_MISPRED/FLUSH、SLOT_BE、CYC_RECOVERING | dispatch 新增输出 `slot_valid`（阶段寄存器里每槽是否有指令），`back_top` 导出 `dis2rob_dis_fire`；恢复状态是 2 个触发器 |

一级公式（全部由这些计数器算出）：Retiring = INSTRET；Bad Speculation = (FIRE − INSTRET) + KILLED + RECOV_*；Frontend = FE_EMPTY − RECOV_* − REN_NOPREG − IDU_NOBRTAG；Backend = SLOT_BE + REN_NOPREG + IDU_NOBRTAG（后两项是 trace-model 独有的事件：RTL 要算对，需要把重命名 / IDU 的停顿原因接出来，目前 RTL 的一级图里它们仍在 Frontend）；总槽 = 8 × CYCLES。其中 `SLOT_BE`（后端拒绝的槽，从第一个没发射的有效槽起到最后）在 RTL 里只有总数，trace-model 里拆成 ROB 满 / IQ 满 / LDQ / STQ / 冲刷等待 / 串行化，并且这些子项的和等于 `SLOT_BE`。

**二级只拿现成的**：Bad Speculation 里“误预测恢复 vs 冲刷恢复”是免费的（上表）。需要 ICache/ITLB（取指延迟 vs 带宽）、ROB 头状态（Memory vs Core）、LSU 队列状态的二级拆分，要给 icache/rob/lsu 加输出端口，**暂不做，只在 trace-model**（`SLOT_FE_ICACHE`、`SLOT_BE_HEAD_*` 等）。其余 trace-model 独有的事件（前端、访存、占用、按类型的误预测）同理。

趁手可补的二级（需要新端口，以后按需）：ROB 满（`rob2dis_ready` 已进 dispatch）、冲刷等待（`rob2dis_stall`）。

验收：`scripts/pmu_parity.sh <prog.bin>` 跑 RTL SoC 测试平台（`SOC_TB_PMU=1`，在测试平台里对总线逐拍累加）和 trace-model `PMU=1`，**tier 1 的 18 个事件总数必须逐个相等**。

### 软件可见性：一个要先决定的约定

现在 function-model、trace-model IDU、RTL CSR 都把 `mcycle/minstret/mhpm*/mcountinhibit/mcounteren` **当作不存在**（访问 → 非法指令，OpenSBI 靠这个探测并关闭相关功能，见 `Idu.cpp` 里 `is_known_csr` 的注释）。让软件读到计数器 = 改 ISA 约定：

1. function-model 要实现这些 CSR（计数值与周期有关，function-model 没有周期）→ 逐条对比对这些 CSR 读要用 RTL 值覆盖（Spike 那边已有 `force_sync` 类似机制）。
2. OpenSBI/Linux 探测到计数器后行为会变（可能打开 perf 相关路径），Linux 26 段重新跑。
3. trace-model IDU 的 `is_known_csr` 加这些地址。

建议先**不做**软件可见：用测试平台直接读总线做 RTL 对齐（第 4 节验收），软件可见作为单独一步（需要你决定要不要改这个约定）。

## 5. 已验证

| 项 | 结果 |
|---|---|
| 关闭时周期不变 | dhrystone 161,183、coremark 251,535、mcf 检查点 sp0（10M+10M）27,764,655 周期，与 main 的 `build/simulator` 逐个相同；`PMU=1` 时也相同（计数只读信号；mcf 点 `PMU=1` 慢约 2%）。合入前在提交后的代码上复验：trace-model gate 63/63（PMU 关、开）、RTL fm_gate 67/67（预取开、关）、Linux 13 段 13/13、lint 0 警告（见 MAIN_RECORDS）；没跑 SPEC 全量 |
| 恒等式 | dhrystone、coremark、mcf 检查点（10M+10M）：违反 0 次；`INSTRET` 等于 `commit_num`（检查点模式停在拍中间，最多多计 COMMIT_WIDTH−1 条） |
| 顺带发现的缺陷 | `RealLsu::load_miss_mask` 用 `uint64_t` 掩码和 `1ULL << rob_idx`，ROB 有 128 项：rob_idx ≥ 64 的缺失标记丢失/移位越界。它只喂旧的 TMA 元数据（不影响周期），已改成 `bitset<ROB_NUM>` |
| RTL 计数器块 | 30 万拍随机对模型，0 不一致；变异检查有效；lint 干净 |

## 6. 已知口径与限制

- `DC_LD_HIT/MISS`、`PF_*` 目前取自 L1D 的模型内统计结构（`g_pf_stats`，每拍取差值），RTL 对应要用同一个 stage-2 条件；只统计 LSU 的首次（非重放）访问。
- 恢复（recovery）气泡用“重定向 → 第一条有效指令到达 dispatch”近似，没有区分取指流水线的深度。
- `ICACHE`/`ITLB` 归因是看空槽出现这拍前端有没有在处理缺失，缺失发生得早、队列还有存货时会把一部分延迟记到“其它”。
- 没有 L2/LLC/DRAM 级的计数（trace-model 里 LLC 和 DDR 的事件还没引出）；Memory Bound 目前只分到 L1D 缺失 / 其它。
- 逐 PC 画像把等待记在“最老未完成指令”身上，不做关键路径分析；多条指令并行等待时只算最老那条。

## 7. SPEC06 INT 全量 TMA（386/386 SimPoint 加权，10M 预热 + 10M 测量，2 GHz，2026-12-21）

数据来源：当前 `main`（**[EXP-116](exp/EXP-116-wave4-4e-1ghz-prf-recf.md)** Wave 4 `W4-A/B/C/D` 时序攻坚 + Wave 4E `Rec-F` `4B×4R` INT PRF 与 `AGU5/STD2` 分区低深度去重，叠加 `EXP-109` / `EXP-106` / `Zicond`，`trace-model @ 8d9fbae`（含 `8efd1aa`），2 GHz，3 级全真 1RW Cache），全量 386/386 点 `PMU=1` 原始 CSV（归档 `res_w4e_full_rec_f_4b4r_agu`），由 `python3 trace-model/scripts/pmu/spec_tma_weighted.py --detail --strict --base-label "main(40c768d)" <sp_dir> res_main_w3_exp109_zicond_386 res_w4e_full_rec_f_4b4r_agu` 直接出表（每轮合入凡改了模型时序并跑 SPEC06 386 点时顺手刷新，`scripts/doc_lint.py` 自动检查是否落后于 `MAIN_RECORDS.md`）；**386/386 点三项槽位恒等式（总槽、`FE_EMPTY`、`SLOT_BE`）违反均为 0 次**。

口径严格按第 1、4 节（含 `f26021f` 修复后的 `SLOT_REN_ROBFULL` 与 `SLOT_REN_NOPREG` 拆分）：`SLOT_REN_NOPREG`（`noPR`）、`SLOT_REN_ROBFULL`（`ROB`）与 `SLOT_IDU_NOBRTAG`（均值 `0.00%`）计入 **`BE`**，不计入 `FE`；因此 `Ret + BadSp + FE + BE = 100.0%`，`fLat + fBW = FE`，`noPR + ROB + IQ + LDQ + STQ + (flush_wait+serial 均值 0.45%) = BE`；`Mem/L1m/Core` 仅拆分 `SLOT_BE`（不含 `noPR`/`ROB`）。

```
benchmark         IPC |   Ret BadSp    FE    BE | mispr wrong |  fLat   fBW |  Mem  L1m Core | noPR  ROB   IQ  LDQ  STQ | brMPKI L1dMPKI iMPKI  MLP
400.perlbench    4.00 |  50.1  10.5  19.7  19.7 |   4.8   5.3 |   2.7  17.0 |  2.4  1.0  2.7 |  0.0 14.6  4.0  0.0  0.6 |    1.1     6.8  0.64  2.2
401.bzip2        2.82 |  35.2  32.5  18.2  14.1 |  15.0  16.2 |   0.0  18.2 |  6.9  3.3  3.1 |  0.1  4.0  7.9  0.0  1.7 |    6.3     9.0  0.01  3.3
403.gcc          2.78 |  34.7   7.7  18.7  38.9 |   3.8   3.6 |   1.6  17.1 | 26.3  8.5  4.0 |  0.0  8.6 12.4  0.0 17.3 |    1.4    12.7  0.47  4.1
429.mcf          0.70 |   8.8  18.3   8.8  64.1 |   7.3  10.4 |   0.0   8.7 | 52.2 40.7  4.2 |  0.0  7.7 52.3  0.0  3.6 |   11.1   139.9  0.01  8.2
445.gobmk        2.71 |  33.9  32.5  22.2  11.3 |  17.4  13.7 |   1.4  20.8 |  3.5  1.4  2.0 |  0.0  5.9  4.5  0.0  0.6 |    7.4     4.4  0.52  2.5
456.hmmer        6.24 |  78.0   7.0   6.2   8.7 |   1.9   4.9 |   0.1   6.1 |  0.8  0.2  6.2 |  0.0  1.7  6.4  0.0  0.0 |    0.3     1.0  0.01  2.1
458.sjeng        2.85 |  35.6  24.8  22.6  17.0 |  13.7  10.1 |   0.3  22.2 |  0.8  0.1  1.2 |  0.0 15.0  1.6  0.0  0.1 |    5.5     2.0  0.11  1.8
462.libquantum   2.47 |  30.9   0.5  13.0  55.7 |   0.2   0.2 |   0.2  12.8 |  9.4  8.7  2.8 |  0.0 43.4 11.7  0.0  0.0 |    0.1    24.1  0.07 10.6
464.h264ref      5.10 |  63.7   5.7  12.4  18.1 |   3.0   2.4 |   0.5  11.9 |  5.7  1.3  4.6 |  5.0  2.8  6.0  0.0  3.9 |    0.7     3.7  0.08  2.6
471.omnetpp      1.21 |  15.1  11.8   9.9  63.2 |   5.1   6.4 |   0.9   8.9 | 14.7 12.5  1.6 |  0.0 47.0 12.6  0.0  3.2 |    3.4    38.2  0.15  4.4
473.astar        1.46 |  18.3  46.3  24.7  10.8 |  23.0  21.6 |   0.0  24.7 |  1.8  0.9  1.1 |  0.0  7.8  2.4  0.0  0.1 |   16.5    23.4  0.02  3.6
483.xalancbmk    2.79 |  34.9   7.6  14.0  43.5 |   3.5   3.8 |   1.9  12.1 | 14.0 10.1  9.7 |  0.0 19.8 23.1  0.0  0.2 |    1.3    28.8  0.29  5.5
Mean / Geomean   2.52 |  36.6  17.1  15.9  30.4 |   8.2   8.2 |   0.8  15.0 | 11.5  7.4  3.6 |  0.4 14.9 12.1  0.0  2.6 |    4.6    24.5  0.20  4.3
(main(40c768d))  2.52 |  36.5  17.1  15.9  30.5 |   8.2   8.2 |   0.8  15.1 | 11.5  7.4  3.6 |  0.4 14.9 12.1  0.0  2.6 |    4.6    24.5  0.20  4.2

columns (% of 8*CYCLES slots):
  Ret/BadSp/FE/BE = level 1 (sum = 100.0%); mispr = mispredict recovery bubbles, wrong = wrong-path dispatches (both in BadSp; killed = 0.65%);
  fLat = ICache+ITLB miss bubbles, fBW = other frontend bubbles (fLat+fBW = FE);
  Mem/L1m/Core = SLOT_BE split by ROB head (does not include noPR/ROB);
  noPR/ROB/IQ/LDQ/STQ = BE split by blocking resource (noPR = SLOT_REN_NOPREG, ROB = SLOT_REN_ROBFULL; flush_wait+serial = 0.45%).
```

读法与关键变化：
- **合前 `Wave 3/3E + EXP-109 + Zicond main (40c768d)` → 组合 `Wave 4 + Wave 4E (Rec-F)`**：全量 386/386 点 Geomean IPC **`2.5186 → 2.5207`（`+0.08%`，完全挽回 Wave 4 初版 `−1.90%` 回退并反超 `main`！）**，官方 SPECint2006 `/GHz` 分数 **`16.187 → 16.201 /GHz`**（新 GCC 15 + Zicond 446/446 **`2.4650 → 2.4667`，`17.990 → 18.002 /GHz` 首破 `18/GHz`！**）；`Ret 36.5% → 36.6% (+0.1 pp)`、`FE 15.9% → 15.9% (−0.1 pp)`、`BE 30.5% → 30.4%`、`MLP 4.2 → 4.3`；核心受益程序 **`456.hmmer +2.59%`**（IPC **`6.08 → 6.24`**，`Ret 76.0% → 78.0%`），`PRF_BANK_CANCEL` 较 `main` 降 `29.0%`（`28.0M → 19.9M`）。
- **关键工程突破**：Wave 4 清除 `ftq_ibuf`/`rob`/`ren`/`dcache_pf`/`dispatch`/`isu`/`lsu` 多处核心墙，Wave 4E `Rec-F` 用 `4B×4R` + 17 个低深度比较器（较 `main` 171 个减 90%）消除 `4B×3R` 无跨 uop 去重的银行冲突；同时根治 `s19` DTLB `fault_pending` 活锁、`s10` `bpu.sv:227` `replay_read` 竞争与 `core_tb.cpp` 过期 `FPR UP` 位偏移。
- **当前剩余主要瓶颈**：后端 `BE` `30.4%`（`ROB 14.9%` + `IQ 12.1%` + `STQ 2.6%`，其中 `mcf IQ 52.3%` / `omnetpp ROB 47.0%` 受不规则指针追逐访存主导，`gcc STQ 17.3%`）；`BadSp` `17.1%`（`astar 46.3%` / `gobmk 32.5%` / `bzip2 32.5%`）；前端 `FE` `15.9%`（`fBW 15.0%`）。
- **满带宽型**：`hmmer`（IPC `6.24`，`Ret 78.0%`）与 `h264ref`（IPC `5.10`，`Ret 63.7%`）受 8 宽后端与读口吞吐约束显著。
