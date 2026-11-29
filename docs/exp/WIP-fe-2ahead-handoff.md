# fe-2ahead 分支交接记录

## 2026-11-29 验证与综合结果

本轮基于 RTL `aea8efa`、trace-model `8a2d10e`。RTL 提交 `87773ae` 修正分支误预测事件来源及 dispatch 冲刷计数拍位；模型提交 `ca04eca` 修正 LSU 前递值。总仓本次提交固定这两份源码。

### Linux 检查点与复位启动

| 验证项 | 结果与覆盖范围 |
|---|---|
| 检查点 s01–s26 | 修复版模型复用 PMU 修复版 RTL 日志。每窗 400 万拍，以 1000 拍为一个区间，对照所有非空 PT、UP 区间的编号、事件数及哈希，含末区间。26/26 相同，RTL 报告的功能模型差异为 0。此次模型重放没有比较 PMU 时间序列。 |
| s11 首差 | 第 2605509 拍，模型把原子 OR 操作数 1 前递给 load，RTL 前递更新后的 0x10001d。错误值导致第 2605513 拍分支翻转，第 2605518 拍首次出现额外 PT。模型改取 AMO 更新后的数据。 |
| s14 首差 | 错路径上未对齐的 store 和 load 访问同一地址，模型从对齐字取值时截断返回地址；第 51730 拍 PT 首次分叉。模型按 load 相对 store 的偏移提取确认前递的数据。 |
| 从复位启动 | 最近一次完整 boot gate 为 FAIL。1.4 亿拍内功能模型核对 125,858,996 条指令通过；PMU 首个 0–500000 拍区间有差异，控制台未到 login。仍需用本次版本验证复位启动及 PMU 序列。 |
| 裸机周期门禁 | jump 上修复前后逐项结果一致。对仓库记录的周期基线，普通组通过 16/62，C 组通过 17/68。基线差异原因待查。 |

集群证据在 `$CLUSTER_DATA_DIR/nightly_fe2ah/linux/`。其中 `boot/summary.txt` 是复位门禁，`pmufix_20261129_121006/` 保存 RTL 日志、二进制摘要和首次分叉采样。该目录的旧 summary 对应修复前模型；本次模型结果在 jump 的 `/tmp/fe2pmu.vdJEDH/windows/checked/`，逐窗核对脚本为同级 `verify3.py`。

### 2 GHz 综合

RTL 快照 `aea8efa`，DC compile_ultra、TSMC 28nm 真实 SRAM，时钟周期 0.50 ns、不确定度 0.03 ns、I/O 延迟 0.05 ns。下表取各模块最大延迟报告的最差 setup 路径。

| 模块 | Slack (ns) | 起点 → 终点 |
|---|---:|---|
| front_top | −0.70 | BPU 恢复 SRAM → spec_q.ex_fh |
| bpu | −0.67 | 恢复 SRAM → spec_q.ex_fh |
| icache | −0.65 | ctl.req_valid → FDIP 队列 VA |
| mem_top | −1.16 | LLC valid SRAM → Bingo 队列计数器 |
| back_top | −0.70 | LSU STQ 第 47 项 wbp → ROB trap_val_q[62] |

截至集群时间 14:34，这五项均以 rc=0 结束；compute-node 正在跑 rob，后续为 exu；compute-node 正在跑 isu，后续为 lsu。Yosys + PrimeTime 快速综合 13/13 正常退出。DC 路径报告在 `$CLUSTER_DATA_DIR/nightly_fe2ah/out/t3_<模块>/timing_max.rpt`，作业状态在同目录的 `logs/q_*.log`。

前端优化尚处于设计阶段。BPU 可先并行计算 RF 恢复候选和 rep_ok，最后选择折叠历史结果；ICache 可提前计算跨行 VA，再将 FDIP 的 Block B 与 S2 查重并行化，保留满队列驱逐、同拍 clear 和双入队顺序。两项都需复查逐拍行为及 front_top 时序。

## 2026-11-28 交接快照

以下提交索引和排期为上一轮记录。

## 1. 仓库、分支与 Commit 索引

