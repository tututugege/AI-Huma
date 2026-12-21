# AI-Huma

AI-Huma 是一个开源的 `rv64gc` + `Sv39` 乱序 RISC-V CPU 设计项目，采用“人定方向与验收标准，AI 完成探索、实现与验证”的协作模式。

项目包含功能模型（`function-model`）、周期精确时序模型（`trace-model`）与可综合 SystemVerilog 实现（`rtl`）三套代码，在 `main` 分支上三者逐条指令行为一致、逐程序周期完全对齐，并已完成 Linux 启动与 12nm 商用工艺（含真实 1RW SRAM 宏）整核综合评估。

## 微架构概览

![AI-Huma RV64GC + Sv39 Out-of-Order Microarchitecture](docs/assets/ai-huma-uarch.svg)

AI-Huma 核心为 **8 宽超标量乱序处理器**，支持 `RV64GC`（含 `Zba/Zbb/Zbc/Zbs/Zicond`）与 `Sv39` 虚拟内存；全片 400 颗存储宏均采用严格同步 1RW 12nm 商用工艺 SRAM（`core_tile` 260 宏：`bpu` 126 + `icache` 16 + `dcache` 38 + `ptw/L2 TLB` 4 + `l2_cache` 76；`l3_subsys` 132 宏；`soc_sram` 8 宏），顶层划分为 `clk_core` 域的 **`core_tile`** 与独立 `clk_uncore` 域的 **`l3_subsys`**：

- **前端（FDIP，3-Block Ahead）**：
  - 均衡 4 级块级分支预测器（`S0→S1→S2→S3`，126 颗纯 1RW 宏）：**BTB-X + 3-Block Ahead FTB-4K + Smart-uFTB**（S0 **Compact 2-Slot `uFTB-256` `32×8w` + `EXCL3` 2-bit SRRIP** 与 **AFTB-4K 8-Way 1-Bank**〔12 颗 `512×72` 宏〕按 `AFTB_PRIO` 双轨并行评估，含 `C1→W1` 在途旁路 + 12-bit 压缩偏移 + `FarHi-16` + 8K 主 FTB + `carried` slot-3 抢救）+ **Skew-TAGE** + Block-ITT + RAS + **Compact SC**（8 颗宽 1RW 宏、3 级 0-CAM RMW）+ **BackTAGE 4t**（8 颗宽 1RW 宏、`L={80,180,360,700}`）+ **直址 64 项 `LoopPredHw`**（0 CAM/LRU）+ S3 原地 `sc_patch` 回填 **64 项 Unified FTQ**（含 `pd_head` 单项寄存缓存与 8+8 空旁路加速）。
  - **64 KiB 4 路 VIPT 1RW I-Cache**（16 颗 `256×140` 宏）+ 8 项 PLRU L0 ITLB / 64 项 L1 ITLB + 4 项 `inst_fifo` + 8 宽 RVC 预译码 + 64 项 `IDU IBuf`。
- **后端（8 宽乱序，256 项 ROB，16 发射口）**：
  - `8 宽 IDU → 2 级 Rename → 16 项环形 DisBuf → 8 宽 Dispatch`：稀疏 `K=4` 检查点 + 8 宽前向 `ren_log` 恢复 + `c.mv` 1-hop 移动消除 + **`Zero-Idiom`**（`addi/c.li rd, x0, 0 → p0`）；16 项 8-bank×2 环形 `DisBuf` 切断跨模块组合反压链。
  - **7 组分布式发射队列**（`ISS→RR` 两拍切分，21 路唤醒，无独立 `IQ_BR`）：`IQ_INT0/1`（各 32 项）、`IQ_LD0/1`（各 20 项，零碰撞并行 `O‖(O==L?H:L)` 选口 + 静态 `ld0/1_budget`）、`IQ_STA`（24 项，并行 `O‖L‖H`）、`IQ_STD`（24 项，双端并行选口）、`IQ_FP`（32 项），全部统一 4 入队口（O(1) 并行分 Bank 派发），驱动 **16 发射口**：6 ALU / 2 Radix-4 Booth MUL / 1 Radix-16 Early-out DIV / 2 BRU（融入 P4/P5）/ 5 物理 AGU（2 LD + 2 共享 LD>STA + 1 STA，支持 4 LD 或 3 STA）/ 2 STD（STD0 含 AMO ALU）/ 2 FMA + 1 FDIV/FSQRT（S0/S1 流水切链）+ 3 FMISC（自研可综合 RV64FD FPU）。
  - 物理寄存器堆：INT `256×64b`（**4-Bank × 4R = 16R/11W**，Wave 4E Rec-F，含 `AGU5/STD2` 分区低深度去重，RR 冲突 1 拍重发）、FP `96×64b`（11R/6W）；**256 项 8-bank ROB**（9-bit `{flag, idx}` 循环年龄冲刷，8 宽提交，支持 LSU `flush_self` 自重取）。
