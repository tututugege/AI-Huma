# EXP-090：核心时序收敛 Wave 12（4 环形队列去显式计数 + `lsu` `l2_ok`/`rs_ok` 旁路 + `l2_bingo_pht` 捕获 + `rob→ren` 1 拍流水 + `icache` 256×140 拆宏与 `f1_byp_line_q` 解耦）

- **日期**：2026-12-10
- **状态**：**已合入 `main`**
- **分支 / 提交**：合自 `exp/timing-w12`（worktree `trace-model-w12`、`rtl-w12`），三仓对齐（`trace-model` `222e494`、`rtl` `56c3c30` + 总仓库）
- **工艺口径**：Synopsys DC `W-2024.09-SP2` + SMIC 12nm 9T（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `SMIC12_ULVT=0`, `dc-ultra-fast`, `0.667 ns / 1.5 GHz`, `real` SRAM, `DC_LINK_STATUS=1`）

---

## 1. 背景与目标

EXP-089（Wave 10）将 `front_top` 压至 `−0.37 ns / 0.98 ns` 后，全核三大顶层子系统（`front_top` / `back_top` / `mem_top`）暴露出一批跨模块假路径、大 SRAM 宏访问延迟与软件风格显式 `count_q` 计数器残留。本轮 Wave 12 聚焦 6 项高性价比优化（4 项纯 0-cycle RTL 重构 + 2 项低代价 1-cycle 流水切分），同时实测淘汰 2 项负向方案。

---

## 2. 采纳的 6 项优化

| # | 模块 | 改动内容 | 周期/模型影响 |
|---|---|---|---|
| 1 | `l2_bingo_pht`（`BingoHw.h`, `l2_bingo_pht.sv`） | SRAM 读出加 1 拍捕获寄存，避免 SRAM 访问后直接串行比较与决策 | 模型对齐 1 拍；SPEC06 ~`0.00%` |
| 2 | `lsu`（`lp_l2.sv`, `lp_core.sv`, `lp_wake.sv`, `lp_ldq.sv`, `lp_ldq_ent.sv`） | `l2_ok`/`rs_ok` 0-cycle 直通旁路，消除 `pl2b_q → lp_ldq → l2_ok → u_isu` ~300–420 ps 假往返路径 | 纯 RTL 0-cycle（`0.00%` IPC） |
| 3 | 4 处环形队列（`lp_ptr.sv`, `lp_core.sv`, `rob_core.sv`, `ren_ckpt_ctl.sv`, `ibuf.sv`） | 清除显式 `count_q`/`ccount_q`/`used_q` 维护状态机，改为独立带回绕位（wrap-bit）的 `head_tag_q`/`tail_tag_q` 指针，满/空/占用量由指针位宽自然派生 | 纯 RTL 0-cycle（`0.00%` IPC） |
| 4 | `rob → ren`（`Ren.h`, `Ren.cpp`, `ren_core.sv`） | `rob_commit → ren_arch_cnt` 引用计数更新增加 1 拍流水寄存，切断 `u_rob/rd_onehot_q → u_ren/u_cnt/cnt_q` 跨模块链 | 模型对齐 1 拍；SPEC06 `−0.03%` |
| 5 | `icache_arr`（`icache_arr.sv`, `ttg_sram_1rw.sv`） | 方案 A：将 2 颗 `1024×256` `hssram` 拆分为 4-way 8×`256×256`，映射至 16 颗更快的 `sm12_hsrf_256x140` 宏（`+19k µm²`） | 纯 RTL 0-cycle（`0.00%` IPC） |
| 6 | `icache`（`icache.sv`） | `f1_byp_line_q` 512-bit 数据寄存使能去 `invalidate`（改为 `f0_resp_valid && !f0_from_sram`），清除 `front_top` Top #3–#10 扇出瓶颈 | 纯 RTL 0-cycle（`0.00%` IPC） |

---

## 3. 淘汰的 2 项负向探索（未合入）

