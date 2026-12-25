# AI-Huma 项目开发规则

AI-Huma 是一个乱序 RISC-V（`rv64gc` + `Sv39`）CPU 设计项目，由总仓库和三个子模块组成：`function-model/`（`librefcpu` 功能标准与检查点）、`trace-model/`（周期精确时序模型，`include/config.h` 为核参数唯一来源）、`rtl/`（SystemVerilog 实现与 Verilator 测试台）。

**权威流程**：开发、验证、综合与合入遵循 [docs/WORKFLOW.md](docs/WORKFLOW.md) 与 [docs/GUIDE.md](docs/GUIDE.md)（本地集群环境见未跟踪的 `docs/SERVER.md` 与 `local.env`）；具体操作按需加载 `.agents/skills/` 中对应 Skill。

## 不可违背的红线

1. **三仓对齐与分支纪律**：
   - `main` 只放三仓验证对齐的 `rv64gc` 内容（`rtl` 逐条对齐 `function-model`，同配置下周期与 `trace-model` 逐程序完全相等）。
   - 探索一律放 `exp/<名字>` / `rtl/<模块>` 分支或独立 worktree。
   - 未经 `Master` 明确要求，禁止合入 `main` 与禁止 `git push`（例外：① 独立分支 worktree 允许本地 `git commit`；② 满足 [WORKFLOW.md](docs/WORKFLOW.md) §8 `Fast-Track` 全部 5 条硬准入且 Codex G3 `APPROVE + fast_track_eligible=true` 的严格 0-cycle 改动，可由 `merger` Worker 合入本地 `main`，但仍**严禁自动 `git push`**）。
2. **默认就对与参数单源**：
   - 核参数只改 `trace-model/include/config.h`，RTL 的 `ttg_cfg_pkg.sv` 由 `make cfg` 生成，禁止手写。
   - `trace-model` 默认配置必须等于 RTL 配置；采纳优化即删旧开关与死分支；修改参考数据只走 `write_baseline.sh` / `regen_refs.sh`。
3. **计算资源与防撞车**：
   - 本地开发机（`dev-host`）仅作轻载编辑、调度与只读评审（临时短测并发限 `-j4`）；重编译、门禁、SPEC 与综合均上计算集群（`remote-cluster`）。
   - Verilator 须 5.052+；跨机编译加 `-march=x86-64-v3 -mtune=generic`（必要时 `-static`）；长跑 Linux `core_tb` 必开 `--threads 8`。
   - 严禁在跳板机跑重任务；严禁同节点混跑综合与仿真；大模块综合单机独占，跑前经本地节点锁脚本加锁并释放。
4. **文档先行与单一事实源**：
   - 改 RTL 先更新 `rtl/docs/modules/<模块>.md`，提交前逐项核对 `WORKFLOW.md` §6.3 清单并跑 `python3 scripts/doc_lint.py`。
   - 新跑 SPEC 合入 `main` 时同步刷新根目录 `README.md` 跑分表与 `docs/PMU.md` §7；门禁先删旧产物、以退出码判成败。
   - 单一事实源：规则 → `docs/WORKFLOW.md`；里程碑待办 → `docs/TODO.md`；探索 → `docs/EXPLORATION.md`；权威基线 → `docs/MAIN_RECORDS.md`；提交历史 → `git log`。

## 项目专用 Skills（按需加载）

- `ai-huma-exp`：`trace-model` 架构/性能探索、调度检查与撰写 `EXP-xxx`。
- `ai-huma-rtl-dev`：文档先行 RTL 开发、等价测试、lint / `fm_gate` / 综合。
- `ai-huma-merge-main`：实验结论三仓合入 `main`、刷新基线与文档。