| 仓库 | 远端 | 分支 | 本地最新 commit | 基线（已合入） |
|---|---|---|---|---|
| 总仓库 `AI-Huma` | `git@github.com:tututugege/AI-Huma.git` | **`exp/fe-2ahead`** | `db260f4` | `main` `d7100bd`（EXP-073） |
| `trace-model` | `git@github.com:tututugege/AI-Huma-trace.git` | **`exp/fe-2ahead`** | `bfb47f6` | `main` `c988e43`（EXP-073） |
| `rtl` | `git@github.com:tututugege/AI-Huma-rtl.git` | **`rtl/fe-2ahead`** | `5e5d40f` | `main` `b753928`（EXP-073） |
| `function-model` | — | 未动 | `c2dce72` | — |

### 在新机器/新工作区检出

```bash
git clone git@github.com:tututugege/AI-Huma.git -b exp/fe-2ahead
cd AI-Huma
git submodule update --init --recursive   # 按总仓库记录的子模块指针检出
git -C trace-model checkout -B exp/fe-2ahead
git -C rtl checkout -B rtl/fe-2ahead
```

（指针以总仓库 commit 为准；上面的 commit 推送之后才能在别的机器上取到。）

---

## 2. 本分支内容

### 2.1 实现内容
- **Pure Single-Set Unified 3-block ahead BPU**（详见 `rtl/docs/modules/bpu.md`）：
  - 单套预测器结构：`uFTB 256`（`64×4` 紧凑 FF）+ `1× Main FTB`（`u_ftb1`，2-Bank 1RW）+ `1× 2-Way 6-Table 3-block ahead ExBlockTage` + `1× 4-Table 3-block ahead ITT` + `RAS` + `self0` A0 复用 + `uFTB FastFill` + 训练 `T0→T1` 两拍提交 + 快速覆盖（RTL 参数 `BPU_FAST_OVR=1`，S2 `ovr` 2 个气泡）。
  - 删去第二套预测器及 `bpu_ftb_tage.sv`，一并消除了 `main` 中 `bpu_ftb_ex_tage.sv` 的 `u_base` `.INIT(8'h55)`。
- **64 KiB（`256×4×64B`）Lo-32B/Hi-32B 2 级串联 VIPT ICache**（详见 `rtl/docs/modules/icache.md`）：
  - `F0 → F1` 两级流水：F0 用寄存 PC 查 ITLB 与按 `idx[0]` 分奇偶 2-Bank FF Tag/Valid 驱动严格单口 `ttg_sram_1rw #(DEPTH=1024, WIDTH=256)`（`16 × TEM5N28HPCPLVTA1024X32M4SWSO`），F1 锁存控制并切片送入 `inst_fifo`。
  - `icache_fdip` 新增 1 项回填缓冲 `fb_v`，严格解耦 `1RW` 写口；VIPT 8-bit 虚拟索引 `VA[13:6]` + 完整 20-bit 物理 PPN `PA[31:12]` 免疫别名。
  - 彻底消除 `main` `front_top` 上跨 `u_icache` ↔ `u_fetch_buf` 的 `ic_read_complete` 结构组合环（DC `OPT-150` / Yosys 44 处 `$abcloop` / Verilator `UNOPTFLAT`）。

### 2.2 合并前 PPA 与验证（基于 `6c42731`）
- **Lint & 环路**：`front_top` `verilator --lint-only -Wall`（不加 `-Wno-UNOPTFLAT`）**0 warning**；Yosys `$abcloop = 0`。
- **`compute-node` Tier 1**（TSMC 28nm LVT + PrimeTime STA，`clk = 0.65 ns`、`unc = 0.05`、`io = 0.12`、真实 SRAM 宏，`PT_LINK_STATUS = 1`）：
  - `icache`（64K 2 级）：Total `490,495.9`（Macro `213,657.9` / Logic+FF `276,838.0`，`16` 颗 `1024×32` 宏），`WNS_total = -1.24 ns` / `WNS_r2r = -1.12 ns`（`pt_timing_reg2reg = -1.18 ns`、`arrival = 1.76 ns`），`Levels = 77`、`CPL = 1.82 ns`、`Fmax_T1 = 0.529 GHz`（reg2reg `0.546 GHz`）。
  - `front_top`（64K 2 级 + 3-block ahead BPU）：Total `2,682,267.5`（**-38.7%** vs `main` `4,372,183.6`；**-32.2%** vs `fe-2ahead 32K` `3,955,776.8`），**`116` 宏**（vs `main` `436`），`WNS_total = -1.82 ns` / `WNS_r2r = -1.82 ns`、`Levels = 64`、`CPL = 2.30 ns`、`Fmax_T1 = 0.405 GHz`（`+33.2%` vs `main` `0.304 GHz`）。
  - 第一关键路径已完全退出 `u_icache`，移至 BPU：`u_pred_path.u_bpu.u_arrays.u_ftb1.u_wrb.rd_key[8] -> bk_addr[9] -> u_pred_path.u_bpu.u_arrays.u_ftb1.u_mem.g_bk[0].u_sram.g_512x72.g_t[0].u_macro/A[0]`。
