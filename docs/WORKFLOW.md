# AI-Huma 工作流程

适用于 `function-model`、`trace-model`、`rtl` 三个仓库：量化探索（§4）、RTL 文档先行开发（§6）、分级门禁与合入 `main`（§5、§7）、多 Agent 协作（§8）。

## 1. 分支与提交纪律

1. **`main` 只放三仓对齐且已验证的内容**（仅维护 `rv64gc`：`XLEN=64 FP=1 RVC=1`）。探索一律切分支 `exp/<名字>`（RTL 用 `rtl/<模块>`），并行任务用 `git worktree`。
2. **合入 `main` 条件**：`rtl` 与 `trace-model` 同配置下逐程序 0 周期差、`rtl` 逐条提交与 `function-model` 一致、§7.1 门禁全绿；跨仓改动同步合入。
3. **不擅自合入/推送**：未经明确要求不合入 `main`、不 `git push`（`Fast-Track` 例外见 §8，仍严禁自动 `git push`）。
4. **每个 commit 只做一件事**，在 commit 说明里写清改动内容与实测验证结果（禁止写“应该没问题”）；逐提交历史统一看 `git log`，重大里程碑与跑分记入 [MAIN_RECORDS.md](MAIN_RECORDS.md)。

## 2. 正确性与“默认就对”原则

- **三仓标准**：`function-model` 对齐原生 Spike；`trace-model` 全部 gate difftest Success 且周期等于 `results/baseline/*.csv`；`rtl`（`rtl/docs/06-equivalence-policy.md`）逐条对齐 `function-model` 且与 `trace-model` 0 周期差。
- **默认就对**：`trace-model` 默认配置必须等于 RTL 配置；比周期、生成参考、跑 SPEC 均不靠环境变量凑齐；采纳优化时同批删除旧开关与死分支。
- **固定依赖与唯一入口**：`FM_REV` 固定 `function-model` 版本（`trace-model/Makefile` 与 `rtl/scripts/env.sh` 同步升级）；修改参考数据只走 `scripts/write_baseline.sh`（模型）和 `scripts/regen_refs.sh`（RTL）。
- **门禁判定**：先删旧产物，以命令退出码判成败。新特性补短定向程序进 `rtl/programs/directed/` 与 `ref_cycles.txt`，并确认旧实现会失败；新 harness 必做故障注入。

## 3. 核心测试平台与 Harness

- **`trace-model`**：`make check`（`comb_graph.py --check` + `check_env_vars.py` + C++ 单元等价测试）、三套 gate（`run_gate.sh` 62 基础 / `PF_ENABLE=0` 62 关预取 / `run_gate_c.sh` 68 C 程序）、`linux_check.sh`（启动至 `rv64 login:`）。
- **`rtl` 双测试台**：`tb/core/core_tb`（`soc_top`，核+存储三仓逐拍对齐、SVA、Linux 26 窗）与 `tb/soc/soc_tb`（`chip_top`，全片 SoC 与真实 AXI4/外设）。
  - **Lint**：无参 `bash scripts/lint.sh`（全 42 目录 + `lint_chip` + `lint_soc` 双态，禁关 `UNOPTFLAT`）；跑完无参 `lint.sh` 勿再重跑 `lint_chip`/`lint_soc`。
  - **功能与对齐**：`fm_gate.sh`（**84/84** 逐条对拍 + 0 周期差，支持 `SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1 SOC_XINIT_UNIQUE=1`）、`soc_gate.sh`（`--skip-lint` 去重）、`linux_segments_cmp.sh`（26 窗 PT/UP 逐拍全等）、`scripts/cec_check.sh`（Yosys 形式等价）。
  - **综合 PPA**：`rtl/scripts/fast_ppa.sh --tier 0|1|2a|2b|2c`（日常精细时序主力为 **Tier 2c** 4 核标准 `compile_ultra` + `CHAR_TCL_MISSES=0`，复用基线只跑 `*_new`；辅以 Tier 2b `--pt-only` ~3 min 全局 STA）。

## 4. 架构探索流程

1. 先查 [EXPLORATION.md](EXPLORATION.md) 与 [TODO.md](TODO.md) 避免重复踩坑。
2. 从 `main` 切 `exp/<名字>`，实验开关默认关闭；确认关开关时 gate 0 周期变化，开开关时功能通过并跑集群 SPEC06（必带 `PMU=1`）。
3. 无论正负结论，按需撰写 `docs/exp/EXP-<编号>-<简称>.md` 并在 `EXPLORATION.md` 加一行索引（常规纯工程/Bugfix 改动无需写 EXP）。

## 5. 合入 `main` 步骤

1. **只合结论**：实验插桩与死开关留在 `exp/`，合入前删掉无用旧开关与死分支。
2. **参数与参考同步**：改参数只改 `trace-model/include/config.h` → 刷新模型基线（`write_baseline.sh` + `docs/PROJECT.md`）→ RTL `make cfg` 对齐 `ttg_cfg_pkg.sv` → `regen_refs.sh` 刷新 `ref_cycles.txt`。
3. **提交后实跑 §7.1 门禁**：不拿旧分支或改前日志冒充。
4. **文档同步**：重大里程碑/波次合批更新 [MAIN_RECORDS.md](MAIN_RECORDS.md)；若含新 SPEC06 386/446 跑分，同步运行 `spec_tma_weighted.py --strict` 刷新 [PMU.md](PMU.md) §7 与根目录 [../README.md](../README.md) 跑分表；刷新 [TIMING.md](TIMING.md)、[TODO.md](TODO.md) 与受影响文档，运行 `python3 scripts/doc_lint.py` 确认 0 错。
5. **合入**：子仓合入 `main`，总仓库更新子模块指针。

