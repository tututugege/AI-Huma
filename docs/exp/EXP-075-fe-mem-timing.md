# EXP-075 前端 `fe_mega` 与存储子系统 `mem_top` v2 时序优化

2026-11-30。基于 `origin/main`（总仓 `35ef4b5`、`trace-model` `af2dc61`、`rtl` `3981436`、`function-model` `59e3afa`，均为 EXP-074 集成基线），合入提交：`trace-model` **`954c652`**、`rtl` **`e11e9de`**（`function-model` 保持 `59e3afa` 未动）。本轮同步推进 `front_top`（`fe_mega`）与 `mem_top`（v2）关键路径切分，严格保持 `rtl` 与 `trace-model` 三仓逐拍对齐且零实验开关残留；`back_top` 时序收敛留待下一轮。

## 1. 设计变化

### 1.1 前端 `front_top`（`fe_mega`）

| 部位 | 修改内容 | 涉及文件（RTL / trace-model） |
|---|---|---|
| **BPU 训练写 T2 流水化** | T1 仅做 WRBypass 查询与 FTB 合并写入写缓冲寄存器 `wb_*_q`，T2 由纯 FF 驱动主 FTB1 / ExTAGE / ITT SRAM 写口及读-写 bank 仲裁，彻底切断 `u_ftb1.u_wrb.rd_key → bk_addr → SRAM` 链；同步模型训练晚一拍与背靠背 WRBypass 前递 | `bpu.sv`, `bpu_ftb_arrays.sv`, `bpu_ftb_tab.sv` / `BPU_pipe.h`, `BpuFtb.h` |
| **BPU 预测与恢复路径瘦身** | `bpu_eval.sv` / `bpu_spec.sv` / `bpu_ftb_brq.sv` / `bpu_pdq.sv` 预计算恢复历史候选并切分 BRQ/PDQ 控制；`bpu_types_pkg.sv` / `bpu_stage_pkg.sv` 将前端 PC/target 收窄至 Sv39 有效位（39/40 位） | `bpu_eval.sv`, `bpu_spec.sv`, `bpu_ftb_brq.sv`, `bpu_pdq.sv`, `bpu_types_pkg.sv`, `bpu_stage_pkg.sv` |
| **ICache F0 / L0 ITLB / FDIP** | `icache_itlb.sv` 增设 1 项 L0 ITLB（同页命中免走 64 项全相联 CAM）并对 PTW 响应打一拍寄存；`icache_fdip.sv` / `icache.sv` 切平队列更新；`icache_ctl.sv` 在 `invalidate && is_idle` 时抑制无效 demand DCache probe（同步模型 `ICacheTop::invalidate_step`） | `icache.sv`, `icache_ctl.sv`, `icache_fdip.sv`, `icache_itlb.sv` / `icache_top.cpp`, `icache_top.h` |
| **取指缓冲与预译码** | `inst_fifo.sv` 新增队首预取寄存器，消除 16:1 宽读（371 位/项）直连预译码；`front_head_fix.sv` / `predecode_lane.sv` 收窄 PC 与目标加法位宽至 Sv39 有效位 | `inst_fifo.sv`, `front_head_fix.sv`, `predecode_lane.sv` |

### 1.2 存储子系统 `mem_top`（v2）