- **访存与三级 Cache 层次（全 1RW + 双时钟域解耦）**：
  - **LSU**：64 项 `ldmeta` + 24 项物理 `ReplayQueue` + 64 项侧挂 `RawQueue` + 64 项 STQ + **后提交 `4×64B` Micro-WCB**（2-bit `vcolor` VIPT 安全写合并缓冲，每拍最多 4 条已提交 store 原子退休入队、6-FF 年龄矩阵单口 64B 行排空、L2b 前递 + `RC_SBUF` 重叠重放），512 项 Store Sets 依赖预测 + Post-DTLB 32-bit PA 违例检查，支持 L1 推测唤醒与 STLF 前递。
  - **MMU**：64 项 L1 DTLB + 统一 L2 TLB（2048 项 4 路 1RW〔4 宏 `512×72`〕+ 8 项大页 CAM）+ 32 项 Sv39 PWC + 4 槽 DTLB 请求队列，PTW 查 L1D 缺失后直连 L2。
  - **64 KiB 4 路 VIPT L1D（3 拍 Load-to-Use，38 宏）**：Load 拿 `VA[13:3]` 与 DTLB 并行索引，采用 **6 颗** `256×80` 20-bit 全 PPN Tag 1RW 宏（4 Load + 1 Store + 1 Fill 快照）+ 空闲副本 3 拍纯 FF 3-Color 别名闭合（不动 Linux/L2）+ **1-Store-Port 64B 行写**（`DC_ST_NOBANK=1`，免 8-bank 字仲裁）+ **4 项** Load 优先 SWB + 16 项 MSHR + 8 项 WB + **Timely-Berti 统一预取器**（零除法器 3 级 `UniTab[32]` Timely-Stride L1 Near / L2 Far + Berti + `LATEFIX` 共享 `berti_hist` 延迟量测，L2 Far 与 Berti `st==2` 经纯 FF `ext_pf` 旁路直发 L2）。
  - **私有 L2（1 MiB，76 宏：`4× l2_bank` 68 宏 + `Bingo PHT` 8 宏）**：4-bank × 8-way 1RW（`bank_id_i` 同构实例，2-cycle Data MCP，含上游响应特化、`ext_pf_q[16]` > BOP〔27b→19b 无损双射压缩〕> Bingo 空间预取〔入口驱逐打拍去 CAM 优先编码〕，`L2_PF_MAX_INF=4` / `L2_PF_RES=1`）。
  - **异步 CDC + 共享 L3（`l3_subsys`，16 MiB，132 宏）**：`core_tile` 与 `l3_subsys` 通过 256-bit 5 通道 Gray-code 异步 FIFO 桥接；L3 为 4×同构 `l3_slice`（4 MiB/slice，16-way 1RW SRRIP NINE，4 象限 Data 读回流水 + `MASK_W=1` + `.LS` 轻睡眠 + `HotTagSkip` + 32 项两级 Step B Stream 预取，已去除冗余 `next_line`）。
