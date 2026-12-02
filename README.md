# AI-Huma

AI-Huma 是一个乱序 RISC-V CPU 的设计项目：人定方向和验收标准，AI 做大部分设计、验证和实现工作。

从开源模拟器 tututugege/simulator 出发，已演进到 `rv64gc` + `Sv39` 的乱序核，做过 80 余项体系结构与时序探索；function-model / trace-model / rtl 三者逐条行为一致、逐程序周期对齐。现阶段的重点是基于 SMIC 12nm 9T（+ VMC 真实 SRAM 宏库）的整核时序收敛与下一轮微架构演进（见 [docs/TODO.md](docs/TODO.md)）。

## 名字的由来

AI-Huma 有两层意思：

1. **AI + Human**：项目由人定方向、定验收标准，AI 做大部分设计、验证和实现工作。
2. **Al-Huma(**アル・ヒューマ**)**：致敬作者最喜欢的动漫角色雷姆（Re:Zero）的魔法。

## 发展阶段

| 阶段 | 时间 | 做了什么 |
|---|---|---|
| 建立起点 | 至 2026-11-04 | 从 tututugege/simulator 蒸馏出 trace-model（代码从约 8.4 万行降到 4.3 万行、更快，周期与原模型完全一致）；逐模块翻译出 RTL，与原模型逐拍对照；接入 function-model。逐拍对照体系完成使命后退役（rtl 标签 `legacy-reference`）。 |
| 自主优化 | 2026-11-04 至 11-11 | 正确性改为对照 function-model，建立“探索 → 验证 → 合入 main”流程（[WORKFLOW.md](docs/WORKFLOW.md)）；落地 DRAMsim3 DDR4 模型、L1D 预取器、PMU、分级 LSU、访存推测、write buffer、多表 ITT、紧凑 ROB 等基础优化（EXP-005..028）。 |
| rv64gc 迁移与模型重构 | 2026-11-11 至 11-17 | 从 rv32imab 全面迁移至 `rv64gc` + `Sv39`（含 F/D、C 扩展；rv32 归档于各仓 `rv32-legacy` 分支）；随后完成 trace-model 四轮零周期差结构重构（统一 `In/Out` + `CONTRACT` 声明与自动调度生成 `comb_graph.py`、精简环境变量、提速 ~20%，详见 [trace-model/docs/SCHEDULING.md](trace-model/docs/SCHEDULING.md)）。 |
| 体系结构冲刺与 15+ 分里程碑 | 2026-11-18 至 11-23 | **从 11.37 分/GHz 演进至 `15.33 分/GHz`（+34.8%，SPEC06 INT 386/386 点），三仓全量对齐**：① 默认配置 = RTL 配置，删看门狗与旧开关，建立模块级文档先行与 Yosys 深度代理综合基线（EXP-044..046）；② 访存与前端大升级：L1 硬件 Berti + LLC BOP/Bingo 双优先级空间预取（EXP-048/058）、块级 2-block ahead FTB + `2-taken` + 3-block ahead B + 真 4-Bank ICache + 实 AXI FDIP 与前端重构（EXP-050/051/053）、统一 L2 TLB + Sv39 PWC（EXP-056）；③ 后端性能与面积协同：`c.mv` 1-hop 移动消除（EXP-052）、`PRF=256 / ROB=256` 扩窗（EXP-055）、唤醒驱动 6b EXU Bypass 与 `isu`/`ren` 公共原语平衡树降深度、`ren` 稀疏 K=4 检查点 + `ren_log` 前向 Walk（`ren` 面积 −73.2%，EXP-059）、**Load L2 推测唤醒（`load-to-use 4→3`）突破 15 分大关（`15.25 /GHz`，EXP-060）**；④ 执行单元物理化与自研可综合 FPU：Radix-4 Booth 乘法 + 1× Radix-16 Early-out 变延迟除法与 EXU 动态唤醒 + **全套自研可综合 RV64FD FPU（5 核心 `<100` 层，235 万条 SoftFloat 0 差，`-DFPU_REAL` 整核 69/69）**（`15.33 /GHz`，EXP-061）。 |
| 全片 SoC、三级全真 1RW Cache 与 SMIC 12nm 时序收敛 | 2026-11-24 至 12-02 | ① **2 GHz 物理口径与全片 SoC v1**：完成 4 轮 TSMC 28nm DC 时序收敛（全核 23/23 模块 ≥1.12 GHz）、9-bit `rob_ptr` 循环年龄冲刷（EXP-068）、全核严格同步 1RW SRAM 化（EXP-069）、全片 SoC v1（`chip_top` + 双层 Full-AXI4 + 真外设）与 Unified FTQ-64 / Clean BPU v11 实宏综合（EXP-070）、无阻塞 EXU + 真 5 物理 AGU（EXP-072）、后端 `ISS→RR` 五墙合一与单套三块前瞻 BPU + 64 KiB 两级 ICache（EXP-073..075）；② **三级全真 1RW Cache 与后端提效**：落地 L1D 8-bank 字交错 1RW + 8 项 SWB + 1 MiB 4-bank L2（BOP+Bingo）+ 16 MiB 4-slice L3（Stream PF）+ PTW→L2，**2 GHz SPEC06 Geomean IPC 暴涨 `+16.70%`**（EXP-076）；叠加 LSU 512 项 Store Sets + Post-DTLB 32b PA 检查再涨 **`+3.22%`（`2.3621`）**（EXP-077），并完成 PRF 读写口收敛（`27R/13W → 24R/11W`，`prf −10.42%`，EXP-079）；③ **切换 SMIC 12nm 9T + 17 颗 VMC 真实 SRAM 宏库与两轮核心时序收敛（EXP-080..081）**：以极低 IPC 代价（`2.3581 → 2.3440`）将真实 SMIC 12nm DC 下 `exu` 推至 **`0.78 ns`（~1.30 GHz，+16.7%，18 级）**、`isu` 推至 **`0.88 ns`（~1.15 GHz，+16.1%）**、`lsu` 推至 **`0.91 ns`（WNS `−0.54 ns`，35 级，+10.2%，面积 −6.8%）**、`l2_bank(real 17宏)` 达 **`0.75 ns`（~1.33+ GHz）**、`l3_slice(real 33宏)` 宏 2-cycle MCP 达 **1.53 GHz**。 |

