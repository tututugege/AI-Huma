# EXP-103：Timely-Berti 统一预取器（零除法器 Timely-Stride + Berti `LATEFIX` + L2 `ext_pf_q[16]`）

- **日期**：2026-12-18
- **分支**：`trace-model` `exp/pf-timely-berti`（`b2724b8` → `main` `398cea2`，基线刷新 `d21963c`）；`rtl` `rtl/pf-timely-berti`（`0bcc8ad` → `main` `bdc263a`，含组合 `ref_cycles.txt`）；`function-model` **0 改动**（`6d020c7`）
- **状态**：**已合入 `main` 并推送（Owner 显式批复 `"Timely-Bert放行，合入main推送一波吧"`，豁免 Codex G3 R2 中 `l2_cache` 未改动路径 `3.9 ps` DC 噪声与 `l2_cache_char.tcl` `2,460` 行门级 `set_map_only` 告警，并授权全 4 仓 `git push`）**
- **目的**：攻克 `EXP-102` 后 `PMU.md` §7 中占比第一的后端访存延迟瓶颈（`BE 31.7%`、`Mem 13.6%`、`L1m 8.6%`、`L1dMPKI 27.5`，`462.libquantum` 与 `429.mcf` 存在大量规律大跨度流与高延迟链式缺失）。在零重复延迟状态表、零硬件除法器、不扩 L1D MSHR/HWAYS 且不劣化 `dcache`/`l2_cache` 关键路径的前提下，统一融合近端 L1 及时步长预取与远端 L2 预取旁路。

## 1. 微架构与硬件实现（零遗留实验开关、零除法器、零重复延迟表）

1. **共享 `berti_hist` 延迟基础设施 + `LATEFIX`**：
   - `dcache.sv` 在真实 L1 预取 MSHR 分配（`!no_fill`）时导出 `s2_pf_alloc_v`/`s2_pf_alloc_line`，进入 `dcache_pf.sv` 后经 1 拍纯 FF `pfi_r_q` 寄存（对 `dcache` S2 关键路径 **0 ps 影响**）。
   - 需求回填（`!fill_is_pf`）同步匹配并清除 `pfi`（`LATEFIX`），修正迟到预取被需求截胡时的延迟漏测；经纯 FF `lat_fb_q` 同时喂给 Berti 与 Timely-Stride，消除重复延迟表。
2. **零除法器 3 级流水 `dcache_pf_tstride.sv`**：
   - 纯 FF `UniTab[32]`（约 `780 B`：5b 精确 LRU、8b 有符号步长、3b 置信度、12b Q4 周期 EWMA、11b 延迟 EWMA、L1 Near / L2 Far `NOOVL` 高水位指针）。
   - 无冒险 3 级流水：**S1** 查表与 EWMA 更新 → **S2** 前导 1 指数 + 3b 尾数 8 项倒数查找表 `{16,14,13,12,11,10,9,9}` + 并行常量移位相加 + 独热零加法器移位向上取整 `tSteps` → **S3** 流式突发发射，配套 `2+2` 流式 L1 Near / L2 Far 队列（无大 `candq` CAM）。
3. **互补仲裁（无 `ts_locked` 压制）**：
   - Timely-Stride 在 L1/L2/xq 通道优先于 Berti，但不压制 Berti 多 delta 触发（相对 `ts_locked=1` 在 SPEC06 INT 提升 `+0.11%`、SPEC17 FP-Rate 提升 `+0.10%`，并移除 `u_tstride → u_gen` 跨模块 CAM 线）。
4. **统一 `ext_pf` 直达 L2 旁路与 L2 并发上限**：
   - Timely-Stride L2 Far 与 Berti `st==2`（`llc`）候选统一经纯 FF `ext_pf_r_q` 直送 `l2_cache` 的 16 项 `l2_pfq #(.N(16)) u_ext_pfq`（仲裁优先级 `ext_pf_q > BOP > Bingo`），完全绕过 L1D Tag 探测与 L1D 16 项 MSHR。
   - 保持 L1 `MSHR=16`、`HWAYS=16` 及 L2 `MSHR=6/bank`、`PTW_RES=1` 不变，仅将 L2 预取在途上限由 `2 → 4`（`L2_PF_MAX_INF=4`, `L2_PF_RES=1`）；不新增 SRAM 宏（全片保持 `402` 颗纯 1RW 宏）。
   - 零实验开关固化（仅保留标准 `PF_ENABLE=0` 关预取开关，关预取 `62/62` 与 `EXP-102` 逐拍 0 差）。

