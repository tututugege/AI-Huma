# 文档导航

AI-Huma 由总仓库和三个子仓库组成，文档分两层：**总仓库 `docs/` 放全项目的规则、记录和待办**；**各子仓库只放“本仓库是什么、怎么跑、模块怎么设计”**。
已完成或退役的临时过程文档不再长期堆积在工作区，统一在 git 历史中查阅。

```
AI-Huma/                                  总仓库（开发机 iprc-jump：~/AI-Huma）：全项目文档（本目录）
├── function-model/                       功能模型：架构行为的标准；SPEC BBV/SimPoint/检查点
├── trace-model/                          时序模型：周期的标准；核参数的唯一来源（include/config.h）；架构探索
└── rtl/                                  SystemVerilog 实现 + 整核测试平台
~/rv64spec/                               本机（iprc-jump）工具与本地镜像：verilator_src(5.052)、linux_j.bin 等
/nfs_global/S/houruyao/（eda-04..10）     集群共享数据与工具：spec06_rv64gc/、linux_ckpt_rv64gc/、tools/oss-cad-suite/
```

## 1. 我要……看哪份

| 要做的事 | 先看 | 再看 |
|---|---|---|
| 第一次了解项目 | [../README.md](../README.md) | 本文第 2 节 |
| 知道规则：分支、提交、正确性标准、什么时候能合入 main | [WORKFLOW.md](WORKFLOW.md) | rtl [06-equivalence-policy.md](../rtl/docs/06-equivalence-policy.md) |
| 查现在的性能、面积数字 | [MAIN_RECORDS.md](MAIN_RECORDS.md)（最新一行） | rtl [09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) 第 21–23 节（最近几次合入的 DC / Tier 1 数字） |
| 查接下来要做什么 | [TODO.md](TODO.md) | — |
| 查某次改动做了什么、怎么验证的 | [LOG.md](LOG.md) | 对应仓库的 git log |
| 做一次架构/性能探索 | [WORKFLOW.md](WORKFLOW.md) 第 4、5.1 节 | [EXPLORATION.md](EXPLORATION.md)（先看有没有人做过） |
| 把探索结论合入 main | [WORKFLOW.md](WORKFLOW.md) 第 6 节（步骤清单，含 6.1 文档整理） | [MAIN_RECORDS.md](MAIN_RECORDS.md) 的格式 |
| 查某个环境变量（运行时开关）的含义和默认值 | trace-model [docs/ENV_VARS.md](../trace-model/docs/ENV_VARS.md)（运行时读取的全部环境变量；默认配置 = RTL） | trace-model [docs/PROJECT.md](../trace-model/docs/PROJECT.md) |
| 构建 / 运行 rv64（`XLEN=64`） | [../README.md](../README.md) “复现”的 rv64 段 | rtl [scripts/README.md](../rtl/scripts/README.md)、[EXPLORATION.md](EXPLORATION.md) EXP-029 |
| 在集群 / 服务器上跑 SPEC | [SERVER.md](SERVER.md) | [PMU.md](PMU.md)（TMA 口径） |
| 构建、跑 trace-model 和它的 gate | trace-model [README.md](../trace-model/README.md) | trace-model [docs/PROJECT.md](../trace-model/docs/PROJECT.md)（架构、gate、参数开关） |
| 改核参数（IQ 大小、端口数……） | trace-model [docs/PROJECT.md](../trace-model/docs/PROJECT.md) “Configuration knobs” | rtl [scripts/README.md](../rtl/scripts/README.md)（`make cfg`、`lint_chip.sh`） |
| 写或改 RTL | rtl [docs/README.md](../rtl/docs/README.md) | [01 编码规范](../rtl/docs/01-rtl-coding-standard.md)、[modules/](../rtl/docs/modules/) 里该模块的笔记 |
| 跑 RTL 门禁、Linux、综合 | rtl [scripts/README.md](../rtl/scripts/README.md) | 核侧 `core_tb`：[soc_top.md](../rtl/docs/modules/soc_top.md)；全片 SoC `soc_tb`：[chip_top.md](../rtl/docs/modules/chip_top.md) |
| 快速评估架构改动的面积与时序（Tier 0~2b） | [exp/EXP-071-fast-ppa-eval.md](exp/EXP-071-fast-ppa-eval.md) | rtl [scripts/README.md](../rtl/scripts/README.md)（统一入口 `rtl/scripts/fast_ppa.sh`） |
| 评估 RTL 验证的可信度、已知缺口 | rtl [08-risk-register.md](../rtl/docs/08-risk-register.md) | [TODO.md](TODO.md) “待做：验证” |
| 生成或回放 SPEC 检查点 | function-model [scripts/spec/README.md](../function-model/scripts/spec/README.md) | function-model [docs/SIMPOINT_SPECINT2006.md](../function-model/docs/SIMPOINT_SPECINT2006.md)（原理）；trace-model `scripts/spec/replay.sh` |
| 生成 Linux 镜像 | function-model [linux/README.md](../function-model/linux/README.md) | — |
| function-model 的 difftest、检查点恢复 | function-model [docs/DIFFTEST.md](../function-model/docs/DIFFTEST.md) | [FRONTDOOR_RESTORE.md](../function-model/docs/FRONTDOOR_RESTORE.md)、[SPIKE_DIFFTEST.md](../function-model/docs/SPIKE_DIFFTEST.md) |

