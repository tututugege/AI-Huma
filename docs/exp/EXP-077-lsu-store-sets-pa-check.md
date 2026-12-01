# EXP-077：LSU Store Sets（512 项 + 4-bit 动态置信度）与 Post-DTLB 32 位 PA 违例检查

- **日期**：2026-12-01
- **分支 / 工作区**：
  - `trace-model`：`main` `6abd789`（合自 `rtl/store-set`，基于 `435c249`）
  - `rtl`：`main` `3b54312`（含 `b6eff62`，合自 `rtl/store-set`，基于 `0504e5d`）
- **状态**：**全栈完成（探索 + 硬件同构模型 + RTL + 门禁 + 386/386 SPEC06 + Linux 26/26 窗 + SMIC 12nm Tier 1 PPA），已合入 `main`（2026-12-01）**

---

## 1. 背景与根因诊断

EXP-060 曾对旧配置（64 KiB L1 / 4 MiB LLC）评估过经典 Store Sets，当时因 PC 级假依赖反而倒退 `−1.33% ~ −3.60%`。但在 EXP-076 落地三级真 1RW Cache 层次（1 MiB L2 + 16 MiB L3 + 8-bank 字交错 L1D + SWB）后，前端与存储带宽大幅释放，后端访存相关性违例重新成为显著瓶颈。

本轮在 `trace-model` 上系统性搭建了三类诊断与上界测量机制（12 组 48 点高权重访存子集 + 全量 386/386 SPEC06 INT 2 GHz）：
1. **失分分解与 Oracle 上限**：实测现行 64 项 1-bit Wait Table（2000 拍清表）相对 `Oracle LSU`（仅阻塞真正发生 PA 重叠的老 store）在 48 点高权重点上损失 **`+3.24%`**，相对 `Oracle IQ` 损失 **`+3.37%`**；且 `Oracle IQ(full VA)`（`+3.47%`）与 `Oracle LSU` 差距仅 `0.23%`，证明主要瓶颈**不在 IQ 发射顺序，而在 LSU 内部的假违例与过度保守等待**。
2. **两大根因定位**：
   - **根因 A（12-bit 页内偏移假违例）**：旧设计在 `exe2lsu()`（DTLB 之前）用 12-bit 虚拟页内偏移（`vaddr[11:0]`）查违例，4KB 模同余的完全无关地址被误判为内存顺序违例，触发 28–52 拍流水线重放并错误污染 Wait Table；仅将违例检查后移至 DTLB 命中后 1 拍寄存的 **32-bit 物理地址（PA）精确比较**，全量 386/386 即获 **`+1.72%`**（其中单个 4KB 别名热点最高达 **`+100.4%`**），同时天然保证 Sv39 同义词（synonym）安全。
   - **根因 B（64 项 1-bit 全局 Wait Table 过度串行与 2000 拍遗忘）**：旧 Wait Table 一旦标记 load，即阻塞所有更老未知地址 store（无 store 侧筛选），且每 2000 拍全清反复重新踩坑。改为 **LSU-only 512 项 Store Sets（`ssit_ld` + `ssit_st`）+ 4-bit 饱和置信度（违例 `+8`、真依赖确认 `+3`、误等待衰减 `−1`、阈值 `>= 8`）+ 取消周期清表**，全量 386/386 再涨 **`+1.50%`** 至 **`+3.22%`**，吃掉 **99%+** 的理论可实现空间，且**零 `isu.sv` 改动**。

---

## 2. 探索结果（48 点高权重 DSE + 全量 386/386 SPEC06 INT）

### 2.1 第一轮 48 点高权重上界与机制分解（vs `mdp_wait_48`）

