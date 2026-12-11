# EXP-092：砍 `IQ_BR` 并入 `IQ_INT0/1` + RR 级 `4-Bank × 3R/bank` 分 Bank INT PRF 与纯 FF 时序收敛

- **日期**：2026-12-11
- **状态**：**已合入 `main`**
- **分支 / 提交**：合自 `exp/prf-p2a` / `rtl/prf-p2a`（worktree `trace-model-prf-p2a`、`rtl-prf-p2a`），三仓对齐（`trace-model` `d1657de`、`rtl` `b177646` + 总仓库，零实验开关）
- **工艺口径**：SMIC 12nm 9T（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `SMIC12_ULVT=0`），完成 6 模块 Tier 1（Yosys+ABC+PrimeTime，`0.667 ns`）全量 A/B 对照，以及 `prf` 权威 Tier 2a 真实 Synopsys DC Ultra（`W-2024.09-SP2`, `dc-ultra-fast`, `0.50 ns / unc 0.03 / io 0.05`, 16 核）三方对照（`prf_base` vs `prf_p2b` vs `prf_p2b_opt`）

---

## 1. 背景与动机

`EXP-079`（PRF Phase 1）将整数 PRF 从 `27R/13W` 缩至 `24R/11W` 后，后端仍存在两大面积热点：
1. **独立 64 项 `IQ_BR` 与 4 组整数读口**：`IQ_BR` 独占 64 项发射槽、2 个物理发射口（原 Port 6/7）和 4 个 INT PRF 读口，同时 `FTQ` 需维护 4 个 PC 读口（2 BRU + 2 PC-ALU）；
2. **24R（合并后 19R）全连接 `256:1 × 64b` 读多路器**：SMIC 12nm 真实 DC 下 `prf` 面积仍达 `173.85k µm²`（Tier 1 `260.83k µm²`），其中绝大部分为组合读多路器；而动态统计表明大量源操作数在 RR 拍可由 EXU/LSU/WB 旁路直接命中，无需消耗寄存器堆物理读口。

本轮（PRF Phase 2）分三步一气呵成、零实验开关固化：
- **Step 2A**：砍 64 项 `IQ_BR`，BRU + PC-ALU 并入 Port 4/5，整数读口 `24R → 19R`；
- **Step 2B**：RR 级 `4-Bank × 3R/bank` 分 Bank INT PRF（12 个 `64:1` 读口 + 旁路免读 + 同行去重共享 + 冲突 1 拍停泊取消重发）；
- **Step 2B-opt**：零 IPC 损失的 4 项纯硬件时序收敛 + 零位图版 `isu` `wbbyp` 跟踪，将 `prf` 真实 DC 关键路径从 `0.87 ns` 压至 `0.69 ns`（快于 `isu` `0.73–0.82 ns`）。

---

## 2. 架构与 RTL 方案（零实验开关）

### 2.1 Step 2A：合并 `IQ_BR` 并入 `IQ_INT0/1`（`24R → 19R`）

- **队列与端口精简**：删除 64 项 `IQ_BR`（`IQ_NUM: 6 → 5`、`ISSUE_WIDTH: 18 → 16`、`ROB_WB_WIDTH: 20 → 18`、`FTQ_PRF_PC_PORT_NUM: 4 → 2`）；`IQ_INT0`（Port 0/1/4）与 `IQ_INT1`（Port 2/3/5）保持 32+32 容量，Port 4/5 兼做 `BRU + PC-ALU`（共用 2 个 FTQ PC 读口）。
- **分支最老优先与均衡分派**：`IQ_INT0/1` 启用 32 项 `isu_age_matrix`（`AGE_EN=1`），Port 4/5 在并行选择中执行最老就绪 `OP_MASK_BR` 优先、无就绪分支时回退最低槽普通 ALU；`dispatch_core` 对同拍整数 uop 采用并行 1-FF 交替均衡定向分派。
- **单 uop `JAL`/`JALR` 与 `STD0 AMO src1` 借口**：`JAL`/`JALR` 改为单 uop 直接在 Port 4/5 计算链接地址并写回（消除旧拆 2 uop 开销）；`STD0` 串行化 RMW AMO 的 `src1` 借用 `STD1` 的唯一 INT 读口（`IQ_STD` 同拍互斥屏蔽 `STD1`），将总 INT 读请求口从 `24R` 压至 **`19R`**。

