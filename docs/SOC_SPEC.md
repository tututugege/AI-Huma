# AI-Huma SoC 外部规格说明（`chip_top`）

本文件面向外部开发者与系统软件/集成人员，概述 AI-Huma 全片 SoC 顶层（`rtl/rtl/soc/chip_top/chip_top.sv`）的硬件层次、顶层引脚、物理地址映射、中断与外设寄存器约定，以及公开可复现环境与私有工艺/EDA 依赖的边界。模块内部微架构细节见 [rtl/docs/modules/chip_top.md](../rtl/docs/modules/chip_top.md) 与 [rtl/docs/modules/soc_periph.md](../rtl/docs/modules/soc_periph.md)。

## 1. 顶层物理层次

`chip_top` 采用两级物理分区与双层 Full-AXI4 互联架构：

- **`u_crg`（`soc_crg`）**：时钟/复位管理与 `rtc_tick` 跨时钟域同步，复位期间驱动 `ttg_rst_sweep` 对片内同步 1RW SRAM 执行清零扫描（`soc_sram` 例外，`INIT_SWEEP = 0`，软复位后内容保持）。
- **`u_core_tile`（`clk_core` 域）**：8 宽乱序 `RV64GC` + `Sv39` 处理器核、64 KiB L1I / L1D、MMU/L2 TLB 与 1 MiB 私有 L2 Cache（`EXT_MMIO_EN = 1`）。
- **`u_l3_subsys`（`clk_uncore` 域，由 `L3_ASYNC_EN` 控制）**：16 MiB 共享 L3 Cache（4× `l3_slice`），通过 `u_l2_l3_cdc` 与 `u_l3_xbar_cdc` 两个 256-bit 5 通道 Gray-code 异步桥接入主干；当 `L3_ASYNC_EN = 0`（默认）时退化为单 `clk_core` 域 0 拍旁路。
- **`u_xbar` 与片上外设**：256-bit 缓存主干与 64-bit 外设/DDR 子系统；`soc_bootrom` 与 `soc_sram` 为原生 64-bit Full-AXI4 从口，`soc_clint` / `soc_plic` / `soc_uart` / `soc_sysctrl` 经 `soc_axi_to_lite` 接入 64-bit AXI4-Lite。

## 2. 顶层参数与引脚接口

### 2.1 顶层参数（`chip_top`）

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `DDR_DATA_W` | `64` | 片外 DDR AXI4 数据位宽，可选 `64`（8-beat）、`128`（4-beat）或 `256`（2-beat） |
| `DDR_ID_W` | `7` | 片外 DDR AXI4 ID 位宽 |
| `L3_ASYNC_EN` | `1'b0` | `0`：单 `clk_core` 0 拍旁路；`1`：启用独立 `clk_uncore` L3 异步分区 |
| `L3_CDC_DEPTH` | `8` | 异步 CDC FIFO 深度 |

### 2.2 顶层引脚分组

| 分组 | 信号 | 方向 | 说明 |
| --- | --- | --- | --- |
| 时钟 | `clk_core`, `clk_uncore`, `clk_rtc` | Input | 核时钟、非核/L3 时钟（`L3_ASYNC_EN=1` 生效）、低频 RTC 参考时钟 |
| 复位 | `por_rst_n`, `rst_uncore_n` | Input | 上电异步复位与非核复位；`L3_ASYNC_EN=1` 时非 DFT 模式下联合复位避免单侧热复位 |
| DFT | `dft_test_mode`, `dft_scan_en` | Input | 扫描测试与复位旁路控制 |
| 启动配置 | `boot_mode[1:0]` | Input | 上电启动模式：`2'b00` 跳转 DDR（`0x8000_0000`）、`2'b01` 跳转片上 SRAM（`0x3000_0000`）、`2'b1x` 进入 `wfi` 安全停驻 |
| 串口 | `uart_rxd`, `uart_txd` | In / Out | 标准 8N1 串行收发引脚（NS16550A） |
| 外部中断 | `ext_irq[6:0]` | Input | 电平触发外部中断输入，映射至 PLIC 中断源 `2..8` |
| 外部 DDR | `ddr_ar*`, `ddr_r*`, `ddr_aw*`, `ddr_w*`, `ddr_b*` | Master | 完整 ARM IHI 0022E Full-AXI4 主接口（经 `soc_axi_reg_slice` 时序隔离） |

## 3. 系统物理地址映射（`soc_pkg.sv`）

