# EXP-091：LSU 拆表重构（`ldmeta[64] + ReplayQueue[24] + 侧挂 RawQueue[64]` + ROB `flush_self` 自重取）

- **日期**：2026-12-10
- **状态**：**已合入 `main`**
- **分支 / 提交**：合自 `exp/lsu-split` / `rtl/lsu-split`（worktree `trace-model-lsu-split`、`rtl-lsu-split`），三仓对齐（`trace-model` `bc9cb23`、`rtl` `5398b33` + 总仓库，零实验开关）
- **工艺口径**：SMIC 12nm 9T（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `SMIC12_ULVT=0`, `0.667 ns / 1.5 GHz`），完成 Tier 1（Yosys+ABC+PrimeTime）全量 4 模块 A/B 对照，权威 Tier 2a Synopsys DC Ultra（`dc-ultra-fast`, `0.667 ns`, 16 核）已在 `compute-node` 启动对照 `w11b`

---

## 1. 背景与动机

原统一 64 项 `LDQ` 同时承担四类不同生命周期的职责：
1. **Dispatch → AGU 元数据暂存**（`rob_idx/flag, pc, mdp, ss_v/ssid`）；
2. **在飞/停车 load 重放与写回管理**（L1/L2/DCW/停车唤醒/重放选择 `lp_rp`/写回仲裁 `lp_wb`）；
3. **跨未知 store 的 RAW 违例事后检查**（需保留至所有老 store 译出 PA 或提交，因此被迫长驻 64 项直至提交）；
4. **违例 load 二次写回与 `rob_defer` 延迟完成**（占用 PRF 写口并引入 `LS_SPD` / `lp_ent_ms` 复杂度）。

导致 `u_ldq` / `u_wk` / `u_rp(64→4)` / `u_wb(64→2)` / `u_wake` 全部按 64 项展开，成为 LSU 面积与时序的双重根源（也是 `TODO.md` 中“访存违例改为从违例 load 本身冲刷重取”的长期重构项）。

---

## 2. 架构方案（Variant X1）与设计取舍

### 2.1 三表正交拆分（零实验开关）

| 结构 | 容量与位置 | 生命周期 | 核心职责与收益 |
| --- | --- | --- | --- |
| **`ldmeta[64]`**（`lp_ldmeta.sv`） | 64 项轻元数据 | Dispatch 写 → **L1 AGU 到达即释放** | 仅存 `{v, rob_idx, rob_flag, pc, mdp, ss_v, ssid}`；彻底不参与唤醒、重放、写回与违例检查；提前释放大幅缓解 `LDQ_FULL` 停顿 |
| **`ReplayQueue[24]`**（`lp_ldq.sv` / `lp_ldq_ent.sv`） | 物理 **24 项**（`LSU_RQ_SIZE=24, LQW=5`） | L1 AGU `24→4` 分配 → **首次写回即释放** | 删 `LS_ALLOC` / `LS_SPD` / `lp_ent_ms` / `rob_defer` / `second` / `flush_pipe`；`u_ldq`/`u_wk`/`u_rp(24→4)`/`u_wb(24→2)`/`u_wake` 全线缩小 **2.67×**；`IQ_MEM` 按 `rq_active + inflight_loads` 做信用流控并预留 1 项紧急名额给 `head_incomplete_rob_idx` 防 `RC_HOLD` 死锁 |
| **`RawQueue[64]`**（`lp_rawq.sv`） | 64 项纯侧挂 | L2a 越过未知老 store 分配 → PA 全译完 / MDP 训练完释放 | 仅存 `{v, rob_idx, rob_flag, paddr[31:0], func3, snap_idx/flag, spec_lo_tag, mdp, vio, vio_smdp}`；按 `sta_chk_q[NST]` 做纯 FF→FF 32-bit PA 检查与每 STA 口最老违例 load 挑选，驱动 ROB `flush_self`（违例 load 不提交、从自身 `pc` 重取）与 `lp_mdp` 违例训练 |

