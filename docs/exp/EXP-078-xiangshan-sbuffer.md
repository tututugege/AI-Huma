# EXP-078：独立 64B Store Buffer（SBuffer）架构评估

- **日期**：2026-12-01
- **分支 / 工作区**：`trace-model` `exp/sbuffer`（独立 worktree `$HOME/AI-Huma/trace-model-sbuffer`，基于 `main` `435c249`，总仓 `b544fe7`）
- **状态**：**探索完成（未合入 `main`，待决策）**

---

## 1. 背景与动机

在 `EXP-076`（三级全真 6T 1RW Cache 层次 + L1D 8-bank 字交错 1RW + 8 项 SWB）合入 `main` 后，现行设计中的 Store Queue（`STQ_SIZE = 48`）同时承担**提交前在飞推测存储管理**与**提交后写回 DCache 的排空缓冲**双重职责：一条已提交的 store 必须等到写入 8-bank 1RW L1D 并收到 `ReplayType::HIT` 后才能从 `stq_head` 退休释放表项。

当程序出现突发 store、同 Cache Line 密集写入（栈帧保存、结构体拷贝、编译器状态表更新）或 L1D bank conflict / MSHR 压力时，已提交 store 长期滞留 STQ 头部，直接阻塞更年轻指令的分配与退休：
- 在 [EXP-077](EXP-077-lsu-store-sets-pa-check.md) 中，Store Sets（512 项 + 32b PA）在全量 SPEC06 INT 上拿到 `+3.22%`，但 **`403.gcc` 仅 `−0.02%`**；
- 基线 `res_fin_wait_386` 的 TMA 分解显示，全量 12 基准 `SLOT_BE_STQ_FULL` 均值仅 `1.1%`，但在 **`403.gcc` 上高达 `8.8%`**（典型切片如 `403.gcc/sp3` 高达 `14.53M` STQ-full slots，Avg STQ Occupancy 达 `24.3/48`）。

本实验按 [TODO.md](../TODO.md) 登记的"独立 64B Store Buffer（SBuffer）"条目，在 `trace-model` 中构建硬件忠实的 **64B 行合并式独立 Store Buffer**，系统评估其对 `403.gcc` 等 STQ 敏感程序与全量 386/386 SPEC06 INT 的净收益，并定量测量入队带宽、排空写口、合并阈值、部分重叠处理与 STQ 缩容权衡。

---

## 2. 硬件同构建模（`trace-model` `exp/sbuffer`）

默认零开关（`SBUF_EN=0`）保证与 `main`（`435c249` / `2b7a52a`）逐拍完全一致；开启 `SBUF_EN=1` 后，LSU 与 1RW L1D 行为如下：

1. **STQ 与 SBuffer 解耦退休（`RealLsuPipe.h` / `LsuPipeRequests.cpp`）**：
   - 新增 `PSBufE sbuf[SBUF_MAX]`（容量 `SBUF_SIZE`，默认 16 项；每项维护状态 `SB_INVALID / SB_VALID / SB_INFLIGHT`、`line`（64B Cache Line 号）、64-bit `byte_mask`、单调序龄 `seq`、`age`、重放状态 `rtype/rwait` 与 `force_drain`）。
   - `stq_retire()` 将已提交且地址/数据就绪的非 MMIO store 以每周期最高 `ret_cap = max(RETIRE_PORTS, SBUF_ENQ_W)`（默认 `4`）弹出 STQ 放入 SBuffer：若 SBuffer 存在同 64B Cache Line 且未在飞（`st == SB_VALID && pcur.sbuf[k].st != SB_INFLIGHT`）的最新槽位，则按字节掩码原地 **Coalesce 合并** 并清零 `age`；否则分配新槽位（满时反压阻塞 STQ 退休）；MMIO store 严禁入 SBuffer，遇 MMIO 即停在 STQ 头部顺序执行。
2. **多条件触发与 8-bank 字交错 1RW L1D 批量写入（`IO.h` / `DcacheConfig.h` / `RealDcache.cpp`）**：
   - `sbuf_drain()` 在满足以下任一条件时按 `seq` 由老到新、且同线无更老在飞项的顺序发射写请求（每周期至多占用 `SBUF_DRAIN` 个 store 写口，默认 2）：
     1. 占用数 `used_cnt >= SBUF_THRESH`（默认 `7`）；
     2. ROB 头部存在完整执行的顺序屏障等待已提交 store 排空（`RobBroadcastIO::fence_wait`，覆盖 `FENCE`/`FENCE_I`/`SFENCE_VMA`）；
     3. 触发强制排空（`force_drain != 0`）；
     4. `SBUF_FULL_DRAIN=1`（默认）且整行 64B 全脏（`byte_mask == ~0ULL`）；
     5. 空闲超时无新合并 `age >= SBUF_TIMEOUT`（默认 `32` 拍）。
   - `StoreReq::sbuf_wmask`（8-bit 字掩码，`IO.h` / `DcacheConfig.h`）随请求进入 `RealDcache`（经 `StoreSlot` / `BankRetryStore` / `PendingWrite` / SWB），**单次 SBuffer drain 可同时写入该 64B 行内所有脏 8B word bank（`words/drain` 最高 8）**；收到 `ReplayType::MSHR_FULL` 或 bank `CONFLICT` 时退回 `SB_VALID` 并按与 STQ 相同的 `mshr_fill` / `rwait` 机制唤醒重发。
