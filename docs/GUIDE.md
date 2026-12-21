# 文档导航

AI-Huma = 总仓库 + 三个子仓库。**总仓库 `docs/` 放全项目的规则、记录和待办；子仓库只放"本仓库是什么、怎么跑、模块怎么设计"**，各自的 README 是那个仓库的文档索引。

```
AI-Huma/            总仓库：全项目文档（本目录）、GEMINI.md、.agents/skills/、scripts/doc_lint.py
├── function-model/ 功能模型：架构行为的标准；SPEC 检查点；Linux 镜像
├── trace-model/    时序模型：周期的标准；核参数的唯一来源（include/config.h）；架构探索
└── rtl/            SystemVerilog 实现 + 测试平台
```

## 1. 我要……看哪份

| 要做的事 | 看 |
|---|---|
| 第一次了解项目 | [../README.md](../README.md) |
| 全片 SoC 地址映射、引脚、外设与复现边界 | [SOC_SPEC.md](SOC_SPEC.md) |
| 规则：分支、提交、正确性、综合门禁、多 Agent 协作 | [WORKFLOW.md](WORKFLOW.md) |
| 多 Agent 协作（`Master`/`Servant`/`Worker`/`Reviewer`） | [agent_flow/README.md](agent_flow/README.md)、[REVIEW_POLICY.md](agent_flow/REVIEW_POLICY.md) |
| 待 `Master` 批复的合入候选（`Ready-to-Merge`） | [READY_TO_MERGE.md](READY_TO_MERGE.md) |
| 现在的性能 / 时序数字 | [MAIN_RECORDS.md](MAIN_RECORDS.md) 最新一行；rtl [09-synthesis-report.md](../rtl/docs/09-synthesis-report.md) |
| 接下来做什么 | [TODO.md](TODO.md) |
| 某次提交做了什么、怎么验证 | [LOG.md](LOG.md) |
| 做一次架构 / 性能探索 | [WORKFLOW.md](WORKFLOW.md) 第 4、5 节；先查 [EXPLORATION.md](EXPLORATION.md) 有没有人做过 |
| 在集群上跑 SPEC、Linux、综合 | 本地未跟踪的集群环境说明与 `local.env`；TMA 口径 [PMU.md](PMU.md) |
| 构建 / 运行 trace-model、它的 gate、环境变量、核参数 | trace-model [README.md](../trace-model/README.md)（索引其余文档） |
| 写或改 RTL、跑 RTL 门禁 | rtl [docs/README.md](../rtl/docs/README.md)、[scripts/README.md](../rtl/scripts/README.md)、模块文档 [modules/](../rtl/docs/modules/) |
| 功能模型、SPEC 检查点、Linux 镜像 | function-model [README.md](../function-model/README.md) |

## 2. 总仓库 `docs/`

| 文档 | 管什么 | 什么时候写 |
|---|---|---|
| [SOC_SPEC.md](SOC_SPEC.md) | 全片 SoC 外部规格、地址映射与开源/私有边界 | SoC 顶层接口或外设变化时 |
| [WORKFLOW.md](WORKFLOW.md) | 全项目规则和流程 | 规则变化时 |
| [TODO.md](TODO.md) | **唯一的**待办清单 | 随时；做完删掉，在 LOG 留一行 |
| [LOG.md](LOG.md) | 每个 commit 一行 | 每次提交 |
| [EXPLORATION.md](EXPLORATION.md) | 每次探索的索引；`EXP-068` 起正文在 [exp/](exp/README.md)，更早的在 `archive/` | 每次探索 |
| [MAIN_RECORDS.md](MAIN_RECORDS.md) | 每次合入 main 一行 + "变化"一节；**当前数字的权威来源** | 每次合入 main |
| [PMU.md](PMU.md) | PMU 事件、TMA 口径 | PMU 变化时 |
| [agent_flow/](agent_flow/README.md) | 多 Agent 协作图、`Reviewer`（Codex）宪章与 JSON Schema | 协作或评审规则变化时 |
| [READY_TO_MERGE.md](READY_TO_MERGE.md) | `Ready-to-Merge` 待 `Master` 批复候选队列 | 改周期/架构项过 G3 时 |

`GEMINI.md` 是 AI 助手每轮遵守的红线；`.agents/skills/*/SKILL.md` 是按任务加载的操作清单（集群、探索、RTL 开发、合入 main）。

## 3. 每类信息只记在一处

| 信息 | 只记在 | 别处怎么做 |
|---|---|---|
| 规则、流程 | [WORKFLOW.md](WORKFLOW.md) | 子仓库、skills 只写具体命令，链接过来 |
| 待办 | [TODO.md](TODO.md) | 风险登记簿只记风险，README 不列"下一步" |
| 当前性能、时序 | [MAIN_RECORDS.md](MAIN_RECORDS.md) | README 只写一句；trace-model `PROJECT.md` 只放 gate 的标准周期 |
| 实验数字和结论 | [EXPLORATION.md](EXPLORATION.md) / `exp/` | LOG 写 EXP 编号 |
| 核参数 | trace-model `include/config.h` | rtl `ttg_cfg_pkg.sv` 由 `make cfg` 生成 |
| 验证缺口、风险 | rtl [08-risk-register.md](../rtl/docs/08-risk-register.md) | 要补的动作写进 TODO |

新增、挪动或删除文档时更新本页和对应 README；`python3 scripts/doc_lint.py` 查断链和已删名字残留。一次性过程文档用完就删，历史看 git log。新文档用中文。
