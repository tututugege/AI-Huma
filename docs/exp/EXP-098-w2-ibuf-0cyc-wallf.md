# EXP-098：Wave 2C（`P1-2` Wall F）纯 0-Cycle `ftq_ibuf` 时序重构与空旁路去耦负面探索

- **日期**：2026-12-17
- **分支**：
  - **已采纳（纯 RTL 0-cycle）**：`rtl` `rtl/w2-ibuf-reg`（`cbd14259`，合入本地 `rtl/main` `cbd1425`）；`trace-model` / `function-model` **0 改动**
  - **负面归档（未合入）**：`trace-model` `exp/w2-ibuf-reg`（`1c63f47`）
- **状态**：**纯 RTL 0-cycle 方案已合入本地 `main`（`FT-002`，Codex G3 R1 `APPROVE + FAST_TRACK_MAIN` + Owner 预授权随 Wave 2 合入）**；去空旁路微架构变体归档为负面结论
- **目的**：攻克 `core_tile` Wall F（`ftq_pc` `pd_ptr_q → pd_base_pc` 64:1 mux 与 `front2ftq → ibuf → idu_consume_fire → head_tag_q` 空队列旁路链）。

## 1. 负面探索归档（`exp/w2-ibuf-reg @ 1c63f47`，未合入）

- 首先在 `trace-model` 评估了直接取消空 `ibuf` 旁路（统一打 1 拍入 `ibuf` 再读出）的微架构切链方案。
- **SPEC06 INT 386/386 实测**：Geomean IPC **`−0.63%`**（分支误预测重启与前端空队列冷启各多付 1 拍惩罚，主要拖累 `473.astar`、`445.gobmk`、`401.bzip2`、`458.sjeng`）。
- 结论：0.63% IPC 损失过高，不采纳；转向严格 0-cycle 纯 RTL 结构重构，实现 **0.00% IPC 代价**。

## 2. 采纳方案：纯 RTL 0-Cycle `ftq_ibuf` 两刀结构重构（`rtl @ cbd1425`，8 files）

1. **Cut 1（`rtl/backend/ftq_ibuf/ftq_pc.sv`）——1 项寄存 `pd_head` 缓存（+144 FFs）**：
   - 新增寄存缓存 `pd_head_pc0_q`（64b）、`pd_head_pred_dir_q`（16b）、`pd_head_next_pc_q`（64b）直接驱动 `pd_base_pc`/`pd_out_pred_dir`/`pd_out_next_pc`，彻底消除送往 `u_front` 预译码前的 64:1 组合读 mux（`−225 ps`）。
   - 并行预计算 `stay`（`pd_idx`）、`adv`（`pd_idx+1`）、`rec`（`recover_idx+1`）与 `zero`（`0`）四路含同拍写前递候选（`s0`/`s2`/`pd`/`mispred`），使晚到 `pd_fire` 仅驱末级 2:1 mux；`!rst_n || flush` 重载 `mem_q[0]` 并叠写前递，全周期满足 `pd_head_*_q === mem_q[pd_idx]`（SVA 护航）。
2. **Cut 2（`ftq_ibuf_ctrl.sv` / `ibuf.sv` / `ftq_ibuf.sv` / `ftq_ibuf_pkg.sv`）——空队列 0-Cycle 旁路加速与独热 `pop_oh`**：
   - **`ftq_idx` 旁路直通**：`ibuf` 为空时 16 路共享 `front2ftq_ftq_idx`，`issue_entry[i].ftq_idx` 直接旁路绕开 16:1 选路树，缩短送往 IDU 的 FTQ 窗口比较链。
   - **解耦 `ready_empty`**：`count == 0` 时必然 `ib_free = 64 >= 16`，`issue_valid[i] = ready_empty && (incoming > i)` 移除空旁路上的 `ib_has_room` 依赖。
   - **8+8 拆半并行压紧**：将 16 路 `lane_rank` 与空旁路拆为高低 8 路并行 7b popcount（`lo_rank`/`hi_rank`）与两级 8:1 压紧再按 `lo_cnt` 归并，消除 8 组 9..15b 冗余 popcount 树。
   - **9b 独热 `pop_oh` + 推测 `head_tag_q + 0..8`**：用前导 1 独热编码 `pop_oh[0..8]` 直选预计算 `head_tag_q + k`，替代 `idu_consume_fire → fire_prefix → ttg_popcount → 7b 加法器` 串行链。
   - 顶层端口、`idu.sv`、`back_top.sv`、`ttg_cfg_pkg.sv`（`make cfg` 0 差）均零改动；同步更新 `rtl/docs/modules/ftq_ibuf.md` 与新增 `tests/ftq_ibuf_0cyc_eq/`。

## 3. 验证与 SMIC 12nm DC 实测

- **严格 0-cycle 功能与等价门禁（绑定 `cbd14259`，后随 Wave 2 组合 `a58b801` 复验）**：
  - `tests/ftq_ibuf_0cyc_eq/run.sh 200000`：200k `sim+SVA+XINIT` PASS + 200k `-DSYNTHESIS` PASS + 3/3 故障注入（`ftq_pc` S2 前递、`ibuf` 8+8 归并、`ftq_ibuf_ctrl` `pop_oh`）全部 `rc=1` 捕获。
  - 独立分支与 Wave 2 组合门禁均全绿：`doc_lint=0`、`lint=0`、`fm_gate 78/78`（0 周期差）、`soc_gate` 全绿、Linux `26/26` 窗 PT/UP 全等。
- **SMIC 12nm 9T Tier 2c 标准 `compile_ultra`（`ftq_ibuf`, `0.667 ns`, `RVT+LVT`, `ULVT=0`, `CHAR_TCL_MISSES=0`, `0/0` DRC）**：

| 指标 | Base (`19498a2`) | New (`cbd14259`) | 变化 |
|---|---:|---:|---|
| **WNS (ns)** | `-0.94` | **`-0.79`** | **`+150 ps`** |
| **CPL (ns)** | `0.55` | **`0.24`** | **`−310 ps` (`−56.4%`)** |
| **TNS (ns)** | `-10,804.11` | **`-10,321.51`** | **`+482.60 ns`** |
| `pd_ptr_q → pd_base_pc` | `-0.840 ns` (`arr=0.28`) | **退出 Top-30** (`~0.055 ns`) | **`−225 ps`** |
| `front2ftq → ibuf2idu_entry` | `-0.940 ns` (`arr=1.26`) | **`-0.790 ns` (`arr=1.07`)** | **`−190 ps`**（`ftq_idx` 清零） |
| `idu_consume_fire → head_tag_q` | `-0.840 ns` (`arr=1.45`) | **`-0.790 ns` (`arr=1.40`)** | **`−50 ps`**（冻结 char 下） |
| **Cell Area (µm²)** | `50,637.62` | `52,838.18` | `+2,200.56`（`+4.3%`, `+144` FFs） |
| **DRC (Trans / Cap)** | `0 / 0` | **`0 / 0`** | Clean |