3. **屏障与 Load Forwarding（`Rob.cpp` / `LsuPipeOutputs.cpp` / `LsuPipeWriteback.cpp`）**：
   - `lsu2rob()` 将 `committed_store_pending = (pcur.stq_ccount != 0) || sbuf_any_valid(...)` 送往 ROB，`Rob.cpp` 生成 `bc.fence_wait` 确保屏障等待 SBuffer 完全写回后再放行后续访存。
   - L2a（`l2_decide()`）先查在飞 STQ CAM，无命中（`!c.v`）时并行检索 SBuffer：
     - `SBH_COVER`（SBuffer 字节掩码完全覆盖 load）：直接前递完成（`SBUF_FWD_LAT=0` 同周期直通 L3 写回，与 L1D hit 同延迟）；
     - `SBH_PARTIAL`（部分字节重叠，约占前递的 `0.045%`）：`SBUF_PARTIAL_MERGE=1`（默认）模拟字节级合并写入，读 DCache 后合并 SBuffer 脏字节；`SBUF_PARTIAL_MERGE=0` 则置位命中行粘性 `force_drain=1`，并用专用 `RC_SBUF = 5` 停泊 load 直至 `dcache2lsu_stq()` 收到 SBuffer `HIT`（`pw.sb_drain_hit`）或 SBuffer 排空。
4. **`SBUF_PARTIAL_MERGE=0` 活锁根因定位与 `RC_SBUF` 修复**：
   - 首轮实验中 `SBUF_PARTIAL_MERGE=0`（`nomrg`）曾复用 `park(e, RC_DC, 0, 1)`，在 `464.h264ref`（`sp6` / `sp15` / `sp33`）触发 5 万拍 ROB 停顿：因 1RW 字 bank 上 **Load 请求严格优先于 Store 请求**，被停泊 load 每隔 1–2 拍重进 L1 读取同一 word bank，将同一字 bank 上的 SBuffer drain 无限饿死。改为专用 `RC_SBUF` 停泊等待 `pw.sb_drain_hit` 后，`load` 在 SBuffer 排空前不再探测 DCache，3 个失败点全部一次通过，同时与 `SBUF_PARTIAL_MERGE=1` 在 `464.h264ref/sp33` 上精确对齐 `1,788,880` 周期。

全部运行期参数均位于 `include/env.h`：`SBUF_EN`、`SBUF_SIZE`（默认 `16`）、`SBUF_THRESH`（`7`）、`SBUF_ENQ_W`（`4`）、`SBUF_DRAIN`（`2`）、`SBUF_FULL_DRAIN`（`1`）、`SBUF_TIMEOUT`（`32`）、`SBUF_PARTIAL_MERGE`（`1`）、`SBUF_FWD_LAT`（`0=L2a 直发`, `1=L2b 1 拍寄存前递`, `2=L_WBP`）、`SBUF_STQ_CAP`（`0`=保持 STQ `48`）、`SBUF_MAX_ALLOC`（`0`=不限单拍新分配，RTL 加固用 `1`）、`SBUF_NO_DUP_LINE`（`0`=允许同线在飞再分配，RTL 加固用 `1`）、`SBUF_FENCE_REG`（`0`=组合读 `fence_wait`，RTL 加固用 `1` 切拍）、`SBUF_STATS`（`0`）。

---

## 3. 基础正确性与固定负载验证

- **`comb_graph.py --check`**：PASS（`22 modules, 43 phases, 0 contract mismatches`，`top: phases: 44, read-before-later-write hazards: 0`）。
- **`SBUF_EN=0`（零开关默认态，与 `main` 逐拍等价）**：`run_gate.sh` **62/62 PASS**、`PF_ENABLE=0` **62/62 PASS**、`run_gate_c.sh` **68/68 PASS**（0 周期差）；`403.gcc/sp3` 实测 `10,000,002` 指令 / **`5,499,828`** 周期，与干净 `main`（`435c249` / `res_fin_wait_386`）逐计数器全等。
- **`SBUF_EN=1` 与 `SBUF_PARTIAL_MERGE=0`**：
  - `RC_SBUF` 定稿后重跑 `run_gate.sh` 覆盖集（**62/62**，4× 基线周期上限零超时/零异常）与 `run_gate_c.sh`（**68/68**，0 `NA`）；此前并在初版全套 133/133 裸机/C 用例及 `linux_check.sh` 200M 周期 `rv64gc` Linux 完整启动（`rc=3 login=1 oops/panic=0`，约 70M 拍现 `rv64 login:`）全部通过。
