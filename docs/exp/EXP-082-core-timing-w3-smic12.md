# EXP-082 核心时序收敛 Wave 3（`l3_slice` Data 请求寄存 + `ISU` 香山式并行 `select`/`cancel` 与 9b 快速唤醒 + `LSU` 五道等高墙同步切链）

- **日期**：2026-12-03
- **状态**：**已合入 `main`**（`trace-model` `fa58ff0`、`rtl` `182b1c9`）
- **工艺口径**：SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT + LVT`，Synopsys DC `W-2024.09-SP2` `dc-ultra-fast`，`0.50 ns / unc 0.03 ns / io 0.05 ns`，17 颗 VMC 真实 SRAM/RF 宏）

## 1. 目标与动机

在 `EXP-081`（Wave 2）后，真实 SMIC 12nm DC 暴露出三大模块的新一轮瓶颈：
1. **`l3_slice`（单周期控制 `0.99 ns / ~860 MHz`）**：`s3_q → 16 路 × 2 宏 = 32 颗 Data SRAM ADR/EN/WE/D/WEM` 的单拍高扇出控制链远慢于 2-cycle MCP 宏频率（`1.53 GHz`）；
2. **`isu`（`0.88 ns / ~1.14–1.15 GHz`）**：L1 推测取消与 ALU 孙代取消仍串在 `u_select` 之前，且单周期 ALU 快速唤醒必须穿过 138-bit 主载荷多路器 `u_read`；
3. **`lsu`（`0.91–0.98 ns / ~1.02–1.10 GHz`）**：报告中存在 5 道高度几乎齐平（`0.95–0.98 ns`）的组合墙：`lp_stq_ent → lp_wbuf`、`lp_ptr mispred`、`lp_unc → wbp_m → lp_wb`、`lp_mdp` 64→1 + 512 项 RMW、`lp_cam` `lo_tag = cand_tag + 1`。

## 2. 核心改动（零实验开关，三仓严格对齐）

### 2.1 `l3_slice`（彻底消除 `s3_q → 32-macro Data SRAM` 瓶颈，0 额外读延迟）
- `rtl/memsys/l3_cache/l3_slice.sv`：在 S3 与 16 路 `g_data_way[*].u_data_ram` 之间插入 1 拍纯 FF 请求寄存器（`dreq_re_q` / `dreq_we_q` / `dreq_way_q` / `dreq_addr_q` / `dreq_wdata_q` / `dreq_wmask_q`）；
- 从既有 15 级返回流水 `dp_q[2..14]` 吸收 1 拍为 `dp0_q → dp1_q → dp2_q → dp_q[3..14]`（**0 额外读延迟，仍为 15 拍**），并同步修正 `dp_rout_c` 计入 `dp2_q.v`；
- 脏受害者替换保持 2 拍 S3 停顿，新增非停顿 `ev_cap_v_q` / `ev_cap_way_q` / `ev_cap_vqd_slot_q` 晚 1 拍捕获受害者行进 VQD 置 `L3_VQ_WAIT_AW`，维持 2-cycle MCP SVA；
- `trace-model/axi-interconnect-kit/axi_interconnect/{include/AXI_L3.h,AXI_L3.cpp}`：同步增加 `ev_cap_v_q` / `ev_cap_vqd_slot_q`，与 RTL 逐拍对齐。

### 2.2 `ISU`（香山昆明湖并行 `select`/`cancel` + 0 周期 9-bit 专用 `u_read_fw`）
- `rtl/backend/isu/isu_iq_store.sv`：将 `slot_ready[i]` 改为纯 FF（`valid_q && !rr_active && !wait1_q && !wait2_raw && !wait3_raw`），移除 `u_select` 前的取消串联，并行导出 `slot_cn[i]`；
- `rtl/backend/isu/isu_iq.sv`：在 `u_select` 后由 `port_cn = |(sel_onehot[p] & slot_cn)` 门控 `cand_valid[p] = sel_valid[p] && !issue_block && !port_cn`；新增预译码 1-bit `slot_fw_ok_q` 与轻量 `32:1 × 9b` 专用 `u_read_fw` 多路器（`grant_fw_ok` / `grant_fw_preg`），将快速唤醒从 138-bit `u_read` 解耦（`isu_wake_src.sv` / `isu.sv` 同步接线）；
- `trace-model/back-end/include/IssueQueue.h`：将 `is_cancelled(q_.entry[idx].uop)` 从 `schedule()` 移至 `comb_issue()`，与 RTL 逐拍一致。

### 2.3 `LSU`（同步切平 5 道 `0.95–0.98 ns` 等高墙）
1. **Wall #1（`lp_stq_ent → lp_wbuf`）**：`lp_stq_ent.sv` 将 `d_rdy` 改为纯 FF（`rwait[RWW-1:1] == '0`），模型 `LsuPipeRequests.cpp` 同步改为 `pcur.stq[j].rwait <= 1`；
2. **Wall #2（`lp_ptr mispred`，0 周期）**：`lp_ptr.sv` 将 `uncmt_hit_slot` 改为纯 FF `hit_slot & ~cmt_q`，并加 SVA 断言 `!(mispred && (|(hit_slot & cm_go)))`；
3. **Wall #3（`lp_unc → wbp_m → lp_wb`）**：移除同拍 MMIO `wbp_m` 旁路（`lp_core.sv` `wbp_sel = wbp_st`、`lp_ldq.sv`、`lp_ldq_ent.sv` `res_v = f_q.result`），模型 `LsuPipeWriteback.cpp` 同步改为仅处理 `L_WBP`；
4. **Wall #4（`lp_mdp` 64→1 + 512 项 RMW）**：`lp_mdp.sv` 插入 1 拍 21-bit 流水寄存器（`upd_v_q` / `upd_is_trn_q` / `upd_hit_q` / `upd_lx_q` / `upd_sx_q`），模型 `RealLsu.h` 同步改为 `pend_wr2` 两级移位；
5. **Wall #5（`lp_cam` `lo_tag = cand_tag + 1`，0 周期）**：`lp_cam.sv` 用 1-bit 旋转独热 `{last_oh[SQ-2:0], last_oh[SQ-1]}` 并行编码 `cand_p1` + 进位 `last_oh[SQ-1]` 消除串行 `+1` 加法器。

