# AI-Huma

AI-Huma 是一个开源的 `rv64gc` + `Sv39` 乱序 RISC-V CPU 设计项目，采用“人定方向与验收标准，AI 完成探索、实现与验证”的协作模式。

项目包含功能模型（`function-model`）、周期精确时序模型（`trace-model`）与可综合 SystemVerilog 实现（`rtl`）三套代码，在 `main` 分支上三者逐条指令行为一致、逐程序周期完全对齐，并已完成 Linux 启动与 SMIC 12nm 9T（含真实 VMC SRAM 宏）整核综合评估。

## 微架构概览

AI-Huma 核心为 **8 宽超标量乱序处理器**，支持 `RV64GC`（含 `Zba/Zbb/Zbc/Zbs`）与 `Sv39` 虚拟内存，全片存储阵列均采用严格同步 1RW SRAM：

- **前端（FDIP，3-Block Ahead）**：
  - 块级分支预测器（S0 256 项 uFTB + S1/S2 主 FTB / Block-TAGE / Block-ITT / RAS），配合 Unified FTQ-64 解耦取指。
  - 64 KiB 两级 VIPT 1RW I-Cache（4 路 8-bank `256×256`）+ 8 项 PLRU L0 ITLB / 64 项 L1 ITLB + `inst_fifo` + 8 宽 RVC 预译码。
- **后端（8 宽乱序，256 项 ROB）**：
  - `IDU → 2 级 Rename`：稀疏 `K=4` 检查点 + `ren_log` 8 宽前向 Walk 恢复 + `c.mv`/1-hop 移动消除。
  - 分布式发射队列（`ISU`，`ISS→RR` 两拍切分，并行 `select`/`cancel`，分支融入整数队列无独立 `IQ_BR`）与无阻塞执行单元（`EXU`，18 发射口：6 ALU / 2 Radix-4 Booth MUL / 1 Radix-16 Early-out DIV / 2 BRU / 5 AGU / 2 STD + 自研可综合 RV64FD FPU）。
  - 物理寄存器堆：INT `256×64b`（4-Bank × 3R，RR 冲突重发）/ 11W、FP `96×64b`（11R/6W）；ROB 采用 9-bit `{flag, idx}` 循环年龄冲刷。
- **访存与三级 Cache 层次（全真 1RW）**：
  - **LSU**：64 项 `ldmeta` + 24 项物理 `ReplayQueue` + 64 项侧挂 `RawQueue`（ROB `flush_self` 自重取）/ 64 项 STQ，512 项 Store Sets + Post-DTLB 32-bit PA 违例检查，支持 L1 推测唤醒与 STLF 前递。
  - **MMU**：统一 L2 TLB（1024 项 4 路 1RW SRAM + 8 项大页 CAM）+ 16 项 Sv39 PWC，PTW 查 L1D 缺失后直连 L2。
  - **L1D**：64 KiB 8-bank 字交错 1RW + 8 项 Load 优先 Store Write Buffer（SWB）+ 硬件 Berti 预取器。
  - **L2 / L3**：1 MiB 4-bank 8-way 1RW 私有 L2（BOP + Bingo 空间预取）+ 16 MiB 4-slice 16-way 1RW SRRIP NINE 共享 L3（32 项 Stream 预取）。
- **全片 SoC（`chip_top`）**：双层 Full-AXI4 互联，集成 BootROM、片上 SRAM、CLINT、PLIC、UART16550 与 SysCtrl，支持从复位经 OpenSBI 启动完整 Linux。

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