- **固定大程序（本机 `build/simulator`）**：

| 程序 | `SBUF_EN=0` (`main`) | `SBUF_EN=1` (`16/t7/e4/d2`) | `SBUF_DRAIN=1` (`d1`) | `nomrg` (`SBUF_PARTIAL_MERGE=0`) | `[SBUF]` 关键特征 (`d2`) |
| --- | ---: | ---: | ---: | ---: | --- |
| `dhrystone.bin`（64 次） | 93,757 | **93,422**（−0.36%） | 93,947（+0.20%） | 92,145（−1.72%） | coalesce `79.7%`、`3.18` words/drain、`fwd_full=5,712` |
| `coremark.bin`（2 次迭代） | 255,064 | 258,163（+1.22%） | 256,557（+0.59%） | 258,163（+1.22%） | coalesce `73.8%`、`2.23` words/drain、`fwd_full=10,008` |
| `memory-stress-small.bin` | 218,716 | **204,317**（**−6.58%**） | 206,142（−5.75%） | — | coalesce `66.8%`、`1.81` words/drain、`conflict=9,146` |
| `memory-stress-small.bin`（`build_c` RVC） | 208,053 | **185,480**（**−10.85%**） | 187,104（−10.07%） | 185,480（−10.85%） | — |
| `memory-stress.bin` | 1,402,516 | **1,387,641**（−1.06%） | 1,399,456（−0.22%） | — | — |
| `dcache-conflict-writeback.bin` | 5,864 | **3,889**（**−33.68%**） | 6,269（+6.91%） | — | 双排空写口显著缓解同 bank 写回瓶颈 |

---

## 4. 阶段 1：STQ 敏感 60 点参数 DSE（60/60，0 失败）

选取 `403.gcc` 全 **34/34** 切片与其余高 `STQ_FULL` 切片（`429.mcf` 8、`464.h264ref` 9、`471.omnetpp` 7、`400.perlbench` 1、`401.bzip2` 1）共 60 点在集群上对比 8 组 SBuffer 配置（基线 `res_fin_wait_386`：`403.gcc` 加权 IPC = **`2.4915`**，`nomrg` 含 `sim64_sbuf_v2` 重跑 3 点全部 **60/60 fail=0**）：

| 配置 | 参数（`SIZE / THRESH / ENQ_W / DRAIN` + 特项） | 403.gcc IPC (34/34) | 403.gcc 变化 | mcf 8pt 变化 | 60 点 Geomean | `STQ_FULL` 剩余比 | Coalesce% | Words/Drain | FwdFull / FwdPart |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `sbuf_16_t7_e4_d2` | `16 / 7 / 4 / 2`（默认推荐） | **2.7589** | **+10.73%** | +0.73% | **+4.72%** | 60.77% | 79.76% | 4.27 | 6,376,090 / 9,882 |
| `sbuf_16_t7_e4_d1` | `16 / 7 / 4 / 1`（单排空口） | 2.7533 | **+10.50%** | +0.53% | **+4.62%** | 62.81% | **80.22%** | **4.35** | 6,543,621 / 10,417 |
| `sbuf_16_t7_e2_d1` | `16 / 7 / 2 / 1`（窄入队 + 单排空） | 2.6513 | +6.41% | +0.54% | +2.80% | 82.26% | 80.21% | 4.32 | 6,451,741 / 10,317 |
| `sbuf_16_t7_e8_d2` | `16 / 7 / 8 / 2`（宽入队 8/拍） | 2.7570 | +10.65% | +0.93% | +4.67% | 60.84% | 79.77% | 4.27 | 6,348,892 / 9,968 |
| `sbuf_16_t0_e4_d2` | `16 / 0 / 4 / 2`（即时排空） | 2.7590 | +10.74% | +0.66% | +4.69% | 60.55% | **61.58%** | **2.50** | 1,226,651 / 8,817 |
| `sbuf_32_t15_e4_d2` | `32 / 15 / 4 / 2`（容量翻倍） | 2.7594 | +10.75% | +0.45% | +4.69% | 60.91% | 80.61% | 4.42 | 7,054,241 / 9,344 |
| `sbuf_16_t7_e4_d2_nomrg` | `16 / 7 / 4 / 2` + `PARTIAL_MERGE=0` | 2.7587 | +10.72% | +0.73% | +4.71% | 60.75% | 79.76% | 4.27 | 6,371,978 / 12,178 |
| `sbuf_16_t7_e4_d2_stq32` | `16 / 7 / 4 / 2` + **`STQ=32`** | 2.7061 | +8.61% | **−1.12%** | +2.68% | **177.36%** | 79.68% | 4.25 | 6,834,562 / 7,406 |

