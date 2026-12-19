# EXP-106：Wave 3 冲 1.0 GHz 时序攻坚（icache / l2_cache / dcache+ptw / lsu+dtlb+exu 四路合批）

**状态：未合入 `main`**。代码保留在分支 `exp/wave3-1ghz`（`trace-model` `f9254c9`）与 `rtl/wave3-1ghz`（`rtl` `a769b8a`），已推送到远端供后续接手。起因是 1.0 GHz 全核时序审计（`core_tile` 395,441 个违例端点聚成 16 堵结构墙 `W1–W16`；SRAM 宏与约束都不是瓶颈；`ULVT=1` 单独只能到约 870 MHz，必须先改 RTL）。

## 四路改动与局部验墙（SMIC 12nm，`0.667 ns`，`RVT+LVT`，`CHAR_TCL_MISSES=0`）

| 轨道 | 墙 | 做法 | 局部实测 |
|---|---|---|---|
| W3-A `icache` | W1 / W11 / W12 | `dc_req` 输出寄存 + 孤儿探测保护；`mem_resp_ready` 纯 FF；FDIP 增加一级 tag 预过滤 | `icache_ctl` `0.51 ns`，`icache_fdip` `0.57 ns`（原 `1.401 ns`）；整块 WNS `-0.80→-0.69 ns`；三条墙路径均清零；独立评审 `APPROVE` |
| W3-B `l2_cache` | W4 / W16b | `ev_trig_q` 一拍寄存、`l2_bop` 两级、`l2_bingo` 流水；`l2_bid` 与 Step 6.1/6.2 解耦 | `l2_bop` `1.403→0.60 ns`，`l2_bingo` `1.376→0.63 ns`；`l2_bid→rd_*_q` 0 路径；SPEC06 `-0.02%`；独立评审 `APPROVE` |
| W3-C `dcache`+`mem_route`+`ptw` | W5 / W13 / W16c / W3b | SWB 预寄存 `st_swb_full/pick_oh`；MSHR 去掉 `acc_e` 与 `rel_nf` 依赖；`dcache→ptw` 响应寄存一拍；`fill_r_q`；STLB 流水 | `dcache_swb` `0.54 ns`，`ptw_walk` `1.243→0.65 ns`，`mem_route` `0.55 ns`；`dcache` TNS `-11.0%`；Codex 未发现 RTL/时序问题，仅要求补基线与汇总材料 |
| W3-D `lsu`+`dtlb`+`exu_fu` | W2 / W3a / W9b / W10 / W16a/d | DTLB miss 后下一拍再发 PTW 请求；`lp_l1/lp_l1b` 并行化；DTLB 项预存 `is_mmio`；`vio_req_q` 寄存；`lp_wb` 分级 mux；整数除法改单 Radix-4；乘法末级 KS 加法 | `tlb_mmu_core` `0.59 ns`，`lp_l1+lp_l1b` `0.54 ns`，`div_core` `1.402→0.64 ns`，`mul_core` `1.316→0.54 ns`；`lsu` TNS `+708.9 ns` |

## 四合一集成结果

- 集成时 Linux 26 窗抓出一个真 Bug：W13B 下 PTW 过期响应返回的下一拍，`mem_route` 又放行了新的 walk，16 次 ICache 探测后 4 位 id 回绕，旧 PTE 被误接受。修复为 `OWN_WALK` 放行条件加 `!ptw_event_valid_q` 并补 SVA，TM 与 RTL 同步。
- 修复后：`fm_gate 78/78`（0 周期差）、`soc_gate 10/10`、Linux `26/26` PT/UP 全等、9 组等价与故障注入全过、`lint`/`doc_lint` 0。
- **SPEC06 INT 386：几何平均 IPC `2.4837→2.4601`（`-0.95%`），`15.962→15.810 分/GHz`**。`429.mcf -4.02%`（最差单点 `-8.9%`），`473.astar -1.61%`，`471.omnetpp -1.53%`，`483.xalancbmk -1.09%`，其余 `-0.64%~+0.04%`。审计预估代价为 `0.10–0.15%`，实测约 7 倍，原因未经实测归因；怀疑主要是 W3a（DTLB miss 多等一拍）与 W13B（`dcache→ptw` 响应多寄存一拍），审计假设这两处是冷路径，但指针追逐类程序 TLB miss 很频繁。
- 未做：整核 `core_tile` Top DC、Codex 对四合一集成的终审、IPC 回退的归因与挽回。

## 整核 `core_tile` 顶层 DC 实测（2026-12-19，`rtl/wave3-1ghz` `a769b8a`）

口径与上一版基线（`87ac156`）一致：16 核 `compile_ultra`，`0.667 ns`，`RVT+LVT`，`ULVT=0`，`TEST1=0/RME=0`，真实 SRAM，`EXT_MMIO_EN=1`，260 颗宏、64 个 L2 数据 MCP，总耗时 `14.8` 小时。