## 2. 全部文档

### 总仓库 `docs/`（全项目）

| 文档 | 管什么 | 什么时候写 |
|---|---|---|
| [GUIDE.md](GUIDE.md) | 本导航 | 增删文档时 |
| [WORKFLOW.md](WORKFLOW.md) | 全项目的规则和流程：分支与提交、正确性标准（含 XLEN）、harness、实验流程、记录要求、合入 main 的步骤、文档整理（合入时检查 + 每月全面审查） | 规则变化时 |
| [TODO.md](TODO.md) | **唯一的**待办清单（进行中 / 待做：验证、RTL 实现、各次合入后的收尾、流程与工具） | 随时；做完删除并在 LOG 留一行 |
| [LOG.md](LOG.md) | 每个 commit 一行：做了什么、怎么验证、结论 | 每次提交 |
| [EXPLORATION.md](EXPLORATION.md) | 每次架构/性能探索索引表（`EXP-068+` 独立单文件放 [exp/](exp/README.md)，`EXP-001~067` 正文已归档至 [archive/EXPLORATION_001_067.md](archive/EXPLORATION_001_067.md)） | 每次探索 |
| [SERVER.md](SERVER.md) | 开发机与集群怎么用：当前开发机 `iprc-jump`（9950X3D）、`login-inband`、`eda` 计算集群、NFS SPEC/Linux/Spike/DC 路径与综合/批跑流程 | 换服务器或流程变化时 |
| [PMU.md](PMU.md) | 性能监控单元：事件表、TMA 口径、硬件计数器块、trace-model 分析层、接进 RTL 的计划 | PMU 设计变化时 |
| [MAIN_RECORDS.md](MAIN_RECORDS.md) | 每次合入 main 一行（版本、正确性、性能、RTL 周期、综合）+ 一节“变化”；**当前数字的权威来源** | 每次合入 main |
| [exp/README.md](exp/README.md) | `EXP-068` 起每个实验一个文件 `exp/EXP-<编号>-<简称>.md` 的约定和模板；`exp/WIP-<名字>-handoff.md` 是进行中工作的交接记录（合入后删掉，结论写进 EXP 文件） | 新实验、交接时 |
| `archive/` | 归档的历史正文（`EXPLORATION_001_067.md`） | 不再修改 |
| `workflow_fig.*`、`multi_agent_fig.*`、`workflow.pptx` | 介绍项目流程用的图和幻灯片 | — |

### 总仓库其它文件

| 文件 | 管什么 |
|---|---|
| [../GEMINI.md](../GEMINI.md) | AI 助手每轮必须遵守的红线和导航（规则正文仍在 WORKFLOW / SERVER / 本文） |
| `../.agents/skills/<名字>/SKILL.md` | 按任务加载的操作清单：`ai-huma-eda`（集群）、`ai-huma-exp`（trace-model 探索）、`ai-huma-rtl-dev`（RTL 开发）、`ai-huma-merge-main`（合入 main） |
| `../scripts/doc_lint.py` | 文档检查：断链、已删名字残留、超长活文档（第 4 节） |
| `../scripts/ppa_est.py` | Tier 0 快速 PPA 估算（SRAM 宏拼接、面积），由 `rtl/scripts/fast_ppa.sh --tier 0` 调用，只在 `eda` 上跑 |

### function-model

| 文档 | 管什么 |
|---|---|
| [README.md](../function-model/README.md) | 功能模型是什么、怎么构建和运行、接口 |
| [docs/DIFFTEST.md](../function-model/docs/DIFFTEST.md) | difftest 接口 |
| [docs/SPIKE_DIFFTEST.md](../function-model/docs/SPIKE_DIFFTEST.md) | 与 Spike 的对比 |
| [docs/FRONTDOOR_RESTORE.md](../function-model/docs/FRONTDOOR_RESTORE.md) | 前门检查点恢复（`ckpt2stub`） |
| [docs/SIMPOINT_SPECINT2006.md](../function-model/docs/SIMPOINT_SPECINT2006.md) | SimPoint 原理；现行流程与上游流程的对照 |
| [scripts/spec/README.md](../function-model/scripts/spec/README.md) | SPEC 检查点脚本（早期 rv32imab 流程记录；现行 rv64gc 535 点库位于集群 `/nfs_global/S/houruyao/spec06_rv64gc/`，见 [SERVER.md](SERVER.md)） |
| [linux/README.md](../function-model/linux/README.md) | Linux 镜像（OpenSBI + 内核 + initramfs）的生成 |