关键热点切片明细（周期与 `SLOT_BE_STQ_FULL` 对比）：

| 热点切片 | 基线周期 (`main`) | `16_t7_e4_d2` 周期 | `d2` 提速 | `d1` 提速 | `t0` 提速 | `stq32` 提速 | `nomrg` 提速 | `STQ_FULL` 变化 (`base → d2`) | `d2` Coal% / W/Drn |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `403.gcc/sp3` | 5,499,828 | 3,334,378 | **+64.94%** | +63.72% | +64.81% | +51.75% | +64.94% | `14,525,542 → 1,920,369` (−86.8%) | `87.4%` / `7.93` |
| `403.gcc/sp2` | 5,394,761 | 3,393,385 | **+58.98%** | +56.90% | +58.64% | +46.79% | +58.92% | `13,245,114 → 1,959,090` (−85.2%) | `87.3%` / `7.86` |
| `403.gcc/sp22` | 5,234,101 | 3,553,073 | **+47.31%** | +49.46% | +50.04% | +39.72% | +47.31% | `12,976,616 → 1,960,638` (−84.9%) | `87.0%` / `7.76` |
| `403.gcc/sp24` | 5,069,911 | 3,542,322 | **+43.12%** | +43.35% | +42.47% | +35.07% | +43.12% | `10,010,382 → 814,281` (−91.9%) | `86.6%` / `7.59` |
| `403.gcc/sp49` | 4,838,136 | 3,995,505 | **+21.09%** | +19.09% | +20.76% | +18.71% | +21.09% | `7,847,210 → 1,923,638` (−75.5%) | `85.5%` / `7.24` |
| `403.gcc/sp46` | 3,997,490 | 3,301,362 | **+21.09%** | +21.09% | +21.13% | +16.15% | +21.05% | `6,260,189 → 625,177` (−90.0%) | `85.9%` / `7.11` |
| `429.mcf/sp51` | 28,341,753 | 28,260,734 | +0.29% | −0.11% | +0.60% | −1.52% | +0.29% | `75,097,334 → 66,629,833` | `45.2%` / `1.79` |
| `429.mcf/sp55` | 11,358,269 | 11,310,684 | +0.42% | +0.45% | +0.07% | −2.06% | +0.42% | `13,690,600 → 13,257,224` | `76.7%` / `2.47` |
| `464.h264ref/sp33` | 1,797,469 | 1,788,880 | +0.48% | +0.94% | +0.58% | −2.76% | **+0.91%** | `692,384 → 837,899` | `85.6%` / `6.57` |
| `471.omnetpp/sp23` | 8,167,863 | 8,183,821 | −0.19% | −0.96% | −0.77% | −0.82% | −0.19% | `1,800,686 → 1,681,142` | `60.6%` / `2.05` |

---

## 5. 阶段 2：全量 SPEC06 INT 386/386 定标（2 GHz，PMU=1，0 失败）

结果路径：`$CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_{fin_wait,sbuf_16_t7_e4_d2,sbuf_16_t7_e4_d1,sbuf_16_t7_e4_d2_stq32}_386/`；四组均经 `spec_tma_weighted.py --detail --strict` 校验，**`bad_slot_id=0 bad_fe_id=0 bad_be_id=0`**。

### 5.1 12 项基准加权 IPC 与 Geomean 对比

| Benchmark | 点数 | `main` (`fin_wait`) IPC | `16_t7_e4_d2` IPC | `d2` vs `main` | `16_t7_e4_d1` IPC | `d1` vs `main` | `16_t7_e4_d2_stq32` IPC | `stq32` vs `main` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `400.perlbench` | 24 | 3.6043 | 3.6185 | +0.39% | 3.6176 | +0.37% | 3.4886 | **−3.21%** |
| `401.bzip2` | 48 | 2.5716 | 2.5886 | +0.66% | 2.5910 | +0.75% | 2.5870 | +0.60% |
| **`403.gcc`** | 34 | **2.4915** | **2.7589** | **+10.73%** | **2.7533** | **+10.50%** | 2.7061 | +8.61% |
| `429.mcf` | 45 | 0.5863 | 0.5863 | +0.01% | 0.5868 | +0.08% | 0.5852 | −0.19% |
| `445.gobmk` | 29 | 2.4067 | 2.4120 | +0.22% | 2.4131 | +0.27% | 2.3983 | −0.35% |
| `456.hmmer` | 23 | 6.1946 | 6.2331 | +0.62% | 6.2347 | +0.65% | 6.2282 | +0.54% |
| `458.sjeng` | 27 | 2.5588 | 2.5629 | +0.16% | 2.5627 | +0.15% | 2.5443 | −0.57% |
| `462.libquantum` | 36 | 2.1425 | 2.1533 | +0.50% | 2.1436 | +0.05% | 2.1424 | −0.00% |
| `464.h264ref` | 35 | 4.9362 | 4.9633 | +0.55% | 4.9671 | +0.62% | 4.8831 | −1.08% |
| `471.omnetpp` | 25 | 1.1231 | 1.1246 | +0.14% | 1.1269 | +0.34% | 1.1074 | −1.39% |
| `473.astar` | 26 | 1.3353 | 1.3399 | +0.35% | 1.3387 | +0.26% | 1.3387 | +0.26% |
| `483.xalancbmk` | 34 | 2.5200 | 2.5223 | +0.09% | 2.5212 | +0.05% | 2.5119 | −0.32% |
| **Geomean (12)** | **386** | **2.2886** | **2.3152** | **+1.16%**（12/12 全正） | **2.3146** | **+1.14%**（12/12 全正） | **2.2933** | **+0.21%** |