| 部位 | 修改内容 | 涉及文件（RTL / trace-model） |
|---|---|---|
| **LLC 表格 SRAM 读写全寄存化（0 周期差）** | `axi_llc_tables.sv` 将全部 6 组 1R1W SRAM 读口提前 1 拍到 `p1_q`，在 `p2_q` 经 `tw_q`（t+1 写）与 `tw_s24`（t+2 写）两级旁路后寄存成纯 FF `lk_*_q` 供 Stage 3 使用；同时增加 1 拍写流水寄存器 `tw_q`（`way_we_q` / `way_mask_q` / `pf_we_q`）令全部 SRAM 写口由纯 FF 直驱，彻底切除原 DC `−1.16 ns` 的 `LLC valid SRAM → Bingo` 及写口串链 | `axi_llc_tables.sv` |
| **LLC WritePort / MSHR / Victim 解耦** | `axi_llc_wport.sv` 将 `ctx_data/strb/size` 改为纯 FF 输出 `ctx_*_q` 并删 `vwait_s2`；`axi_llc_mshr_ent.sv` / `axi_llc_mshr.sv` / `axi_llc_core.sv` 将 `fl_vld` 改为 `{ms_vh_cur, wp_vwait_q}`、`e_vdone` 改为 `vdone_q`（删 `vh_s2` / `vdone_s2_o`），切断 `u_victim` Stage 2 响应对 `u_wsched`/`u_refill` 的组合串联；`axi_llc_rdacc.sv` / `axi_llc_lookup.sv` / `axi_llc_rq.sv` / `axi_llc_victim.sv` 精简控制逻辑（同步 `AXI_LLC.cpp`） | `axi_llc_core.sv`, `axi_llc_mshr.sv`, `axi_llc_mshr_ent.sv`, `axi_llc_wport.sv`, `axi_llc_victim.sv`, `axi_llc_rdacc.sv`, `axi_llc_lookup.sv`, `axi_llc_rq.sv` / `AXI_LLC.cpp` |
| **DCache S2 / MSHR / WB / Berti 切链** | ① `dcache_s2_ld.sv` / `dcache_s2_st.sv` / `dcache.sv` 用并行 6-bit 前缀 `ttg_popcount` 替代 6 级串行 MSHR 余量行波链与双减法器（0 周期差）；② `dcache_mshr.sv` / `dcache_mshr_alloc.sv` 复用 `exist_oh = find_oh & ~rel` 删重复 48×26b CAM（0 周期差）；③ `dcache_mshr.sv` / `dcache_wb.sv` 将 AXI 读/写请求发射与 Stage 2 分配/完成解耦（同步 `MSHR.cpp` / `WriteBuffer.cpp`）；④ `dcache_pf_berti_hist.sv` 压缩组合深度 | `dcache.sv`, `dcache_s2_ld.sv`, `dcache_s2_st.sv`, `dcache_mshr.sv`, `dcache_mshr_alloc.sv`, `dcache_wb.sv`, `dcache_pf_berti_hist.sv` / `MSHR.cpp`, `WriteBuffer.cpp` |
| **AXI 互连级联优化** | `axi_ic_stage.sv` 拆分端口资格判定与轮询选择，缩短互连仲裁深度（0 周期差） | `axi_ic_stage.sv` |

## 2. 时序与面积（TSMC 28nm HPC+ 真实 SRAM，`0.50 ns / 0.03 ns / 0.05 ns`）

### 2.1 Tier 1（Yosys LVT + 真实 SRAM 宏 + PrimeTime STA）

| 模块 | 版本 | WNS (ns) | 关键路径 (ns) | 逻辑级数 | TNS (ns) | 逻辑+FF 面积 (um²) | 总面积 (um²) |
|---|---|---:|---:|---:|---:|---:|---:|
| `front_top` | 基线 (`3981436`) | −1.48 | 1.83 | 44 | −102,333.27 | 988,243 | 2,615,683 |
| `front_top` | **EXP-075 (`fe_mega`)** | **−1.38 (+0.10)** | **1.73** | **40 (−4)** | **−82,099.53 (−19.8%)** | **950,349 (−3.8%)** | **2,553,267 (−2.4%)** |
| `front_top` (`fo8`) | 基线 → `fe_mega_fo8` | −1.59 → **−1.36 (+0.23)** | 1.99 → **1.81** | 103 → **89** | −111,862 → **−90,805 (−18.8%)** | 1,258,512 → **1,218,725** | 2,885,952 → **2,821,643** |
| `dcache` | 基线 (`3981436`) | −1.46 | 1.82 | 55 | −145,083.81 | 1,440,897 | 4,393,613 |
| `dcache` | **EXP-075 (`v2`)** | **−1.19 (+0.27)** | **1.55** | **48 (−7)** | **−121,750.05 (−16.1%)** | 1,441,413 (+0.04%) | 4,394,130 |
| `axi_subsys` | 基线 (`3981436`) | −2.76 | 3.18 | 170 | −374,580.59 | 1,176,879 | 19,308,004 |
| `axi_subsys` | v1 | −2.62 | 3.04 | 159 | −346,825.59 | 1,153,723 | 19,284,847 |
| `axi_subsys` | **EXP-075 (`v2`)** | **−2.54 (+0.22)** | **3.00** | **155 (−15)** | **−125,479.14 (−66.5%)** | **1,138,588 (−3.3%)** | **19,269,713** |