## 6. RTL 文档先行开发

每个原子模块在 `rtl/docs/modules/<模块>.md` 维护一份规格文档（模板见 `TEMPLATE.md`）。

### 6.1 步骤
1. 改 RTL 前先更新对应模块文档（改什么、接口/数据流/关键路径影响）；涉及微架构/周期行为先在 `trace-model` 按 §4 量化。
2. 按文档实现 RTL（编码规范见 `rtl/docs/01-rtl-coding-standard.md`），改写组合结构必配等价测试 + 故障注入（或 `cec_check.sh`）。
3. 跑完门禁与综合后，按 §6.3 核对文档，与 RTL 同一 commit 提交。

### 6.2 写作口径
以当前代码为唯一事实源（数字写出常量名）；与模型的差异如实记入“与模型的差异”节；时序/面积数字写明工艺、工具与约束口径。

### 6.3 提交前核对清单（改 RTL / SVA / TB 时）
- [ ] 配置与接口：常量/位宽与 `ttg_cfg_pkg.sv`、模块端口表一致；
- [ ] 结构与数据流：文件表、优先级、同拍/寄存与 flush 描述已更新；
- [ ] 关键路径：改组合逻辑的模块已跑真实 DC（§7.1）并更新第 6 节与 `depth:`；
- [ ] 对齐与验证：`make cfg`、`ref_cycles.txt`、SVA/定向/等价测试与变更记录第 10 节已同步。

## 7. 门禁门槛与集群纪律

### 7.1 合入 `main` 前必过检查

| 检查项 | 适用范围 | 通过标准 |
|---|---|---|
| `scripts/doc_lint.py` | 改了文档 | 0 断链、0 过期关键词、TMA 同步 |
| `make check` + 三套 gate（62/62/68） | 改了 `trace-model` | 0 违例、0 失败、周期一致 |
| `make cfg` + `check_csr_consistency.py` + `scripts/lint.sh` | 改了 `rtl` | 常量 0 差、CSR 28/28、Lint 0 告警 |
| `fm_gate.sh`（8T `SOC_FM+SVA+ASSERT+XINIT`） | 改了 `rtl` / 模型 | **84/84 PASS、0 周期差** |
| 组合等价检查 + 故障注入（或 `cec_check.sh`） | 改写组合逻辑结构 | 全部通过且故障注入 100% 捕获 |
| Linux 26 窗（`linux_segments_cmp.sh`） | 改了 `rtl` 或模型时序 | `PASS=26 FAIL=0`（PT/UP 全等、0 SVA/FM 错） |
| 12nm 商用工艺真实 DC（Tier 2c，复用基线单跑 `*_new`） | 改了 `rtl` 逻辑 | 改动路径关键时序（WNS/CPL）严禁真实退化（未改动路径 `≤ 15 ps` 抖动与 `≤ 2` 非关键 DRC 记 NIT 放行）；严守 100% 真 1RW 大 SRAM 底线 |
| SPEC06（386/446 点，`PMU=1`） | 改了模型时序/性能 | 跑完刷新 `MAIN_RECORDS.md`、`README.md` 与 `PMU.md` §7 |

*(慢项如整核 16C Top DC、完整 Linux 启动与 RTL SPEC 抽检按阶段/波次集中签核。)*

### 7.2 集群与机器负载红线
- 重任务全上计算集群（`remote-cluster`），本机批量仿真 ≤4 并行；严禁在跳板机跑重任务。
- **同节点严禁混跑综合与 Verilator 仿真**；单节点小综合 ≤2、大模块（`lsu`/`bpu`/`front_top`/`back_top`/`core_tile`/`l3_subsys`）独占；跑前查实时负载并通过本地节点锁脚本申请/释放槽位。

## 8. 多 Agent 协作与评审流程（Scheme C）

详细宪章与工具见 [docs/agent_flow/README.md](agent_flow/README.md)、[REVIEW_POLICY.md](agent_flow/REVIEW_POLICY.md) 与 [verdict_schema.json](agent_flow/verdict_schema.json)：
- **四角色**：`Master`（定方向与审批 `Ready-to-Merge`）· `Servant`（轻上下文统筹、统一调用只读 `Reviewer`）· `Worker`（独立 worktree 干活并交 5 行结单）· `Reviewer`（只读 Codex 依据 `packet_builder.py` 直采证据输出 JSON 裁决，单关最多 2 轮熔断）。
- **双通道合入**：
  - **`Fast-Track`**：严格 0-cycle 纯增益改动（`TM/FM` 0 改动、`fm_gate 84/84` 0 周期差、Linux 26 窗全等、关键路径无退化且有明确纯增益、等价测试与文档全齐）经 G3 `APPROVE + fast_track_eligible=true`，可由 `merger` Worker 合入本地 `main`（禁自动 `git push`）。
  - **`Ready-to-Merge`**：改变周期/微架构或含权衡的改动过 G3 后记入 [READY_TO_MERGE.md](READY_TO_MERGE.md) 等 `Master` 拍板。
