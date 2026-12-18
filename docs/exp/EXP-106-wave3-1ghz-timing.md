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

## 后续

1. 只跑 `mcf/astar/omnetpp/xalancbmk` 做归因（分别去掉 W3a、W13B、W16a、W10A/C），再做挽回：PTW 空闲时走快速通路；`dcache→ptw` 只延后 70 位数据、`valid/wakeup` 仍当拍转发。
2. 归因后再决定整体合入还是按轨道拆开合入；合入前补 Wave 3 整核 Top DC。
3. Wave 4：`prf_bank_arb`/`isu`（W6）、`front_head_fix`/`ibuf`（W7）、`rob` 退休广播（W8）、`ftq_ptr`（W9a）、`dispatch`（W14）、`ftq_pc` 头缓存（W15）。

## 风险记录

- `icache_fdip` 在整块 DC 里的队列入队路径仍是 `1.12 ns`（被外部端口抢优化），独立综合 `0.57 ns`，需在整核 DC 复核。
- `lsu_new` 的 `char.tcl` 里残留旧的端口延迟约束，触发 `OPT-1720` 假路径剔除；W3a 合入整核后应自然消失，需复核。
- `tb_bingo_eq` 未覆盖 dense/throttle 阶段，仅靠 `fm_gate` 与 Linux 间接覆盖。