### 2.2 关键设计取舍：DTLB Miss 保留在 `ReplayQueue[24]`

探索阶段对比了“DTLB miss 留驻 `IQ_MEM` 等待重发”与“保留在 `ReplayQueue[24]`（复用现有 `lp_l1`）”两套方案：
- **留驻 `IQ_MEM` 淘汰**：导致 SPEC06 INT Geomean IPC **`−0.78%`**（`IQ_MEM` 被长延迟 PTW 占槽阻塞正常访存发射），且需额外处理页表遍历期间旧基址/孤儿 walk 的复杂度；
- **保留在 `ReplayQueue[24]` 采纳**：复用既有 `lp_l1` 重放与 DTLB 口分配逻辑，零额外译码/重取复杂度，且凭借 `ldmeta` AGU 即释与 `flush_self` 释放 LDQ 占用，SPEC06 反而净涨 **`+0.38%`**。

### 2.3 v2 四项零周期 RTL 时序优化

初版 `lsu_split` v1 在 SMIC 12nm Tier 1 下虽降面积 `−9.1%`，但因 `lp_rawq` 整棵 6 级 `64→1` 年龄锦标赛树与 `lp_pickn(64→4) → can_spec → lp_cam` / `vio_new → lp_mdp.trn_d → lp_rawq.v` 串行链使 Tier 1 WNS 落至 `−1.28 ns`。v2 实施四项纯 0-cycle 优化：
1. **年龄树跨拍均分（`64→8 | FF s3_q | 8→1`）**：将 `exu_ctrl_wb_rob` 的 1 拍 `vio` 寄存前移至 `lp_rawq` 锦标赛树中段（`s3_q`，带 Cycle `T` flush/mispred 杀死），`exu_ctrl_wb_rob` 仅保留 Cycle `T+1` 组合杀死，0 周期变化；
2. **并行饱和空闲计数 `can_spec`**：16×4b → 4×4b → sat4 并行树与 `lp_pickn(64→4)` 并行，把 4 级串行 pick 移出 `lp_cam` 关键路径；
3. **直接独热槽写 `slot_oh[p]` + 4 端口打包 `port_din[p]`**：消除 `lp_cam` 后 6b 译码与 64 项大交叉开关，并去除 `ovl[k]` 上多余的 `count_q` 截断比较；
4. **切断 `lp_rawq ↔ lp_mdp` 跨模块回环**：`lp_mdp` / `lp_ms` 导出零 `vio_new` 组合依赖的 `mdp_trn_keep = trn_live & ~tr_oh`。

上述 4 项优化将 Tier 1 WNS 由 **`−1.28 → −0.99 ns`（+290 ps）**、reg2reg 到达由 `1.84 → 1.60 ns`（−240 ps），同时再降面积 `26.2k µm²`。

---

## 3. 性能与综合结果

### 3.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）