### 2.2 Step 2B：RR 级 `4-Bank × 3R/bank` 分 Bank INT PRF

- **物理分 Bank（`PRF_BANK_NUM=4`, `PRF_BANK_RD_PORTS=3`）**：256 项 INT PRF 按 `preg[1:0]` 交错为 4 个 64 项 Bank，每 Bank 仅 3 个 `64:1` 读口（总计 12 个 `64:1` mux，取代 19 个 `256:1` mux）。
- **旁路免读 + 同行去重共享 + 静态优先仲裁**：在 RR 拍，已被 EXU（`iss2prf_src{1,2}_byp`）、LSU（`iss2prf_src{1,2}_lsubyp`）或 WB（`iss2prf_src{1,2}_wbbyp`）旁路覆盖以及 `p0`/FP 源不发起 Bank 读请求；同拍请求同一 `preg` 的多源共享低编号胜者的同一个 Bank 读口；固定静态优先级 `Port 4/5 (BRU+ALU) > Port 0..3 (ALU) > AGU 6..10 > STD0/1`。
- **RR 冲突 1 拍停泊与取消重发**：若某 Bank 唯一读请求数 > 3，溢出端口由 `prf2iss_rf_cancel[ISSUE_WIDTH]` 同拍取消并清 `prf2exe_valid`；`isu_iq_store` 复用既有 1 拍 RR 停泊槽（`rf_rr_q`）保留原槽就绪状态供下拍重发（不恢复 `wait*_q`），并同步接入 `isu_wake_src`（孙代 `fast_cancel`）、`isu_wake_mul`、`isu_wake_iter`、`isu_wb_gate`、`isu_fp_gate` 与 `div_busy_eff` 释放全部预留。

### 2.3 Step 2B-opt：零 IPC 损失时序收敛与零位图 `isu`

Step 2B 初版在 SMIC 12nm 真实 DC 下面积直降 **−35.18%**，但关键路径拉长至 `0.87 ns`（WNS `−0.45 ns`），主因是 `u_wb_pipe` 11 路 9b 比较（`240 ps`）串联 `prf_bank_arb` 4 份重复去重 + 6→64 二进制译码（`180 ps`）。Step 2B-opt 实施四项零周期变化优化：
1. **纯 FF `iss2prf_src{1,2}_wbbyp`（移出 240 ps WB CAM）**：在 `isu` 侧预跟踪将于下拍驻留 `prf_wb_pipe` 的整数写回源并寄存 1 bit 至 `iss_rr_reg`；`prf.sv` 仅用纯 FF `int_rd_wbbyp` 门控 `rf_req_valid`，并在仿真中加 SVA 逐拍校验 `int_rd_wbbyp == |int_wb_hits`（78 门禁 + Linux 1.326 亿指令 0 违例）。
2. **零位图 `isu` 跟踪（省回 26.6k µm²）**：初版在 `isu` 中新增 `wb_next_int[255:0]` 位图导致 136 槽 × 2 源增加 224 组 `256:1` mux（`isu` Tier 1 面积从 `149.15k` 暴涨至 `180.10k µm²`）。改为直接复用槽内既有 `byp*_q`（`fast_prev + mul_prev`）、`spec*_t1_q`（`lsu_l1_prev`）与 `lsu_l2_wake_preg[3:0]` 比较器，仅新增 2 路 8-bit 慢写回比较器（`div` + 压缩单路 `FP_LAST`），将 `isu` 面积打回 **`153.50k µm²`**（相对 `main` 仍降 **−18.52%**）。
3. **全局去重 + `t=0` 2D 行预译码**：`prf_bank_arb` 将 `19×19` 两两 `preg` 相等比较提到 `g_bank` 外共享计算一次，并在 `t=0` 与仲裁并行将 6-bit 行号预译为 2D 独热码 `{hi_oh[7:0], lo_oh[7:0]}`；`prf_regfile` 改为 `8:1 → 8:1` 两级 `ttg_onehot_mux`，彻底消除 6→64 二进制译码并将 Stage-1 `u_lo` 隐藏出关键路径（`prf_regfile` 延迟 `200 → 110 ps`）。
4. **内联 `u_rf_data` 入 `prf_bypass`**：使 DC 在同一子模块内联合优化 `12:1` RF mux 与旁路选择。