| 探索项 | 实测结果 | 淘汰原因 |
|---|---|---|
| **`lsu` `L2b → L2c` 拆拍（Wave 11）** | SPEC06 386 点 `2.3280 → 2.3240 (−0.17%)`；`back_top`（ULVT 参考）WNS `−0.36 → −0.38 ns`（**0 时序收益**） | 根因并非 `pl2b_q` 本身逻辑过深，而是 `pl2b_q → lp_ldq → l2_ok → u_isu` 420 ps 假往返；改用第 2 项 0-cycle `l2_ok`/`rs_ok` 旁路后，以 `0.00%` IPC 彻底清除该路径 |
| **I-Cache 方案 B（`front_fetch_buf.sv` `F1→F2` 流水寄存）** | SPEC06 386 点 `2.3280 → 2.3046 (−1.01%)` | 方案 A（`16× sm12_hsrf_256x140`）+ `f1_byp_line_q` 去 `invalidate` 均以 `0.00%` IPC 已将 I-Cache **100% 移出 `front_top` Top 6**，无需承受 `−1.01%` IPC 代价 |

---

## 4. 性能与综合结果

### 4.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）

- **Geomean IPC**：**`2.3280 → 2.3272 (−0.03%)`**（`pts=386`, `bad_slot_id=0`, `bad_fe_id=0`, `bad_be_id=0`）
- **Top-Down 均值**：`Ret 34.4% / BadSp 18.6% / FE 23.4% / BE 23.5%`（`noPR 0.4% / ROB 15.7% / IQ 2.7% / LDQ 3.0% / STQ 1.5%`，完整分基准表见 [docs/PMU.md](../PMU.md) §7）。
- **代表短程序**（vs EXP-089）：
  - `dhrystone`：`84,064`（`0.00%`）
  - `coremark`：`253,349 → 253,283`（`−0.03%`）
  - `memory-stress-small`：`229,594 → 229,739`（`+0.06%`）

### 4.2 SMIC 12nm 9T 真实 DC（`RVT+LVT`, `SMIC12_ULVT=0`, `1.5 GHz / 0.667 ns`, `dc-ultra-fast`, `real` SRAM）

- **`front_top(real)`**（`compute-node` 实测完成，`DC_LINK_STATUS=1`，105 宏）：
  - **WNS**：`−0.39 ns`，**CPL**：`0.99 ns`，**TNS**：`−32,865.35`
  - **面积**：`938,905.5 µm²`（`0.939 mm²`，其中宏面积 `682.8k µm²`，较 EXP-089 增加 `~18.9k µm²` 来自 `icache` 拆分 16 颗 `256×140` 宏）
  - **关键路径结构改善**：**I-Cache 100% 退出 `front_top` Top 6（0/6）**，Top 6 全部收敛至 BPU 非热恢复/训练路径（`u_rf_rec`、`train_t1_rc_q → u_ftb1/u_wrb`）。
- **`mem_top(real)`**（前期 ULVT 对照验证 `l2_bingo_pht` 单刀）：WNS `−0.41 → −0.37 ns`（`+40 ps`），TNS `−6.8%`，面积 `−15k µm²`；全包 `RVT+LVT` DC（`smic12_1p5g_w12_memtop` / `smic12_1p5g_w12_back`）仍在集群运行中，后续另行补录。

---

## 5. 全套验证门禁

- **`trace-model`**（零环境变量）：`comb_graph.py --check` 0 违例（22 模块 43 相位）、`run_gate.sh` **62/62**、关预取 `PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68**。
- **`rtl`**：`make cfg` 172 常量 0 差、全仓 `lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 告警、`SOC_FM=1` `fm_gate.sh` **78/78 PASS**（0 FM 差、0 周期差）。
- **集群长测**：`compute-node/06` 8 线程静态 `core_tb` **Linux 26/26 窗（132.60M Sv39 指令）PT/UP 100% 逐拍全等、0 FAIL**；`compute-node/07` **SPEC06 INT 386/386** 全通且 TMA `--strict` 0 违例。