| 地址区间 | 大小 | 目标从设备 | 接口类型 | 说明 |
| --- | --- | --- | --- | --- |
| `0x0000_0000` – `0x0000_0FFF` | 4 KiB | `soc_bootrom` | Full-AXI4 (RO) | 上电 BootROM（写访问返回 `SLVERR`） |
| `0x0200_0000` – `0x0200_FFFF` | 64 KiB | `soc_clint` | AXI4-Lite | 标准 SiFive CLINT 映射（`+0x0000 msip`、`+0x4000 mtimecmp`、`+0xBFF8 mtime`） |
| `0x0C00_0000` – `0x0FFF_FFFF` | 64 MiB | `soc_plic` | AXI4-Lite | 标准 RISC-V PLIC（8 源，2 上下文） |
| `0x1000_0000` – `0x1000_0FFF` | 4 KiB | `soc_uart` | AXI4-Lite | NS16550A 兼容 UART（1 字节寄存器步进） |
| `0x1F00_0000` – `0x1F00_0FFF` | 4 KiB | `soc_sysctrl` | AXI4-Lite | 系统控制、Chip ID、软复位与计数寄存器 |
| `0x1FD0_E000` – `0x1FD0_EFFF` | 4 KiB | `soc_clint` | AXI4-Lite | Linux DTB 兼容 CLINT 别名映射（`+0x00 mtime`、`+0x08 mtimecmp`、`+0x10 msip`、`+0x18 rtc_cfg`） |
| `0x3000_0000` – `0x3000_FFFF` | 64 KiB | `soc_sram` | Full-AXI4 (RW) | 片上同步 1RW SRAM，支持取指与数据读写，软复位保持 |
| `0x8000_0000` – `0xFFFF_FFFF` | 2 GiB | External DDR | Full-AXI4 (RW) | 片外主存空间，映射至 `chip_top` `ddr_*` 主口 |
| 其他未映射区间 | — | `SLV_ERR` | — | 返回 AXI `DECERR`（`2'b11`） |

## 4. 中断与关键外设摘要

- **CLINT**：输出核内定时中断 `mtip`（`mtime >= mtimecmp`）与核间软中断 `msip`；默认由 `rtc_tick` 驱动 `mtime`，可通过 `0x1FD0_E018`（`rtc_cfg[0]`）切换为核频计数。
- **PLIC**：支持 `PLIC_NUM_SRC = 8` 个电平中断源与 2 个上下文（Context 0 → M-mode `meip`，Context 1 → S-mode `seip`）：
  - Source `1`：片上 `soc_uart` 中断；
  - Source `2..8`：顶层 `ext_irq[6:0]`。
  - 关键偏移：`0x000004..0x000020`（优先级 1..8）、`0x001000`（Pending RO）、`0x002000` / `0x002080`（Context 0 / 1 Enable）、`0x200000` / `0x200004`（Context 0 Threshold / Claim-Complete）、`0x201000` / `0x201004`（Context 1 Threshold / Claim-Complete）。
- **UART16550A**：标准 8 个 1 字节偏移寄存器（`+0 RBR/THR/DLL` 至 `+7 SCR`），内置 16 B TX/RX FIFO，复位默认 8N1、分频 `divisor = 1`（16 拍/bit），兼容 Linux `earlycon=uart8250,mmio,0x10000000` 与 `ns16550a` 驱动。
- **SysCtrl（`0x1F00_0000`）**：

| 偏移 | 名称 | 权限 | 复位值 / 说明 |
| --- | --- | --- | --- |
| `+0x00` | `CHIP_ID` | RO | `64'h0001_0000_4855_4D41`（`"HUMA"` Rev 1.0） |
| `+0x08` | `BOOT_STAT` | RO | `{62'd0, boot_mode[1:0]}` |
| `+0x10` | `RST_CTL` | WO | 写入 `32'h5A5A_0001`（低 4 字节使能）触发 4 拍 `sw_rst_req` 软复位脉冲 |
| `+0x18` | `CORE_CTL` | RW | 复位 `64'd1`，芯片 bring-up 控制寄存器 |
| `+0x20` | `SCRATCH0` | RW | 复位 `64'd0`，64 位通用暂存寄存器 |
| `+0x28` | `SCRATCH1` | RW | 复位 `64'd0`，64 位通用暂存寄存器 |
| `+0x30` | `UPTIME` | RO | 复位 `64'd0`，64 位自由运行核周期计数器 |

## 5. 开源可复现范围与私有环境边界

为方便外部使用者明确本地可复现项与受版权/协议限制的私有依赖，项目能力划分如下：

| 类别 | 开源直接可复现（仅需公开工具链） | 依赖本地私有环境（未随仓库分发） |
| --- | --- | --- |
| 模型与微架构验证 | `function-model`、`trace-model`、`run_gate.sh`（62 基础）与 `run_gate_c.sh`（68 C 程序）、`comb_graph.py --check`、自建裸机/Linux 镜像启动 | SPEC CPU2006 / CPU2017 商业基准二进制与 SimPoint 检查点 |
| RTL 仿真与对齐 | `rtl/scripts/lint.sh`（svlint + Verilator 5.052+）、`fm_gate.sh`（78/78 逐条对拍与 0 周期差）、`soc_gate.sh`（`chip_top` 全片 SoC 外设与复位门禁）、三仓 CSR 一致性检查 | 内部集群多节点批量分片调度配置（未跟踪的 `docs/SERVER.md` 与 `local.env`） |
| 综合与物理评估 | Yosys + `yosys-slang` 开源逻辑深度与网表结构检查（`rtl/scripts/synth_module.sh`） | 商用 12nm 标准单元库、商用 SRAM 编译器实宏、Synopsys DC / PrimeTime 综合与签核时序评估 |

外部用户无需商用 PDK 或商业基准即可完整复现三仓编译、全量 Lint、78 项逐拍对齐门禁、`chip_top` SoC 仿真以及 Linux 启动流程（参见 [../README.md](../README.md)「快速复现」与 [WORKFLOW.md](WORKFLOW.md) §3）。