- **门禁**：合并前 `fm_gate` **77/77 PASS（0 周期差）**。

---

## 3. 各项状态

| 项 | 内容 | 状态 | commit | 验证 |
|---|---|---|---|---|
| A | 合并 EXP-073 后 `fm_gate` 有 44/77 周期差 | **完成**：不是 RTL 回退，是参考表用了旧的模型配置（模型 `FE_*` 默认值是旧配置，RTL 配置要设一组环境变量）。模型默认值改成 RTL 配置，重写 `baseline.csv` / `baseline_nopf.csv` / `baseline_c.csv` 和 RTL `ref_cycles*.txt`；`rtl/scripts/first_diff.sh` 必须显式给 `TM` 并打印模型版本 | tm `98f0bdf`，rtl `a8ceec2`，总仓库 `7872d68` | `fm_gate.sh` 77/77、0 周期差；模型门禁 62/62、62/62（关预取）、68/68 |
| D | 删掉模型的 20 个 `FE_*` 运行时开关和它们的死分支，更新 `trace-model/docs/ENV_VARS.md`；rtl 文档去掉 `FE_TRAIN_LAT` / `FE_ICACHE_PIPE` 等名字 | **完成** | tm `bfb47f6`，rtl `a727ea5`，总仓库 `8198bf9` | 77 个 RTL 门禁程序和 62 + 68 门禁周期与删除前逐个相同 |
| B | SRAM 不再依赖上电值：`ttg_sram_1rw` / `ttg_sram_1r1w` 去掉 `initial`，复位期间逐地址写 `INIT_VAL`（`ttg_rst_sweep` 展宽 `SRAM_SWEEP_CYCLES`=4100 拍，`soc_top` 输出 `init_done`，`core_tb` 从 `init_done` 起计周期）；`SOC_TB_RAND_INIT=<种子>` 随机上电；`tb/soc/build.sh` 在 macOS 上不用 `--start-group` | **完成** | rtl `73761fa` + `006af72`，总仓库 `c3bf34f` | `fm_gate.sh` 77/77、0 周期差：默认构建；`CORE_VOPT=-DSYNTHESIS SOC_XINIT_UNIQUE=1` + `SOC_TB_RAND_INIT=7 / 11 / 12345`；`SOC_SVA=1` + `SOC_TB_FM_STRICT=1`。`soc_gate.sh` 11/11（Mac）。`ifdef SYNTHESIS` 两套写法的形式等价已做，记在 `rtl/docs/06-equivalence-policy.md` 第 4 节 |
| C 第 1 部分 | 去掉整核的 Verilator `UNOPTFLAT`（`ren_elim_sel`、`isu_iq_store`、`isu_iq_select` 的信号粒度假环），lint 脚本和测试台构建去掉 `-Wno-UNOPTFLAT`；`lint.sh` 现在完整检查 `axi_subsys` | **完成** | rtl `5e5d40f`，总仓库 `db260f4` | `lint_chip.sh` / `lint_soc.sh` 0 告警；`fm_gate.sh` 77/77、0 周期差；`tests/ren_elim_sel/run.sh` 200 万组随机向量、`tests/isu_iq_select/run.sh` 新旧版本 20 万组，各自的故意改错版本都能抓到 |
| C 第 2 部分 | 全量 `lint.sh` 通过：目前有 219 条早已存在的 svlint 问题（S3 148、S6 24、S10 22、S8 9、S7 8、S12 7、S5 1） | **未做** | — | — |
| E | 文档与流程：`docs/WORKFLOW.md` 的时序开发流程（统一 SDC、分级与合入门槛）、`docs/TIMING.md` 时序计分板、综合深度口径 | **未做**，等负责人决定 | — | — |
| 集群 | `eda` 上：SPEC06 386 点（`PMU=1`，核实 IPC 损益）、8 线程 `core_tb` Linux 26 窗、`soc_gate.sh --linux`、统一 SDC（`clk=0.65 ns`、真实 SRAM、`unc=0.05`、`io=0.12`）下 `front_top` / `back_top` / `mem_top` 的 Tier 1 与 Tier 2a/3 对比 | **未做** | — | — |