- **全片 SoC（`chip_top`）**：双层 Full-AXI4 互联（256-bit 缓存主干 / 64-bit 外设与片外 DDR 口，可选 128-bit DDR），集成 BootROM、64 KiB 片上 SRAM（8 宏）、CLINT、PLIC、UART16550、CRG 与 SysCtrl，支持从复位经 OpenSBI 启动完整 Linux。

## 性能基准（SPECint2006）

最新 `main`（`EXP-117` Wave 5 + Bundle A + `EXP-116` Wave 4E，`DDR4-3200` DRAMsim3，SimPoint 95% 权重加权，10M 预热 + 10M 测量，`PMU=1` `--strict` 槽位恒等式 0 违例）：

- **GCC 15 + Zicond + `jemalloc`（446/446 点，`-O3 -flto -march=rv64gc_zba_zbb_zbs_zicond`）**：Geomean IPC **`2.466`**，**`18.00 /GHz`**（`@ 2 GHz: 36.00`）
- **GCC 13 `-O2`（386/386 点，`rv64gc`，连续历史基线）**：Geomean IPC **`2.521`**，**`16.20 /GHz`**（`@ 2 GHz: 32.40`）

| Benchmark | GCC15+Zicond 点数 | GCC15+Zicond IPC | GCC15+Zicond /GHz | GCC13-O2 点数 | GCC13-O2 IPC | GCC13-O2 /GHz |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `400.perlbench` | 33 | 3.886 | 18.52 | 24 | 4.010 | 15.49 |
| `401.bzip2` | 51 | 2.727 | 10.38 | 48 | 2.816 | 10.30 |
| `403.gcc` | 38 | 2.368 | 20.16 | 34 | 2.773 | 18.82 |
| `429.mcf` | 30 | 0.753 | 24.15 | 45 | 0.703 | 22.40 |
| `445.gobmk` | 27 | 2.268 | 14.73 | 29 | 2.713 | 14.55 |
| `456.hmmer` | 15 | 6.374 | 19.89 | 23 | 6.244 | 18.86 |
| `458.sjeng` | 31 | 2.735 | 14.63 | 27 | 2.846 | 12.65 |
| `462.libquantum` | 37 | 2.391 | 24.49 | 36 | 2.471 | 23.81 |
| `464.h264ref` | 34 | 4.927 | 22.00 | 35 | 5.100 | 21.06 |
| `471.omnetpp` | 81 | 1.180 | 16.29 | 25 | 1.205 | 12.47 |
| `473.astar` | 29 | 1.423 | 12.11 | 26 | 1.463 | 11.24 |
| `483.xalancbmk` | 40 | 3.426 | 27.09 | 34 | 2.790 | 19.92 |
| **Geomean (12)** | **446** | **2.466** | **18.00** | **386** | **2.521** | **16.20** |

完整历史基线与 Top-Down（TMA）画像见 [docs/MAIN_RECORDS.md](docs/MAIN_RECORDS.md) 与 [docs/PMU.md](docs/PMU.md) §7；每次向 `main` 合入含新 SPEC 评测的改动时同步刷新本表。

### 内存与延迟评测口径（DRAMsim3 + 非核路径）

- **仿真主频与总线**：`CONFIG_CPU_FREQ_MHZ = 2000 MHz`（`AXI_SUBSYSTEM_FREQ_DIV = 1`，AXI 端口 `32 B/beat`、`max_outstanding = 32`）
- **DRAMsim3 配置（`DDR4_8Gb_x8_3200.ini`）**：`DDR4-3200`，`1` Channel × `64-bit`（`16 GiB/ch`，`BL = 8`，64 B/line，`4` Bank Groups × `4` Banks/Group，`x8` 颗粒，`rows = 65536` / `cols = 1024`）
  - **核心时序**：`tCK = 0.63 ns`、`CL-tRCD-tRP-tRAS = 22-22-22-52`、`CWL = 16`、`tRFC = 560`、`tREFI = 12480`、`tFAW = 34`、`tWR = 24`、`tRTP = 12`、`tRRD_S/L = 4/8`、`tCCD_S/L = 4/8`、`tWTR_S/L = 4/12`
  - **策略与队列**：`OPEN_PAGE`、`PER_BANK`（`cmd_queue_size = 8`、`trans_queue_size = 32`）、`RANK_LEVEL_STAGGERED`、`address_mapping = rochrababgco`
