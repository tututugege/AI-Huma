# AI-Huma 工作流程

适用于 `function-model`、`trace-model`、`rtl` 三个仓库：一个想法怎样被量化（第 4–5 节）、怎样同步到 RTL（第 7 节）、怎样合入 main（第 6、8 节）。

## 1. 分支与提交

1. **`main` 上只有已验证、已对齐的东西。** 探索一律放分支 `exp/<名字>`（RTL 模块分支 `rtl/<模块>`）。
2. **合入 `main` 的条件**：RTL 和 trace-model 同时跑通、周期逐拍对齐、第 8.1 节的检查全部通过。三个仓库一起合，不单独先放一边。
3. **没有明确要求不提交、不推送**（唯一例外：满足第 9 节 `Fast-Track` 全部 5 条硬准入并经 `Reviewer` G3 放行的 0-cycle 纯增益改动，允许由 `merger` Worker 合入本地 `main`，但仍**严禁自动 `git push`**）。提交作者遵循本地 `git config` 配置。
4. **每个 commit 只做一件事**，标题写清做了什么；提交后在 [LOG.md](LOG.md) 追加一行。
5. **每个改动附验证结果**（周期数、通过了哪些检查），写在 commit 说明和 LOG 里，不写"应该没问题"。

## 2. 正确性标准

- **trace-model**：每个 gate 程序以 difftest Success 结束；周期等于 `results/baseline/*.csv`（有意改默认配置时按第 6 节第 2 步重写基线）。
- **rtl**（`rtl/docs/06-equivalence-policy.md`）：整核测试平台逐条提交与 function-model 一致（PC + 目的寄存器值）；合入 main 时同一配置下 RTL 与 trace-model 每个程序周期相等。逐条对比不比 store 数据和内存，改了访存 / 外设路径时还要对比串口输出。
- **function-model**：提交序列与 Spike 一致。
- **只有 rv64gc**（`XLEN=64`、`FP=1`、`RVC=1`）。rv32 在各仓库的 `rv32-legacy` 分支，不加 rv32 门禁。

## 3. Harness

### 3.1 trace-model

| harness | 命令 / 说明 |
|---|---|
| gate（62 个基础程序、同一批关预取、68 个 C 程序） | `scripts/run_gate.sh build/simulator <out>`；`PF_ENABLE=0 BASELINE=results/baseline/baseline_nopf.csv scripts/run_gate.sh ...`；`scripts/run_gate_c.sh build/simulator <out>` |
| 大程序 | dhrystone、coremark（`rtl/programs/big`）、memory-stress；标准周期在 `trace-model/docs/PROJECT.md` |
| Linux | `scripts/linux_check.sh <模拟器> <镜像>`，从复位到 `rv64 login:`（镜像路径按本地 `local.env` 配置） |
| 调度检查 | `scripts/comb/comb_graph.py --check` |
| 静态与单测 | `make check`（组合调度检查 + `scripts/check_env_vars.py` 环境变量文档对齐 + VIPT 竞态 / SIMD / DirtyArray / ZeroCopy / STQ CAM 等价单测） |

### 3.2 rtl

两套测试台各管一件事：`tb/core/core_tb`（顶层 `soc_top`）对齐 trace-model、逐条对 function-model、跑 SVA / riscv-tests / fuzz / Linux 窗口；`tb/soc/soc_tb`（顶层 `chip_top`）验全片 SoC（AXI 互联和真实外设）。命令细节见 `rtl/scripts/README.md`。

