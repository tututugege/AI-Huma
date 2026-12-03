# EXP-084: 核心时序收敛 Wave 5（`dcache` WB 平行查找 + `l2_bank` 零移位环形队列 + `rob` 预寄存读行/去加法器 + `ren` `elim_q` 预寄存）与全核 17/17 模块 1.5 GHz SMIC 12nm 审计

- **日期**：2026-12-04
- **状态**：已合入 `main`（纯 0-cycle RTL 时序优化，零模型改动、零实验开关）
- **工艺与口径**：SMIC 12nm 9T（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, Synopsys DC `dc-ultra-fast`, `CLK=0.667 ns (1.5 GHz)`, `unc=0.03 ns`, `io=0.05 ns`, `DC_LINK_STATUS=1`）

---

## 1. 背景与动机

EXP-083（Wave 4）合入后，我们在 `compute-node`/`compute-node` 上完成了**全核 17/17 模块 1.5 GHz（`0.667 ns`）SMIC 12nm 真实 DC 摸底**（`smic12_1p5g_audit/`）。摸底显示：
1. 7 个模块已达标或准达标（`idu` / `prf` / `ftq_ibuf` / `dispatch` / `tlb_mmu` / `ptw_walk` / `l3_slice(MCP)`，WNS `0.00 ~ −0.09 ns`）。
2. 4 个模块的顶路径均为低风险、0-cycle 纯 RTL 结构冗余（`count` 串行链、移位队列、单拍大扇出/串行查表），可直接零风险切掉：
   - **`dcache`**（WNS `−0.66 ns`, 47 级）：`u_wb/count_q → head_a → dcache_wb_find (head+j / j<count) → s2 → u_mshr`
   - **`ren`**（WNS `−0.25 ns`, 43 级, TNS `−3,439`）：`u_pipe/valid_q → u_elim (3 级跳指针) → u_alloc → u_hs → u_dep → u_rat/spec_q`
   - **`rob`**（WNS `−0.19 ns`, 36 级, TNS `−456.9`）：`u_core/use_next_q → u_rd_mux (32:1×51b) → commit_valid → + m_fire → u_core/count_q`
   - **`l2_bank`**（WNS `−0.16 ns`, 37 级, TNS `−1,405`）：`s1_q[mshr_slot] → mshr_q[psl].waiter_cnt → avail_rout → rd_q` 移位队列

---

## 2. RTL 改动清单（4 项 0-cycle 优化，零实验开关）

1. **`dcache`（`dcache_wb.sv` / `dcache_wb_find.sv` / `dcache.sv`）**：
   - `dcache_wb` 维护寄存态 `valid_q` / `head_oh_q` / `tail_q` / `tail_oh_q` / `lt_head_q`（带 `ifndef SYNTHESIS` SVA），导出 2 门 `has_room = ~(&valid_a)` 替代 `wb_free != '0`。
   - `dcache_wb_find` 改为对 `line_q[0..7]` 直接并行 8×26b 线地址比较，按 `lt_head` 拆分回绕新半（`e < head_a`）与旧半（`e >= head_a`）并行双 `ttg_first_set` 选最年轻命中，彻底消除 `count_q → head_a → head+j → 8:1×26b mux` 串行链。
   - load 旁路数据与 AXI head 读改用 `ttg_onehot_mux`。
2. **`l2_bank`（`l2_bank.sv`）**：
   - 复用 Wave 4 `l3_slice` 方案：`tag_pipe_t` 随路携带 `ref_wcnt`/`ref_need_vqd`（切断 `s1_q/s2_q → mshr_q[psl]` 查表）、新增寄存态 `dp_rout_cnt_q`（带 SVA）、并将 `wr_q`/`ptw_q`/`rd_q`/`pf_q` 4 条队列全部改为零移位环形缓冲（`head_q`/`tail_q`/`valid_q` 位图）。
3. **`rob`（`rob_core.sv` / `sva_binds.sv`）**：
   - 删除组合 `head_oh_q`/`use_next_q` 高扇出链，改为每 bank 预寄存 32-bit one-hot 读行 `rd_onehot_q[0..7]`（`sva_binds.sv` 改绑 `rd_onehot_q[ROB_BANK_NUM-1]`，带 SVA）。
   - 预计算 `cnt_base = count_q + m_fire` 与 `cnt_cand[j] = cnt_base - j`（`j=0..8`），`n_oh` 经单级 `ttg_onehot_mux` 直接选出 `count_d`/`head_d`，彻底移除 `commit_valid` 后的 9-bit `+ m_fire` 加法器。
4. **`ren`（`ren_inst_pipe.sv` / `ren_core.sv`）**：
   - 在 `ren_inst_pipe` 中预寄存 `elim_q`（8 FF）：S1 实例化 `u_elim_s1` 算新组 `s1_elim`，S2 并行实例化 `u_elim_hold` 算部分发射后的 `valid_q & ~fire` 并随 `valid_d` 同步打拍（带 SVA 全等断言）；`ren_core` 删除 S2 串行 `u_elim` 直接读 `elim_q`，将 3 级指针跳跃移出 `u_alloc → u_hs → u_dep → u_rat` 主链。