## 三个部分

| 部分 | 作用 |
|---|---|
| **function-model** | 功能模型（`librefcpu`）：只管指令执行结果，不管时序；也负责 SPEC 的 SimPoint 和检查点。定义"对不对"。 |
| **trace-model** | 时序模型和架构探索平台：不算数据值，值由功能模型提供，只模拟周期。核参数的唯一来源（`include/config.h`）。定义"快不快"。 |
| **rtl** | SystemVerilog 实现：核 + 存储子系统（`soc_top`，测试台 `tb/core`）和全片 SoC（`chip_top`，测试台 `tb/soc`）。配置包由模型的 `config.h` 生成。 |

rtl 的行为必须与 function-model 一致；合入 main 时同一配置下每个程序的周期必须与 trace-model 相等（模型默认配置就是 RTL 配置）。

## 仓库结构

`AI-Huma` 是总仓库，只放全项目文档（`docs/`）、AI 助手规则（`GEMINI.md`、`.agents/skills/`）和两个小脚本（`scripts/doc_lint.py`、`scripts/ppa_est.py`）；三个子项目是独立的 git 仓库，作为子模块引用。

```text
AI-Huma/
├── README.md, docs/          总仓库文档（导航见 docs/GUIDE.md）
├── function-model/           子模块：功能模型（librefcpu）
├── trace-model/              子模块：时序模型 / 架构探索平台
├── rtl/                      子模块：SystemVerilog + 整核测试平台
└── rtl-*/ trace-model-*/     被 .gitignore 忽略：各实验分支的 git worktree（git worktree add ../<repo>-<名字>）
```

```bash
git clone <AI-Huma 地址>
cd AI-Huma
git submodule update --init          # 取出 function-model、trace-model、rtl
```