| harness | 说明 |
|---|---|
| lint | `scripts/lint.sh`（全仓，每个目录跑 svlint + Verilator）、`lint_chip.sh`（`soc_top`）、`lint_soc.sh`（`chip_top`）；不允许关掉 UNOPTFLAT 告警（Verilator 的假组合环要在 RTL 里拆掉） |
| `fm_gate.sh` | `ref_cycles.txt` 里全部程序在 `core_tb` 上逐条对比，周期与参考相等；可加 `SOC_SVA=1` / `SOC_XINIT_UNIQUE=1` / `SOC_TB_FM_STRICT=1` |
| 随机上电 | SRAM 复位期间清零（`ttg_rst_sweep`，`rtl/docs/modules/common.md` 4.1 节）；`SOC_XINIT_UNIQUE=1 CORE_VOPT=-DSYNTHESIS` 构建，`SOC_TB_RAND_INIT=<种子>` 跑 `fm_gate`，全部通过、周期不变 |
| `soc_gate.sh` | lint_soc + AXI 单元测试 + `soc_tb` 定向测试；`--linux` 跑 BootROM → OpenSBI → Linux |
| `riscv_tests_gate.sh`、`tools/fuzz/` | 官方 riscv-tests（152 个）、随机指令对拍 |
| Linux | 快速：`linux_segments_cmp.sh`（26 窗，RTL 对模型的 PT / UP 指纹 + 逐条检查）；完整：`linux_gate.sh`（8 线程 `core_tb`，从复位到登录） |
| 综合 | `scripts/fast_ppa.sh --tier 0\|1\|2a\|2b\|2c`（[EXP-071](exp/EXP-071-fast-ppa-eval.md)）；日常精细时序走 **Tier 2c**（`extract_char.tcl` + `run_tier2c_dc_local.sh`，4 核标准 `compile_ultra`）+ **Tier 2b `--pt-only`**（3 分钟 `.ddc` 换血 + PT CCS 全局 STA）+ `extract_paths.tcl` 白盒 JSON；全量 DC 签核在计算集群夜间跑 |

### 3.3 默认就对

- **模型默认配置 = RTL 配置。** 和 RTL 比周期、生成参考、跑 SPEC 都不设环境变量。模型里 RTL 没有的、会改周期的机制直接删，不加"比 RTL 时要关"的开关。PMU 默认开（不改周期）。
- **依赖按版本自己构建**：trace-model 的 Makefile 和 rtl 的 `scripts/fm_lib.sh` 都从 function-model 的固定版本 `FM_REV` 构建；升级就两处一起改。脚本默认路径指向本仓库自己构建的产物。
- **参考数据只有一个入口**：模型基线 `scripts/write_baseline.sh`，RTL 参考周期 `scripts/regen_refs.sh`。
- **门禁不拿"产物文件存在"当成功**：先删旧产物，用构建退出码判断。

### 3.4 新特性要带测试

- 新特性补一个能稳定触发它的短程序：rtl `programs/directed/`，周期进 `scripts/ref_cycles.txt`；在没有该特性的旧实现上确认它会失败。不要把 Linux 当唯一测试（推测窗口里的问题一个短程序几秒就能复现）。
- 新 harness 先植入一个已知错误，确认能抓到。删代码靠重写加对比测试，不靠覆盖率裁剪。
- 测量写清测的是什么、跑了几次、机器负载。

## 4. 探索实验

1. 从 `main` 切 `exp/<名字>`，实现默认关闭（环境变量或编译开关）。
2. 关闭时 gate 和大程序周期不变；开启时功能自检通过，再记性能数字。
3. 提交到实验分支，LOG 写"未合入"，在 [EXPLORATION.md](EXPLORATION.md) / `exp/` 写记录（第 5 节），负面结果也记。
4. 有结论后和负责人讨论，要合入就走第 6 节。

## 5. 记录

| 文件 | 什么时候写 | 写什么 |
|---|---|---|
| [LOG.md](LOG.md) | 每次 commit | 一行：做了什么、怎么验证、结论 |
| [EXPLORATION.md](EXPLORATION.md) / `exp/EXP-xxx-*.md` | 每次探索（不论结论） | 问题、开关和默认值、模型近似、负载、结果表、结论和未覆盖的风险、复现命令 |
| [MAIN_RECORDS.md](MAIN_RECORDS.md) | 每次合入 main | 一行：各仓库 commit、门禁通过数、固定负载周期 / IPC、SPEC、快速综合的 WNS（没做写"未做"和原因）；下面一节"变化"：配置变化、设计改动和修掉的 bug、验证范围、已知回退、EXP 编号 |

原始日志不进仓库。SPEC 一律带 `PMU=1`（TMA 一级随周期一起报）；旧 main 的 SPEC 数字先查 `MAIN_RECORDS.md`、`EXPLORATION.md` 和 NFS `spec06_rv64gc/tm/res_*`，有就引用，不重跑。

## 6. 合入 main 的步骤

