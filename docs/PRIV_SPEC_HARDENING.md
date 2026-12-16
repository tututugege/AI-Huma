# AI-Huma 特权架构合规修复与长效防复发实施方案

> **文档用途**：供 Coordinator 拆解并派发多轮 Worker 执行。涵盖 19 项历史特权/CSR/异常/中断缺陷（`D01`～`D19`）的三仓同步修复规格，以及面向未来的 4 层长效防复发体系建设（外部权威裁决、官方 ACT 与对抗 Fuzzer、RTL SVA 与 `RVFI` 观测口、CSR 单源核验）。
>
> **总原则**：
> - **保留 `function-model`（`librefcpu`）作为高速基础设施底座**（TraceBridge、SimPoint/Checkpoint、定制外设与 difftest 钩子），不将其替换为魔改 Spike；
> - **剥夺 `function-model` 独自定义规范的权力**，将原生 Spike（及后续官方 Sail）确立为不可绕过的规范仲裁者；
> - **严格遵守 `GEMINI.md`、`docs/WORKFLOW.md` 与 `docs/agent_flow/README.md`**：所有开发在独立实验分支 / worktree 内进行，严禁直接修改 `main` 或自动 `git push`；涉及架构行为修正的改动**不走 Fast-Track**，须经 Codex `Reviewer` G3 放行并入队 `docs/READY_TO_MERGE.md` 等待 Owner 批复。

---

## 一、背景与 4 大结构性盲区

对 `main` 分支三仓核查发现，19 项特权/CSR/异常/中断缺陷中：**17 项仍在 RTL 中（其中 15 项根源于 `function-model/exec.cpp` 并被 `trace-model`/`rtl` 继承），1 项已修复（`D13`），1 项因开启 `RVC_ENABLE=1` 默认配置不再触发但底层未实现（`D08`）**。

过去跑通 Linux 启动、500 个随机种子和三仓逐拍对齐却未能发现这些问题，根因在于 4 个结构性盲区：

1. **三仓闭环自证**：`rtl` 对齐 `trace-model`、`trace-model` 对齐 `function-model`，而 `function-model` 手写实现本身存在 15 项规范偏差，导致三仓“完美一致地一起错”。
2. **激励的合规偏置（Happy-Path Bias）**：OpenSBI、Linux、SPEC06 与普通随机程序几乎只走合法软件路径，极少测试越权 CSR、只读位写、保留编码、M 态非法指令+委托、非委托 S 中断、多中断并发等边界。
3. **对拍器掩盖分歧**：`function-model/exec.cpp` 在中断、未知 CSR、写 `mip` 时拉高 `force_sync = true`，直接用自身状态覆盖 Spike，掩盖了特权/中断仲裁分歧。
4. **缺少跨周期微架构不变量检查**：如 `D09`（`csr_wbuf` 在中断冲刷后残留 `we_q=1`，在中断处理程序第一条纯读 `csrr` 提交时生效）仅存在于 RTL，依赖精确时序窗口，常规仿真极难撞出。

---

## 二、19 项缺陷核查现状与三仓修复规格（RV64GC + Sv39, `RVC_ENABLE=1`）

> **WARL 字段对齐铁律**：凡 RISC-V 规范标记为 **WARL** 且存在多种合法实现的行为（如 `mstatus.MPP=2'b10`、`mtvec/stvec.MODE=2/3`、`medeleg` 可写位掩码、`misa` 写行为、`mip.SEIP` RMW 语义），**Wave 1 必须先在原生 Spike（`fm_spike64` 对应的 `riscv-isa-sim`，配置 `rv64imafdc_zba_zbb_zbc_zbkb_zbkx_zbs`、Sv39、MSU、无 PMP）上实测确认返回值**，三仓严格与原生 Spike 保持逐位一致，严禁凭直觉猜测。