---

## 3. 性能与综合结果

### 3.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）

结果目录：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/{res_prf_p2a,res_prf_p2b}/`（对照 `EXP-091` `res_exp091_lsu_split`）：
- **Step 2A（仅砍 `IQ_BR`）**：Geomean IPC `2.3360 → 2.3322`（**`−0.16%`**）
- **Step 2A + 2B（最终方案 `4B×3R`，Step 2B-opt 0 周期差）**：Geomean IPC **`2.3360 → 2.3277`（`−0.36%`**，`pts=386`, `benches=12`, `bad_slot_id=0`, `bad_fe_id=0`, `bad_be_id=0`）
  - **正收益（5/12）**：`483.xalancbmk +1.17%`、`458.sjeng +0.51%`、`445.gobmk +0.35%`、`462.libquantum +0.28%`、`471.omnetpp +0.10%`；
  - **回退项**：仅满带宽核 `456.hmmer −4.15%`（IPC `6.35→6.09`，超高发射密度下 `4B×3R` 读口冲突相对敏感），其余 6 项均在 `−0.10% ~ −0.97%`；
  - 完整 12 项 SimPoint 加权 TMA 表见 [docs/PMU.md](../PMU.md) §7。
- **代表短程序**（vs EXP-091）：
  - `dhrystone`：`84,471 → 84,462`（IPC `3.059`, `−0.01%`）
  - `coremark`：`256,065 → 250,107`（IPC `2.526`, **`−2.33%`**）
  - `memory-stress-small`：`228,455 → 229,952`（IPC `4.560`, `+0.66%`）

### 3.2 SMIC 12nm 9T Tier 2a 真实 Synopsys DC 对照（`prf`）

工艺口径：`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `SMIC12_ULVT=0`, `dc-ultra-fast`, `clk=0.50 ns`, `unc=0.03`, `io=0.05`, 16 核，`DC_LINK_STATUS=1`，0 DRC / 0 Hold：

| `prf` 版本 | 总面积 (µm²) | Comb (µm²) | Seq (µm²) | Leaf Cells | 逻辑级数 | CPL (ns) | WNS (ns) | TNS (ns) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `prf_base`（`main` 24R） | 173,854.88 | 152,216.34 | 21,638.53 | 613,730 | 9 | 0.37 | 0.00 | 0.00 |
| `prf_p2b`（4B×3R 优化前） | 112,686.89 (−35.18%) | 91,246.59 | 21,440.30 | 375,771 | 42 | 0.87 | −0.45 | −3,459.05 |
| **`prf_p2b_opt`（最终版）** | **113,273.98 (−34.85%)** | **91,631.14** | **21,642.84** | **378,072** | **29 (−13)** | **0.69 (−180 ps)** | **−0.32 (+130 ps)** | **−2,120.24 (−38.7%)** |

- `prf_p2b_opt` 关键路径 `0.69 ns`（`WNS −0.32 ns`，`iss2prf_uop → u_bank_arb(170+80+190 ps) → u_regfile.u_hi(110 ps) → u_bypass(140 ps)`）已**快于 `isu`（`0.73–0.82 ns` / `WNS −0.40 ns`）**，reg2reg 写路径仅 `0.57 ns`（`WNS −0.13 ns`），不再是整核瓶颈。

