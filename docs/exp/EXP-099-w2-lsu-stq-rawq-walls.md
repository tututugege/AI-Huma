# EXP-099：Wave 2B（`P1-1` Wall A 剩余 + `P2-1` Wall G）LSU `stq_rwait` 解耦与 `lp_cam`/`lp_rawq` 0-Cycle 重构

- **日期**：2026-12-17
- **分支**：`trace-model` `exp/w2-lsu-walls`（`6ba1e4f` → 本地 `main` `6ba1e4f`）；`rtl` `rtl/w2-lsu-walls`（`560b0b4` → 本地 `main` `0566be7`）；`function-model` **0 改动**
- **状态**：**已合入本地 `main`（`RTM-007`，Codex G3 功能/等价/1RW 全过 + Owner 预授权随 Wave 2 合并并由 16C 顶层 DC 终验）**
- **目的**：清除 `TEST1=0` 修复后仍残余的 Wall A 跨界硬墙（`dcache_s2(dcs_replay) → lp_stq(full_ok 64→2 pick) → rwait`）及 Wall G 内部墙（`lp_stq/vaddr → lp_l2/cam_unk → lp_rawq/spec_lo_tag`），同时削减 LSU 面积与功耗。

## 1. 核心改动

### 1.1 `P1-1` Wall A 剩余：`dcs_replay → lp_stq_ent/rwait` 同拍解耦（`LsuPipeWriteback.cpp` / `RealLsuPipe.h` + `lp_stq_ent.sv`）
- **模型同步（`trace-model @ 6ba1e4f`，`+18/-18`）**：`RealLsu::dcache2lsu_stq()` 将 MSHR fill 唤醒等待 store（`MSHR_HIT` / `MSHR_FULL`）提前至同拍 `store_resps` 之前，仅读取拍初已寄存 STQ 状态（`!pcur_.stq[idx].iss`），与 Load 侧既有 cut F 对齐；同步删除死字段 `pw.st_fullwake` 与 `pw.st_rwpre`。
- **RTL（`rtl/backend/lsu/lp_stq_ent.sv`）**：`fl_elig` / `full_cand` / `hit_wake` 直接由拍初纯 FF 状态评估，把标量 `fill_v` 提出 64 项 `lp_pickn` 之外（`full_wake = fill_v && full_ok`），并行计算 `d_elig` 与 `rw_dec_val`，彻底切断 `dcache_s2(dcs_replay)` 穿越 64 项 STQ 选路树再回灌 `rwait` 的组合长链。

### 1.2 `P2-1` Wall G：`lp_cam` / `lp_l2` / `lp_rawq` 严格 0-Cycle 重构（`0.00%` IPC 影响）
- **`lp_cam.sv` + `lp_l2.sv`**：
  - 复用 `pl12` 预计算的 `paddr_p1[8:0]`/`paddr_m1[8:0]`（在 `lp_l2.sv` 中以 SVA 护航），彻底消除 store 侧 **256 颗 9-bit `lp_ovl` 行波加法器**；以预译码 15-bit 字节掩码重叠替代有符号 `rel_tail`/`rel_ovl` 减法器。
  - 以单棵 6 级二元结合归并树替代 `lp_ffs_p` + `onehot_to_idx` + `unk_young` 串行链；删除死文件 `rtl/backend/lsu/lp_ovl.sv` 与 `rtl/backend/lsu/lp_ffs_p.sv`。
- **`lp_rawq.sv`**：
  - 由纯 FF 导出 `pre_wr_port`/`pre_wr_oh`（SVA 校验 `$onehot0`）并采用扁平独热 mux，彻底把 `cam_unk` 从 65-bit 载荷写路径解耦，`cam_unk` 仅门控 1-bit `next_ent.v`。
- 同步新增 `rtl/tests/lsu_w2_walls_eq/` 并更新 `rtl/docs/modules/lsu.md`；`make cfg` 0 差（零遗留实验开关）。

## 2. 性能、门禁与 SMIC 12nm DC 实测

- **独立分支 SPEC06 INT 386/386（`6ba1e4f` vs `res_main_comb_44f5e3c`，2 GHz, `PMU=1`）**：Geomean IPC **`+0.01%`**（386/386 PASS、0 失败、315/386 周期逐拍完全一致；71 个变化点分布对称，单点最差 `403.gcc −1.4%`）。Wave 2 组合 386/386 与严格 TMA 见 [EXP-100](EXP-100-w2-prf-isu-wallb.md) 与 [PMU.md](../PMU.md) §7。
- **验证门禁（绑定 `560b0b4`/`6ba1e4f` + Wave 2 组合 `a58b801`/`5ee8e17` 复验）**：
  - `tests/lsu_w2_walls_eq`：`sim+SVA` 与 `-DSYNTHESIS` 各 100k 拍随机等价 + 定向 P1-1 + 3/3 故障注入全 `rc=1` 捕获。
  - TM `comb_graph=0`、`62/62` + `PF=0 62/62` + `C 68/68` + `priv-spec 20/20` + `linux_check`；RTL `doc_lint=0`、`lint=0`、`fm_gate 78/78`（0 周期差）、`soc_gate 8/8`、Linux `26/26` PT/UP 全等。
- **SMIC 12nm 9T DC A/B（`RVT+LVT`, `ULVT=0`, `TEST1=0`, `CHAR_TCL_MISSES=0`）**：

| 模块 / 路径 | Base (`19498a2`) | New (`560b0b4`) | 变化 |
|---|---:|---:|---|
| **`lp_stq` (`dcs_replay → rwait/D`)** | `0.5914 ns` (54 pts) | **`0.2664 ns` (12 pts)** | **`−325.0 ps`**（`lp_stq` WNS `-0.03→0.00 ns` MET，面积 `−5.0%`） |
| **`lp_stq` (`fill_v → rwait/D`)** | `0.6370 ns` | **`0.5509 ns`** | **`−86.1 ps`** |
| **`lp_l2`** | `35,801 µm²` | **`32,898 µm²`** | **`−8.1%`（`−9,275` cells）**，功耗 **`−31.4%`**，WNS `0.00 ns` |
| **`lp_rawq` (`cam_unk → spec_lo_tag/D`)** | `0.4307 ns` | **`NO_TIMING_PATH`** | **100% 断链**（`cam_unk→q_q[v] −77.5 ps`，`cam_lo_tag→spec_lo_tag −63.9 ps`） |
| **全模块 `lsu` Tier 2c (`reg2reg` / TNS / Area / DRC)** | `-0.79 ns` / `-25,649 ns` / `198,718 µm²` / `2 DRC` | **`-0.78 ns` / `-25,341 ns` / `197,653 µm²` / `0/0 DRC`** | **`reg2reg +10 ps`、TNS `+308.6 ns`、净省 `−1,065 µm²`（`−2,939` cells）、DRC `2→0`** |

*(注：旧 `5f18feb` `lsu_char.tcl` 冻结边界上未改动 `u_core/u_l1` 2 门不可行穿通线 `OPT-1721` 出现 `−2.3 ps` 抖动，已随 Wave 2 合入并由全新 `TEST1=0` 16C `core_tile` 顶层 DC 实测终验。)*
