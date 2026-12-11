# EXP-093：全核审计修复（100% 纯 1RW 大 SRAM + L3 去 11 级空移位链 + 去 `bpu_upd_free` + 默认真实可综合 FPU + 3A 0-cycle RTL 优化与全仓清理）

- **日期**：2026-12-11
- **状态**：**已合入 `main`**
- **分支 / 提交**：基于 `EXP-092` + `13a34f4`（拆表 LSU v3+v4）三仓严格对齐（`trace-model` `0fda86f`、`rtl` `8c69ead` + 总仓库，零实验开关）
- **工艺口径**：SMIC 12nm 9T（`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `SMIC12_ULVT=0`, Synopsys DC `W-2024.09-SP2`, `dc-ultra-fast`, `DC_LINK_STATUS=1`）

---

## 1. 背景与动机

在对全核微架构、SRAM 映射、综合可信度与代码卫生进行系统性审计后，定位并一次性清除了 6 大类遗留问题（零实验开关、三仓逐拍对齐）：

1. **P0 硬件缺陷（`ttg_sram_1r1w` 深度 > 64 静默降级为 1RW 写优先）**：`ttg_sram_1r1w.sv` 在 `DEPTH > 64` 下以单口 `sm12_hsrf_256x140` 充当 1R1W 并按写优先压制同时读，与仿真双口语义分裂。全片 `DEPTH > 64` 实例仅两处：BPU `u_rf_rec`（`256×337b`）与 `u_rec`（`512×839b`）。
2. **L3 11 级无门控空移位链（白耗 `22,880` FFs）**：`l3_slice.sv` 在 Data SRAM 读出后将 520b 数据沿 `dp_q[4..14]` 无门控空移 11 拍凑 15 拍延迟，4 slice 合计白耗 `22,880` FFs（`~23.7k µm²` Logic+FF 面积）且人为拉高 L3 命中延迟。
3. **冗余 BPU→ROB 信用反压（EXP-028 遗留）与死线 `front_stall`**：`bpu_ftb_brq` 已长期写死 `commit_upd_free = 15`，但 `rob_core.sv` 仍保留 9 个 `ttg_popcount(8)` 与 `prev_ctl_q`/`prev_blk_q` 反压链，`core_top.sv` 保留 `.front_stall(1'b0)` 与 `PINMISSING` 豁免。
4. **默认可综合 FPU 与 `-DSYNTHESIS` 门禁缺口**：`fp_pipe_unit`/`fp_div_unit` 默认用 DPI SoftFloat 而非自研可综合 FPU，`fp_core.sv` 存在综合零输出占位，且 `lint_soc.sh` 未门禁 `-DSYNTHESIS`。
5. **3A 纯 RTL 0-cycle 时序与面积热点**：TLB 6 路查表串行 `ttg_first_set#(64)` 与 ITLB 冗余 `ppn_p1/m1`；`dcache_swb` 3 组 `512b` 桶形移位与 `ttg_first_set#(8)`；`bpu_ftb_tab` 冗余 tag 比较；`bpu_ftb_ex_tage` 13 路串行 `wrb_lookup` 与 6 级串行空表扫描；`lp_mdp` 过宽读口（`8R+8R`）。
6. **代码卫生与敏感信息清理**：`ttg_cfg_pkg.sv` 残留 41 个仅模型用常量与 `lint_off UNUSEDPARAM`；`trace-model` 残留退役 `AXI_LLC`/`AXI_Interconnect`（~1,200 行）与旧文件名 `BpuSc.h`/`PreIduQueue.{h,cpp}`；综合脚本残留 `SRAM_BLACKBOX` 默认值；文档/脚本残留硬编码内网 IP 与本机绝对路径。

---

## 2. 架构与 RTL 改动清单（零实验开关）

### 2.1 全核 100% 纯 1RW 大 SRAM 化（根除 P0 缺陷）
- **`rtl/common/sram/ttg_sram_1r1w.sv`**：删除失效的 `DEPTH > 64` 1RW 写优先分支，改为真深度拼接 `sm12_2prf_64x64_wm`（全芯片 `DEPTH > 64` 1R1W 实例数清零）。
- **`rtl/common/sram/ttg_sram_1rw.sv`**：统一 `DEPTH == 256 && WIDTH > 72 && MASK_W == 1` 至 `g_256x140_tile`。
- **`bpu.sv`（`u_rf_rec`, `256×337b`）与 `trace-model` `BPU_pipe.h`**：改为 0-cycle 读优先纯 1RW（`3 × sm12_hsrf_256x140`），以 `next_rf_valid`（即 `core_back2front` 前一拍 `out_rf_valid`）驱动读优先，`we = d_valid && !next_rf_valid`；`trace-model` `BpuPipe::commit()` 同步建模 `if (t.rec_v && !next_rf_valid)`（防止必死错路块在重定向同拍覆写 256 块前仍在飞的活记录，Linux 26 窗 `s18`/`s19` 由此 100% 逐拍对齐）。
- **`bpu_ftb_brq.sv`（`u_rec`, `512×839b`）与 `trace-model` `BPU_pipe.h`**：拆分为偶/奇 2-Bank 写优先纯 1RW（`12 × sm12_hsrf_256x140`），读冲突自动延后 1 拍重试（S2 `blk_seq_q` 逐拍 `+1`，写冲突次拍必空闲）；删除实验开关 `BPU_1RW_REC` 永久固化。

### 2.2 L3 删除 11 级空移位链（4 拍真实返回，−22,880 FFs）
- **`l3_slice.sv` / `l3_pkg.sv`**：删除 `dp_q[4..14]`（11 拍 × 520b × 4 slice = **−22,880 FFs**），改为单级时钟门控 `dp3_q`（4 拍数据返回）。
- **`trace-model/AxiSubsystem.cpp`**：同步改为 `cfg.data_lat = 4; cfg.resp_extra_lat = 0;`。

### 2.3 删除 `bpu_upd_free` / `prev_ctl_q` / `front_stall` 与默认可综合 FPU
- 全栈移除 `commit_upd_free` / `bpu_upd_free` / `front_upd_free` / `commit_tq_free` / `prev_ctl_q` / `prev_blk_q` / `front_stall` 与 `rob_core.sv` 内 9 个 `ttg_popcount(8)`；`core_top.sv` 清除 `lint_off PINMISSING` 显式接沉诊断输出。
- `fp_pipe_unit.sv` / `fp_div_unit.sv` 默认启用 **`SYNTH_FPU = 1'b1`**（保留 `-DFAST_DPI_FPU` 加速覆盖）；`fp_core.sv` 将综合占位替换为 `$error` 守卫；`fp_synth_check.sh` 改为动态 `FMDIR=$(bash scripts/fm_lib.sh)`（2,349,995 测试全通）。
- 修复全部 11 处 `-DSYNTHESIS` `UNUSEDSIGNAL` 告警，并将 `lint_soc.sh` 升级为**同时门禁常规与 `-DSYNTHESIS` `chip_top`**。

### 2.4 3A 纯 RTL 0-cycle 时序与面积优化
- **`tlb_mmu`**：`tlb_mmu_store` 增加 `tags_overlap()` 回填去重（+ SVA 唯一性断言），6 个查表口全部删除 `ttg_first_set#(64)` 改为独热直选；参数化 `STORE_ADJ` / `HAS_ADJ`（`!FETCH`）将 ITLB 剥离未用的 `ppn_p1/ppn_m1`（−2,560 FFs，70b → 30b mux）。
- **`dcache_swb.sv`**：Load 旁路用 S1 `ld_word` 预选 64b 字 + 扁平 `ttg_onehot_mux`；删 3 个 Store CAM `ttg_first_set#(8)`（+ SVA）；扁平化 `tgt_oh[0..2]`；消除 `p_data`/`p_strb` 上 3 × 512b 桶形移位。
- **`bpu_ftb_tab.sv` / `bpu_ftb_ex_tage.sv`**：删除 `u_wrb` 命中后冗余 `wrb_ent.tag == upd_tg`；将 13 路串行 8 项 `wrb_lookup` 改为共享并行独热 OR-mux（+ 唯一性 SVA）并在 `wrb_d` 复用匹配掩码；用 `ttg_pick_k #(.N(6), .K(2))` 替代 6 级串行空表扫描。
- **`lp_mdp.sv`**：缩减读口 `8R+8R → 6R+4R`（`IQ_MEM_ENQ_WIDTH=6`, `IQ_STD_ENQ_WIDTH=4`, + SVA）。

### 2.5 代码/参数/脚本/文档与隐私清理
- `gen_cfg_pkg.py` 仅导出 RTL 实际使用的 **134 个常量**，移除 `ttg_cfg_pkg.sv` 的 `lint_off UNUSEDPARAM`。
- `trace-model` 移除退役 `AXI_LLC` / `AXI_Interconnect` 编译与实例化（~1,200 行）；重命名 `BpuSc.h → BpuExTage.h`、`PreIduQueue.{h,cpp}` / `class PreIduQueue → FtqIbuf.{h,cpp}` / `class FtqIbuf`。
- 4 个 PPA 脚本默认由 `SRAM_BLACKBOX`/`bb` 切为 `real`；`mem_top.sv` 将 `phase_q` 移入 `ifndef SYNTHESIS`；清理跟踪文件中的硬编码内网 IP 与本机绝对路径，同步更新 `README.md`、`scripts/ppa_est.py`、`trace-model/docs/PROJECT.md` 及 10 份 RTL 模块文档。

---

## 3. 性能与综合结果

### 3.1 SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）

结果目录：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_exp093_audit/`（对照 `EXP-092` `res_prf_p2b`）：
- **Geomean IPC**：**`2.3277 → 2.3560（+1.22%）`**（`pts=386`, `same instruction count: all`, `bad_slot_id=0 / bad_fe_id=0 / bad_be_id=0`）
- **核心收益（L3 15→4 拍大幅主导）**：`429.mcf +5.11%`、`471.omnetpp +3.16%`、`483.xalancbmk +3.09%`、`403.gcc +1.96%`、`473.astar +1.07%`、`401.bzip2 +0.97%`、`456.hmmer +0.07%`、`464.h264ref +0.01%`；
- **微幅回撤（`u_rec` 2-bank 1RW 写优先）**：`458.sjeng −0.37%`、`462.libquantum −0.22%`、`400.perlbench −0.04%`、`445.gobmk −0.04%`；
- 完整 12 项 SimPoint 加权 TMA 表见 [docs/PMU.md](../PMU.md) §7。
- **标准三大程序**（vs EXP-092）：
  - `dhrystone`：`84,462 → 83,025`（IPC `3.112`, **`−1.70%`**）
  - `coremark`：`250,107 → 246,946`（IPC `2.559`, **`−1.26%`**）
  - `memory-stress-small`：`229,952 → 229,269`（IPC `4.574`, **`−0.30%`**）

### 3.2 SMIC 12nm 9T Tier 2a 真实 Synopsys DC 实测

工艺口径：`ssg_v0p72_-40c_ccs`, `RVT+LVT`, `SMIC12_ULVT=0`, `dc-ultra-fast`, `unc=0.03`, `io=0.05`, 16 核，`DC_LINK_STATUS=1`（报告目录 `$CLUSTER_DATA_DIR/exp093_dc/`）：

| 模块 (`mode`, `clk`) | 改前基线 (WNS / 面积) | **EXP-093 实测 (CPL / WNS / 级数 / TNS / 面积)** | FFs | 关键变化说明 |
| --- | ---: | ---: | ---: | --- |
| **`l3_slice`** (`real` 33 宏 + MCP, `0.50 ns`) | `−0.37 ns` / `3,408.9k µm²`（EXP-083） | **`1.32 ns` (MCP) / `−0.37 ns` / 5 级 / `−5,621` / `3,403.0k µm²`** | **28,133** | **零时序退化**（~1.52 GHz）；Logic+FF `60.1k → 54.1k µm²`（**−9.9%**），4 slice 合计省 **`−23.7k µm²` / `−22,880 FFs`** |
| **`rob`** (`real`, `0.667 ns`) | `−0.13 ns` / `56.5k µm²`（EXP-084） | **`0.70 ns` / `−0.09 ns` (+40 ps) / 33 级 / `−450` / `54.6k µm²` (−3.4%)** | **21,900** | 删 `bpu_upd_free`/`prev_ctl_q`/9×`ttg_popcount(8)`，**+40 ps 提速且面积降 1.92k µm²** |
| **`tlb_mmu`** (`none`, `0.667 ns`) | — | **`0.73 ns` / `−0.12 ns` / 36 级 / `−651` / `28.2k µm²`** | **7,621** | 6 路查表口全部退离顶路径（~1.37 GHz），ITLB 另剥离 2,560 FFs |
| **`dcache`** (`real` 40 宏, `0.667 ns`) | `−0.41 ns` / `1.03 ns` / `278.6k µm²`（EXP-086） | **`0.98 ns` (−50 ps) / `−0.38 ns` (+30 ps) / 47 级 / `−16,526` (−5.3%) / `278.7k µm²`** | **53,287** | 3A `dcache_swb` 0-cycle 优化（S1 `ld_word` + 扁平独热 mux + 去 3×512b 移位与 `first_set`）助 `dcache` **正式破 `1.00 ns`** |
| **`lsu`** (`none`, `0.667 ns`, 合并 v3+v4 前基线) | `−0.51 ns` / `217.4k µm²`（EXP-091 v2） | **`1.13 ns` / `−0.52 ns` / 39 级 / `−11,094` / `212.0k µm²` (−5.3k / −2.5%)** | **43,559** | 3A `lp_mdp` 读口 `8R+8R→6R+4R` 净省 **5.33k µm²**（合并 `13a34f4` v3+v4 后 WNS 已同步收至 `−0.38 ns`） |

> 注：`bpu`（`real`, 含真 1RW `u_rf_rec`/`u_rec` 宏）同口径 SMIC 12nm DC 在 `compute-node` 已压至 **`WNS −0.33 ns`（+40 ps vs EXP-087 `−0.37 ns`）/ TNS `−18,460` / 面积 `724.1k µm²`（−13.2k）** 尾段收官中。

---

## 4. 全栈验证结论

| 验证项 | 结果 |
| --- | --- |
| `trace-model` `comb_graph.py --check` | **22 模块 43 相位，0 违约 / 0 冒险** |
| `trace-model` 三套门禁（零环境变量） | `run_gate` **62/62**、关预取 **62/62**、`run_gate_c` **68/68** 全通 |
| `trace-model` Linux 启动（`linux_j.bin`, 200M 拍） | **`rv64 login:`（`login=1, oops/panic=0`）** |
| `rtl` 配置生成与静态检查 | `make cfg` **134 常量 0 差**；`lint`（41 目录）+ `lint_chip` + `lint_soc`（常规=0、`-DSYNTHESIS`=0）**全 0 告警** |
| `rtl` 自研 FPU 等价单测（`fp_synth_check.sh`） | **2,349,995 / 2,349,995 全 0 差** |
| `rtl` `fm_gate.sh`（`SOC_FM=1 SOC_SVA=1` + 默认 `SYNTH_FPU=1`） | **78/78 PASS、0 FAIL、0 SKIP、0 FM/SVA 错、与 `ref_cycles.txt` 0 周期差** |
| `rtl` `soc_gate.sh`（`chip_top` w64, `--assert`） | **8/8 PASS、0 FAIL** |
| 集群 Linux 26 窗（`compute-node/05/10`, 8 线程 `core_tb`, `SOC_FM=1 SOC_SVA=1`） | **26/26 PASS、0 FAIL，累计 132,600,041（132.60M）Sv39 指令 0 FM/SVA 错，PT/UP 指纹 100% 逐拍全等** |
| SPEC06 INT 386/386（2 GHz, `PMU=1`） | **386/386 全通，`+1.22%`（`2.3277 → 2.3560`），`--strict` 0 恒等式违例** |