结果目录：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_exp091_lsu_split/`（对照 `EXP-090` `res_w12_bundle`）：
- **Geomean IPC**：**`2.3272 → 2.3360 (+0.38%)`**（`pts=386`, `benches=12`, `bad_slot_id=0`, `bad_fe_id=0`, `bad_be_id=0`）
- **主要收益项**：`400.perlbench +1.83%`（`3.83→3.90`）、`401.bzip2 +1.08%`（`2.77→2.80`）、`473.astar +0.72%`（`1.39→1.40`）、`456.hmmer +0.63%`（`6.31→6.35`）、`464.h264ref +0.42%`（`4.80→4.82`）、`458.sjeng +0.39%`（`2.56→2.57`）；其余基本持平（无 >0.5% 回归）。
- **Top-Down 均值**：`Ret 34.6% (+0.2pp) / BadSp 18.9% (+0.2pp) / FE 22.8% (−0.6pp) / BE 23.7% (+0.2pp)`；**`LDQ_FULL` 停顿由 `3.0% → 0.8%`（−2.2 pp）**（`429.mcf` `21.7%→6.3%`、`473.astar` `4.6%→0.0%`、`400.perlbench` `1.7%→0.0%`），完整 12 项分基准表见 [docs/PMU.md](../PMU.md) §7。
- **代表短程序**（vs EXP-090）：
  - `dhrystone`：`84,064 → 84,471`（IPC `3.059`, `+0.48%`）
  - `coremark`：`253,283 → 256,065`（IPC `2.468`, `+1.10%`）
  - `memory-stress-small`：`229,739 → 228,455`（IPC `4.590`, `−0.56%`）

### 3.2 SMIC 12nm 9T Tier 1 A/B 综合（`clk=0.667ns`, `unc=0.03`, `io=0.05`, Yosys+ABC+PrimeTime）

| 模块 | 版本 | 总面积 (µm²) | 面积变化 | Leaf Cells | Seq Cells | WNS (ns) | reg2reg 到达 (ns) | TNS |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`lsu`** | `main (w12)` | 371,566.8 | — | 1,580,426 | 46,212 | −0.93 | 1.54 | −21,925 |
| **`lsu`** | `split` v1 | 337,921.7 | −9.1% | 1,468,212 | 43,040 | −1.28 | 1.84 | −29,246 |
| **`lsu`** | **`split` v2** | **311,726.4** | **−16.1%** | **1,336,941** | **43,472** | **−0.99** | **1.60** | **−25,781** |
| `isu` | `main` → `split` | 187,943.0 → 188,393.5 | +0.24% | 713.4k → 714.9k | 35,221 | −0.60 → −0.61 | 1.08 → 1.09 | −9,684 → −9,838 |
| `rob` | `main` → `split` | 54,214.7 → 55,329.2 | +2.05% | 186.7k → 189.3k | 21,652 → 21,908 | −0.57 → −0.58 | 1.17 → 1.18 | −8,739 → −9,181 |
| `exu_ctrl` | `main` → `split` v2 | 8,699.4 → 8,715.1 | +0.18% | 28.2k → 28.3k | 4,820 → 4,812 | **−0.11 → −0.09** | — | **−137 → −110** |
| **4 模块合计** | `main` → `split` v2 | **622,424 → 564,164** | **−9.36% (−58.3k µm²)** | — | — | — | — | — |

- **时序差异说明（WORKFLOW §8.1）**：Tier 1 `lsu` WNS `−0.93 → −0.99 ns`（差 60 ps）主要源于 Yosys+ABC 未做真实时序驱动缓冲（报告顶路径中含 5 级伪缓冲链）；v2 已较 v1 追回 `+290 ps` 且净省 `lsu` 面积 **−16.1%（−59.8k µm²）**、后端 4 模块净省 **−9.36%（−58.3k µm²）**。权威 SMIC 12nm Tier 2a 真实 Synopsys DC Ultra（`dc-ultra-fast`, `0.667ns`, 16 核，目录 `$CLUSTER_DATA_DIR/fast_ppa_eval/smic12_1p5g_lsu_split_v2`）已在 `compute-node` 启动（对照主线 `smic12_1p5g_w11b_lsu` `266.89k µm² / WNS −0.35 ns`），跑完后补录终值。

---

## 4. 全套验证门禁

- **`trace-model`**（零环境变量）：`comb_graph.py --check` 0 违例（22 模块 43 相位、0 隐患）、`run_gate.sh` **62/62**、关预取 `PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68**、`linux_j.bin` 完整启动至 `rv64 login:`（0 oops/panic）。
- **`rtl`**：`make cfg` 176 常量 0 差、全仓 `lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 告警、`tests/isu_iq_select` **200,000 × 6 队列 PASS**、`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS**（0 FM 差、0 SVA、0 周期差）。
- **集群长测**：`compute-node/09/10` 8 线程静态 `core_tb` **Linux 26/26 窗（132.60M Sv39 指令）PT/UP 100% 逐拍全等、0 FAIL**；`compute-node/09/10` **SPEC06 INT 386/386** 全通且 TMA `--strict` 0 违例。
