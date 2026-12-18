# AI-Huma

AI-Huma 是一个开源的 `rv64gc` + `Sv39` 乱序 RISC-V CPU 设计项目，采用“人定方向与验收标准，AI 完成探索、实现与验证”的协作模式。

项目包含功能模型（`function-model`）、周期精确时序模型（`trace-model`）与可综合 SystemVerilog 实现（`rtl`）三套代码，在 `main` 分支上三者逐条指令行为一致、逐程序周期完全对齐，并已完成 Linux 启动与 SMIC 12nm 9T（含真实 VMC SRAM 宏）整核综合评估。

## 微架构概览

![AI-Huma RV64GC + Sv39 Out-of-Order Microarchitecture](docs/assets/ai-huma-uarch.svg)

AI-Huma 核心为 **8 宽超标量乱序处理器**，支持 `RV64GC`（含 `Zba/Zbb/Zbc/Zbs`）与 `Sv39` 虚拟内存；全片 402 颗存储宏均采用严格同步 1RW SMIC 12nm SRAM（`core_tile` 262 宏 + `l3_subsys` 132 宏 + `soc_sram` 8 宏），顶层划分为 `clk_core` 域的 **`core_tile`** 与独立 `clk_uncore` 域的 **`l3_subsys`**：

- **前端（FDIP，3-Block Ahead）**：
  - 均衡 4 级块级分支预测器（`S0→S1→S2→S3`，126 颗纯 1RW 宏）：**BTB-X + 3-Block Ahead FTB-4K**（S0 256 项 `SEL=1` W0 预折叠 uFTB 与 **AFTB-4K 8-Way 1-Bank**〔12 颗 `512×72` 宏〕双轨并行评估 + 12-bit 压缩偏移 + `FarHi-16` + 8K 主 FTB + `carried` slot-3 抢救）+ **Skew-TAGE** + Block-ITT + RAS + **Compact SC**（8 颗宽 1RW 宏、3 级 0-CAM RMW）+ **BackTAGE 4t**（8 颗宽 1RW 宏、`L={80,180,360,700}`）+ **直址 64 项 `LoopPredHw`**（0 CAM/LRU）+ S3 原地 `sc_patch` 回填 **64 项 Unified FTQ**（含 `pd_head` 单项寄存缓存与 8+8 空旁路加速）。
  - **64 KiB 4 路 VIPT 1RW I-Cache**（16 颗 `256×140` 宏）+ 8 项 PLRU L0 ITLB / 64 项 L1 ITLB + 4 项 `inst_fifo` + 8 宽 RVC 预译码 + 64 项 `IDU IBuf`。
- **后端（8 宽乱序，256 项 ROB，16 发射口）**：
  - `8 宽 IDU → 2 级 Rename → 16 项环形 DisBuf → 8 宽 Dispatch`：稀疏 `K=4` 检查点 + 8 宽前向 `ren_log` 恢复 + `c.mv` 1-hop 移动消除 + **`Zero-Idiom`**（`addi/c.li rd, x0, 0 → p0`）；16 项 8-bank×2 环形 `DisBuf` 切断跨模块组合反压链。
  - **7 组分布式发射队列**（`ISS→RR` 两拍切分，21 路唤醒，无独立 `IQ_BR`）：`IQ_INT0/1`（各 32 项）、`IQ_LD0/1`（各 20 项，零碰撞并行 `O‖(O==L?H:L)` 选口 + 静态 `ld0/1_budget`）、`IQ_STA`（24 项，并行 `O‖L‖H`）、`IQ_STD`（24 项，双端并行选口）、`IQ_FP`（32 项），全部统一 4 入队口（O(1) 并行分 Bank 派发），驱动 **16 发射口**：6 ALU / 2 Radix-4 Booth MUL / 1 Radix-16 Early-out DIV / 2 BRU（融入 P4/P5）/ 5 物理 AGU（2 LD + 2 共享 LD>STA + 1 STA，支持 4 LD 或 3 STA）/ 2 STD（STD0 含 AMO ALU）/ 2 FMA + 1 FDIV/FSQRT（S0/S1 流水切链）+ 3 FMISC（自研可综合 RV64FD FPU）。
  - 物理寄存器堆：INT `256×64b`（**4-Bank × 3R = 12R/11W**，RR 冲突 1 拍重发）、FP `96×64b`（11R/6W）；**256 项 8-bank ROB**（9-bit `{flag, idx}` 循环年龄冲刷，8 宽提交，支持 LSU `flush_self` 自重取）。
