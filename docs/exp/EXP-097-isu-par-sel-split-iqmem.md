# EXP-097：ISU 并行选择拆分 `IQ_MEM(64)` 为 `2×20 LD + 1×24 STA` + 双端 `IQ_STD(24)` + O(1) 并行分 Bank 派发

- **日期**：2026-12-16
- **分支**：`trace-model` `exp/isu-mem-g2`（`82a3e9b` → 本地 `main` `44f5e3c` + 基线 `a7ee730`）；`rtl` `rtl/isu-par-sel`（`bfa54e0` → 本地 `main` `7076f13` + `ref_cycles` `19498a2`）；`function-model` **0 改动**
- **状态**：**已合入本地 `main`（`RTM-004`，Owner 批准放行）**
- **目的**：攻克原 64 项统一 `IQ_MEM` 串行多口选口导致的 `isu` 内部关键路径与大面积占用，同步提升 `dispatch` 吞吐边界时序，且零遗留实验开关。

## 1. 核心改动

1. **7 发射队列物理拆分（`IQ_NUM=7`，统一 `IQ_PORTS=4`，28 活跃入队口，0 死口）**：
   - 将原 64 项统一 `IQ_MEM` 拆为 **`IQ_LD0(20) + IQ_LD1(20) + IQ_STA(24)`**（总槽数仍 64 项）：`IQ_INT0(32)`、`IQ_LD0(20)`、`IQ_LD1(20)`、`IQ_STA(24)`、`IQ_STD(24)`、`IQ_FP(32)`、`IQ_INT1(32)`。
   - `IQ_LD0`/`IQ_LD1`/`IQ_STA` 采用 `CAP_READY=0` 导出全量寄存空闲槽数供 Dispatch 分 Bank 均衡。
   - `trace-model/driver/DseFork.cpp` 禁用拆分后不支持的运行期 `iq_mem` 覆盖；`make cfg` 导出 `ttg_cfg_pkg.sv`（148 常量，0 差）。
2. **零碰撞三路并行选口（`O || L || H`）与共享 AGU 仲裁**：
   - `IQ_LD0(20)`、`IQ_LD1(20)`、`IQ_STA(24)` 并行计算 `O = oldest(N)`、`L = first_low(N)`、`H = first_high(N)`，次口 `p1 = has_two ? ((O == L) ? H : L) : 0`，消除串行二选一链。
   - `IQ_LD0`/`IQ_LD1` 在选口前实施静态 `mem_ld0/1_budget` + `ld_bgt_tog_q` + 本地 `ld_head_bypass → AGU 0/1`；`AGU 2/3` 按 `LD > STA` 共享仲裁（`sta1_on_agu2_q` 跟踪 RR 取消路由）。
3. **`IQ_STD(24)` 双端并行选口与 `u_store` 低有效入队解耦**：
   - `IQ_STD(24)` 改 `p0 = first_low` / `p1 = first_high` 并行双端选口（1 门互斥 `p1 == p0 || std0_amo_s1`）并静态裁剪 `HAS_SRC1_W=0` 死路径（SVA 护航）。
   - `isu_iq.sv` + `isu_iq_store.sv` 解耦低有效 `NAND3` `enq_wait*_n` 与 `enq_wake*`（`u_store` 入口单级 `NOR2` 合流，槽内 `wait*_d` 严格 2 门 `AOI22 → NAND3`），消除 R1 `OPT-1720` 埋门病理 `+118.6 ps`。
4. **`dispatch` O(1) 并行分 Bank 转向与前缀容量因子分解**：
   - `dispatch_core.sv` 利用寄存 `ready_num_ld0/ld1/sta` + `ld_tog_q` 做 O(1) 并行 `ld_rank`-vs-`gap` 转向，消除全部 `AMO.RMW` 2-uop-to-1-IQ 特例与 12 路死口。
   - `dispatch_lsu_alloc.sv` 预译码 `ld_ge[0..6]`/`st_ge[0..4]` 前缀使能旁路 `stop_here` 串行链。
