# EXP-105：Opt-4B 后提交 `4×64B` Micro-WCB + 1-Store-Port DCache（`SWB=4`, `DC_ST_NOBANK=1`, `−2` SRAM 宏）

- **日期**：2026-12-18
- **分支**：`trace-model` `exp/lsu-micro-wcb`（`6d9af9c` → `main` `42dc21d`，与 `EXP-104` 同批基线刷新 `eeee561`）；`rtl` `rtl/lsu-micro-wcb`（`28036f6` → `main` `e5474e8`，组合 `ref_cycles` `ec650f6`）；`function-model` **0 改动**（`6d020c7`）
- **状态**：**已合入本地 `main`（Owner 批复 `"合入吧"`，G3 Round 2 独立只读评审签发 `APPROVE`、`timing_audit=PASS`、`blockers=0`，零遗留 `getenv` 实验开关；未推送）**
- **目的**：解决 [EXP-078](EXP-078-xiangshan-sbuffer.md) 与 `PMU.md` §7 揭示的 STQ 提交后占槽排空瓶颈（`403.gcc STQ 20.1%`、`464.h264ref STQ 6.5%`），同时砍掉旧 3-store-port DCache 带来的 2 颗冗余 `256×80` Tag SRAM 宏与 8 项 `dcache_swb` 面积/时序墙。通过紧凑的 **后提交 `4×64B` VIPT 安全 Micro-WCB** + **1-Store-Port 64B 行写 DCache**，同步实现 **SPEC06 正收益、净省 `−26.0k µm²`、减 2 颗 1RW SRAM 宏、且 `lsu` 与 `dcache` 时序双双反超基线**。

## 1. 微架构与硬件实现（零遗留实验开关）

1. **后提交 `4×64B` VIPT 安全 Micro-WCB（`rtl/backend/lsu/lp_wcb.sv` 替代 `lp_wbuf.sv`）**：
   - 规格：`LSU_WCB_ENTRIES = 4`、`LSU_WCB_ENQ_W = 4`、`THRESH = 0`（激进排空）、`DRAIN = 1`（单 DCache store 口）、`MAX_ALLOC = 1`、`NO_DUP_LINE = 1`。
   - **VIPT 2b `vcolor` 安全**：每项携带 `2b vcolor = vaddr[13:12]`；同 PA 行不同 `vcolor` 严格不合并、入队停顿直至异色项排空并收到 `REPLAY_HIT`。
   - **原子 STQ 退休 + 6-FF 年龄矩阵 + 零 512b 桶形移位**：每拍最多 4 条连续队首已提交 store 合并/分配入 `lp_wcb` 并同拍经 `wcb_enq_pop` 原子退休出 STQ；彻底删除 `lp_stq`/`lp_stq_ent` 中全部 `iss/rtype/rwait/wbi_q/mf_q/ml_q` 与 64× `dcs_req_id`/`fill_line` 比较器；入队查纯拍首寄存 `pcur`（彻底解耦 `dcache_s2_st` 重放环）；排空采用 6-FF `4×4` 反对称年龄矩阵选最老 `WCB_READY` 项并采用代数 8B 旋转替代 512b 桶形移位。
2. **4-Entry L2a/L2b Micro-WCB 前递与 `RC_SBUF` 重叠重放（`lp_l2.sv`）**：
   - Load 查优先级 `STQ > Micro-WCB > DCache`：L2a 并行匹配 4 项 WCB 并支持 L2b 64-bit 双字全覆盖前递，部分重叠或跨行命中触发 `RC_SBUF` 安全重放。
   - **G3 R1 时序阻塞 0-cycle 闭环（`28036f6`）**：`lp_rp.sv` 经 `ttg_onehot_mux` 影子寄存 `srp_vaddr_q`，`lp_core.sv` 采用已寄存的重放不变量 `rp_pipe = rp_v_q`、`srp_ok = srp_v_q`（双 SVA 守护），彻底消除 `lp_core` 64:1 mux 前置链，将 `lsu` WNS 压回 **`−0.7903 ns`（`+4.1 ps` 反超基线）**。
3. **DCache Store 口裁剪 `3 → 1` + `SWB 8 → 4` + `DC_ST_NOBANK=1`**：
   - `DCACHE_STORE_PORTS = 1`、`DCACHE_SWB_ENTRIES = 4`，Store 口拓宽至 64B 整行（`DST_DATA_W = 512`, `DST_STRB_W = 64`，删除 `DST_L2_W`）。
   - `dcache_arr.sv` 删除 2 颗 `sm12_hsrf_256x80_wm` Tag SRAM 宏（`dcache` 宏数 **`40 → 38`**，全片纯 1RW 宏 **`402 → 400`**，`core_tile 262 → 260`）；`dcache_s1.sv` 启用 `DC_ST_NOBANK=1`（Store 不读 Data SRAM、免 8-bank 字仲裁）；`dcache_swb`/`dcache_mshr`/`dcache_wb` 全面简化为单口 512b/64b 按字节合并。

## 2. 性能、SMIC 12nm DC 与全量验证实测

### 2.1 SPEC06 INT 386/386 & SPEC17 INT-Rate 124/124
- **独立分支（`6d9af9c` vs `EXP-103 398cea2`）**：
  - **SPEC06 INT 386/386 (`PMU=1`)**：Geomean IPC **`2.4705 → 2.4838`（`+0.54%`）**（`403.gcc +3.61%`、`464.h264ref +2.28%`、`456.hmmer +0.64%`、`400.perlbench +0.42%`；最差基准 `462.libquantum −0.39%`、`401.bzip2 −0.34%`，单点最差 `−13.8%` 源于纯 store 突发对 1-store-port DCache 排空带宽敏感）。
  - **SPEC17 INT-Rate 124/124**：Geomean **`+0.18%`**（IPC `2.419 → 2.423`, Ratio@1GHz `1.744 → 1.747`；`500.perlbench_r +1.08%`, `502.gcc_r +0.89%`, 最差 `505.mcf_r −0.42%`）。