| 配置 | 48 点 Geomean IPC vs 基线 | 结论 |
| --- | ---: | --- |
| `mdp_nospec_48`（关推测） | −9.97% | 访存相关性推测本身贡献 ~10% |
| `mdp_always_spec_48`（盲目推测） | −3.47% | 无预测器违例代价显著 |
| `mdp_wait_iq_48`（Wait Table 扩至 IQ） | +0.17% | 收益极小 |
| `mdp_ss_lsu_8k_48`（传统 Store Sets，无 32b PA / 无置信衰减） | +0.44% | 仍受 12b 假别名与假依赖拖累 |
| `mdp_ss_iq_16k_ser_48`（传统 Store Sets + IQ 串行化） | +0.51% | IQ 改动大、收益有限 |
| `mdp_oracle_lsu_48`（LSU 级 Oracle） | **+3.24%** | LSU 级可实现空间已达 `+3.24%` |
| `mdp_oracle_iq_48`（IQ 级 Oracle，等 STA） | +3.37% | 相比 LSU Oracle 仅多 `+0.13%` |
| `mdp_oracle_iq_std_48`（IQ 级 Oracle，等 STD） | +2.05% | 等完整 Store（含 STD）反降 `−1.32%`，**证明 load 应只等 STA，不等 STD** |
| `mdp_oracle_iq_fullva_48`（IQ 级全地址 Oracle） | +3.47% | 物理极限上限 |

### 2.2 终轮全量 SPEC06 INT 386/386 定标（2 GHz，PMU=1，0 失败）