### trace-model

| 文档 | 管什么 |
|---|---|
| [README.md](../trace-model/README.md) | 是什么、建模方式、代码风格、构建、gate |
| [docs/PROJECT.md](../trace-model/docs/PROJECT.md) | 架构、来历、gate 和大程序标准周期、参数开关（`CFG_*`）、验证手段 |
| [docs/SCHEDULING.md](../trace-model/docs/SCHEDULING.md) | 一拍的调度：模块契约、自动生成的 `SimCpu::cycle()`、共享状态与核对脚本 |
| [docs/ENV_VARS.md](../trace-model/docs/ENV_VARS.md) | 运行时读取的全部环境变量，默认配置 = RTL 配置，比周期无需任何环境变量 |
| [docs/STYLE.md](../trace-model/docs/STYLE.md) | 代码风格规则（模块结构、命名、写法） |
| `docs/archive/` | 历史阶段重构过程笔记归档（`LSU_PIPE*.md`、`LSU_TIMING.md`、`LINUX_ALIGN.md`、`FRONT_MODULES.md`） |
| `front-end/*.md` | 上游带来的前端写法规范和训练函数清单（前端代码的参考） |

### rtl

| 文档 | 管什么 |
|---|---|
| [docs/README.md](../rtl/docs/README.md) | rtl 文档索引、常用命令、目录结构 |
| [00-scope-and-decisions.md](../rtl/docs/00-scope-and-decisions.md) | 范围、参考、技术决策 |
| [01-rtl-coding-standard.md](../rtl/docs/01-rtl-coding-standard.md) | 编码规范（lint 检查） |
| [04-cpp-to-rtl-mapping.md](../rtl/docs/04-cpp-to-rtl-mapping.md) | C++ 构造到 SV 的写法对照 |
| [05-module-tracker.md](../rtl/docs/05-module-tracker.md) | 模块进度表（自动生成） |
| [06-equivalence-policy.md](../rtl/docs/06-equivalence-policy.md) | 正确性原则：现行门禁、不比较什么 |
| [08-risk-register.md](../rtl/docs/08-risk-register.md) | 风险登记簿（只记风险） |
| [09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) | 综合报告：TSMC 28nm DC 签核与 Tier 0–2b 快速 PPA 的方法和逐模块数字（第 15–23 节） |
| [modules/](../rtl/docs/modules/) | 每个模块的设计笔记（开发前必须先更新，见 `WORKFLOW.md` 第 7 节） |
| [deviations.md](../rtl/docs/deviations.md) | 旧体系的差异登记（不再新增，S 编号仍被引用） |
| [scripts/README.md](../rtl/scripts/README.md) | 脚本索引 |

## 3. 每类信息只记在一处

| 信息 | 只记在 | 别处怎么做 |
|---|---|---|
| 规则、流程 | [WORKFLOW.md](WORKFLOW.md) | 子仓库只写本仓库的具体命令，链接过来 |
| 待办 | [TODO.md](TODO.md) | 风险登记簿只记风险；README 不再列“下一步” |
| 当前性能、面积 | [MAIN_RECORDS.md](MAIN_RECORDS.md) | README 只写一句概况；trace-model `PROJECT.md` 只放 gate 要用的标准周期 |
| 实验数字和结论 | [EXPLORATION.md](EXPLORATION.md) | LOG 那一行写 EXP 编号 |
| 某次提交做了什么 | [LOG.md](LOG.md) + commit 说明 | — |
| 核参数 | trace-model `include/config.h` | rtl 的 `ttg_cfg_pkg.sv` 由 `make cfg` 生成，不手写 |
| 验证缺口、风险 | rtl [08-risk-register.md](../rtl/docs/08-risk-register.md) | 要补的动作写进 TODO |
| 生成的数据在哪、怎么生成 | 生成它的脚本的 README（如 `scripts/spec/README.md`） | 不放 `/tmp` |

## 4. 维护约定

- 新增或挪动文档时更新本导航；挪动后检查相对链接（所有仓库都不应有坏链接）。
- 文档整理的规则（每次合入 main 时检查、每月全面审查及清单）见 [WORKFLOW.md](WORKFLOW.md) 第 6.1 节；可用 `python3 scripts/doc_lint.py` 一键检查断链、已删关键字残留与超大活文档。
- 一次性过程文档与退役文档直接删除，历史查阅 git log。
- 新写的文档用中文；trace-model 已有的英文文档暂不翻译。
- 子 agent 交回的设计文档（如 `LDSTA_MERGE.md`、`UNIFIED_FTQ.md`）跟着它所在的实验分支提交，结论摘要写进 [EXPLORATION.md](EXPLORATION.md)。