合入 `main` 前写 `docs/exp/EXP-074-*.md`，把本文结论搬过去，然后删掉本文。

---

## 3.1 全仓文档审查（2026-11-28）

四个仓库的现行文档逐条对照代码核对一遍（历史记录 LOG / MAIN_RECORDS / EXPLORATION / EXP-* / archive 不改）：
- 改过的：总仓 README / GEMINI / WORKFLOW / GUIDE / SERVER / TODO / PMU / skills；trace-model README / PROJECT（微架构一节整体按现行代码重写）/ ENV_VARS（按 `getenv` 重列，三类）/ STYLE / SCHEDULING；
  rtl README、docs/00–09、scripts / sva / tools / fuzz / programs 的 README（新增 tools/README.md），36 份模块文档里 35 份（front_ctrl、front_fifos、front_top、ftq_ibuf、idu、dcache_pf 正文按现行 RTL 重写；bpu、chip_top、soc_axi、soc_periph 补齐模板各节）；`docs/05-module-tracker.md` 重新生成。
- 顺带删掉的代码残留（周期不变：模型 77 个 ref_cycles 程序、62 + 68 门禁全同；`core_tb` 0 UNOPTFLAT，`fm_gate` 77/77、0 周期差；`lint_chip` 0）：
  trace-model `config.h` 的 `CFG_ROB_COMPACT` 和前端 BFAST 宏，`gen_cfg_pkg.py` 的 前端 redirect 快速路径常量（`ttg_cfg_pkg` 少 3 个没人用的常量）；
  rtl 从未例化的 `predecode.sv`、`sequential_next_pc.sv`；trace-model 依赖已删开关的 `check_run.sh`（TB_CHECK）、`stream_cmp.sh`（TB_PCTRACE）、`run_pair_c.sh`（已删的 2-taken 开关）；
  `tools/toplint.sh` 里最后一处关 UNOPTFLAT 的参数；`env.sh` 失效的 `extra/` 映射；`build_soc_vcd.sh` 无效的 `-DTTG_EBREAK_TRAP`；几处过时的 RTL 注释。
- `scripts/doc_lint.py` 扩大了范围（README / GEMINI / skills）并加了已删名字的检查。
- 还没处理、留给后续：
  - 模块文档的深度数字（front-matter `depth:` 与第 6 节）大多是旧口径、旧结构的测量值，这次没有重测，只标了日期；口径要先定（流程优化一步）。
  - `run_tier1_yosys_pt.sh` / `run_tier2_dc_fast.sh` 还传 `-DSRAM_BLACKBOX`，但 RTL 里已经没有这个宏（SRAM 宏走 `SYNTH_TSMC28_SRAM`），`_bb` 档可能实际没有黑盒化，要查。
  - 09 综合报告的数字都早于 SRAM 复位扫描（每个 SRAM 多一个计数器和写选择），没有重新综合。
  - 用了一种取值的 RTL 常量还在：`LSU_MEMSPEC`、`MOVE_ELIM`（RTL 里有两种写法）、`MAX_BR_*` / `BR_TAG_WIDTH` / `BR_MASK_WIDTH`（模型和平台头文件在用）、`CSR_NUM`；`gen_cfg_pkg.py` 的前端 FIFO 正则还认旧名字；`idu_decoder.sv` 头注释、`front_head_fix.sv` 的 `ptab_*` 端口名。
  - `pmu_tb` 的 `NUM_EV = 52` 与 `PMU_NUM_EV = 66` 不一致（08 D-2）。
  - `lint.sh` 全仓 219 条 svlint 历史问题（C 第二部分）。

## 3.2 RTL 冗余清理 A+B（2026-11-29）