### 5.2 TMA 结构化变化与 `[SBUF]` 386 点遥测

1. **TMA 变化（`main` → `sbuf_16_t7_e4_d2`）**：
   - 全量均值：Ret `33.8% → 34.2% (+0.4 pp)`、BE `22.5% → 22.1% (−0.5 pp)`、Mem `6.4% → 6.0% (−0.4 pp)`、**`STQ_FULL` `1.1% → 0.5% (−0.6 pp)`**、Avg STQ Occupancy **`15.4 → 13.2`**。
   - **`403.gcc` 单项 TMA**：Ret `31.1% → 34.5% (+3.4 pp)`、BE `23.2% → 18.8% (−4.4 pp)`、Mem `10.9% → 6.6% (−4.3 pp)`、**`STQ_FULL` `8.8% → 1.6% (−7.2 pp)`**；释放 STQ 压力后，Avg STQ Occupancy 从 `24.3 → 18.0`，同时后端窗口展开更深（Avg ROB Occupancy **`85.6 → 99.8`**、Avg `IQ_MEM` `8.6 → 10.0`）。
   - **STQ 缩容验证（`stq32`）**：当把推测 STQ 由 48 缩至 32，虽然仍带 16 项 SBuffer，全量 `STQ_FULL` 反升至 **`4.7%`**（`perlbench 0.3%→8.2%`、`sjeng 0.0%→9.1%`、`omnetpp 1.4%→18.2%`），Geomean 收益几乎清零（`+0.21%`）。原因在于 **STQ（48 项）服务提交前在飞推测 store，SBuffer（16 项）服务提交后写入 L1D 的排空与合并**——两者位于 Commit 两侧，不可互相替代。

2. **386 点全量 `[SBUF]` / `[L2]` 累计遥测**：

| 配置 | Stores In | Alloc | Merge (Coalesce%) | Drain Issued / Hit | Words/Drain | Avg Occ | `fwd_full` / `fwd_part` | `stall_full` | `mshr_full` / `conflict` | `[L2]` `rd` / `wr` / `1rw_stalls` | 386 点最差 / 最佳 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `16_t7_e4_d2` | 415.06M | 108.80M | 306.26M (**73.79%**) | 122.88M / 108.80M | **2.91** | 1.44 | 51.57M / 23,371 | 3.01M | 1.98M / 12.10M | 143.32M / 28.06M / 1.39M | **−1.82%** (`libquantum/sp52`) / **+64.94%** (`gcc/sp3`) |
| `16_t7_e4_d1` | 415.06M | 106.76M | 308.30M (**74.28%**) | 118.31M / 106.76M | **2.92** | 1.58 | 53.58M / 21,858 | **8.61M** | 1.25M / 10.30M | 143.35M / 28.06M / 1.43M | **−14.15%** (`libquantum/sp6`) / **+63.72%** (`gcc/sp3`) |
| `16_t7_e4_d2_stq32` | 415.06M | 108.97M | 306.09M (**73.75%**) | 120.63M / 108.97M | 2.88 | 1.43 | 53.44M / 20,330 | 2.26M | 1.72M / 9.94M | 143.11M / 28.06M / 1.35M | −7.47% (`perlbench/sp4`) / +51.75% (`gcc/sp3`) |

---

## 6. RTL 时序友好口径（Timing-Hardened）退化定量评估