- **访存与三级 Cache 层次（全 1RW + 双时钟域解耦）**：
  - **LSU**：64 项 `ldmeta` + 24 项物理 `ReplayQueue` + 64 项侧挂 `RawQueue` + 64 项 STQ，512 项 Store Sets 依赖预测 + Post-DTLB 32-bit PA 违例检查，支持 L1 推测唤醒与 STLF 前递。
  - **MMU**：64 项 L1 DTLB + 统一 L2 TLB（1024 项 4 路 1RW + 8 项大页 CAM）+ 16 项 Sv39 PWC，PTW 查 L1D 缺失后直连 L2。
  - **64 KiB 4 路 VIPT L1D（3 拍 Load-to-Use，40 宏）**：Load 拿 `VA[13:3]` 与 DTLB 并行索引，采用 8 颗 VMC `sm12_hsrf_256x80_wm` 20-bit 全 PPN Tag 宏 + 空闲副本 3 拍纯 FF 3-Color 别名闭合（不动 Linux/L2）+ 8 项 Load 优先 SWB + 16 项 MSHR + 8 项 WB + **Timely-Berti 统一预取器**（零除法器 3 级 `UniTab[32]` Timely-Stride L1 Near / L2 Far + Berti + `LATEFIX` 共享 `berti_hist` 延迟量测，L2 Far 与 Berti `st==2` 经纯 FF `ext_pf` 旁路直发 L2）。
  - **私有 L2（1 MiB，68 宏）**：4-bank × 8-way 1RW（`bank_id_i` 同构实例，2-cycle Data MCP，`ext_pf_q[16]` > BOP > Bingo 空间预取〔入口驱逐打拍去 CAM 优先编码〕，`L2_PF_MAX_INF=4` / `L2_PF_RES=1`）。
  - **异步 CDC + 共享 L3（`l3_subsys`，16 MiB，132 宏）**：`core_tile` 与 `l3_subsys` 通过 256-bit 5 通道 Gray-code 异步 FIFO 桥接；L3 为 4×同构 `l3_slice`（4 MiB/slice，16-way 1RW SRRIP NINE，4 象限 Data 读回流水 + `MASK_W=1` + `.LS` 轻睡眠 + `HotTagSkip` + 32 项两级 Step B Stream 预取）。
- **全片 SoC（`chip_top`）**：双层 Full-AXI4 互联（256-bit 缓存主干 / 64-bit 外设与片外 DDR 口，可选 128-bit DDR），集成 BootROM、64 KiB 片上 SRAM（8 宏）、CLINT、PLIC、UART16550、CRG 与 SysCtrl，支持从复位经 OpenSBI 启动完整 Linux。

## 三个子仓库

| 部分 | 作用 |
|---|---|
| **function-model** | 功能模型（`librefcpu`）：定义架构正确性，并提供 SPEC 检查点生成能力。 |
| **trace-model** | 周期精确 C++ 时序模型与微架构探索平台；`include/config.h` 是全核参数的唯一来源，默认配置即 RTL 配置。 |
| **rtl** | SystemVerilog 实现与两套测试台：`tb/core/core_tb`（`soc_top`，核+存储子系统三仓逐拍对齐）与 `tb/soc/soc_tb`（`chip_top`，全片 SoC 与真实 AXI4/外设验证）。配置包 `ttg_cfg_pkg.sv` 由 `trace-model/include/config.h` 自动生成。 |

## 仓库结构

```text
AI-Huma/
├── README.md, docs/          总仓库文档（导航见 docs/GUIDE.md）
├── scripts/                  文档校验（doc_lint.py）与流程脚本（SMIC 12nm 综合入口见 rtl/scripts/fast_ppa.sh）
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
- [docs/WORKFLOW.md](docs/WORKFLOW.md)：开发、实验、验证与合入 `main` 的完整流程规范。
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

SPEC06 评测、Linux 26 窗长测与 Synopsys DC 综合流程见 [docs/SERVER.md](docs/SERVER.md) 与 [docs/WORKFLOW.md](docs/WORKFLOW.md)。