删死代码和只剩一种取值的开关（周期不变）：`FP_EN`、`LSU_MEMSPEC`（`MS`）、`MOVE_ELIM`、`PF_EN`、`HAS_LSU_BYP`、`TTG_NO_EBREAK_TRAP`、`BPU_FAST_OVR`、
`ttg_sram_1r1w.WRITE_FIRST`、SoC skid / reg slice 的 `BYPASS`、div `LAT`；ISU 的 FP free2 链；`ah_key_ex_fh[2:1]`（`ftb_rec` SRAM 每项窄 144 位）；
约 25 个死端口；死文件 `lsu_pkg`、`lsu_pipe`（并进 `lsu.sv`）、`lp_wbstep`、`dispatch_wake_match`、`prf_pc_port`、`front_fifo`（并进 `inst_fifo`）；
RTL 的 `ref_cycles_nopf.txt`；模型 `config.h` 里 RTL 与模型都不读的常量；约 80 处不起作用的 lint 豁免。
验证：`lint_chip` / `lint_soc` 0；`core_tb` 0 告警，`fm_gate` 77/77、0 周期差；`soc_gate` 11/11；单元测试 isu_iq_select、ren_elim_sel、wb_gate、fp_decode、div_check 通过；模型 77 个参考程序周期全同、门禁 62/62、68/68。
早就坏了、与本次无关的单元测试（待修）：`tests/fp_gate`（驱动的 `cand_lat` 口在 EXP-073 改成 `cand_cls_1h` 后没跟上）、`tests/pmu`（`pmu_tb` 的 `NUM_EV` 52 ≠ RTL 66，08 D-2）、`tests/common_prims`（Mac 上链接缺 `sc_time_stamp`）。

## 3.3 RTL 冗余清理 C：EXP-051 2-taken 双块残留（2026-11-29）

EXP-070 起模型和 RTL 都不再产生 2-taken 双块（RTL `bpu.sv` 把 `pair_valid` 等接 0，模型没有任何地方给 `pair_valid` 赋值；
同页跨行时第二行由 I-cache B 口读出，`base_a + a_len*2 == base_b` 恒成立，所以 `pair_disc` / `multi` 恒 0）。删除前在 `front_pd_info` 里加了
临时 `$fatal` 探针（`multi`、`seg_first`、第二个 RAS 操作、`nb_base` 非 0 就停），`fm_gate` 77 个程序和 Linux s04 / s12 两个窗口都没触发。
删掉：RTL 约 610 行（`predecode_checker` 的多段检查、`front_pd_info` 第二段、`front_pred_path` 的 disc 链、BPU 的 pair 输出与第二个 RAS 操作、
`front_pkg` 的 pair 字段、FTQ 里存的 `is_pair` / `base_b` / `a_len` / `nslots`，`ftq_meta` SRAM 每项 79 → 74 位、`ftq_pc` 每项 240 → 161 位、
`inst_fifo` 每项 716 → 652 位）；模型 `front_top.cpp`、BPU 输出、FTQ、checker 里对应的代码。`core_tb` 的 PT 指纹原来按 `fe2ftq_s2` 的打包位置取
valid 位，改成按信号名读 `s2_wr_en`。
验证：`lint_chip` / `lint_soc` 0；`fm_gate` 77/77、0 周期差；模型 77 个参考程序周期全同、门禁 62/62、68/68、调度检查不变、Linux 运行输出与改前逐字节相同；
Linux s04 / s12 两个窗口 RTL 与模型的指纹都和 A+B 版本逐行相同。

## 3.5 RTL 冗余清理 D：去重（2026-11-29）