5. **生产 RTL 等价测试与模块文档**：
   - 新增 `rtl/tests/isu_par_dis_eq/`（直接实例化生产 `dispatch_core` + 全部 11 子模块对比 `Dispatch.cpp` 黄金模型，200k × `{sim+SVA+XINIT, -DSYNTHESIS}` + 2 项生产 RTL 故障注入 `rc=1`），同步更新 `tests/isu_iq_select/` 与 `rtl/docs/modules/{isu,dispatch,back_top}.md`。

## 2. 性能与全量验证（合批 `EXP-095 + EXP-096 + EXP-097` 本地 `main` 实测）

- **组合 `main` SPEC06 INT 386/386（`44f5e3c` vs `bb035c7`，2 GHz, `PMU=1`, `spec_tma_weighted.py --strict` 0 违例）**：
  - Geomean IPC **`2.3487 → 2.3409`（`-0.33%`）**，386/386 0 失败，`bad_slot_id=0 / bad_fe_id=0 / bad_be_id=0`；四类顶层 TMA：`Ret 34.4% (-0.2pp)`、`BadSp 18.6% (-0.0pp)`、`FE 17.3% (-0.4pp)`、`BE 29.7% (+0.6pp)`（逐基准完整表格见 [PMU.md](../PMU.md) §7）。
  - 固定大程序（组合 `main` vs `bb035c7`）：`dhrystone` `79,752 → 81,842 (IPC 3.157, +2.62%)`、`coremark` `243,351 → 237,741 (IPC 2.658, -2.31%)`、`memory-stress-small` `229,625 → 229,673 (IPC 4.566, +0.02%)`。
- **SMIC 12nm 9T Tier 2c 标准 `compile_ultra`（`0.667 ns`, `RVT+LVT`, `ULVT=0`, `CHAR_TCL_MISSES=0`, `0/0/0` DRC）**：

| 模块 | 版本 | 全模块 WNS (ns) | 可行 WNS / `reg2reg` (ns) | TNS (ns) | Cell Area (µm²) | DRC |
|---|---|---:|---:|---:|---:|---|
| **`dispatch`** | Base (`5f18feb`) | `-0.6175` | `-0.62` / `-0.55` | `-3,058.97` | `23,463.20` | `0/0/0` |
| **`dispatch`** | **New (`bfa54e0`)** | **`-0.6132` (+4.3 ps)** | **`-0.61` (+10 ps) / `-0.51` (+40 ps)** | `-3,223.78` | `24,236.39` (`+773`) | **`0/0/0`** |
| **`isu`** | Base (`5f18feb`, `cr15`) | `-0.5987` (`none -0.5955`) | `-0.60` / `-0.58` (`none -0.57`) | `-13,042.48` | `128,965.53` | `0/0/0` |
| **`isu`** | **New (`bfa54e0`, `cr15`)** | `-0.6138`* | **`-0.59` (+10 ps) / `-0.54` (+40 ps; `none -0.53`)** | **`-11,673.53` (+1,369)** | **`119,372.33` (-7.44% / -9,593)** | **`0/0/0`** |

  - 两模块净省面积 **`-8,706 µm²`（`-5.7%`；Mem IQ `-24.7%`）**，`IQ_LD0/1/STA` 彻底退出 `isu` 内部 `reg2reg` Top-20（`*`：`cr15 #1 -0.6138 ns` 为旧 `TEST1=0` 前 `1.07 ns` `OPT-1720` 不可行边界在未改动 `IQ_INT0` 上留 RVT 门噪声，Owner 批准放行，待干净 `TEST1=0` 顶层 DC 刷新）。
- **三波合批后全量门禁**：TM `comb_graph` 0 违例、`run_gate 62/62`、`PF_ENABLE=0 62/62`、`run_gate_c 68/68`、`priv-spec 20/20`、`linux_check` (`rv64 login:`, 0 oops/panic)、SPEC06 `386/386`；RTL `check_csr_consistency 13/13`、`make cfg` 148 常量 0 差、`lint.sh`（42 目录+`lint_chip`+`lint_soc`）0 告警、`fm_gate 78/78`（0 周期差）、`soc_gate 8/8`、Linux `26/26`（PT/UP 全等）。