| 编号 | 现状 | 规范要求（RV64GC + Sv39） | `function-model` 修改点 | `trace-model` 修改点 | `rtl` 修改点 |
|---|---|---|---|---|---|
| **D01** | 三仓仍在 | 访问 `csr_addr[9:8] > privilege` 触发 `illegal_inst`（`tval = inst`） | `exec.cpp` `RV32CSR()` 增加权限检查；同时补 `mstatus.TVM=1` 时 S 态读写 `satp` 报非法指令 | `Rob.cpp` / `Csr.cpp` 在提交点检查 CSR 特权级与 `TVM`，违规转 `illegal_inst` | **严禁在 IDU 做特权检查**（投机期特权态不精确且伤前端时序）；在 ROB head 串行提交点（`rob_trap_ctrl`）结合已提交 `csr_status_privilege` / `mstatus.TVM` 判定，违规走 `SEL_ILLEGAL` 并丢弃 `csr_wbuf`（详见 §2.1） |
| **D02** | 三仓仍在 | `csr_addr[11:10] == 2'b11`（如 `mhartid` `0xf14`）为只读 CSR，任何 `we=1` 写操作触发 `illegal_inst` | `exec.cpp` `RV32CSR()` 在 `we && ((csr_addr >> 10) == 3)` 时报 `illegal_inst` | 同 D01，在提交点拦截只读 CSR 写转 `illegal_inst`；`Csr.cpp` 兜底不写 `csr_mhartid` | 同 D01 在 ROB head 拦截 `csr_we && (csr_idx[11:10] == 2'b11)` 转 `illegal_inst`；`csr_pkg.sv` 中 `R_MHARTID` 的 `ENT_WMASK` 改为 `'0` 兜底 |
| **D03** | 三仓仍在 | `misa`（RV64 `MXL=2` 在 `[63:62]`）硬件固定属性不可被软件改坏 | `exec.cpp` `RV32CSR()` 写 `csr_misa` 忽略（只读固定为 `MISA_RESET`，与 Spike 核对） | `Csr.cpp` 写 `csr_misa` 忽略 | `csr_pkg.sv` 将 `R_MISA` 的 `ENT_WMASK` 改为 `'0` |
| **D04** | FM 已修（`RVC=1`）；TM/RTL 仍在 | `RVC=1` 时 `mepc[0]`/`sepc[0]` 硬连为 0（`RVC=0` 时 `[1:0]` 为 0） | `exec.cpp` 已做 `RVC=1` 掩码，补齐 `RVC=0` 分支 `~xlen_t(3)` | `Csr.cpp` 写 `csr_mepc`/`csr_sepc` 掩码 `~(kRvc ? 1ull : 3ull)` | `csr_pkg.sv` 将 `R_MEPC`/`R_SEPC` 的 `ENT_WMASK` 改为 `RVC_ENABLE ? ~XLEN_BITS'(1) : ~XLEN_BITS'(3)` |
| **D05** | 三仓仍在 | `MRET` 仅 M 态合法；`SRET` 仅 M/S 态合法且 S 态受 `mstatus.TSR=1` 禁止；越权触发 `illegal_inst` | `exec.cpp` `RISCV()` 在判 `mret`/`sret` 前检查 `privilege` 与 `MSTATUS_TSR`，越权转 `illegal_exception` | `Rob.cpp` 在提交点检查 `MRET`/`SRET` 权限与 `TSR`，越权转 `illegal_inst` | `rob_trap_ctrl.sv` 检查 `csr_status_privilege` 与 `mstatus.TSR`，越权走 `SEL_ILLEGAL`（同时确认 `INST_SRET` 纳入 ROB-empty 串行派发或在提交点只读已提交状态） |
| **D06** | 三仓仍在 | `MRET` 当新特权级 `MPP != M` 时清零 `mstatus.MPRV`；`SRET` 总是清零 `mstatus.MPRV`；且 MMU 仅在 `privilege == M` 时应用 `MPRV` | `exec.cpp` `exception()` 的 `mret`/`sret` 分支清 `MSTATUS_MPRV`；`exec.cpp` 与 `refcpu_api.cpp` 的 `eff_priv` 加 `privilege == RISCV_MODE_M` | `Csr.cpp` `mret`/`sret` 清 `MPRV`；MMU `effective_priv` 加 `privilege == M` | `csr_trap.sv` `mstatus_mret`（`MPP != PRV_M` 时）与 `mstatus_sret` 清 `MPRV`(bit 17)；`tlb_mmu_pkg.sv` `effective_priv` 加 `privilege == PRV_M` |
| **D07** | 三仓仍在 | `SFENCE.VMA` 在 U 态非法，在 S 态且 `mstatus.TVM=1` 时非法，触发 `illegal_inst` | `exec.cpp` `RV32CSR()` `is_sfence_vma` 分支检查 `privilege == U \|\| (privilege == S && TVM)` | `Rob.cpp` 提交点检查 `INST_SFENCE_VMA` 权限与 `TVM`，越权转 `illegal_inst` | `rob_trap_ctrl.sv` 检查 `INST_SFENCE_VMA` 权限与 `TVM`，越权走 `SEL_ILLEGAL`（不发 `fence` 信号） |
| **D08** | `RVC=1` 不触发；机制仍缺 | `RVC=1`（`IALIGN=16`）无指令地址未对齐异常；当前 `main` 固定 `RVC=1` | 保持合规；在文档与配置静态检查中注明 `RVC_ENABLE=1` 约束 | 同左 | 保持 `RVC_ENABLE=1` 合法行为，并在 `csr_trap_class.sv` / `bru.sv` 注释明确 `RVC_ENABLE=1` 假设（若未来支持 `RVC=0` 再补 cause=0） |
| **D09** | **RTL 独有，仍在** | 任何非 `rob2csr_commit` 的流水线冲刷（中断、异常、xRET、误预测）必须清除暂存 CSR 写，不得污染后续指令 | 无（顺序模型） | 无（已改为提交时直传） | `csr.sv` + `csr_wbuf.sv`：将 `drop` 扩展为 `rob_bcast_flush & ~rob2csr_commit`（覆盖中断、所有异常、xRET、flush_self）；并在 `rtl/sva/sva_csr.sv` 加 SVA 锁死 |
| **D10** | 三仓仍在 | `medeleg` bit 11（M 态 `ecall`）与不支持/保留异常位必须硬连为 0 | `exec.cpp` `RV32CSR()` 对 `csr_medeleg` 应用与 Spike 一致的 WARL 写掩码（至少清 bit 11、bit 0 及保留位） | `Csr.cpp` 同步应用相同 `kMedelegMask` | `csr_pkg.sv` 将 `R_MEDELEG` 的 `ENT_WMASK` 改为相同 `MEDELEG_WMASK` |
| **D11** | 三仓仍在 | `mip` 中 `MSIP`(3)、`MTIP`(7)、`MEIP`(11) 对软件只读；仅 `SSIP`(1)、`STIP`(5)、`SEIP`(9) 可软件写（`0x222`） | `exec.cpp` `RV32CSR()` 将 `mip_mask` 从 `0x00000a2au` 收紧为 `0x00000222u`；核查现有 `software-interrupt-vectored` 测试是否改走 CLINT MMIO | `Csr.cpp` 将 `kMipWriteMask` 改为 `0x222`（`mie` 仍为 `0xAAA`） | `csr_pkg.sv` 新增 `MIP_WMASK = 32'h222` 用于 `R_MIP`（`R_MIE` 保留 `MIE_WMASK = 32'hAAA`） |
| **D12** | 三仓仍在 | `mip.SEIP` 读值与中断判定为 `seip_sw \| seip_ext`（软件位与外部 PLIC 线逻辑或），外部线拉低不得擦除软件位 | `exec.cpp` 拆分 `seip_sw` 与 `seip_ext`；`refresh_external_interrupt` 只更新 `seip_ext`，`visible_mip()` 输出逻辑或 | `Csr.cpp` 拆分 `seip_sw` 与 `seip_ext`，读 `mip`/`sip` 与 `eval_interrupts` 使用逻辑或 | `csr_regfile.sv` 为 `SEIP` 增加 1-bit `seip_ext_q`（由 `inj_supervisor_external` 更新），`regs_q[R_MIP][MIP_SEIP]` 仅存软件位；对外输出给 `csr_read`/`csr_irq` 的 `mip_eff[MIP_SEIP] = regs_q[R_MIP][MIP_SEIP] \| seip_ext_q`（同步核对 `csrrs`/`csrrc` 的 `old_value` 语义） |
| **D13** | **已修复** | `mstatus.SD`（bit 63）只读，由 `FS == Dirty` 自动派生 | 核验回归用例通过即可（顺带检查 `XS[16:15]` 是否应从 `MSTATUS_WMASK` 清零以与 Spike 一致） | 核验同步 | 核验同步（若 Spike `XS` 只读 0，三仓同步将 `XS[16:15]` 从 `MSTATUS_WMASK`/`SSTATUS_WMASK` 剔除） |
| **D14** | 三仓仍在 | `mstatus.MPP` 为 WARL，写入保留编码 `2'b10` 不得被接受保存 | `exec.cpp` 写 `mstatus` 时按原生 Spike 实测的 WARL 规则过滤 `MPP == 2'b10` | `Csr.cpp` 同步过滤 `MPP == 2'b10` | `csr_regfile.sv` 对 `R_MSTATUS` 写入增加 `MPP == 2'b10` WARL 过滤 |
| **D15** | 三仓仍在 | `mtvec`/`stvec` 的 `MODE[1:0]` 仅允许 `0`(Direct) / `1`(Vectored)，写入 `2`/`3` 按 WARL 过滤 | `exec.cpp` 写 `mtvec`/`stvec` 时按原生 Spike 实测的 WARL 规则处理 `[1:0]` | `Csr.cpp` 同步处理 `mtvec`/`stvec` `[1:0]` | `csr_regfile.sv` 同步过滤 `R_MTVEC`/`R_STVEC` `[1:0]`；`csr_trap_target.sv` 非 vectored 路径清零 `[1:0]`（`{tvec[XLEN_BITS-1:2], 2'b00}`） |
| **D16** | 三仓仍在 | S 级中断（`SSIP`/`STIP`/`SEIP`）仅在 `mideleg` 对应位为 1 时交 S 态；**未委托（`mideleg[bit]==0`）时交 M 态处理** | `exec.cpp` `evaluate_interrupts()` 修正：`M_*` 增加未委托的 S 级中断路径；`S_*` 必须乘 `mideleg[IRQ_S_BIT]`（删除无效的 `mideleg[IRQ_M_BIT]`） | `Csr.cpp` `eval_interrupts()` 同步修正 | `csr_irq.sv` 扩展输出 6 路（`m_pending` 含 3 路 M 级 + 3 路未委托 S 级，`s_pending` 仅含 3 路已委托 S 级，均受对应模式全局使能门控） |
| **D17** | 三仓仍在 | RISC-V 特权规范 §3.1.9 严格中断优先级：`MEI(11) > MSI(3) > MTI(7) > SEI(9) > SSI(1) > STI(5)` | `exec.cpp` `exception()` 与 `take_forced_interrupt()` 全面按规范顺序重排 | `Csr.cpp` `exception()` 同步重排 | `csr_trap_class.sv` 的 `m_cond`/`m_codes` 与 `s_cond`/`s_codes` 按规范严格重排（M 态 `11 > 3 > 7 > 9 > 1 > 5`，S 态 `9 > 1 > 5`） |
| **D18** | 三仓仍在 | M 态 `ECALL` 恒记 `mcause = 11`，与 `medeleg[8]` 无关 | `exec.cpp` `exception()` 去掉 `&& !medeleg_U_ecall` | `Csr.cpp` 去掉 `&& !d_uecall` | `csr_trap_class.sv` 将 `ecall_m & ~d_u` 改为 `ecall_m`（顺手清理注释里的 `Reference quirks kept`） |
| **D19** | 三仓仍在（仅 `d_bp` 已修） | **M 态发生的任何同步异常均不可向下委托给 S 态** | `exec.cpp` `exception()` 与 `RISCV()` 所有 `medeleg_*` 委托判定统一加 `&& privilege != 3` | `Csr.cpp` 所有 `d_*` 委托判定统一加 `&& q.privilege != 3` | `csr_trap_class.sv` 所有 `d_u`/`d_s`/`d_pfi`/`d_pfl`/`d_pfs`/`d_ill`/`d_bp` 统一加 `& (privilege != PRV_M)` |