- 新增 `rtl/common/ttg_util_pkg.sv`（`ttg_rob_younger`、`ttg_plru4_touch / victim`），替换 ISU、EXU、PRF、LSU、DCache、PTW、LLC 里的副本；`scripts/rtl_files.sh` 先列 `rtl/common` 的包。
- uop / 指令类型编码只在 `dis_pkg` 定义一次（原来 rob / ren / isu / exu_ctrl / exu_fu / prf / idu 各有一份），发射口能力表只留 `dis_pkg::issue_port_cap`。
- 6 个 FU bank 包装删掉，`exu.sv` 直接例化各单元；整数 / 浮点 free list 合成一个参数化模块（新测试 `tests/ren_free_list`，1M 周期与旧模块逐拍相同）。
- LSU：`lp_ffs` 换成 `ttg_first_set`（文件删除）；5 份 store-to-load 关系函数合成 `rel_tail` / `rel_ovl`；replay / DTLB 结果编码各只留一个定义（`memcpu_pkg`、`tlb_mmu_pkg`）。
- LLC：BOP 与 Bingo 的候选队列合成 `axi_llc_pfq`。BPU：FTB 组号 / tag、清除位置、Ahead 哈希、折叠历史旋转函数各只留一份；SoC：`axi4_apply_strb` 与 downsizer 计算函数进 `soc_axi_pkg`。
- 没合的：uFTB 与主 FTB 的逐槽清除循环（数据结构不同）；`bpu_spec::arch_push_vec` 与 `bpu_hist_vec` 的综合写法（会动已做形式证明的写法，需重新证明）。
验证：`lint_chip` / `lint_soc` 0；`fm_gate` 77/77、0 周期差；`soc_gate` 11/11；单元测试 isu_iq_select、ren_elim_sel、ren_free_list、wb_gate、fp_decode、div_check 通过；
重构的函数 / 模块都做了新旧随机对比（各 1M 级向量，0 差异），对比用的旧副本在 scratchpad，没入库（`tests/ren_free_list` 除外）。

## 3.6 RTL 冗余清理 E：改名（2026-11-29，只改名字）

- 前端：`ptab_*` → FTQ S2 / 预译码视图的名字（`bpu_s2_wr_req`、`bpu_s2_base_pc`、`pd_pc`、`pd_next_pc`）；`fa_*` → `ifu_*` / `s0_*`；
  表示同页跨行的 "pair" → `straddle`（`is_straddle`、`b_miss_*`）；`PREDECODE_DIRECT_JUMP_NO_JAL` → `PREDECODE_BRANCH`（RTL 与模型）；`core_front2back` 输出改成 `front2ftq_*`。
- 后端 / 存储：`rob_core_cpt` → `rob_core`（文件 `git mv`）；PTW 状态 `PW_L1/L2_*` → `PW_FIRST/NEXT_*`；LSU `ldrb_w/strb_w` → `ld_rbusy_w/st_rbusy_w`、
  `*_r` 线 → `*_st`、`dead_r` → `kill_cur`；`peripheral_req_mmio_fun3` → `_func3`；生成器留下的重复词 `rob_commit_commit_*`、`*_req_req_*`、`*_resp_resp_*`、
  `lsu2exe_*wb_req_uop_*` 去掉重复；模型配置拼写 `LSU_PEPLAY_WAIT_CYCLES` → `LSU_REPLAY_WAIT_CYCLES`；组合信号 `bb_oh_q`、`uop_q` 去掉 `_q`。测试台、`.vlt`、字段表同步改。
验证：`lint_chip` / `lint_soc` 0；`fm_gate` 77/77、0 周期差；`soc_gate` 11/11；单元测试通过；模型 77 个参考程序周期全同、门禁 62/62、68/68、调度检查不变。

## 3.7 RTL 清理 F：前端结构 + lint 体系（2026-11-29）

- `inst_fifo` 每项 652 → 371 位（A / B 两段在写入前拼成一个 16 半字窗口，省约 4.5k 触发器）；`icache_resp` 只输出用到的半字；分支种类只由 `predecode_lane` 译一次（删 `front_slot_kind`）；RAS 覆盖表收成一槽；`front_ctrl` 并回一个文件；`rvc_expand` 删 RV32 分支。新测试 `tests/fe_clean_f`（取指链、译码、控制、`bpu_spec` 四个新旧对比，各 1M，0 差异）。
- `front_head_fix` 改了，它综合 / 仿真两种写法的形式证明要重跑（`06-equivalence-policy.md` 第 4 节已注明，需 ~16 GB 内存）。
- svlint S10（体量）改成提示：大约 800 行 / 120 行的 `always_comb` 时提醒，不算失败。
- `lint.sh` 每个目录只编它用到的包，svlint 和 Verilator 两步都跑；各包去掉整包的 UNUSEDPARAM 豁免，死常量由全片 lint 判（0 个）。
  因为现在每个目录都真跑 Verilator，`exu_fu` 的 5 个 FP 核（`fp_div_core`、`fp_fcvt_core`、`fp_fma_core`、`fp_i2f_core`、`fp_misc_core`）的 LATCH / 未用信号告警显出来了（原来就有），全仓 `lint.sh` 因此还不是 0，待处理。