针对直接照搬 §2 理想建模可能撞上的 `lsu`（SMIC 12nm Tier 1 `−1.36 ns`）与 `dcache`（TSMC 28nm Tier 1 `−1.49 ns`）四大时序/面积风险，我们在 `sim64_sbuf_v3` 新增四项默认关闭的 RTL 时序加固约束并量化退化：
1. **`SBUF_FWD_LAT=1`（L2b 1 拍寄存前递）**：L2a 仅做 26b 行号与 64b 掩码命中判定并将槽号打入 `PL2B.sbuf_fwd`，下一拍再读数据写回（对齐现行 `lp_l2` STLF 切拍），对照组亦测 `SBUF_FWD_LAT=2`（`L_WBP`）；
2. **`SBUF_PARTIAL_MERGE=0` + `RC_SBUF`**：停泊等待排空完成，免除部分重叠字节合并多路器；
3. **`SBUF_MAX_ALLOC=1`**：每拍至多新分配 1 条新行（同拍其余同线 store 仍允许并入该新槽），将 4 级串行入队压平为 1 级分配；
4. **`SBUF_NO_DUP_LINE=1`**：禁止为正处于 `SB_INFLIGHT` 的 Cache Line 分配第二个在飞副本，保证严格的同线唯一槽位与独热前递；
5. **`SBUF_FENCE_REG=1`** + **`SBUF_DRAIN=1`**：对 `rob_bcast->fence_wait` 打拍切断 `lsu ↔ rob` 跨模块环，并以单写口排空降低 `dcache_s1` / `dcache_swb` 576b 宽总线压力。

### 6.1 加固口径正确性与固定程序验证

- `comb_graph.py --check`：`22 modules, 43 phases, 0 contract mismatches`，`0` 冒险；`sim64_sbuf_v3` 默认 `SBUF_EN=1` 于 `464.h264ref/sp33` 精确复现 `1,788,880` 周期。
- `SBUF_EN=0`：`run_gate 62/62 PASS`、`PF_ENABLE=0` `62/62 PASS`、`run_gate_c 68/68 PASS`（0 周期差）。
- 全套 RTL 时序加固口径（`safe_d1`: `DRAIN=1, FWD_LAT=1, PARTIAL_MERGE=0, MAX_ALLOC=1, NO_DUP_LINE=1, FENCE_REG=1`）：`run_gate` 覆盖集 **`62/62`** + `run_gate_c` **`68/68`** 全部完成（`0 FAIL / 0 NA`），**`linux_check.sh` 200M 周期全启动至 `rv64 login:`（`rc=3, login=1, oops/panic=0`）**。
- 固定大程序实测：`dhrystone.bin` `93,292`（`safe_d2`）/ `94,848`（`safe_d1`）；`coremark.bin` `259,117` / `258,722`；`memory-stress-small.bin` `204,389` / `206,003`；`dcache-conflict-writeback.bin` `5,703` / `5,848`。

### 6.2 阶段 1：60 点逐项约束消融（60/60，0 失败）

| 配置（均 `16 / 7 / 4`，未列项取理想默认值） | 403.gcc IPC (34/34) | 403.gcc 变化 | 60 点 Geomean | `STQ_FULL` 剩余比 | Coalesce% | StallFull | FwdFull |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `ideal_16_t7_e4_d2`（理想基线） | 2.7589 | +10.73% | **+4.72%** | 60.77% | 79.76% | 1,301,220 | 6,376,090 |
| `+ nomrg`（`PARTIAL_MERGE=0` + `RC_SBUF`） | 2.7587 | +10.72% | +4.71% （−0.01 pp） | 60.75% | 79.76% | 1,301,864 | 6,371,978 |
| `+ nodup`（`NO_DUP_LINE=1`） | 2.7580 | +10.69% | +4.70% （−0.02 pp） | 60.66% | 79.77% | 2,132,641 | 6,355,443 |
| `+ alloc1`（`MAX_ALLOC=1`） | 2.7569 | +10.65% | +4.68% （−0.04 pp） | 61.05% | 79.75% | 1,034,022 | 6,330,973 |
| `+ ideal_d1`（单排空口 `DRAIN=1`） | 2.7533 | +10.50% | +4.62% （−0.10 pp） | 62.81% | 80.22% | 4,043,022 | 6,543,621 |
| `+ fwd1`（**`FWD_LAT=1` L2b 寄存前递**） | 2.7527 | +10.48% | **+4.48% （−0.24 pp）** | 60.74% | 79.74% | 1,305,548 | 6,200,973 |
| **`rtl_safe_d2`**（五重加固 + `DRAIN=2`） | **2.7533** | **+10.51%** | **+4.46%** | 61.37% | 79.76% | 1,979,037 | 6,135,756 |
| **`rtl_safe_d1`**（**五重加固 + `DRAIN=1`**） | **2.7501** | **+10.38%** | **+4.45%** | 62.99% | 80.21% | 3,596,908 | 6,286,499 |
| `rtl_safe_d1_wbp`（同上，`FWD_LAT=2` 走 `L_WBP`） | 2.7506 | +10.40% | +4.58% | 62.88% | 80.22% | 3,617,824 | 6,404,005 |