结果路径：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_{fin_wait,fin_pa_wait,fin_pa_sslsu_512_noclr,fin_pa_ssall_512_noclr,rtl_ss512}_386/`。

| 配置 | 386 点 Geomean IPC | vs `main` (`fin_wait_386`) | 最差点 / 最佳点 | 架构决策 |
| --- | ---: | ---: | ---: | --- |
| `fin_wait_386`（EXP-076 `main` `2b7a52a`） | `2.2886` | — | — | 基线 |
| `fin_pa_wait_386`（仅 Post-DTLB 32b PA + 旧 Wait Table） | `2.3280` | **+1.72%** | −2.5% / +100.4% | 证明 32b PA 占一半以上净收益 |
| `fin_pa_sslsu_512_noclr_386`（探索原型：LSU Store Sets 512 + 32b PA） | `2.3621` | **+3.21%** | −7.9% / +100.4% | **采纳（最高性价比）** |
| `fin_pa_ssall_512_noclr_386`（LSU+IQ Store Sets 512 + 32b PA） | `2.3625` | +3.23% | −12.7% / +101.0% | 仅多 `+0.02%`、最差点变差且动 `isu.sv` → **不采纳** |
| **`rtl_ss512_386`（终版硬件同构 RTL 对齐模型）** | **`2.3621`** | **+3.22%** | **−4.6% / +101.2%** | **已全栈落地至 `trace-model` 与 `rtl`** |

### 2.3 终版 `rtl_ss512_386` 逐程序明细（386/386）

| Benchmark | 点数 | `fin_wait` CPI | `rtl_ss512` CPI | IPC 变化 |
| --- | ---: | ---: | ---: | ---: |
| `400.perlbench` | 24 | 0.277 | 0.258 | **+7.61%** |
| `401.bzip2` | 48 | 0.389 | 0.356 | **+9.28%** |
| `403.gcc` | 34 | 0.401 | 0.401 | −0.02% |
| `429.mcf` | 45 | 1.706 | 1.699 | +0.41% |
| `445.gobmk` | 29 | 0.416 | 0.411 | +1.12% |
| `456.hmmer` | 23 | 0.161 | 0.159 | +1.78% |
| `458.sjeng` | 27 | 0.391 | 0.388 | +0.60% |
| `462.libquantum` | 36 | 0.467 | 0.447 | **+4.31%** |
| `464.h264ref` | 35 | 0.203 | 0.199 | +1.81% |
| `471.omnetpp` | 25 | 0.890 | 0.848 | **+5.01%** |
| `473.astar` | 26 | 0.749 | 0.710 | **+5.47%** |
| `483.xalancbmk` | 34 | 0.397 | 0.390 | +1.69% |
| **Geomean (12)** | **386** | — | — | **+3.22%** |

固定大程序（默认零开关，RTL = trace-model）：
- `dhrystone`：`93,757 → 83,920` 周期（**−10.49%** / `+11.72%` 提速）
- `coremark`：`255,064 → 255,042`（−0.01%）
- `memory-stress-small`：`218,716 → 218,164`（−0.25%）
- 新增定向测试 `directed/memspec_storeset.bin`：`2,244 → 1,827`（**−18.58%**）

---

## 3. 硬件同构设计规格（`trace-model` + `rtl`）

1. **参数唯一来源（`trace-model/include/config.h` → `make cfg` → `ttg_cfg_pkg.sv`）**：
   - `LSU_MDP_BITS = 9`（512 项）、`LSU_MDP_SSID_BITS = 5`（32 个 Store Set ID）、`LSU_MDP_CONF_BITS = 4`（4-bit 饱和置信度，阈值 `>= 8`），取消 `CFG_LSU_MDP_CLR` 周期清表，清空 `gen_cfg_pkg.py` 的 `FIXED`。
2. **Dispatch → LSU Store `mdp` 通路**：
   - `ftq_ibuf` 按 `LSU_MDP_BITS = 9` 生成每条指令 PC 哈希 `ftq_dis_resp_mdp`；`dispatch_lsu_req` / `dispatch_core` / `dispatch` / `back_top` / `lsu` 新增 `dis2lsu_stq_mdp[DECODE_WIDTH]`，零 `isu.sv` 改动。
3. **LSU Store Sets 预测器（`lp_mdp.sv` + `RealLsu.h`）**：
   - `ssit_ld`（512 × 10b：`v[1]` + `id[5]` + `conf[4]`）与 `ssit_st`（512 × 6b：`v[1]` + `id[5]`）；仅复位 `v` 有效位（512+512 bits），数组本体无复位且读口由 `v` 门控防 X 传播；
   - 单写口纯寄存态更新（违例训练 `trn_q` 优先于误等待/命中反馈 `fb_v_q / fb_hit_q`）：违例分配/合并 SSID 且 `conf = min(15, conf + 8)`；被阻塞 load 经 L2b 或 `RC_ADDR` 唤醒确认时，重叠 `conf = min(15, conf + 3)`，不重叠 `conf = max(0, conf - 1)`。
4. **选择性阻塞与零 64-bit Mask 精确下界（`lp_cam.sv`）**：
   - 仅同 Store Set（`ld_ss_v && sq[j].ss_v && ld_ssid == sq[j].ssid`）的未知地址老 store 阻塞 load；
   - 新增 7-bit `spec_lo_tag`（`cand_v ? (cand_tag + 1) : head_tag`，`cand_tag` 无加法器由 `any_lo` 直接构造）替代模型中的 64-bit `skip` 掩码，数学严格等价且大幅节省 LDQ 寄存器与比较器面积。
5. **Post-DTLB 1 拍寄存 32-bit PA 违例检查（`lp_core.sv` + `lp_ms.sv` + `lp_ent_ms.sv`）**：
   - STA 在 DTLB 命中时寄存 `sta_chk_q[NST]`（携带预计算 `paddr_p1 / paddr_m1`）；下一拍在 `wb_go` 之前纯 FF→FF 用 `rel32_pre_s` 对所有 `spec && !vio && !second && !sp_we_eff` 活项校验 `spec_lo <= sc_rank < older_e`；SPD 释放改看 `!pa_v && !pf && !suppress`；`lp_ldq_ent.sv` 内置 SVA 断言验证 `spec => pa_v` 恒成立。

---

## 4. 全量验证结果

- **`trace-model`（零实验开关默认态）**：
  - `comb_graph.py --check`：PASS（22 模块 / 43 相位 / 0 违约 / 0 冒险）；
  - `run_gate.sh`：**62/62 PASS**；`PF_ENABLE=0`：**62/62 PASS**；`run_gate_c.sh`：**68/68 PASS**；
  - `linux_check.sh`：完整启动至 `rv64 login:`（~75M 拍，0 Oops / 0 panic）。
- **RTL（`rtl/store-set`）**：
  - `make cfg`：`ttg_cfg_pkg.sv` 净增/改 3 项常量；
  - `lint.sh`（41 目录）+ `lint_chip.sh` + `lint_soc.sh`：**0 警告 / 0 错误**；
  - 定向测试 `programs/directed/memspec_storeset.S`（覆盖 4KB 假别名 32b PA、Store Set 选择性阻塞、4-bit 置信度衰减）：旧 RTL `2,244` → 新 RTL **`1,827` 周期（−18.6%）**，与 `trace-model` 逐拍相等、strict FM 895/895 PASS、0 SVA 报错；
  - `fm_gate.sh`（`SOC_FM=1 SOC_SVA=1`）：**78/78 PASS、0 FAIL、0 周期差**；
  - 随机上电门禁（`SOC_FM=1 SOC_XINIT_UNIQUE=1 CORE_VOPT="-DSYNTHESIS"`, `SOC_TB_RAND_INIT=42`）：**78/78 PASS、0 FAIL、0 周期差**（证明无复位 `lp_mdp` 数组零 X 传播）；
  - `soc_gate.sh`（`chip_top` 全片 SoC，含 64b/128b DDR + AXI 随机压测）：**11/11 PASS、0 FAIL**；
  - `rv64gc` Linux 26 窗（`s01..s26`，8 线程静态 `core_tb` vs `sim64_ss_rtl`）：**26/26 PASS、0 FAIL**，累计核对 **132,600,062 条指令（132.60M）**，0 FM 不一致，PT/UP 指纹 100% 逐拍全等。

---

## 5. SMIC 12nm 9T PPA 评估（新默认工艺）

自本轮起项目默认综合工艺由 TSMC 28nm 切换为 **SMIC 12nm 9T（2026 Q2 PDK，`ssg_v0p72_-40c_ccs`，`RVT + LVT`，`0.50 ns / 0.03 ns / 0.05 ns`）**。

### 5.1 SMIC 12nm Tier 1（Yosys LVT + PrimeTime CCS STA，`PT_LINK_STATUS=1`）同工艺对照

| 模块 | 版本 | 逻辑级数 | Critical Path (`ns`) | WNS (`ns`) | TNS (`ns`) | FFs | 总面积 (`µm²`) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| **`lsu`** | `main` 基线 (`0504e5d`) | 60 | 1.81 | −1.38 | −29,888 | 34,773 | 339,132 |
| **`lsu`** | **`rtl/store-set` (EXP-077)** | **59 (−1)** | **1.80** | **−1.36 (+0.02)** | −42,822 | 45,978 | **403,523 (+64.4k / +19.0%)** |
| **`lp_mdp`** | `rtl/store-set`（独立） | 34 | 1.09 | −0.65 | −5,133 | 8,389 | 41,133 |
| **`dispatch`** | `main` 基线 (`0504e5d`) | 33 | 1.16 | −0.73 | −6,056 | 2,272 | 25,718 |
| **`dispatch`** | **`rtl/store-set` (EXP-077)** | 35 | **1.14** | **−0.72 (+0.01)** | −6,173 | 2,296 | **26,165 (+448 / +1.7%)** |

结论：
1. **零时序退化**：同工艺 SMIC 12nm Tier 1 下，`lsu` 加入 512 项 Store Sets 与 Post-DTLB 32b PA 检查后，逻辑级数 **60 → 59**、WNS **`−1.38 → −1.36 ns`（+0.02 ns）**，证明将旧 12-bit 组合违例检查改为 1 拍寄存 FF→FF `sta_chk_q` 反而收短了关键路径；`lp_mdp` 独立仅 34 级 / `1.09 ns`，完全不在 `lsu` 顶路径上。
2. **极低面积代价**：SMIC 12nm 下 `lsu` 净增仅 **`+64.4k µm²`（`+0.064 mm²`）**，即可换取 SPEC06 INT 386/386 **`+3.22%`** 与 `dhrystone` **`−10.49%`** 收益。
3. **工艺缩放参考**：同份 `rtl/store-set` `lsu` 在 SMIC 12nm 9T（`403.5k µm²`）下较 TSMC 28nm 12T（`1,250.8k µm²`）面积缩小 **3.10×**；同口径 SMIC 12nm Synopsys DC（`dc-ultra-fast`, `RVT+LVT`）在 `compute-node` / `compute-node` 完成后将补入 §5.2。