### §2.1 RTL 实现关键约束（防止引入时序退化与微架构漏洞）

1. **D01 / D02 / D05 / D07 权限检查的落点**：
   - **禁止**在前端/IDU 阶段读 `csr_status_privilege` 或 `mstatus`。
   - 核查 `dis_pkg.sv` 的 `dis_is_csr_like()`：确保 `INST_CSR`、`INST_MRET`、`INST_SRET`、`INST_SFENCE_VMA`（以及 `INST_ECALL`/`INST_EBREAK`）在 ROB head 提交时均为单条串行提交（无在途更老指令修改特权级或 `mstatus`）。
   - 在 `rob_trap_ctrl.sv` 判定越权时：
     - `head_inst_word` 已由 `rob_core.sv` 的 `ROB_INST_WORD` SRAM 读出，从中即可直接提取 `csr_idx = head_inst_word[31:20]`、`funct3 = head_inst_word[14:12]`、`rs1 = head_inst_word[19:15]`，从而算出 `csr_we`、`csr_ro`、`csr_min_priv`；
     - **注意 SRAM 读延迟**：检查 `rob_core.sv` L210（`head_inst_valid_q` 门控）。若让 `INST_CSR`/`MRET`/`SRET`/`SFENCE_VMA` 等待 `head_inst_valid_q` 会否改变现有 `ref_cycles`？若想保持对合法指令 **0-cycle 影响**，可在 `rob_entry_t` 增加极窄预译码位（或仅 4 bit：`csr_min_priv[1:0]`, `csr_ro_we`, `is_satp`），只在判定真的越权（触发 `illegal_inst`）时才需要 `head_inst_valid_q` 读出 `head_inst_word` 作为 `mtval`/`stval`！**推荐采用预译码窄位方案：合法路径 0-cycle、零关键路径影响、越权 `tval` 100% 精确。**