- 集群原始报告目录：`/nfs_global/S/houruyao/fe_opt_1130/out/`（前端）与 `/nfs_global/S/houruyao/mem_opt_1130/t1_{base,opt,v2}_{axi_subsys,dcache}/`（存储）。

### 2.2 Synopsys DC 2 GHz（`dc-ultra-fast`, 32 核, 真实 SRAM, `0.50 ns / 0.03 ns / 0.05 ns`）

| 模块 | 版本 | WNS (ns) | CPL (ns) | 逻辑级数 | TNS (ns) | 违例路径 | 总面积 (um²) | 新顶路径（reg→reg） |
|---|---|---:|---:|---:|---:|---:|---:|---|
| `front_top` | 基线 `t3_front_top`（全量 ultra） | −0.70 | 1.15 | — | −55,486.66 | 114,089 | 2,434,821 | BPU 恢复记录 SRAM → `spec_q.ex_fh` |
| `front_top` | **EXP-075 (`fe_mega`)** | **−0.68 (+0.02)** | **1.08** | 75 | **−54,930.02** | 115,320 | **2,390,844 (−1.81%)** | `inst_fifo/head_q → u_pd/pd_ras_val_q` |
| `mem_top` | 基线 `t3_mem_top`（全量 ultra） | −1.16 | 1.61 | — | −230,529.59 | 349,242 | 22,783,159 | LLC valid SRAM → Bingo 队列计数 |
| `mem_top` | **EXP-075 (`v2`)** | **−0.68 (+0.48)** | **1.13** | **35** | **−147,979.64 (−35.8%)** | **292,064 (−16.4%)** | 23,007,471 (+0.98%) | `dcache/u_pf/u_hist → srch_r_uniq_q` & `u_llc/u_lookup → u_bingo/u_agt` |

- 原始报告目录：`/nfs_global/S/houruyao/fe_opt_1130/dc_fe_mega_2g/`（`wall=14817s`，`DC_LINK_STATUS=1`）与 `/nfs_global/S/houruyao/mem_opt_1130/dc_mem_v2_2g/`（`wall=49112s`，`DC_LINK_STATUS=1`）。
- **`mem_top` 折算 Fmax 由 `~602 MHz` 暴涨至 `~847 MHz`（+40.7%）**，LLC SRAM 与 DCache MSHR/S2 路径彻底退出前十，前/后/存三大子系统全部齐平于 `−0.68 ~ −0.70 ns`。

## 3. SPEC CPU2006 INT（386/386 点，PMU=1）

每点按 SimPoint 权重调和平均算程序 CPI，12 项基准 IPC 比取几何平均。2 GHz 对照 `origin/main`（`res_f2ff40a_386`，386 点最大退休指令数差 ≤ 7 条）；1 GHz 同步跑满 386/386（0 失败）。原始结果目录：`/nfs_global/S/houruyao/mem_opt_1130/spec_run_v2/`。

| 程序 | 点数 | 2 GHz 基线 IPC (`f2ff40a`) | 2 GHz EXP-075 IPC | 2 GHz 变化 | 1 GHz EXP-075 IPC |
|---|---:|---:|---:|---:|---:|
| `400.perlbench` | 24 | 3.475770 | 3.457874 | −0.515% | 3.617991 |
| `401.bzip2` | 48 | 2.491023 | 2.481862 | −0.368% | 2.499734 |
| `403.gcc` | 34 | 1.749729 | 1.737480 | −0.700% | 1.913273 |
| `429.mcf` | 45 | 0.394200 | 0.388123 | −1.542% | 0.511329 |
| `445.gobmk` | 29 | 2.362966 | 2.351662 | −0.478% | 2.409138 |
| `456.hmmer` | 23 | 6.432875 | 6.428505 | −0.068% | 6.458184 |
| `458.sjeng` | 27 | 2.627704 | 2.621370 | −0.241% | 2.738187 |
| `462.libquantum` | 36 | 1.797917 | 1.793608 | −0.240% | 2.243284 |
| `464.h264ref` | 35 | 4.492774 | 4.478766 | −0.312% | 4.554038 |
| `471.omnetpp` | 25 | 0.952315 | 0.940673 | −1.222% | 1.312411 |
| `473.astar` | 26 | 1.238661 | 1.230340 | −0.672% | 1.306052 |
| `483.xalancbmk` | 34 | 2.120330 | 2.113606 | −0.317% | 2.465215 |
| **12 项几何平均** | **386** | **2.027284** | **2.015991** | **−0.557%** | **2.243641 (vs `2.261413`: −0.786%)** |

