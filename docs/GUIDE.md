# 文档导航

总仓库 `docs/` 放全项目规则、里程碑基线与探索索引；各子仓库 `README.md` 索引本仓构建、门禁与模块设计。

```text
AI-Huma/            总仓库：全项目文档（本目录）、GEMINI.md、.agents/skills/、scripts/doc_lint.py
├── function-model/ 功能模型：架构正确性标准；SPEC 检查点；Linux 镜像
├── trace-model/    时序模型：周期标准；核参数唯一来源（include/config.h）；架构探索
└── rtl/            SystemVerilog 实现 + core_tb / soc_tb 测试平台
```

## 1. 按任务查找

| 要做的事 | 看 |
|---|---|
| 了解项目架构、跑分与快速复现 | [../README.md](../README.md) |
| 全片 SoC 接口、地址映射与开源边界 | [SOC_SPEC.md](SOC_SPEC.md) |
| 开发、验证、综合与合入流程 | [WORKFLOW.md](WORKFLOW.md) |
| 多 Agent 协作与只读评审（可选） | [agent_flow/README.md](agent_flow/README.md)、[REVIEW_POLICY.md](agent_flow/REVIEW_POLICY.md)、[READY_TO_MERGE.md](READY_TO_MERGE.md) |
| 当前性能、时序与 TMA 画像 | [MAIN_RECORDS.md](MAIN_RECORDS.md)、[TIMING.md](TIMING.md)、[PMU.md](PMU.md) |
| 里程碑路线图与待做方向 | [TODO.md](TODO.md)；验证缺口见 [rtl/docs/08-risk-register.md](../rtl/docs/08-risk-register.md) |
| 查历史探索（避免重复踩坑） | [EXPLORATION.md](EXPLORATION.md) 与 `docs/exp/` |
| 构建/跑门禁/改 RTL 或模型 | [trace-model/README.md](../trace-model/README.md)、[rtl/docs/README.md](../rtl/docs/README.md)、[function-model/README.md](../function-model/README.md) |
| 历史归档（只读） | `docs/archive/`（早期 `MAIN_RECORDS`、`TIMING`、`EXPLORATION_001_067`、`AI_HUMA_LOG`） |

## 2. 单一事实源

| 信息 | 唯一维护位置 | 说明 |
|---|---|---|
| 规则与门禁流程 | [WORKFLOW.md](WORKFLOW.md) | `GEMINI.md` 与 Skills 只保留红线/操作清单 |
| 里程碑路线图 | [TODO.md](TODO.md) | 风险与验证缺口单记在 `rtl/docs/08-risk-register.md` |
| 主线性能与面积基线 | [MAIN_RECORDS.md](MAIN_RECORDS.md) | 重大里程碑更新；`README.md` 同步最新 SPEC 跑分表 |
| 时序计分板 | [TIMING.md](TIMING.md) | 整核 Top DC / 波次合批时刷新 |
| 探索实验结论 | [EXPLORATION.md](EXPLORATION.md) / `docs/exp/` | 架构/性能探索按需记录，含负面结论 |
| 核参数 | `trace-model/include/config.h` | RTL `ttg_cfg_pkg.sv` 由 `make cfg` 生成 |
| 逐提交历史 | `git log` | 不再手写逐 commit 日志表 |

增删或挪动文档后跑 `python3 scripts/doc_lint.py` 校验断链与过期关键词。