1. **只合结论**：实验插桩、近似、脚本留在 `exp/` 分支；从 `main` 切新分支放干净的实现。
2. **trace-model 分两步提交**：先加开关、默认保持原设计（周期全不变）；再单独提交新默认值，同时重写基线和 `docs/PROJECT.md` 的标准周期。
3. **rtl 跟模型默认值走**：`make cfg` 生成的 `ttg_cfg_pkg.sv` 与实验时的配置包逐字节相同；`regen_refs.sh` 重生成 `ref_cycles.txt`。
4. **在提交后的代码上跑第 8.1 节的检查**，不拿实验时的结果代替。
5. **采纳就删旧开关**：分支里引入的每个开关，另一个取值没人用就写死、删分支、删文档说明（模型和 RTL 同步）。确实要留两种取值的，各自要有回归并在文档里写明谁在测。
6. **记录和文档**：`MAIN_RECORDS.md`、`LOG.md`、`EXPLORATION.md` 状态、`TODO.md`（做完的删掉）；改了模型时序并跑完 SPEC06 386 点时，同步跑 `trace-model/scripts/pmu/spec_tma_weighted.py` 刷新 `docs/PMU.md` 第 7 节（0 额外仿真时间，约 2 秒）并更新根目录 `README.md` 的 `## 性能基准（SPECint2006）` 跑分表；同一个提交里更新受影响的 `GEMINI.md`、skills、模块文档、`ENV_VARS.md` 里过时的说法，跑 `python3 scripts/doc_lint.py`。
7. **合入**：各子仓库快进合入 `main`，总仓库更新子模块指针。

文档每月全面审查一次（大改动后加一次）：过时的状态词、已删的开关和名字、失效的链接和命令、文档之间数字不一致、新功能没文档。结果每个仓库在 LOG 记一行。

## 7. RTL 的开发流程（文档先行）

每个原子模块在 `rtl/docs/modules/<模块>.md` 有一份文档（模板 `TEMPLATE.md`，10 节：职责、配置、接口、结构、一拍内数据流、关键路径、与模型的差异、验证、参数开关、变更记录）。**改 RTL 之前先改文档，提交之前再核对一遍。**

### 7.1 步骤

1. 定模块（跨模块就一个个来），在模块文档里写清改什么、为什么、对接口 / 结构 / 数据流 / 关键路径的影响；涉及模型行为的先在 trace-model 按第 4 节做实验。
2. 按文档改 RTL，一个提交一件事。
3. 验证：`lint_chip` 0；`fm_gate` 全部通过、周期相等；新行为补短程序（3.4）；改写组合逻辑结构时做等价检查（形式证明，或新旧并排随机对比并植入一个错误确认能抓到；测试放 `rtl/tests/`）。
4. 提交前按 7.3 核对文档；文档和 RTL 在同一个提交里，说明里写"文档已核对：<模块>.md"（没东西要改也写"文档已核对，无需改动"）。

### 7.2 文档怎么写

- 事实来源是当前的代码；每个数字写出对应的常量名，不凭记忆。从旧文档带过来的说法要重新核对，核对不了的单列"未核对"。
- 用大白话；代码里的占位、死分支如实说，或者删掉。
- 与模型的差异（有意简化、没复刻的、模型疑点）全部写在"与模型的差异"一节。
- 时序 / 深度数字写口径（工具、约束、单模块还是整体）和日期；没量过写"待测"。

### 7.3 提交前核对清单（改 RTL、SVA 或测试平台时）

- [ ] 配置：文档里的常量、大小、位宽与 `ttg_cfg_pkg.sv` / 模块 pkg 一致（逐个 grep）；
- [ ] 接口：端口增删改与接口表一致；
- [ ] 结构：新增、删除、改名的文件与文件表（文件、行数、职责）一致；
- [ ] 数据流：优先级、同拍 / 寄存、flush 行为、阶段顺序的描述已更新；
- [ ] 关键路径：改了组合逻辑的模块跑了快速综合（8.1），第 6 节和 `depth:` 已更新；
- [ ] 与模型的差异：新增或消除的已登记；`ref_cycles`、`make cfg` 同步；
- [ ] 验证：新的 SVA、定向测试、等价测试、门禁结果写进第 8 节；
- [ ] 变更记录：第 10 节加一行。

紧急修 bug 可以先改 RTL，文档当天补，提交说明写"文档待补"。

### 7.4 编码与体量

编码规范见 `rtl/docs/01-rtl-coding-standard.md`。体量是建议：文件大约 800 行、`always_comb` 大约 120 行时 svlint 给 S10 提示，不算失败；明显超过且有清楚的功能边界时再拆，不为凑行数拆。

### 7.5 机器负载

- 综合（Yosys / DC）在计算集群（`remote-cluster`）跑（Mac 有 Yosys + yosys-slang，PrimeTime / DC 仅位于计算集群）。同一台机器上综合和整核 Verilator 编译 / 仿真不同时跑；综合最多 2 个并行，大模块（`lsu`、`bpu`、`front_top`、`back_top`、整芯片）一次 1 个。
- 本机批量仿真最多 4 个并行任务。