### 6.3 阶段 2：全量 SPEC06 INT 386/386 对比（`rtl_safe_d2` / `rtl_safe_d1` vs 理想 `d2`）

`spec_tma_weighted.py --detail --strict` 校验 **`bad_slot_id=0 bad_fe_id=0 bad_be_id=0`**：

| Benchmark | 点数 | `main` IPC | 理想 `ideal_d2` | **`rtl_safe_d2`** | **`rtl_safe_d1`** | 变化归因 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `400.perlbench` | 24 | 3.6043 | 3.6185 (+0.39%) | 3.6032 (−0.03%) | 3.6010 (−0.09%) | `L2b` +1 拍前递抵消少量 STQ 红利 |
| `401.bzip2` | 48 | 2.5716 | 2.5886 (+0.66%) | 2.5536 (−0.70%) | 2.5568 (−0.58%) | 大量 SBuffer 前递从 0 拍变 1 拍 |
| **`403.gcc`** | 34 | **2.4915** | **2.7589 (+10.73%)** | **2.7533 (+10.51%)** | **2.7501 (+10.38%)** | **绝大部分收益完整保留**（`STQ_FULL` `8.8%→1.5%/1.6%`） |
| `429.mcf` | 45 | 0.5863 | 0.5863 (+0.01%) | 0.5852 (−0.18%) | 0.5857 (−0.10%) | LDQ/L1m 主导 |
| `445.gobmk` | 29 | 2.4067 | 2.4120 (+0.22%) | 2.3973 (−0.39%) | 2.3969 (−0.40%) | 同 `bzip2`（前递延迟敏感） |
| `456.hmmer` | 23 | 6.1946 | 6.2331 (+0.62%) | 6.2378 (+0.70%) | 6.2361 (+0.67%) | `d1`/`L2b` 均稳定正收益 |
| `458.sjeng` | 27 | 2.5588 | 2.5629 (+0.16%) | 2.5496 (−0.36%) | 2.5502 (−0.34%) | 同 `bzip2` |
| `462.libquantum` | 36 | 2.1425 | 2.1533 (+0.50%) | 2.1388 (−0.17%) | 2.1414 (−0.05%) | `max_alloc=1`+`nodup` 令极少数流写点回退（最差点 `sp6 −10.77%/−11.23%`） |
| `464.h264ref` | 35 | 4.9362 | 4.9633 (+0.55%) | 4.9488 (+0.25%) | 4.9533 (+0.35%) | 仍为净正（`STQ_FULL` 1.3%–1.4%） |
| `471.omnetpp` | 25 | 1.1231 | 1.1246 (+0.14%) | 1.1242 (+0.10%) | 1.1233 (+0.02%) | 持平微正 |
| `473.astar` | 26 | 1.3353 | 1.3399 (+0.35%) | 1.3322 (−0.23%) | 1.3323 (−0.23%) | 前递延迟 +1 拍 |
| `483.xalancbmk` | 34 | 2.5200 | 2.5223 (+0.09%) | 2.5182 (−0.07%) | 2.5201 (+0.00%) | 持平 |
| **Geomean (12)** | **386** | **2.2886** | **2.3152 (+1.16%)** | **2.3056 (+0.74%)** | **2.3060 (+0.76%)** | 加固后退化 **−0.40 ~ −0.42 pp**，仍净正 **+0.76%** |

386 点遥测与定位：
- `rtl_safe_d2`：`coalesce=73.78%`、`2.90` words/drain、`fwd_full=50.06M`、`fwd_part=24,618`、`stall_full=6.22M`、单点最差/最佳 **`−10.77%` (`libquantum/sp6`) / `+64.98%` (`gcc/sp3`)**；
- `rtl_safe_d1`：`coalesce=74.24%`、`2.91` words/drain、`fwd_full=51.96M`、`fwd_part=33,665`、`stall_full=9.08M`、单点最差/最佳 **`−11.23%` (`libquantum/sp6`) / `+63.80%` (`gcc/sp3`)**；
- **唯一主导退化源是 `SBUF_FWD_LAT=1`（L2b +1 拍前递）**：其余四项保护（`nomrg`、`nodup`、`max_alloc=1`、`fence_reg=1`）加总对 `403.gcc` 和 60 点集损失不到 `0.1 pp`；但 SBuffer 在 `THRESH=7` 下长期缓存脏行，导致全量 386 点内有 **`~50M` 次 load 不再命中 0 拍 L1D，而是改命中 +1 拍的 SBuffer L2b（且触发 L1 推测唤醒 1 拍取消，BadSp 微升 +0.1~+0.2 pp）**，从而吃掉非 STQ 敏感基准（`bzip2`/`gobmk`/`sjeng`/`astar`）约 `+0.4 pp` 红利（另：由阶段 1 表 4 可知，若调低 `THRESH` 例如 `t0`，`fwd_full` 可从 `6.38M` 骤降至 `1.23M` 即 **−80.8%**，但该策略与 `L2b` 的 386 点组合尚待另测）。

