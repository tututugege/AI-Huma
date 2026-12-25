# 待办与里程碑路线图

> 全项目唯一的里程碑待办清单（做完即删）；验证缺口与硬件限制单记在 [rtl/docs/08-risk-register.md](../rtl/docs/08-risk-register.md)。

## 1. 12nm 商用工艺时序收敛（1.0–1.5 GHz）

| 方向 | 现状 | 做完标准 |
|---|---|---|
| **Core 1.0–1.5 GHz 提频** | Wave 6 `core_tile`（`ULVT=0`）收于 `883 MHz`（PT 原位 `ULVT` ECO 实现 `1.00 GHz` 0 违例）；Wave 7+7.5 已压平主墙并净省 `−5.1k µm²`，Wave 7 16C Top DC 收口中 | 刷新 16C `core_tile` Top DC 基线与 `dc_baselines/main_blocks/`，结合 [EXP-119](exp/EXP-119-1p5g-deep-pipe-eval.md)/[EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 评估并推进 Wave 8 深流水 |

## 2. 验证、ISA 与 SoC 演进

| 方向 | 现状 / 依据 | 做完标准 |
|---|---|---|
| **RVA22 / RVA23 剩余标量扩展** | 批次 2 已合齐 ISA Tier-1、RVA22/23 轻量 9 扩展、`RVFI`、`act_gate`（164/164）与 `SPEC06-FP` 权威基线 | 按需落地 `Zicbom`/`Zicboz`、`Zfa`、`Zfhmin`、`Zihpm`+`Sscofpmf`、`Svpbmt`，逐步开放 `act_gate` 豁免项 |
| **SoC v2 外设与签核** | SoC v1 已打通双层 Full-AXI4、BootROM、SRAM、CLINT、PLIC、UART、SysCtrl | 接入 SD/DMA（`soc_ocsdc`）、`Zicbom` 缓存维护与 JTAG Debug，补齐 GLS 与 RTL-vs-Gate LEC |
| **门禁与 PMU 对齐补强** | `fm_gate` 84 项（最长 ~41 万拍）；已闭环 SVA 86 bind、`cec_check` 33/33、SBY 11/11 | 扩大常规 gate 长程序覆盖（`float_test` / `memory-stress`），补齐检查点窗口 `PMU_CMP=1` 对齐 |

## 3. 微架构演进与代码卫生

| 方向 | 现状 / 依据 | 做完标准 |
|---|---|---|
| **FP PRF 死口裁剪与 `FPRF=160` 分 Bank** | [EXP-121](exp/EXP-121-fp-prf-rw-sched.md)：`Port 15 fsrc3` 死口（0-cycle 省 `-1.48k µm²`）；`FPRF=160 + 2B×4R + 4B×2W_sh_2fpu` 获 `+8.1%~+9.1%` 浮点 IPC 且净面积更小 | 优先 Fast-Track 清理 `Port 15 fsrc3`，下波三仓同步落地 `FPRF=160` 分 Bank 读写 |
| **下一代 IPC 主攻与后端窗口 G1** | [EXP-120](exp/EXP-120-g1-window-ceilings-rr2.md) 上限：`IDEAL_L1D +37.1%` > `IDEAL_BPU +31.2%` > `IDEAL_LVP +7.9%` > `RF_AHEAD +0.98%`；`C-ROB 256×2 + PRF=384 + FTQ=96`（G1）宜随强 BPU 协同落地 | 优先推进 `rf_rec` 重定向断档（快赢）、不规则/指针预取、更强 BPU 与高置信 LVP，协同落地 G1 窗口 |
| **代码与文档卫生** | 存在少量历史注释与旧头副本 | 核对清理 `rtl/tb/core/platform/include/config.h`、`core_top.sv` / `axi_cpu_port_chan` / `fp_pkg` 过期注释与模块文档末尾“未核对”项 |
| **远期备选** | — | DCache S1/S2 携 `rob_ptr` 冲刷去 LDQ `epoch`；AMO 改 DCache 内读改写；PRF 定制 RF 宏（Phase 3）；RVV 1.0 向量扩展（暂缓） |