## 8. 合入 main 的门槛与每晚回归（2026-11-29）

**合入 main 只跑快的检查（一小时内出结果）；慢的全量检查（DC 签核综合、从复位启动的完整 Linux、RTL 跑 SPEC）每晚对 main 跑一次。** 每晚出了问题，第二天在当天合入的提交里定位、修复或撤回，不让问题在 main 上叠加。

### 8.1 合入 main 前（每次）

| 检查 | 适用 | 说明 |
|---|---|---|
| `lint.sh`（全仓）、`lint_chip.sh`、`lint_soc.sh` | 改了 RTL | 0 失败（S10 提示不算） |
| `fm_gate.sh`、单元测试、模型门禁（62 / 关预取 62 / C 68） | 都要 | 周期与参考逐个相等 |
| 结构改动的等价检查 | 改写了组合逻辑结构 | 形式证明，或新旧并排随机对比（7.1 第 3 步） |
| Linux 26 窗（`linux_segments_cmp.sh`） | 改了 RTL 或模型时序 | RTL 与模型 PT / UP 指纹全等、逐条检查 0 不一致；服务器上各窗并行 |
| 真实 DC 关键路径验证（Tier 2c + Tier 2b `--pt-only`） | 改了 RTL 逻辑 | 日常改 RTL 走 `extract_char.tcl` + Tier 2c（4 核标准 `compile_ultra`，**不加 `-no_design_rule`**，`CHAR_TCL_MISSES=0`，同约束 Apples-to-Apples）+ Tier 2b `--pt-only` 换血全局 PT CCS STA（~3 分钟）；不拿 Tier 1（Yosys+PT）或 `dc-ultra-relax` 作精细关键路径放行依据；和 `docs/TIMING.md` / 基线 `.ddc` 对比 |
| SPEC06 386 点（`PMU=1`） | 改了 trace-model 时序 | 合入前跑完，分数进 `MAIN_RECORDS.md` 与根目录 `README.md`（`## 性能基准（SPECint2006）`）；顺手跑 `trace-model/scripts/pmu/spec_tma_weighted.py --strict` 刷新 `docs/PMU.md` 第 7 节（`doc_lint.py` 自动检查是否滞后） |

**关键路径硬红线与面积尺度**：
- **只卡决定 Fmax 的关键路径（WNS / CPL）**：改动后目标模块被触及路径的最差关键路径**严禁比基线真实变差**（未改动路径 `≤ 15 ps` EDA 综合抖动与 `≤ 2` 条非关键 DRC 按 [REVIEW_POLICY.md](agent_flow/REVIEW_POLICY.md) 红线 1 记 `NIT` 放行；既不能拉长原顶路径，也不能让新路径反超成为更差的新瓶颈）。只要不恶化关键路径、不影响整体 Fmax，非关键路径上合理的逻辑增加或局部 TNS 轻微波动不拦合入。
- **面积适度放宽**：合理换取性能或关键路径改善的面积增幅可接受（不作一票否决门槛），但严守全核 **100% 纯同步 1RW 大 SRAM** 红线。只删代码、改名、不改结构的改动可跳过综合，提交说明写明。

### 8.2 每晚（对当天 main 的最后一个提交）

1. **DC 签核综合**：每个大模块一个任务（`front_top`、`back_top`、`core_tile`、`l2_cache`、`l3_subsys`、`dcache`、`isu`、`lsu`、`rob`、`exu`、`bpu`、`icache` 等），分到 `eda` 节点并行，每个节点同时最多一个大综合；结果进 `docs/TIMING.md`，和前一晚比较。
2. **从复位启动的完整 Linux**：8 线程 `core_tb` 跑到 `rv64 login:`，逐条对功能模型 0 不一致。
3. **RTL 跑 SPEC06 386 点**：检查点在 RTL 上跑（10M 预热 + 10M ROI，见 `rtl/docs/08-risk-register.md` V-1），每点周期与同一版本的 trace-model 对照，不一致的点列出来。
4. **随机测试**：随机上电的 `fm_gate`、`riscv_tests_gate.sh`、`tools/fuzz/` 一批种子。
5. **汇总**：一页结果（各模块 WNS / 逻辑级数与前一晚的差、Linux 是否到登录、SPEC 逐点对齐、各项测试），放 NFS 结果目录并更新 `docs/TIMING.md`；全部通过的提交打标签 `nightly-green-<日期>`。