- 子模块指针指向各子仓库 `main` 上的提交；分支和合入规则见 [docs/WORKFLOW.md](docs/WORKFLOW.md)，推送由用户决定。
- 生成的数据（SPEC 检查点、Linux 镜像和检查点库）不进仓库，在 `eda` 集群的 NFS 上，见 [docs/SERVER.md](docs/SERVER.md)。

## 文档

从 [docs/GUIDE.md](docs/GUIDE.md) 开始：遇到什么事看哪份。规则和流程在 [docs/WORKFLOW.md](docs/WORKFLOW.md)，待办在 [docs/TODO.md](docs/TODO.md)，**当前数字以 [docs/MAIN_RECORDS.md](docs/MAIN_RECORDS.md) 为准**。

## 核心原则

- **正确性 = 架构行为与 function-model 一致**：RTL 每提交一条指令就和 function-model 比一次 PC 和目的寄存器；Linux 从复位启动到登录是整机检查。
- **周期、IPC 是要优化的指标**：想法先在 trace-model 上量化，再落到 RTL，合入时两者周期逐个相等。
- **目标是方法，而不只是代码**：AI 和人能否系统地做 CPU 架构优化——每个想法先量化、再实现、保证正确，留下可复用的验证手段和完整记录（包括负面结果）。

## 🏆 里程碑：SPEC06 INT 突破 **15 分/GHz**（1 GHz 旧口径 **`15.33 分/GHz`**，2026-11-23；之后改用 2 GHz 口径，当前 `main` 的数字见下表最后几行）

> 在 `rv64gc` + `Sv39` + 真实 DRAMsim3 DDR4-3200（1 GHz、60 ns 非核心延迟、无 AXI 分频）口径下，全量 SPEC06 INT **386/386 SimPoint（~95% 权重，0 失败）** 已从 `11.37 分/GHz` 演进至 **`15.33 分/GHz`（+34.8%）**，且三仓（`function-model` / `trace-model` / `rtl`）逐程序周期 100% 对齐，包含可综合 RV64FD FPU 与全量 26 窗 Linux（~1.33 亿指令）逐条对拍 0 差异！

### 性能演进路线（SPEC06 INT 386 点，分/GHz）