2. **D09 与分支误预测/冲刷交互**：
   - 检查 `exu_ctrl_slot.sv` 和 `csr_wbuf.sv`：确认在 `rob_bcast_flush` 与 `dec_bcast_mispred` 同一拍或相邻拍、`csr_en` 发射与 `rob_bcast_flush` 同拍到达等全部边界下，`csr_wbuf.we_q` 绝不残留。
   - 由于 `INST_CSR` 只在 ROB 为空时派发（无更老分支），正常情况下不会被分支误预测取消，但 `csr_wbuf.sv` 的清空条件仍应覆盖 `rob_bcast_flush & ~rob2csr_commit`，确保防御纵深。

---

## 三、分波次 Worker 派发计划

按 **Wave 1 → Wave 2 → Wave 3 → Wave 4** 推进。每波由独立 Worker 在隔离 worktree 执行，交 5 行结单给 Coordinator，由 Coordinator 统一送 Codex `Reviewer`。

### Wave 1：规范基线实测 & 复现测试先行（1 个 `explorer` Worker）
- **分支 / Worktree**：`exp/priv-spec-tests`（基于 `main`）
- **核心任务**：
  1. 用集群/本地现成 `fm_spike64`（底层为原生 `riscv-isa-sim`）实测并记录以下 5 项 WARL 精确行为，写入短文档或测试注释作为 Wave 2 的金标准：
     - 写 `mstatus.MPP = 2'b10` 的读回值；
     - 写 `mstatus.XS = 2'b11` 的读回值；
     - 写 `mtvec.MODE` / `stvec.MODE = 2'b10` 和 `2'b11` 的读回值；
     - 写 `medeleg = ~0ull` 的读回掩码；
     - 写 `misa = 0` / `~0ull` 的读回值，以及 `mip.SEIP` 在 `seip_ext=1` 时执行 `csrrc`/`csrrs` 的读回与 `seip_sw` 更新语义。
  2. 核查现有 `software-interrupt-vectored` 与 `timer-interrupt-mask`（以及 `baremetal/test/` 下所有 CSR/中断用例）是否依赖非法直接写 `mip.MSIP`/`mip.MTIP`。
  3. 编写覆盖 **D01～D19 的独立裸机定向测试套件**（如 `trace-model/baremetal/test/priv-spec/`，含 `D09` 精确中断窗口用例：在 `csrrwi mscratch` 飞行/待提交窗口通过定时器/软件中断精准打断，随后在 ISR 中连续两次 `csrr` 读取 `mscratch`）。