双频回退均远优于 `−1.0%` 门禁阈值。主要代价来自 `dcache_mshr` AXI 解耦对 L1D 缺失延迟敏感型负载（`mcf −1.54%`、`omnetpp −1.22%`）的 +1 拍开销，其余 10 项基准均在 `−0.07% ~ −0.70%` 之间。

## 4. 正确性与三仓对齐验证

| 验证项 | 范围与结果 |
|---|---|
| `trace-model` 组合契约 | `python3 scripts/comb/comb_graph.py --check`：**22 模块 43 阶段，0 契约违例，0 读写冒险** |
| `trace-model` 裸机周期门禁 | 更新三份基线（`baseline.csv` / `baseline_nopf.csv` / `baseline_c.csv`）后复跑：默认 **62/62 PASS**、关预取 **62/62 PASS**、RVC **68/68 PASS** |
| `trace-model` Linux 启动 | `linux_check.sh`（`linux_j.bin`，200M 拍）：**PASS（`rc=3 login=1 oops/panic=0`）** |
| `trace-model` 三大基准 | `dhrystone` `103,290` (IPC `2.501`, `+1.99%`)、`coremark` `291,324` (IPC `2.169`, `+2.60%`)、`memory-stress-small` `317,271` (IPC `3.305`, `+1.75%`) |
| RTL 配置与全仓 Lint | `gen_cfg.sh` **169 常量 0 差异**；`lint.sh`（全部改动目录）、`lint_chip.sh`、`lint_soc.sh` 均 **0 警告 / 0 错误** |
| RTL `fm_gate`（严格 + SVA） | `SOC_FM=1 SOC_SVA=1 SOC_TB_FM_STRICT=1`：**77/77 PASS、0 FAIL、0 SKIP、0 FM 差、0 SVA 错误、与 `trace-model` / `ref_cycles.txt` 0 周期差** |
| RTL `fm_gate`（合成宏 + 随机初值） | `-DSYNTHESIS SOC_FM=1 SOC_XINIT_UNIQUE=1 SOC_TB_RAND_INIT=1 SOC_TB_FM_STRICT=1`：**77/77 PASS、0 FAIL** |
| RTL `riscv-tests` | `riscv_tests_gate.sh`：**152/152 PASS、0 FAIL**（1 SKIP `rv64ui-ma_data`） |
| RTL 全片 SoC 门禁 | `soc_gate.sh`（`chip_top`, `DDR_DATA_W=64/128`, `--assert`, `axi_unit`）：**11/11 PASS、0 FAIL、0 AXI4/SVA 错误** |
| **集群 Linux 26 窗对齐（`s01..s26`）** | `eda-04/08` 8 线程静态 `core_tb`（每窗 510 万指令，合计 ~1.326 亿指令，`/nfs_global/S/houruyao/mem_opt_1130/linux_v2/out_segs/`）：**26/26 PASS、0 FAIL、0 FM 差、全部 PT/UP 指纹 100% 逐拍全等** |
| **集群 Linux 140M 完整启动** | `eda-08` 8 线程静态 `core_tb`（`/nfs_global/S/houruyao/mem_opt_1130/linux_v2/out_boot/summary.txt`）：**PASS（`login=1`，`125,699,786` 条指令 0 FM 差，全程 `279/279` 个 50 万拍 PMU 区间一级事件 100% 逐拍全等）** |