### 3.3 SMIC 12nm 9T Tier 1 6 模块 A/B 综合（`clk=0.667 ns`, `mode=none`, Yosys+ABC+PT, `PT_LINK_STATUS=1`）

| 模块 | `main` (`EXP-091`) (µm²) | **`EXP-092` 最终版 (µm²)** | 面积变化 | WNS (ns) | 说明 |
| --- | ---: | ---: | ---: | ---: | --- |
| **`prf`** | 260,833.48 | **131,438.51** | **−49.61% (−129.4k)** | −0.24 → −0.53 | 4B×3R + 2D 预译码 + 纯 FF `wbbyp`（真实 DC 为 `0.69 ns / −0.32 ns`） |
| **`isu`** | 188,393.51 | **153,502.13** | **−18.52% (−34.9k)** | −0.61 → −0.70 | 删 64 项 `IQ_BR`（`35,221→31,243` FF），零位图 `wbbyp` 省回 `26.6k` |
| **`ftq_ibuf`** | 88,395.39 | **80,360.71** | **−9.09% (−8.0k)** | −0.49 → −0.50 | `FTQ_PRF_PC_PORT_NUM 4 → 2` |
| **`dispatch`** | 25,532.19 | **23,904.82** | **−6.37% (−1.6k)** | **−0.70 → −0.67** | 删 `IQ_BR` 分派与单 uop `JAL`/`JALR`，WNS 反优 `+30 ps` |
| **`exu_ctrl`** | 8,715.10 | **8,321.20** | **−4.52% (−0.4k)** | −0.26 | `ISSUE_WIDTH 18→16`、`ROB_WB_WIDTH 20→18` |
| **`rob`** | 55,329.25 | **53,878.45** | **−2.62% (−1.5k)** | −0.58 → −0.60 | `ROB_WB_WIDTH 20→18` |
| **6 模块合计** | **627,198.92** | **451,405.82** | **−28.03% (−175.8k µm²)** | — | 后端总面积净省 **`−175,793 µm²`** |

- **时序说明（WORKFLOW §8.1）**：Tier 1 `prf` WNS `−0.24 → −0.53 ns` 已由权威 Tier 2a 真实 DC 签核至 **`CPL 0.69 ns / WNS −0.32 ns`**（快于 `isu`）；Tier 1 `isu` WNS `−0.61 → −0.70 ns` 源于 `IQ_INT0/1` 启用 32 项 `isu_age_matrix` 与 Yosys+ABC 无时序驱动映射（真实 DC 中 `isu` 顶路径此前即在 64 项 `IQ_MEM`/`IQ_BR`）。

---

## 4. 全套验证门禁

- **`trace-model`**（零环境变量）：`comb_graph.py --check` 0 违例（22 模块 43 相位、0 隐患）、`run_gate.sh` **62/62**、关预取 `PF_ENABLE=0` **62/62**、`run_gate_c.sh` **68/68**、`linux_j.bin` 完整启动至 `rv64 login:`（0 oops/panic）。
- **`rtl`**：`make cfg` 175 常量 0 差、全仓 `lint.sh`（41 目录 + `lint_chip` + `lint_soc`）0 告警、`tests/prf_bank_arb` **200,000 × 2（sim + `-DSYNTHESIS`）PASS 0 差**、`tests/isu_iq_select` **200,000 × 5 PASS**、`tests/wb_gate` **30,000 拍 PASS**、`SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1 SOC_XINIT_UNIQUE=1` `fm_gate.sh` **78/78 PASS**（0 FM/SVA 错，含全程序 `int_rd_wbbyp == |int_wb_hits` 与 `$onehot0(fp_last_int_v)` 断言，**0 周期差**）、`soc_gate.sh`（w64+w128）**10/10 PASS**。
- **集群长测**：`compute-node/06/07` 8 线程静态 `core_tb`（`SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1`）**Linux 26/26 窗（`132,600,053` 条 Sv39 指令）PT/UP 100% 逐拍全等、0 FAIL、0 SVA 错**；`compute-node` **SPEC06 INT 386/386** 全通且 TMA `--strict` 0 违例。
