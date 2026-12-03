# EXP-083 核心时序收敛 Wave 4（`l3_slice` 冲 1.46–1.53 GHz + `EXU` `clmul` 迁入 3 拍 MUL / RR 拍选数预译码 + `ttg_popcount` 扁平 CSA 树）

- **日期**：2026-12-03
- **状态**：**已合入 `main`**（`trace-model` `1bd2e40`、`rtl` `9e9c037`）
- **工艺口径**：SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT + LVT`，Synopsys DC `W-2024.09-SP2` `dc-ultra-fast`，`0.50 ns / unc 0.03 ns / io 0.05 ns`，17 颗 VMC 真实 SRAM/RF 宏）

## 1. 目标与动机

`EXP-082`（Wave 3）之后，真实 SMIC 12nm DC 揭示了两个高性价比收口机会：
1. **`l3_slice`（单周期控制 `1.11 ns`）**：`dreq_q` 已彻底消灭 Data SRAM 扇出，新露出的唯一瓶颈是 S0 credit 仲裁链（`mshr_q[psl]` 3×8:1 查表 + 15 级 `dp_q` popcount + `wr_q_q` 4,960-bit 移位）；
2. **`exu`（`0.78 ns / 76.86k µm²`）**：全部 6 个单周期 ALU 内嵌 64×64 单拍 `u_clmul`（Zbc `clmul`/`clmulr`/`clmulh`）吃掉 630 ps 与近 20% 面积；且在已有 RR 级流水线（`iss_rr_reg → prf → exu_ctrl_slot`）下，`src1_is_pc`/`src2_is_imm` 选数与 `alu_decode` 仍滞留在 EX 拍；此外 `alu_bitcnt` 调用的 6 层递归 `ttg_popcount_N64` 在 `-no_autoungroup` 下卡在 `0.76 ns`。

## 2. 核心改动（零实验开关，三仓严格对齐）

### 2.1 `l3_slice`（0 周期变化，Fmax +70% 直抵 33 颗 SRAM 宏物理上限）
- `rtl/memsys/l3_cache/l3_slice.sv`：
  - `tag_pipe_t` 随路携带 `ref_wcnt`（3b）与 `ref_need_vqd`（1b）（附 SVA 断言），消除 S0 3×8:1 `mshr_q[psl]` 查表；
  - 新增寄存态 5-bit `dp_rout_cnt_q`（附 SVA 断言），消除 15 级 `dp_q` popcount；
  - 将 8×620b `wr_q_q` 改为零移位环形缓冲（`wr_head_q`/`wr_tail_q`/`wr_v_q`），消除 `pop_wr` 驱动 4,960-bit 移位的扇出墙；
- `rtl/scripts/run_tier2_dc_fast.sh`：开放 `PRE_COMPILE_TCL` 环境变量，支持 `l3_slice` 编译时即带 2-cycle SRAM MCP 约束。

### 2.2 `EXU` + `IDU` + `ttg_popcount`（`clmul` 迁入 3 拍 MUL，其余 0 周期变化）
- **Zbc `clmul`/`clmulr`/`clmulh` 迁入 3 拍 `mul_core`**：
  - `trace-model/bridge/InstDecode.cpp` 与 `rtl/rtl/backend/idu/idu_ctrl_decode.sv` 同步将 `f7 == 7'h05, f3 ∈ {1,2,3}` 解码为 `MUL`（而非 `ADD`）；
  - 删除 `alu_clmul.sv`（6 份 64×64 单拍 XOR 树），在 2 路 `mul_core.sv`（`Ports 0 & 2`）内实现 3 级流水 `clmul`（4×16×64 部分 XOR 归约 → `clmul_p_q` → 4 路 XOR → `clmul_prod_q` → 切片选择，每级仅 ~5 层逻辑，彻底退出关键路径）；
- **RR 拍预选操作数与预译码（0 周期变化）**：
  - 删除独立模块 `alu_decode.sv`，在 `exu_fu_pkg.sv` 提供纯函数 `alu_decode_fn`；
  - `exu_ctrl_slot.sv` 在 RR 拍进 `slot_q` 前直接完成 ALU `src1_is_pc`/`src2_is_imm` 选数并寄存 `alu_ctl_q[ALU_NUM]`；`alu.sv` 缩减为纯 FF 输入 `(ctl, opa, opb) → result`，零译码与零选数延迟；
- **`ttg_popcount.sv` 扁平 3:2 CSA 树（0 周期变化）**：
  - 将 `SYNTHESIS` 路径由 6 层递归子模块改为单模块扁平 pass-by-pass 3:2 CSA Wallace 压缩树 + 单次末级加法（`tests/common_prims/run.sh` 100,000 次随机 0 差）。

## 3. SMIC 12nm 真实 DC 综合结果（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `dc-ultra-fast`, `0.50 ns`）

| 模块 (`mode`) | EXP-081/082 基线 | **EXP-083 (Crit / WNS / 面积)** | 逻辑级数 | 关键变化 |
| --- | ---: | ---: | ---: | --- |
| **`l3_slice`** (`real` 33 宏 + 2-cycle MCP) | 控制 `0.99 ns` / `−0.69 ns`（~860 MHz） | **宏 MCP `1.31/2 = 0.655 ns` / `WNS −0.37 ns`（~1.46–1.53 GHz） / `3,408.9k µm²`** | **`32 → 5`** | **Fmax 暴涨 +70%**；全部单周期控制路径彻底退出顶路径，前十全回归物理 SRAM 宏输出 |
| **`exu`** (`none`) | `0.78 ns` / `−0.36 ns` / `76.86k µm²` | **`WNS −0.34 ns`（~1.30+ GHz） / `61.03k µm²`（−20.6%）** | `18 → 17` | 面积直降 **−15.8k µm²（−20.6%）**，6 路 `g_alu` 全部退出 `exu` 顶路径（新顶路径为 `fp_fma` 27×27 乘与 `div_core`）；含 3 拍 `mul_core clmul` + 扁平 CSA `ttg_popcount` 的 `dc_exu_csa` 在 `compute-node` 收尾中 |

## 4. 性能与全量验证

- **性能影响**：Zbc `clmul*` 在固定大程序（`dhrystone` / `coremark` / `memory-stress-small`）、SPEC06 INT 386/386 与 Linux 26 窗中均未出现，因此三套 `trace-model` 基线（62 / 关预取 62 / RVC 68）与 SPEC06 386/386（Geomean IPC **`2.3417`**）**全部 0 周期变化**；仅定向测试 `bitmanip-boundary` 因 `clmul` 改 3 拍同步更新 `ref_cycles.txt`。
- **三仓正确性与对齐门禁**：
  - `trace-model`：`comb_graph.py --check` 0 违例；`run_gate.sh` **62/62**、`PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68**（均 0 差）；
  - `rtl`：`make cfg` 172 常量 0 差；全仓 `lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 告警；`tests/common_prims/run.sh` **100,000 PASS**；`mul_check.sh` **3,999,998 PASS**；`SOC_FM=1 SOC_SVA=1` `fm_gate.sh` **78/78 PASS（0 FM 差、0 SVA、0 周期差）**；`soc_gate.sh --skip-lint --skip-w128` **8/8 PASS**。