- **额外固定非核路径延迟（叠加于 DRAMsim3 读返回，`SimDDR.cpp` / `config.h`）**：合计 **`32 ns`**（`@ 2 GHz` 等效 **`64` 核周期**）= `SoC 6 ns`（`CONFIG_DDR_SOC_LATENCY_NS`）+ `CDC 6 ns`（`CONFIG_DDR_CDC_LATENCY_NS`）+ `Controller 8 ns`（`CONFIG_DDR_CTL_LATENCY_NS`）+ `PHY 12 ns`（`CONFIG_DDR_PHY_LATENCY_NS`）；写请求为 posted（全部 64 B 行进入 DRAMsim3 后经 `CONFIG_AXI_KIT_SIM_DDR_WRITE_RESP_LATENCY = 1` 拍返回 `B` 响应）。

## 多 Agent 研发流水线（Agent Flow）

AI-Huma 的日常微架构探索、RTL 实现、时序攻坚与合入签核由 **四角色多 Agent 闭环** 驱动（详见 [docs/agent_flow/README.md](docs/agent_flow/README.md) 与 [docs/agent_flow/REVIEW_POLICY.md](docs/agent_flow/REVIEW_POLICY.md)）：

```mermaid
flowchart LR
    Master["Master<br/>定方向 / 终审拍板"] <--> Servant["Servant<br/>轻上下文统筹与调度"]
    Servant --> Workers["Worker ×N (explorer / rtl / merger)<br/>独立 Worktree · 远程集群并行"]
    Workers --> Pack["packet_builder.py<br/>直采 Diff / QoR / 原始日志"]
    Pack --> Rev["Reviewer (独立只读对抗评审)<br/>结构化 JSON 裁决"]
    Rev -->|"REVISE (≤2轮)"| Workers
    Rev -->|"APPROVE + 0-cycle 纯增益"| FT["Fast-Track<br/>串行复验合入本地 main"]
    Rev -->|"APPROVE (含周期/架构改动)"| RTM["Ready-to-Merge<br/>呈报 Master 签批合入"]
    RTM --> Master
```

四条核心工程护栏：

1. **G0 → G2 → G3 两段式防重闸门**：先在 3–5 分钟子模块 DC + 等价/故障注入 + `fm_gate` 上过代码快审，再严格复用已归档的主干模块基线、**仅单跑 `*_new`** 12nm 商用工艺 Tier 2c DC，消灭重复 `*_base` 浪费。
2. **客观证据直采 + 独立只读对抗评审**：由 `packet_builder.py` 直接从磁盘抓取 `git diff`、`qor.rpt`、`paths_top.json` 与原始门禁日志送独立只读 `Reviewer`，硬守四条红线——单模块改动路径关键时序零真实回退（未改动路径允许 `≤ 15 ps` EDA 噪声）、100% 真 1RW SRAM、独立黄金模型等价+故障注入、并发/4-State X 态安全。
3. **Wave 合批签核 + 节点互斥调度**：多正交模块在独立 worktree 并行验墙，波次合批后统一跑 1 次 Linux 26 窗 / SPEC06 / 整核 Top DC；全部远程计算任务通过集群节点互斥锁统一调度（严禁同机混跑综合与仿真）。
4. **分级合入红线（禁自动 `git push`）**：满足全部 5 条硬准入的严格 0-cycle 纯增益改动可走 `Fast-Track` 合入本地 `main`；任何改变周期/微架构的改动须进入 `Ready-to-Merge` 等 `Master` 终审签批，且全程**严禁自动 `git push`**。

## 三个子仓库