- 文档精简：GUIDE 125 → 53 行、WORKFLOW 233 → 161 行（新增第 8 节：合入门槛与每晚回归）、SERVER 175 → 103 行、4 个 skill 266 → 88 行、README 去掉重复的"当前状态"。
验证：`lint_chip` / `lint_soc` 0；`fm_gate` 77/77、0 周期差；`soc_gate` 11/11；单元测试全过。

## 3.4 Linux 窗口对不上（fe-2ahead 原有问题；2026-11-29 找到并修在模型侧）

本机用 `linux_segments_cmp.sh` 跑 s04、s12 两个窗口（`AI-Huma-data/linux_rv64gc/ckpt`，各 400 万周期）：逐条对功能模型 0 处不一致，
但取指指纹对不上：s04 预测（PT）从时间段 2208（约 220 万周期）、提交更新（UP）从 2214 起不同；s12 PT 从 347、UP 从 1417 起不同。
分叉之后差别小（UP 总数差 0.01%–0.55%，s12 的 PT 多 2.8%）。交接时的 rtl `4608ddf` 和清理前的 `5e5d40f` 结果完全相同，
所以是 fe-2ahead 原有的问题（只有小程序对齐过），不是本次清理引入的。最快的复现是 s12 前 35 万周期：用 `FPR_DUMP` 两边打出那一段的前端事件逐条比。

原因：uFTB（S0，256 项）在 RTL 里只存目标的低 20 位（`bpu_uftb.sv` 的 `tgt20`），命中时高位取自查找地址（`{rd_base[38:21], tgt20}`，Sv39 符号扩展）；
模型存并返回完整目标。uFTB 的组号和 tag 只取地址低位，M 态固件（物理地址 `0x8000xxxx`）和内核（`0xffffffff8000xxxx`）低位相同的块会命中同一项：
s12 在 347727 拍，固件块 `0x80007d80` 命中了内核写进去的项，模型给出内核目标 `ffffffff800079f8`、与 S2 一致、不覆盖；RTL 拼出 `0x800079f8`、与 S2 不一致、
覆盖并多 2 个气泡。小程序没有这种别名，所以 77 个程序一直对得上。
修法（模型对齐 RTL 的硬件结构）：`BpuFtb::s0_lookup_with_ah` 命中后把每个槽的目标改成 `sv39_va_roundtrip((base & ~低 21 位掩码) | (存的目标 & 低 21 位掩码))`。
验证：77 个参考程序周期不变、门禁 62/62、68/68；Linux s04、s12 两个窗口 RTL 与模型的 PT / UP 指纹全部相同（`align_check` 3998 / 3954 个时间段全等）。

第二处（s08，1784364 拍）：错误路径上一段 memset 循环把自己的代码覆盖了（功能模型执行错误路径的 store 会真写进它的 RAM），之后取到的这几条指令
被 trace bridge 判为 `StaleIcache` 不执行，`addi t0, t0, 0x100` 没生效，后面的 `bltu t0, a3` 用旧 `t0` 判成跳转、多了一次重定向；
RTL 的推测 store 不写内存，执行的是取到的指令字，`t0` 正确、判不跳。修法（模型侧，`bridge/TraceBridge.cpp`）：`StaleIcache` 的整数 ALU 指令
（OP-IMM / OP / LUI / AUIPC / OP-IMM-32 / OP-32）把取到的指令字临时写回功能模型 RAM、执行一步、再恢复 RAM，从 pc + len 继续。
两处修好后本机跑过的 6 个窗口（s02、s04、s06、s08、s10、s12）RTL 与模型指纹全等；77 个参考程序周期不变，门禁 62/62、68/68、关预取 62/62。
其余窗口（本机 s00、s01、s03、s05、s07、s09、s11 和服务器上的全部 26 个）待服务器跑。

## 4. 已作废的调试线索（备忘）

合并 EXP-073 后的 44/77 周期分歧曾怀疑是 EXP-073 提交/重定向时序改动让 RTL 的 `u_ftb0` / `u_ftb1` 提前生效（`add.bin` 第 62 条提交处 `beq@0x78` 的预测不同）。A 项已查明原因是参考表配置不对，带上 RTL 配置后 `add.bin` 307 条提交逐拍相同，这些线索不再需要。