---

## 3. 验证与 SMIC 12nm 1.5 GHz DC 实测

### 3.1 功能与逐拍等价验证

- `scripts/lint.sh`（41 目录 + `lint_chip` + `lint_soc`）：**0 warnings / 0 errors**
- `SOC_FM=1 SOC_SVA=1` `fm_gate.sh`：**78/78 PASS，0 FAIL，0 SVA，`CYC_DIFF_COUNT = 0`**（与 `trace-model` 及 `ref_cycles.txt` 逐程序 0 周期差）
- `scripts/soc_gate.sh --skip-lint --skip-w128`（`chip_top`, `--assert`）：**8/8 PASS，0 FAIL**
- 8 线程静态 `core_tb`（`SOC_FM=1 SOC_ASSERT=1`）`eda` 集群 Linux 26 窗对齐：**26/26 PASS（PT/UP 100% 逐拍全等，0 FM 差）**（见合入验证记录）

### 3.2 Wave 5 四模块 1.5 GHz（`0.667 ns`）SMIC 12nm DC 前后对比

| 模块 | SRAM / MCP | WNS (ns) | CPL (ns) | 逻辑级数 | TNS (ns) | 面积 (µm²) | 新顶路径（旧路径已消除） |
|---|---|---:|---:|---:|---:|---:|---|
| **`ren`** | `none` | **−0.25 → −0.15** | 0.86 → **0.76** | 43 → **38** | −3,439 → **−1,698 (−51%)** | 52.2k → 52.6k | `u_fp/u_fl/head_q → u_rat/spec_q` |
| **`rob`** | `real` | **−0.19 → −0.13** | 0.79 → **0.74** | 36 → **31** | −456.9 → **−110.0 (−76%)** | 56.6k → **56.5k** | `rd_onehot_q → trap_val_q` |
| **`l2_bank`** | `real` (17宏+MCP) | **−0.16 → −0.14** | 0.76 → **0.75** | 37 → 38 | −1,405 → **−944 (−33%)** | 423.3k → 423.5k | `rd_head_q → rd_q_q` |
| **`dcache`** | `real` (40宏) | **−0.66 → −0.59** | 1.27 → **1.20** | 47 → **43** | −27,091 → **−25,283** | 278.1k → **273.2k (−1.8%)** | `u_s1/slot_addr_q → u_mshr/mdata_q` |

### 3.3 全核 17/17 模块 1.5 GHz（`0.667 ns`）SMIC 12nm 最新格局

| 梯队 | 模块 | WNS (ns) | CPL (ns) | 逻辑级数 | TNS (ns) | 面积 (µm²) | 主要瓶颈 |
|---|---|---:|---:|---:|---:|---:|---|
| **硬瓶颈 (<1.05 GHz)** | `front_top` (`bpu`) | −0.84 | 1.44 | 49 | −66,334 | 925.5k | `u_bpu/prev_base_q → u_bpu/u_spec/spec_q[ring]`（单测 `bpu` −0.62 ns） |
| | `dcache` (W5) | −0.59 | 1.20 | 43 | −25,283 | 273.2k | `u_s1/slot_addr_q → s2_ld/st → u_mshr/mdata_q` |
| | `icache` | −0.40 | 0.96 | 29 | −10,159 | 169.8k | `u_ctl/r_q[req_valid] → u_data_lo/u_macro` |
| | `lsu` | −0.34 | 0.95 | 40 | −6,551 | 267.0k | `u_l1b/pl12_q → u_ldq/st_q` |
| **轻度违例 (1.25~1.35 GHz)** | `exu` | −0.18 | 0.79 | 17 | −633 | 65.1k | `fp_fma` 27×27 乘加 & `fp_div` |
| | `isu` | −0.17 | 0.78 | 26 | −2,444 | 173.6k | 选发/唤醒收敛边界 |
| | `ren` (W5) | −0.15 | 0.76 | 38 | −1,698 | 52.6k | `u_fp/u_fl/head_q → u_rat/spec_q` |
| | `l2_bank` (W5) | −0.14 | 0.75 | 38 | −944 | 423.5k | `rd_head_q → rd_q_q` |
| | `rob` (W5) | −0.13 | 0.74 | 31 | −110 | 56.5k | `rd_onehot_q → trap_val_q` |
| **已达标 / 准达标 (≥1.43 GHz)** | `l3_slice` (MCP) / `ptw_walk` / `tlb_mmu` / `dispatch` / `ftq_ibuf` / `prf` / `idu` | −0.09 ~ 0.00 | 0.59~0.70 | 6~35 | — | — | `dc-ultra-fast` 已基本达标 |