| 指标 | 上一版 `87ac156` | Wave 3 `a769b8a` | 变化 |
|---|---:|---:|---:|
| WNS | `-0.8073 ns` | **`-0.48 ns`** | 好 `~330 ps` |
| 关键路径长度（CPL） | `1.41 ns`（约 693 MHz） | **`1.10 ns`**（约 900 MHz） | `-310 ps` |
| 违例路径数 | — | `473,682` | — |
| TNS | — | `-160,614 ns` | — |
| 单元面积 | `3.804 mm²` | `3.870 mm²` | `+66k µm²`（AFTB 增加的宏等） |
| SRAM 宏 | 250 | 260 | 符合预期 |
| Max Trans / Max Cap 违规 | 1 / 1 | 2 / 1 | 略增 |

**离 1.0 GHz 的差距**：在本约束口径下 1.0 GHz 等价于 WNS 好于 `-0.33 ns`（CPL `≤ 0.97 ns`），现在还差约 `150 ps`。

**Top-100 路径分布**（`compile_ultra` 把所有路径压平到 `-0.4824 ~ -0.4795 ns`，Top-100 的最差与最好只差 `3 ps`，因此它不能反映各墙的真实排序，只能看哪些结构被留在最后）：

| 条数 | 起点 → 终点 | 最差 slack | 级数 | 代表路径 |
|---:|---|---:|---:|---|
| 25 | `exu → exu` | `-0.4817` | 34 | `g_i2f/lz_q` → `u_slot/slot_q[..][src2_rdata]`（整数转浮点的前导零计数送进操作数槽） |
| 13 | `exu → lsu` | `-0.4797` | 47 | `u_slot/slot_q[op]` → `lp_ldq_ent` 的 `wbp` |
| 11 | `bpu → ftq_ibuf` | `-0.4822` | 42 | `r1_q[base]` → `ftq_ptr/empty_blk_q`（审计 W9a，未处理） |
| 11 | `iss_rr → exu` | `-0.4815` | 36 | `uop_q[src1_preg]` → `u_slot/src2_rdata` |
| 11 | `lsu → isu`（经 `l2`） | `-0.4814` | 38 | `l2/pl2b_q[cand]` → `isu` 的 `wait1_q` |
| 9 | `bpu → bpu` | `-0.4824` | 25 | `u_loop/ovl_v_q` → `r_s3_q[lp_upd]`（最差一条） |
| 7 | `dcache/u_pf` 内部 | `-0.4800` | 31 | `u_hist/srchq_head_q` → `h1_ok_q`（`Timely-Berti` 的 `berti_hist`，新暴露） |
| 3 | `dispatch → isu` | `-0.4803` | 32 | `disbuf/bank_hi_q` → `isu wait1_q`（审计 W14） |
| 1 | `l2_bop` 内部 | `-0.4814` | 37 | `score_q` → `best_q`（Wave 3 只验证了独立综合 `0.60 ns`，整核里被抢优化） |

- **Wave 3 已打掉的墙**：`icache`（W1/W11/W12）、`l2_bank → bop/bingo`（W4）、`dcache` SWB / MSHR（W5/W13）、`dcache → ptw`、`ptw_walk`（W3b）、`mem_route` 不再出现在 Top-100。
- **仍在或新暴露的**：`exu` 内部与 `iss_rr → exu`（审计 W6b 的 PRF 读口与 `i2f` 前导零计数，其中 `i2f` 是审计没单独列出的新结构）、`exu → lsu` 的 `wbp`、`bpu → ftq_ibuf`（W9a）、`bpu` 内部 `u_loop` 到 S3（`LoopPredHw`）、`dcache_pf` 的 `u_hist`、`lsu → isu` 经 `l2` 的唤醒链、`dispatch → isu`（W14）。这批就是 Wave 4 的范围。
- 子模块约束文件 `*_char.tcl` 23/23 提取成功（第一遍因环境变量未设全部失败，已修复重跑）。`l2_cache_char.tcl` 含 3980 行 `set_map_only`，使用前必须去掉。

归档在集群侧 `dc_baselines/wave3_core_tile/`（`qor.rpt`、`paths_top.json`、`core_tile.ddc`、`char/`），`MANIFEST.md` 已补记。该结果对应未合入 `main` 的分支；若为挽回 IPC 修改 W3a / W13B，这两处的时序数据需要重测。

## 后续

1. 只跑 `mcf/astar/omnetpp/xalancbmk` 做归因（分别去掉 W3a、W13B、W16a、W10A/C），再做挽回：PTW 空闲时走快速通路；`dcache→ptw` 只延后 70 位数据、`valid/wakeup` 仍当拍转发。
2. 归因后再决定整体合入还是按轨道拆开合入；合入前补 Wave 3 整核 Top DC。
3. Wave 4：`prf_bank_arb`/`isu`（W6）、`front_head_fix`/`ibuf`（W7）、`rob` 退休广播（W8）、`ftq_ptr`（W9a）、`dispatch`（W14）、`ftq_pc` 头缓存（W15）。

## 风险记录

- `icache_fdip` 在整块 DC 里的队列入队路径仍是 `1.12 ns`（被外部端口抢优化），独立综合 `0.57 ns`，需在整核 DC 复核。
- `lsu_new` 的 `char.tcl` 里残留旧的端口延迟约束，触发 `OPT-1720` 假路径剔除；W3a 合入整核后应自然消失，需复核。
- `tb_bingo_eq` 未覆盖 dense/throttle 阶段，仅靠 `fm_gate` 与 Linux 间接覆盖。