| 部分 | 作用 |
|---|---|
| **function-model** | 功能模型（`librefcpu`）：定义架构正确性，并提供 SPEC 检查点生成能力。 |
| **trace-model** | 周期精确 C++ 时序模型与微架构探索平台；`include/config.h` 是全核参数的唯一来源，默认配置即 RTL 配置。 |
| **rtl** | SystemVerilog 实现与两套测试台：`tb/core/core_tb`（`soc_top`，核+存储子系统三仓逐拍对齐；默认 8T Clang ThinLTO + `OPT_SLOW=-Os` + 探针 `.vlt` 拆分加速）与 `tb/soc/soc_tb`（`chip_top`，全片 SoC 与真实 AXI4/外设验证）。配置包 `ttg_cfg_pkg.sv` 由 `trace-model/include/config.h` 自动生成。 |

## 仓库结构

```text
AI-Huma/
├── README.md, docs/          总仓库文档（导航见 docs/GUIDE.md）
├── scripts/                  文档校验（doc_lint.py）与流程脚本（12nm 商用工艺综合入口见 rtl/scripts/fast_ppa.sh）
├── function-model/           子模块：功能模型（librefcpu）
├── trace-model/              子模块：时序模型与架构探索平台
└── rtl/                      子模块：SystemVerilog 实现与 Verilator 测试台
```

拉取代码与子模块：

```bash
git clone <AI-Huma 地址>
cd AI-Huma
git submodule update --init
```

## 文档导航

- [docs/GUIDE.md](docs/GUIDE.md)：文档总索引，按任务查找对应文档。
- [docs/SOC_SPEC.md](docs/SOC_SPEC.md)：全片 SoC（`chip_top`）顶层引脚、物理地址映射、外设寄存器与开源复现边界。
- [docs/WORKFLOW.md](docs/WORKFLOW.md)：开发、实验、验证与合入 `main` 的完整流程规范。
- [docs/agent_flow/README.md](docs/agent_flow/README.md)：多 Agent 研发流水线（G0→G2→G3 闸门、独立对抗评审与 Wave 合批签核规范）。
- [docs/MAIN_RECORDS.md](docs/MAIN_RECORDS.md)：`main` 分支权威性能、门禁与综合数据记录。
- [docs/EXPLORATION.md](docs/EXPLORATION.md)：全部架构与时序探索索引（`EXP-001` 至今，含负面结果）。
- [docs/PMU.md](docs/PMU.md)：PMU 事件定义与当前 `main` 的 SPEC06 INT 386 点 Top-Down（TMA）画像。
- [docs/TODO.md](docs/TODO.md)：当前有效待办清单。

## 快速复现

默认配置为 `rv64gc`（`XLEN=64 FP=1 RVC=1`），模型与 RTL 周期对齐无需额外环境变量：

```bash
# 1. trace-model：自动构建匹配版本的 librefcpu.a 并运行门禁
cd trace-model
make -j8
bash scripts/run_gate.sh build/simulator results/gate       # 62 个基础程序
bash scripts/run_gate_c.sh build/simulator results/gate_c   # 68 个 C 扩展程序
python3 scripts/comb/comb_graph.py --check                  # 校验组合逻辑调度合约

# 2. rtl：需 Verilator 5.052+（Linux 开发机若系统版本较旧请先切 PATH）
cd ../rtl
bash scripts/lint.sh && bash scripts/lint_chip.sh
bash scripts/build_progs.sh                                  # 生成门禁程序 -> build/progs
SOC_FM=1 CORE_OUT=$PWD/build/core_fm bash tb/core/build.sh  # 构建 core_tb（soc_top）
bash scripts/fm_gate.sh $PWD/build/core_fm/obj/core_tb $PWD/build/gate  # 78/78 逐条对拍 + 0 周期差
```

SPEC06 评测、Linux 26 窗长测与 Synopsys DC 综合流程见 [docs/WORKFLOW.md](docs/WORKFLOW.md)。