---

## 7. 核心结论与后续 RTL 建议

1. **显著释放 STQ 瓶颈，时序加固后 `gcc` 红利仍在、总收益收敛至 `+0.76%`**：
   - 理想口径下 16 项 64B SBuffer 合并了全量 **73.79%** 的已提交 store，`403.gcc +10.73%`、386 点 Geomean **`+1.16%`**（12/12 全正）；
   - 叠加完整 RTL 时序保护（`L2b +1 拍前递 + RC_SBUF + max_alloc=1 + no_dup_line=1 + fence_reg=1 + DRAIN=1`）后，`403.gcc` 依然稳定拿到 **`+10.38%`**（`d2` 为 `+10.51%`），全量 SPEC06 INT 386/386 收敛至 **`+0.76%`**（`d2` 为 `+0.74%`）。
2. **与 [EXP-077](EXP-077-lsu-store-sets-pa-check.md) 相比的工程取舍**：
   - `EXP-077`（512 项 Store Sets + 32b PA）在全量 386 点拿到 **`+3.22%`** 且 `lsu` 仅增 `+0.064 mm²`（SMIC 12nm WNS 反优 `+0.02 ns`）；而时序加固后的 SBuffer 为 **`+0.74%~+0.76%`**（约 `EXP-077` 的 1/4），却需新增 16×64B 阵列与 576b 宽排空通路并直接冲击 `lsu` / `dcache` 两个最紧模块。
   - **是否值得上 RTL 的判据**：若仅按标准 12 基准几何平均性价比看，SBuffer 在时序加固后（`+0.76%`）显著低于 `EXP-077`；除非项目强需求拉高 `403.gcc` 单项（`+10.38%`），或后续将 SBuffer 与现行 `dcache_swb`（8 项 512b）打通合并以抵消阵列面积/时序代价，否则近期优先级低于已全栈落地的 `EXP-077`。
3. **关键配置规律（供后续实现参考）**：
   - **`SBUF_SIZE=16, SBUF_THRESH=7, SBUF_ENQ_W=4` 为甜点**；`SBUF_PARTIAL_MERGE=0 + RC_SBUF`、`NO_DUP_LINE=1`、`MAX_ALLOC=1`、`FENCE_REG=1` 在 `403.gcc` 上几乎零损失，均可直接固化；
   - **`DRAIN=1` 与 `DRAIN=2`**：时序加固后 `safe_d1`（`+0.76%`）与 `safe_d2`（`+0.74%`）整体持平且 `d1` 省去一半 `dcache_s1/swb` 576b 宽口；
   - **不可替代推测 STQ 深度**：保留 `STQ=48` 是必须前提，缩至 `32` 会令全量收益从 `+1.16%` 跌至 `+0.21%`。

---

## 8. 复现命令

```bash
# 1. 本地门禁与零开关对齐验证（在 worktree trace-model-sbuffer 下）
cd $HOME/AI-Huma/trace-model-sbuffer
python3 scripts/comb/comb_graph.py --check
make -j16 DS3_DIR=../trace-model/third_party/DRAMsim3
SBUF_EN=0 bash scripts/run_gate.sh build/simulator /tmp/sbuf_gate 16
SBUF_EN=0 PF_ENABLE=0 BASELINE=results/baseline/baseline_nopf.csv bash scripts/run_gate.sh build/simulator /tmp/sbuf_gate_nopf 16
SBUF_EN=0 bash scripts/run_gate_c.sh build/simulator /tmp/sbuf_gate_c 16
SBUF_EN=1 bash scripts/run_gate.sh build/simulator ...   # 62/62 全完；SBUF_EN=1/nomrg run_gate_c 68/68 全完
SBUF_EN=1 PMU=0 bash scripts/linux_check.sh build/simulator ~/rv64spec/linux_j.bin 200000000 /tmp/linux_sbuf_check.log

# 2. 集群 SPEC06 INT 386/386 评估与 TMA 校验（compute-node / compute-node / compute-node / compute-node）
# Runners: run_sbuf_one.sh (sim64_sbuf), run_sbuf_v3_one.sh (sim64_sbuf_v3, 含 RTL 时序加固开关与 nomrg)
scp scripts/pmu/spec_tma_weighted.py compute-node:/tmp/spec_tma_weighted.py
ssh compute-node 'python3 /tmp/spec_tma_weighted.py \
  $CLUSTER_DATA_DIR/spec06_rv64gc/sp \
  $CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_fin_wait_386 \
  $CLUSTER_DATA_DIR/spec06_rv64gc/tm/res_sbuf_rtl_safe_d1_386 \
  --detail --strict --base-label main_2b7a52a'
```