- **与 `EXP-104`（Smart-uFTB）组合合入 `main` 终测（`42dc21d` vs `EXP-103 d21963c`）**：归档结果 `res_main_exp104_105_uftb_wcb`（`386/386 fail=0`, `--strict` 0 违例）
  - **Geomean IPC：`2.4705 → 2.4837`（`+0.54%`，9/12 正/平！）**，官方 SPECint2006 `/GHz` 分数 **`15.877 → 15.962 /GHz`（2 GHz 总分 `31.92`）**；`STQ 3.1% → 2.5% (−0.6 pp)`（`403.gcc STQ 20.1%→17.3%` / IPC `+3.56%`，`464.h264ref STQ 6.5%→3.5%` / IPC `+2.29%`，`456.hmmer STQ 1.5%→0.0%` / IPC `+0.65%`）；详见 [PMU.md](../PMU.md) §7。

### 2.2 SMIC 12nm 9T Formal Tier 2c A/B DC（8C 标准 `compile_ultra` + DRC, `0.667 ns`, `RVT+LVT`, `ULVT=0`, `TEST1=0/RME=0`, `real` SRAM, `CHAR_TCL_MISSES=0`）

| 模块 | 版本 | 宏数 | Comb (µm²) | Noncomb (µm²) | Macro (µm²) | Total Area (µm²) | Worst WNS (ns) | Reg2Reg (ns) | TNS (ns) | DRC (N/T/C) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| **`dcache`** | BASE (`bdc263a`) | `40` | `96,693.1` | `51,426.8` | `135,970.2` | `284,090.0` | `−0.8199` | `−0.79` | `−30,634.8` | `2 / 2 / 2` |
| **`dcache`** | **NEW (`28036f6`)** | **`38 (−2)`** | **`78,716.3`** | **`49,881.9`** | **`128,221.6`** | **`256,819.8`** | **`−0.7384 (+81.5 ps)`** | **`−0.71 (+80 ps)`** | **`−25,816.9 (+4,818)`** | `3 / 3 / 1` |
| **`lsu`** | BASE (`bdc263a`) | `0` | `158,632.4` | `39,050.7` | `0.0` | `197,683.1` | `−0.7944` | `−0.78` | `−23,908.5` | `0 / 0 / 0` |
| **`lsu`** | **NEW (`28036f6`)** | `0` | `159,322.4` | `39,599.0` | `0.0` | **`198,921.4`** | **`−0.7903 (+4.1 ps)`** | **`−0.78 (0 ps)`** | `−24,335.5` | **`0 / 0 / 0`** |
| **合计 (`lsu+dcache`)** | **NEW vs BASE** | **`−2`** | **`−17,286.8`** | **`−996.6`** | **`−7,748.5`** | **`−26,031.9 (−5.40%)`** | **`lsu +4.1 ps / dcache +81.5 ps`** | **`lsu 0 / dcache +80 ps`** | **`+4,390.9`** | `lsu 0/0/0` |

### 2.3 验证与 G3 评审记录风险（`risks_to_record`）
- **独立等价与故障注入**：新增 `tests/lp_wcb_eq/`（200,000 拍×2 `sim+synth` 0 差 + 3/3 故障注入捕获）、新增 `tests/lp_l2_eq/`（独立字节区间黄金模型 100,064×2 拍 `sim+synth` 0 差 + 3/3 故障注入捕获）、同步升级 `tests/l1d_vipt_eq/`（6/6×2 + 3/3 故障注入捕获），全部与组合 `main` 全量门禁（`lint`/`fm_gate 78/78` 0 差/`soc_gate 11/11`/3 机 Linux `26/26` 窗 PT/UP 全等）全绿。
- **已记录评审风险（来自 `tmp/micro_wcb_g3/codex_g3/G3_r2_verdict.json`）**：
  1. `lsu` TNS 轻微由 `−23,908.48 ns`（45,599 路径）增至 `−24,335.48 ns`（45,934 路径），Hold WNS/违例由 `−0.01 ns`（2）移至 `−0.02 ns`（23）；但最差 Setup WNS 变好（`+4.1 ps`）且 DRC 为 `0/0/0`。
  2. `dcache` DRC 由 `2/2/2`（Nets/MaxTrans/MaxCap）变为 `3/3/1`（与 R1 相同），在顶层物理综合时跟踪收敛。
  3. 评审 NIT 已在合入 `main` 时同步修正 `rtl/docs/modules/lsu.md:7` 表述：`lsu_new/paths_top.json` 含 `0/100` `lp_wcb` 内部路径（6 条 `dcache2lsu_store_resps_replay[0] → lp_ldq_ent/st_q_reg` 唤醒路径 #3 `−0.7873 ns` / #5 `−0.7862 ns` 均快于 BASE WNS `−0.7944 ns` 与 NEW WNS `−0.7903 ns`）。
  4. 纯 store 密集局部负载对 1-store-port DCache 排空带宽敏感（独立分支单点最差 `−13.8%`、组合 `main` `memory-stress-small +5.84%`、`401.bzip2 sp39 −5.38%`），但全量 SPEC06 INT 386 净增 **`+0.54%`**、SPEC17 INT-Rate 124 净增 **`+0.18%`**。