- **验收标准**：
  - 在当前未修改的 `main` 上运行新建测试，**原生 Spike 全部 PASS**，同时确认能稳定复现当前 `main` 上的 17 个待修 Bug（`D13`/`D08` 应 PASS，其余 17 项 FAIL）。

---

### Wave 2：三仓同步修复 + 去掉 `force_sync` 遮蔽 + RTL SVA（1 个 `rtl` Worker）
- **分支 / Worktree**：三仓均切独立分支 `exp/priv-spec-fix`（RTL 分支 `rtl/priv-spec-fix`），基于 Wave 1 测试分支。
- **核心任务**：
  1. **RTL 文档先行**：先更新 `rtl/docs/modules/csr.md`、`rob.md`、`tlb_mmu.md`（符合 `WORKFLOW.md` §7）。
  2. **同步修复三仓**：按第二章规格表一次性修齐 `function-model`、`trace-model`、`rtl` 的 D01～D19（含 WARL 细节对齐 Wave 1 原生 Spike 实测结果）。
  3. **收紧 `fm_spike64 --diff` 的 `force_sync`**：
     - 仅在明确白名单的平台差异场景（未实现 CSR trap、MMIO 外设读、CLINT/PLIC 外部中断线电平注入）同步给 Spike；
     - **移除**对中断仲裁结果、trap 委托、写 `mip` 软件位的盲目 `force_sync`，让原生 Spike 真正校验 `function-model`。
  4. **新增硬件不变量 SVA**（`rtl/sva/sva_csr.sv`，挂入 `rtl/sva/sva_binds.sv`）：
     - `D09`：`rob_bcast_flush && !rob2csr_commit |=> !u_csr.u_wbuf.we_q`（任何非 CSR 提交的 flush 后下一拍 `we_q` 必须为 0）；
     - `D14`：`csr_status_privilege != 2'b10`（特权级永不进入保留编码）；
     - `D06`：`mret_act && (MPP != PRV_M)` 或 `sret_act` 后下一拍 `mstatus[17] == 1'b0`（`MPRV` 必清零）；
     - `D19`：`(privilege == PRV_M) && (ecall || illegal_inst || pf_*) && !m_irq_any && !s_irq_any |-> !s_trap_only`（M 态同步异常永不委托给 S 态）；
     - 精确异常：任何 trap / interrupt 提交拍（`rob_bcast_exception || rob2csr_interrupt_resp`），`rob2csr_commit == 0` 且不产生非异常指令的架构写回。
  5. **全量门禁与真 DC 验证（全部上 `eda` 集群，通过 `eda_lock.sh` 加锁）**：
     - `fm_spike64 --diff`：D01～D19 定向测试 + 既有 `tests/rv64/run.sh` + Linux 启动全程零 diff；
     - `scripts/agent_flow/eda_run_gate.sh`：`doc_lint` + `lint`（含 `-DSYNTHESIS`）+ 8 线程 `fm_gate` + 3 机分片 `linux26`（确认 `ref_cycles` 与 `trace-model` 逐程序完全相等）；
     - Tier 2c DC（脏模块 `csr`、`rob`、`tlb_mmu`）+ Tier 2b `--pt-only` 全局 STA，确认关键路径 WNS / CPL **零退化**。