| 阶段 / 编号 | 核心微架构特性 | SPEC06 INT | 相对上一版 |
|---|---|---:|---:|
| 基线（EXP-046） | 宽发射乱序核 + 紧凑 ROB 128 + 访存推测 + 写缓冲 + LLC/L1I SRRIP | `11.37 /GHz` | — |
| **EXP-048** | L1 硬件 Berti 预取 + LLC Best-Offset (BOP) + L1D/LLC MSHR 16/16 | `12.11 /GHz` | +6.58% |
| **EXP-050** | 块级 2-block ahead FTB + S2 Block-TAGE / Block-ITT 分支预测器（BPU 面积 −50%） | `13.14 /GHz` | +8.48% |
| **EXP-051 / 053** | 前端 `2-taken` 双块融合 + 3-block ahead B + 真 4-Bank 1R1W ICache + 2 读口 ITLB + 实 AXI FDIP + 前端去补丁清理（`front_top` 面积 −26.8% / 深度 −39.3%） | `13.48 /GHz` | +2.60% |
| **EXP-052** | RV64GC 16-bit `c.mv` 规范化 + 组内 1-hop 关键链移动消除 | `13.49 /GHz` | +0.55% |
| **EXP-055** | 后端指令窗口扩展 `PRF=256 / ROB=256` + `ren` 公共原语降深度（`91` 层） | `14.24 /GHz` | +5.64% |
| **EXP-056** | 统一 L2 TLB（1024 项 4 路 1RW SRAM + 8 项大页 CAM）+ 16 项 Sv39 PWC（`ptw_walk` 仅 5.4k cells / 44 层） | `14.69 /GHz` | +3.17% |
| **EXP-058** | 硬件忠实版 LLC Bingo 4KB 空间预取器（1RW SRAM `~26.75 KiB`，与 BOP 双优先级协同，48 层） | `14.88 /GHz` | +1.26% |
| **EXP-059** | `ren` 稀疏 K=4 单写口检查点 + 本地 256×25b `ren_log` 8 宽前向 Walk + 8-bank `free_list`（`ren` 面积 **−73.22%**，省 44.6 万单元） | `14.85 /GHz` | −0.18% |
| **EXP-060** | **突破 15 分！** Load L2 推测唤醒（`load-to-use 4→3` 拍）+ STLF `data_v` 纳入 L2 唤醒 + WBP 同拍唤醒（`5→4` 拍）+ 4 路直接比较 cancel + 整数 `lsu_byp` | **`15.25 /GHz`** | **+2.64%** |
| **EXP-061** | Radix-4 Booth 乘法（面积 −31.4%）+ 1× Radix-16 双 Radix-4 Early-out 变延迟除法（2..17 拍，EXU 动态唤醒）+ **全套自研可综合 RV64FD FPU**（5 核心全 `<100` 层） | **`15.33 /GHz`**（1G 旧口径） | **+0.53%** |
| **EXP-062..068** | 4 轮 TSMC 28nm DC 时序收敛（23/23 模块 ≥1.12 GHz）+ 切 **2.0 GHz / 32 ns / DDR4-x8** 真实物理口径 + 方案 C 9-bit `rob_ptr` 循环年龄冲刷（`idu` 2.70 GHz）+ 386 点 RTL SPEC06 全量 0 FM 差校准 | **`14.02 /GHz`**（2G 新口径） | 校准后基准 |
| **EXP-069 / SoC v1** | 全核 100% 严格同步 1R1W/1RW SRAM 化（三后端模块省 `1.97 mm²`）+ 55,000-seed 严格 Fuzzer 0 FAIL + 流片向全片 SoC v1（`chip_top` + 双层 Full-AXI4 + 真外设） | **`13.94 /GHz`** | −0.57% |
| **EXP-070** | Unified FTQ-64（删 `ptab_bypass`）+ LSU/DTLB `paddr_p1/m1` 消除 `back_top` 1.24 ns 链 + Clean BPU v11（1RW 真实 TSMC 28nm SRAM，**零黑盒 `bpu` `877 MHz` +83%、纯逻辑面积 −59.1%**）+ 同页双取 + A1/A2/B1 | `13.28 /GHz` | −4.71%（vs EXP-069） |
| **EXP-072** | EXU 无阻塞重构（去 `ready/consume`、ISU 确定性 DIV/FDIV 占槽）+ 真 5 物理 AGU（`ISSUE_WIDTH = 19`，`ISS_REF_AGU` 清零），`exu_ctrl` −38.8%、`exu` FF −22.4% | `13.30 /GHz` | +0.14%（vs EXP-070） |
| **EXP-073** | 后端五墙合一时序切分（`ISS→RR` 两拍 + L1 推测唤醒 `lf=7` / 14 路唤醒 + WBP v2 / 预寄存 SC + `FP_FMA_LAT=4` + Dispatch/IQ/LSU 切链），去 `SRAM_BLACKBOX` | 待重跑 | 待重跑（本地 `77/77` + `fuzz 50/50` + TM `62+62+68` 全通） |
| **EXP-074** | 单套三块前瞻 BPU、64 KiB 两级 VIPT ICache；修复模型 LSU 前递与 RTL PMU 恢复计数 | `2.027 IPC`（2G） | **+0.48%**（vs EXP-073） |
| **EXP-075** | 前端 `fe_mega`（BPU T2 写流水 / L0 ITLB / `inst_fifo` 寄存）+ 存储 `mem_top` v2（28nm DC Fmax +40.7%） | `2.016 IPC`（2G） | −0.56% |
| **EXP-076** | **三级全真 1RW Cache 层次**：L1D 8-bank 1RW + 8 项 SWB + 1 MiB 4-bank L2（BOP+Bingo）+ 16 MiB 4-slice L3（Stream PF）+ PTW→L2 | **`2.353 IPC`**（2G） | **+16.70%** |
| **EXP-077** | **LSU 512 项 Store Sets + 4-bit 置信度 + Post-DTLB 32b PA 检查**（零 `isu` 改动），切换默认工艺至 **SMIC 12nm 9T** | **`2.362 IPC`**（2G） | **+3.22%**（vs 修复基线 `2.289`） |
| **EXP-079** | PRF 读写口 Phase 1 收敛（`STD 3→2`、`IQ_STD 16→24`、`AMO→STD0`、`FP→INT→17`，INT PRF `27R/13W → 24R/11W`，`prf −10.42%`） | `2.358 IPC`（2G） | −0.17% |
| **EXP-080** | 后端 Wave 1a + 存储 Wave 1c 时序收敛 + **全芯片 17 颗 SMIC 12nm VMC 真实 SRAM 宏接入**（`dcache_swb` Fmax +73%、`dcache(real)` +29%） | `2.350 IPC`（2G） | −0.34% |
| **EXP-081** | **核心时序收敛 Wave 2（SMIC 12nm 真实 DC）**：`exu` `0.78 ns`（+16.7%, 18 级）、`isu` `0.88 ns`（+16.1%）、`lsu` `0.91 ns`（35 级, +10.2%, 面积 −6.8%）、`l2_bank(real)` `0.75 ns`、`l3_slice(real)` 宏 2-cycle MCP `1.53 GHz` | **`2.344 IPC`**（2G） | −0.26% |