## 2. 性能、验证与 SMIC 12nm DC 实测

### 2.1 组合 `main` SPEC06 INT 386/386（2 GHz, `PMU=1`, `--strict` 0 违例）
- 数据归档：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_main_exp103_timely_berti/`（`EXP-102 AFTB-4K + EXP-103 Timely-Berti` 组合 `main @ 398cea2`，对比 `EXP-102` 基线 `res_bpus3g2_aftb_g2_final` `2.4392`）：
  - **Geomean IPC：`2.4392 → 2.4705`（`+1.28%`，8/12 基准正收益；较 `EXP-101` `2.3972` 累计 `+3.06%`！）**
  - **386/386 PASS（0 失败，三项 TMA 槽位恒等式 0 违例）**：**`L1dMPKI 27.5 → 25.2 (−2.3)`**、**`Mem 13.6% → 12.3% (−1.3 pp)`**、**`L1m 8.6% → 7.3% (−1.3 pp)`**、`BE 31.7% → 31.3% (−0.4 pp)`、`Ret 35.8% → 36.1% (+0.3 pp)`、`FE 15.6% (+0.0 pp)`、`BadSp 17.0% (+0.0 pp)`；完整 12 基准 TMA 表见 [PMU.md](../PMU.md) §7。
  - **分基准表现**：`462.libquantum +10.15%`（`2.2459 → 2.4739`，36/36 SP+，`Mem 24.2%→9.5%`，`L1dMPKI 36.9→23.6`）、`429.mcf +3.47%`（`0.5894 → 0.6098`，`L1dMPKI 156.0→148.6`）、`483.xalancbmk +1.37%`（`2.7429 → 2.7806`，`L1dMPKI 32.0→28.9`）、`473.astar +0.83%`、`464.h264ref +0.21%`、`400.perlbench +0.17%`、`401.bzip2 +0.12%`、`456.hmmer +0.05%`（IPC **`6.08`**）；微幅波动：`458.sjeng −0.06%`、`445.gobmk −0.11%`、`471.omnetpp −0.11%`、最差 `403.gcc −0.26%`。
  - **独立分支消融（`b2724b8` vs `EXP-101 5f493be`）**：SPEC06 INT 386/386 `2.3972 → 2.4281 (+1.29%)`，其中零除法器相对精确除法器 `+0.01%`（`tb_g2_lock1 +1.18%` vs `tb_g2_exdiv +1.17%`）。
  - **大程序**：`dhrystone` `76,627`（IPC `3.372`, `0.00%`）、`coremark` `214,139`（IPC `2.951`, `0.00%`）、`memory-stress-small` **`229,854 → 228,723`（IPC `4.585`, `−0.49%`）**。

### 2.2 SPEC17 FP-Rate（`jobs95_fp.txt`, 170/170 pts, 13 基准, 0 失败）
- 独立分支 `exp/pf-timely-berti @ b2724b8` 对比 `main @ 5f493be`：**Geomean `+0.48%`**（11/13 严格正收益，0 退化；`549.fotonik3d_r +4.15%`，最差 `526.blender_r −0.03%`）。

### 2.3 组合 `main` 全量验证（100% 绑定 `trace-model 398cea2`/`d21963c` 与 `rtl bdc263a`, `dirty=0`）
- `trace-model`：`comb_graph` 0 违例（22 模块 43 相位）、`run_gate 62/62`、`PF_ENABLE=0 62/62`（与 `EXP-102` 0 差）、`run_gate_c 68/68`、`priv-spec 20/20`（D01–D19 + D17_HW + D09 `irqs=64 corrupt=0`）、`linux_check`（`rv64 login:`，0 oops/panic，200M cycles）、**SPEC06 INT 386/386**（`PMU=1`, `--strict` 0 违例）、61/61 重叠测例与 `rtl/scripts/ref_cycles.txt` 0 周期差。
- `rtl`：`check_csr_consistency 13/13`、`make cfg` 169 常量 0 差、`doc_lint=0`、`lint.sh`（42 目录+`lint_chip`+`lint_soc`，常规 & `-DSYNTHESIS`）0 告警、`tests/dcache_pf_eq`（100k×2 × `{sim, synth}` + 故障注入双捕获）PASS、`tests/bpu_aftb_eq`（`sim`/`synth` + 2/2 FI）PASS、`fm_gate`（8T `SOC_FM+SVA+ASSERT+XINIT`）**78/78 PASS（0 周期差）**、`soc_gate`（DDR64 + DDR128）**10/10 PASS**、集群 3 机 **Linux 26/26 窗 PT/UP 100% 逐拍全等**。

### 2.4 SMIC 12nm 9T Formal Tier 2c A/B DC（`core_tile` 签核边界 `dcache_char.tcl` & `l2_cache_char.tcl`，8C 标准 `compile_ultra`，`0.667 ns`, `RVT+LVT`, `ULVT=0`, `TEST1=0/RME=0`, `mode=real`, `DC_LINK_STATUS=1`）

| 边界模块 | 宏数 | 版本 | 端口 / MCP 缺失 | 全局 WNS (`paths_top.json` #1) | 内部 `reg2reg` WNS | TNS (ns) | Cell Area (µm²) | Top-100 新增逻辑检查 |
|---|---:|---|---|---|---|---:|---:|---|
| **`dcache`** | 40 | Base (`87ac156`) | `CHAR_TCL_MISSES=0` | `-0.8696 ns` (`icache_req[1]→u_swb`) | `-0.84 ns` | `-30,647.76` | `267,756.30` | `0/100` `u_pf`/`u_tstride` |
| **`dcache`** | 40 | **New (`0bcc8ad`)** | **`CHAR_TCL_MISSES=0`** | **`-0.8171 ns` (`+52.5 ps` 变好!)** | **`-0.79 ns` (`+50 ps`!)** | **`-30,312.86` (`+334.9 ns`)** | `284,081.70` (`+16.33k`) | **`0/100` `u_pf`/`u_tstride`** |
| **`l2_cache`** | 76 (`64` MCP) | Base (`87ac156`) | `0` 端口/引脚/时钟/MCP 缺失\* | `-0.7812 ns` (`rd_acc_id_q→m_rd_accepted_id`) | `-0.75 ns` | `-37,167.61` | `1,794,399.85` | `0/100` `ext_pf` |
| **`l2_cache`** | 76 (`64` MCP) | **New (`0bcc8ad`)** | **`0` 端口/引脚/时钟/MCP 缺失\*** | **`-0.7851 ns` (`-3.9 ps` 未改动噪声; 优于 `core_tile -0.81 ns` `+24.9 ps`)** | `-0.76 ns` | `-41,321.61` | `1,794,951.07` (`+0.55k` / `+0.03%`) | **`0/100` `ext_pf`/`u_ext_pfq`** |

\* *Codex G3 R2 评审说明与 Owner 显式豁免*：
- `main_w2bpu_core_tile/char/l2_cache_char.tcl`（由门级 `core_tile.ddc` `write_script` 生成）包含 `2,460` 行引用门级综合后单元名（`U81757` 等）的 `set_map_only [get_cells U*]`；`l2_base` 与 `l2_new` 产生完全相同的 `2,460` 条 `UID-95`/`CMD-036` 告警，而全部 `4,260` 根边界端口与 `64` 颗 L2 Data SRAM 2-cycle MCP **100% 零缺失命中**。
- 参考 Tier 2a 独立 DC（4C 标准 `compile_ultra`, `0/0` DRC）：`dcache_pf`（`mode=none`）`-0.35 ns` / `64.43k µm²`（`u_tstride` 退出 Top-10）；`dcache`（40 宏）WNS **`-0.36 → -0.36 ns` (`+0.00 ns`)** / CPL **`0.97 → 0.97 ns`** / `296.33k µm²`；`l2_cache`（76 宏, 64 MCP）WNS **`-0.50 → -0.50 ns` (`+0.00 ns`)** / CPL **`1.12 → 1.11 ns` (`-10 ps`)** / `1,825.18k µm²`（`-0.45k`）。
- 上述 `l2_cache` Tier 2c 未改动路径 `3.9 ps` 综合噪声与 `2,460` 行门级 `set_map_only` 告警已由 **Owner 显式批复 `"Timely-Bert放行，合入main推送一波吧"` 豁免放行**。