- **交付与审批**：
  - Worker 本地 commit 绑定候选 SHA，交 5 行结单给 Coordinator；
  - Coordinator 跑 `packet_builder.py --gate G3` → `call_codex_review.sh --gate G3`；
  - 获 `APPROVE` 后写入 `docs/READY_TO_MERGE.md` 等待 Owner 批复（**不走 Fast-Track**）。

---

### Wave 3：官方合规套件（ACT）+ 特权/中断对抗 Fuzzer（1 个 `explorer` / `verif` Worker）
- **分支 / Worktree**：`exp/priv-act-fuzz`（基于 Wave 2）
- **核心任务**：
  1. **接入 RISC-V 官方合规套件**：
     - 拉取/复用 `riscv-arch-test`（ACT）与官方 `riscv-tests` 全集（补齐 `rv64mi`、`rv64si`、`rv64ui`、`rv64um`、`rv64ua`、`rv64uf`、`rv64ud`、`rv64uc`）；
     - 编写一键回归脚本（同时支持跑 `function-model` ↔ 原生 Spike 对拍，以及在 `eda` 集群并行跑 `rtl/tb/core/core_tb`）；
     - 记录合法的平台排除清单（如 PMP、未实现计数器 CSR 等，明确写明原因，不得静默跳过）。
  2. **扩展 `rtl/tools/fuzz/` 新增 `priv_adversarial` Profile**：
     - 覆盖 M/S/U 随机特权切换、越权 CSR 读写、只读 CSR 写、WARL 保留编码写、越权 `MRET`/`SRET`/`SFENCE.VMA`、随机 `medeleg`/`mideleg` 组合下的同步异常与多源中断；
     - **精确中断扫拍模式**：针对 `csrrw`/`csrrwi`/`csrrs`、AMO、load/store 页错、branch 指令序列，逐拍扫描中断注入偏移量，在 `rtl/core_tb` 上开启 `sva_csr` + difftest 跑 ≥500 个 seed，确保 `D09` 类跨拍漏洞永不复发。