## 3. SMIC 12nm 真实 DC 综合结果（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `dc-ultra-fast`, `0.50 ns`）

- **`dc_isu`（`compute-node`）**：Critical Path **`0.73 ns`**（reg2reg `0.82 ns`）、WNS **`−0.43 → −0.40 ns`**（~1.19–1.22 GHz）、TNS `−9,855.25`、面积 `177.02k µm²`；原 INT ALU IQ `cancel → select → 138b u_read → fast wake` **彻底退出前十**，新顶路径移至 64 项 MEM IQ（`g_iq[1]` `spec_rr_q → u_select → iss2prf_uop[8/9]` `0.73 ns`）与 64 项 BR IQ（`g_iq[3]` `u_wake_src/u_wb_gate → wait*_q` `0.82 ns`、`lsu2iss_cancel → used_q` `0.83 ns`）。
- **`dc_lsu`（`compute-node`）**：Critical Path `0.95 ns`、WNS **`−0.54 → −0.53 ns`**、TNS **`−16,322 → −15,667`（−4.0%）**、面积 **`271.0k → 268.88k µm²`**；切掉的 `lp_ptr mispred` / `lp_unc→wbp_m` / `lp_mdp` / `lp_cam +1` **全部退出前十**，新露出 4 道 `0.95–0.96 ns` 等高墙（`u_ldq → u_rp/rp_f_q`、`u_ldq_ent blk → result`、`u_ptr/head_q → u_drain/u_wb/ent_q[d0]`、`pl12_q/pl2b_q → u_ldq/st_q,second`）。
- **`dc_l3_slice`（`real` 33 宏，`compute-node`）**：总面积 `3,405.7k µm²`；2-cycle MCP STA 确认原瓶颈 `s3_q → 32-macro Data SRAM` 已彻底退出顶路径；宏 2-cycle MCP 保持 `1.31/2 = 0.655 ns`（**1.53 GHz**）；新露出的次级控制链为 S0 credit 仲裁 `s2_q.mshr_slot → avail_rout → u_tag_ram/ADR`（未加 MCP 编译下 `1.11 ns` / `wr_q` `1.20 ns`，留待下轮切链并用带 MCP 脚本重跑）。

## 4. 性能与全量验证

- **SPEC06 INT 386/386（2 GHz，`PMU=1`，`spec_tma_weighted.py --strict` 0 违例）**：
  - Geomean IPC：**`2.3440 → 2.3417`（`−0.10%`）**，`Ret −0.1 pp (34.5%)`、`BadSp +0.0 pp (18.8%)`、`FE +0.0 pp (23.5%)`、`BE −0.0 pp (23.2%)`；
  - 证实三模块并行切链几乎零 IPC 代价。
- **固定基准（`trace-model` 默认配置，零环境变量）**：
  - `dhrystone.bin`：`84,114`（IPC `3.0716`，`+0.52%`）
  - `coremark.bin`：`249,422`（IPC `2.5333`，**`−0.86%`**）
  - `memory-stress-small.bin`：`220,259`（IPC `4.7611`，`+0.24%`）
- **三仓正确性与对齐门禁**：
  - `trace-model`：`comb_graph.py --check` 0 违例（22 模块 43 相位）；`run_gate.sh` **62/62 PASS**、`PF_ENABLE=0` **62/62 PASS**、`run_gate_c.sh` **68/68 PASS**；
  - `rtl`：`make cfg` 172 常量 0 差；全仓 `lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 警告/0 错误；`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS（0 FM 差、0 SVA、0 周期差）**；`soc_gate.sh --skip-lint --skip-w128` 全通；
  - `compute-node` 集群 8 线程静态 `core_tb` **Linux 26 窗对齐**：**26/26 PASS、0 FAIL、132.60M 指令 0 FM 差、PT/UP 100% 逐拍全等**。