## 当前状态

当前配置、验证结果和综合数字以 [docs/MAIN_RECORDS.md](docs/MAIN_RECORDS.md) 为准；进行中的工作见 [docs/TODO.md](docs/TODO.md) 和 `docs/exp/WIP-*-handoff.md`；未合入的探索见 [docs/EXPLORATION.md](docs/EXPLORATION.md)。

## 复现

细节见 `trace-model/docs/PROJECT.md`、`rtl/docs/README.md` 与 [docs/SERVER.md](docs/SERVER.md)。要点（开发机 `iprc-jump`（Ubuntu）或 Mac；rv64gc 默认 `XLEN=64 FP=1 RVC=1`）：

```bash
# trace-model：Makefile 会自动按固定版本 FM_REV 从 ../function-model 构建匹配的 librefcpu.a
cd trace-model
make -j8
bash scripts/run_gate.sh build/simulator results/gate      # 62 个基础程序，周期等于 results/baseline/baseline.csv
bash scripts/run_gate_c.sh build/simulator results/gate_c  # 68 个 C 扩展程序，周期等于 results/baseline/baseline_c.csv
python3 scripts/comb/comb_graph.py --check                 # comb 调度与模块声明一致（改了模块后先跑 gen_*_order.py --write）

# rtl：在 iprc-jump 上必须先切到 Verilator 5.052（系统 /usr/bin/verilator 5.020 编不过）；Mac 上 Homebrew 的 verilator 已是 5.052，不用切
export PATH="$HOME/rv64spec/verilator_src/bin:$PATH"
cd ../rtl
bash scripts/lint.sh && bash scripts/lint_chip.sh
bash scripts/build_progs.sh                                  # 门禁程序 -> build/progs（fm_gate 从这里取）
SOC_FM=1 CORE_OUT=$PWD/build/core_fm bash tb/core/build.sh  # core_tb（soc_top），自动经 scripts/fm_lib.sh 构建匹配的 librefcpu.a
bash scripts/fm_gate.sh $PWD/build/core_fm/obj/core_tb $PWD/build/gate   # 78/78，并报告与 ref_cycles.txt 周期不同的个数
```

- 模型默认配置就是 RTL 配置：比周期、跑 SPEC 都不设环境变量；PMU 默认开（`PMU=0` 关）。
- SPEC、Linux 26 窗、完整 Linux、DC 综合在 `eda` 集群上跑，见 [docs/SERVER.md](docs/SERVER.md)；合入门槛和每晚回归见 WORKFLOW 第 8 节。