- **验收标准**：
  - ACT / `riscv-tests` 适用子集在 `function-model`、Spike、`rtl/core_tb` 上 100% PASS；
  - `priv_adversarial` Profile 500/500 seed 在 `rtl/core_tb`（开 SVA）100% PASS。

---

### Wave 4（中长期加固）：`ifdef RVFI` 观测口 + CSR 单源核验（1 个 `rtl` Worker）
- **分支 / Worktree**：`rtl/rvfi-and-csr-ssot`（基于 Wave 2 合入后的 `main`）
- **核心任务**：
  1. **在 `core_top` 上新增 `ifdef RVFI` 标准退休观测口**（`NRET = COMMIT_WIDTH = 8`）：
     - 暴露标准信号：`rvfi_valid`、`rvfi_order`、`rvfi_insn`、`rvfi_trap`、`rvfi_halt`、`rvfi_intr`、`rvfi_mode`、`rvfi_ixl`、`rvfi_rs1/2_addr/rdata`、`rvfi_rd_addr/wdata`、`rvfi_pc_rdata/wdata`、`rvfi_mem_addr/rmask/wmask/rdata/wdata` 及关键 CSR 的 `rvfi_csr_*_rmask/wmask/rdata/wdata`；
     - 严格用 `` `ifdef RVFI `` 包裹（默认关闭，对综合网表、面积、时序 **0 影响**）；
     - 补一个轻量 Verilator smoke test 验证 `RVFI=1` 编译与提交流一致性，为后续接入 `riscv-formal`、商业 Formal 工具或未来平滑切换 Sail/Spike 参考模型做好接口解耦。
  2. **CSR 单源元数据一致性校验脚本**（如 `scripts/check_csr_consistency.py`，接入 `doc_lint`）：
     - 自动解析/核对 `function-model`、`trace-model`、`rtl/rtl/backend/csr/csr_pkg.sv` 三处的 CSR 地址清单、写掩码、只读属性、重置值是否一致，防止将来再次出现“只修一仓漏两仓”（如本次的 `D04`）。
  3. **更新开发与评审制度**：
     - 在 `docs/agent_flow/REVIEW_POLICY.md` 补充一条防御性审查项：RTL 中凡新增带暂存/投机副作用的模块（类似 `csr_wbuf`、store buffer、reservation、TLB 状态机），必须提供对应的 flush/kill 清理 SVA 并在评审包中明示。

---

## 四、给 Coordinator 的直接派单 Brief 模板

> 隔壁 Coordinator 可直接复制以下 Brief 派给对应 Worker（记得按 `agent_flow` 纪律，Worker 只干活交 5 行结单，由 Coordinator 统一调 `Reviewer`）。

### Wave 1 Brief（`explorer` Worker）
```text
任务：执行 docs/PRIV_SPEC_HARDENING.md 中的 Wave 1（规范基线确认 & D01~D19 复现测试）。
要求：
1. 新建独立 worktree/分支 exp/priv-spec-tests，严禁改动 main。
2. 用原生 Spike（$CLUSTER_DATA_DIR/tools/spike/bin/fm_spike64 或本地构建）实测 §二 要求的 5 项 WARL 行为，记录精确读回值。
3. 检查现有 baremetal 测试（尤其 software-interrupt-vectored、timer-interrupt-mask）是否违规直接写 mip 只读位。
4. 编写覆盖 D01~D19（含 D09 精确中断窗口用例）的定向测试套件，验证在原生 Spike 全 PASS，并在当前 main 的 RTL/FM 上稳定复现 17 项遗留缺陷。
5. 本地 commit 后返回 5 行结单（分支/worktree、WARL 实测结论、新增测试路径、复现结果摘要、风险点）。
```

### Wave 2 Brief（`rtl` Worker）
```text
任务：执行 docs/PRIV_SPEC_HARDENING.md 中的 Wave 2（三仓同步修复 D01~D19 + 收紧 force_sync + 新增 rtl/sva/sva_csr.sv）。
要求：
1. 基于 Wave 1 分支在独立 worktree（exp/priv-spec-fix / rtl/priv-spec-fix）作业，严禁动 main 或 git push。
2. 严格遵守 RTL 文档先行（先改 rtl/docs/modules/csr.md、rob.md、tlb_mmu.md）与 §2.1 约束（权限检查放 ROB head 预译码窄位，严禁拉特权信号进 IDU 伤关键路径）。
3. 以 Wave 1 实测的原生 Spike WARL 结论为唯一基准，三仓同步修齐 D01~D19，收紧 fm_spike64 --diff 的 force_sync，并新增 rtl/sva/sva_csr.sv 锁死 D09/D06/D14/D19 与精确异常不变量。
4. 重任务全部通过 scripts/agent_flow/eda_lock.sh 上 eda 集群跑完：fm_spike64 --diff（D01~D19 + rv64 + Linux）、eda_run_gate.sh（doc_lint/lint/fm_gate/linux26）、Tier 2c DC + Tier 2b --pt-only（确认 WNS/CPL 零退化）。
5. 本地 commit 绑定候选 SHA，返回 5 行结单，不要自己调 Reviewer。
```

### Wave 3 Brief（`explorer` / `verif` Worker）
```text
任务：执行 docs/PRIV_SPEC_HARDENING.md 中的 Wave 3（接入官方 riscv-arch-test/riscv-tests + 扩展特权/中断对抗 Fuzzer）。
要求：
1. 基于 Wave 2 分支在独立 worktree（exp/priv-act-fuzz）作业，重仿真全部上 eda 集群并走 eda_lock.sh。
2. 接通官方 riscv-arch-test (ACT) 及完整 rv64mi/si/ui/um/ua/uf/ud/uc 测试集，提供一键回归脚本覆盖 function-model ↔ 原生 Spike ↔ rtl/core_tb，明确列出合法的平台排除项（如 PMP）。
3. 在 rtl/tools/fuzz/ 新增 priv_adversarial Profile（覆盖越权 CSR/指令、WARL 保留编码、随机 deleg + 逐拍扫偏移异步中断注入），开启 sva_csr 跑完 500/500 seed PASS。
4. 本地 commit 后返回 5 行结单（分支、脚本路径、ACT/Fuzzer 实测通过率、已知排除清单、风险点）。
```

### Wave 4 Brief（`rtl` Worker）
```text
任务：执行 docs/PRIV_SPEC_HARDENING.md 中的 Wave 4（core_top 添加 ifdef RVFI 观测口 + CSR 单源一致性脚本）。
要求：
1. 在独立 worktree（rtl/rvfi-and-csr-ssot）作业，默认关闭 RVFI 宏，确保对常规综合面积/时序严格 0 影响。
2. 在 core_top 上实现标准 RVFI 退休观测口（NRET=COMMIT_WIDTH=8），补 Verilator RVFI=1 编译与退休流校验 smoke test。
3. 新增 scripts/check_csr_consistency.py 校验三仓 CSR 表/掩码/权限一致性并接入 doc_lint；在 REVIEW_POLICY.md 补充暂存/投机模块 flush SVA 审查条目。
4. 在 eda 集群跑通 RVFI=0 与 RVFI=1 双态 lint + eda_run_gate.sh，本地 commit 后交 5 行结单。
```