### 8.3 每晚出问题时

- 第二天在当天合入的提交里二分，定位到具体提交；当天修好或撤回。
- 已知会让每晚结果变化的合入（有意的时序取舍），合入时在 `MAIN_RECORDS.md` 预先写明。
- 需要稳定版本时用最近的 `nightly-green-*` 标签。

### 8.4 触发方式

开发机（`dev-host`）上的 cron 每晚触发，开发机只做调度：拉 main、静态编译 trace-model 与 `core_tb`、拷到集群共享存储、经跳板机把任务分到计算节点、早上收集结果；不在本机跑重任务。脚本和 crontab 一行放 `scripts/nightly/`（待写）。每晚全量 `dc-ultra` 对关键子模块加 `set_ungroup false` 保留接缝，产出次日 Tier 2c/2b 复用的基线 `.ddc` 与 `*_char.tcl`。

## 9. 多 Agent 协作与评审流程（Scheme C）

详见 [docs/agent_flow/README.md](agent_flow/README.md) 与 [REVIEW_POLICY.md](agent_flow/REVIEW_POLICY.md)。全流程划分为 4 个角色与 2 条合入通道：

| 角色 | 载体 | 职责边界 |
|---|---|---|
| **`Master`** | 人类负责人 | 决定大方向与优先级、审批 `Ready-to-Merge` 队列、处理 2 轮熔断升级 |
| **`Servant`** | AGY 主对话（保持轻上下文） | 拆解派活给 `Worker`、**统一调用 `Reviewer`**、管控 Plus 额度与串行合入、向 `Master` 精简汇报；**不直接读大段 RTL 或长日志** |
| **`Worker`** | 并行子代理（`explorer` / `rtl` / `merger`，Gemini 20x） | 在独立 `git worktree` 内干活（调研/建模/写 RTL/跑门禁/跑 Tier 2c&2b）；完成后只向 `Servant` 交 **5 行结单**（分支/路径、改了啥、门禁日志路径、DC 报告路径、3 个自查风险点） |
| **`Reviewer`** | Codex Plus 只读评审官（`call_codex_review.sh`） | 默认立场 `REJECT`，只读 `packet_builder.py` 直采打包的 `review_packet.md` 与关键 diff，输出严格 JSON Schema 裁决（[verdict_schema.json](agent_flow/verdict_schema.json)） |

### 9.1 放行闸门与双通道合入

1. **G0（纯 `explorer` Worker，0 次 `Reviewer`）**：多 worktree 并行做 TMA/白盒分析 + 论文调研 + Oracle 理想上限；收益不够直接写负面 `EXP-xxx` 归档。
2. **G2（`Reviewer` 铁关：准不准动 RTL）**：仅改微架构/周期时经过。`explorer` 跑完 `trace-model` 门禁 + SPEC06 386 后，由 `Servant` 打包送 `Reviewer` 审防作弊、1RW 合规与 ROI（单关最多 2 轮返工，超轮熔断升级 `Master`）。纯 0-cycle RTL 优化跳过 G2。
3. **G3（`Reviewer` 终审：`Fast-Track` vs `Ready-to-Merge`）**：`rtl` Worker 完成全部门禁、Linux 26 窗与 12nm 商用工艺真 DC（Tier 2c + Tier 2b `--pt-only`）后，由 `Servant` 打包送 `Reviewer` 终审：
   - **`Fast-Track`（直通本地 `main`）**：当且仅当 `Reviewer` 签出 `verdict: "APPROVE"` **且** `fast_track_eligible: true`（满足 `trace-model`/`function-model` 0 改动、`fm_gate` 78/78 严格 0 周期差、Linux 26 窗 100% 全等、关键路径不退化且有明确纯增益、等价测试与文档 §7.3 全齐），由 `Servant` 派 `merger` Worker 串行 rebase 复验并合入本地 `main`（不自动 `git push`），向 `Master` 发一行战报。
   - **`Ready-to-Merge`（待批队列）**：任何改变周期/IPC、微架构行为或存在权衡的改动，经 `Reviewer` G3 `APPROVE` 后写入 [READY_TO_MERGE.md](READY_TO_MERGE.md)，待 `Master` 拍板后再走第 6 节合入 `main`。
4. **集群防撞车纪律**：所有 `Worker` 提交计算集群仿真或综合任务前，**必须**通过本地集群节点锁脚本申请/释放节点锁（强制执行 `sim` vs `synth` 互斥、大综合独占与全集群 DC 并发上限）。
