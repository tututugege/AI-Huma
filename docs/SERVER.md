# 服务器与集群（`iprc-jump` + `eda` 集群）

## 1. 机器和分工

```text
iprc-jump（开发机，Ubuntu） ──▶ login-inband (<login-inband-ip>) ──▶ eda-04 ~ eda-10
```

| 机器 | 配置 | 用途 |
|---|---|---|
| `iprc-jump` | 9950X3D 16C/32T、60 GiB、1.8T NVMe | 轻载编辑、代码阅读、调度与评审；必要时短编译/静态打包（重编译与门禁优先上 `eda`） |
| `login-inband` | 集群登录节点 | 只做中转、看 NFS、分发任务；**不跑重任务** |
| `eda-04` ~ `eda-10` | `eda-04` 144C/1.5TB（Cascade Lake）、`eda-05` 72C、`eda-06..10` 各 256C（Sapphire Rapids） | Verilator 编译与门禁（`lint`/`eq_test`/`fm_gate`）、SPEC、DSE、长跑 RTL / Linux、Yosys / DC 综合；只有这几台挂 `/nfs_global`（`eda-01..03` 没有） |
| Mac | — | Homebrew `verilator` 5.052、`yosys` + yosys-slang（`~/personal/yosys-slang/build/slang.so`）；没有 PrimeTime / DC / TSMC 库 |

`iprc-jump` 的 `~/.ssh/config` 已配好免密：

```sshconfig
Host login-inband
    HostName <login-inband-ip>
    User houruyao
    IdentityFile ~/.ssh/id_ed25519
    ServerAliveInterval 30
    ControlMaster auto
    ControlPath ~/.ssh/control-%C
    ControlPersist 8h

Host eda-*
    User houruyao
    ProxyJump login-inband
    IdentityFile ~/.ssh/id_ed25519
    StrictHostKeyChecking accept-new
    ServerAliveInterval 30
    ControlMaster auto
    ControlPath ~/.ssh/control-%C
    ControlPersist 8h
```

## 2. NFS 目录（`/nfs_global/S/houruyao/`）

| 路径 | 内容 |
|---|---|
| `spec06_rv64gc/ckpt/<编号.程序>/ckpt_sp<id>_target<N>_warmup1.gz` | SPEC06 INT rv64gc 535 个 SimPoint 检查点（10M 预热 + 10M 测量），说明见该目录 `README.md` |
| `spec06_rv64gc/sp/<程序>.{points,weights,labels}` | SimPoint 编号与权重 |
| `spec06_rv64gc/tm/jobs95.txt` | 标准 386 点任务表（约 95% 权重） |
| `spec06_rv64gc/tm/bin/` | 各次构建的 trace-model |
| `spec06_rv64gc/tm/res_<tag>/` | 逐点结果（`.res`、`.pmu_*.csv`、`.log.gz`、`fail.txt`） |
| `spec06_rv64gc/tm/ds3cfg/configs/DDR4_8Gb_x8_3200.ini` | DRAMsim3 配置（运行时 `DS3_CONFIG` 传入） |
| `spec06_rv64gc/tm/cmp_ev5.py`、`agg_spec.py`、`*_one.sh` | 汇总与单点运行脚本（只在 NFS 上，不在仓库里） |
| `linux_ckpt_rv64gc/linux_j.bin` | OpenSBI + Linux 5.15 + rootfs，从复位到 `rv64 login:` 约 1.3 亿条指令 |
| `linux_ckpt_rv64gc/ck/ckpt_special_s01..s26_*.gz` | 每 5M 指令一个的 Linux 检查点（26 窗） |
| `linux_ckpt_rv64gc/tools/` | `ckpt2image.py`、`ckpt2stub.py`、`align_check.py`（已兼容 Python 3.6） |
| `lin38/a.out` | 静态 function-model（切检查点时必须显式传 `--image <img.bin>`） |
| `tools/oss-cad-suite/` | Yosys + yosys-slang |
| `tools/verilator-5.052/`、`tools/cxx_env/`、`tools/env_verilator.sh`、`tools/ccache/` | `eda` 原生 Verilator 5.052 + GCC 13.3.0 + Clang/LLVM 18.1.8 + lld + 20 GiB 共享 ccache + Python 3.11.18 一键环境（`-march=x86-64-v3`，`eda-04..10` 通用） |
| `tools/softfloat/softfloat.a`、`tools/fm-55affa0-x64c1/`、`tools/progs_rv64gc/` | Linux x86-64 RISC-V SoftFloat、预编译可移植 `librefcpu.a`（`FM_REV=55affa0`）、预同步 66 个 `build/progs` 缓存 |
| `tools/spike/bin/{spike,fm_spike64}` | 静态 Spike 和带 `--diff` 的 function-model |
| `fast_ppa_eval/`、`smic12_sram_db/`（旧归档 `dc28_*/`、`tsmc28_sram_db/`） | 快速 PPA 基线（默认 SMIC 12nm）、SMIC12 SRAM 库（不拷离集群） |
| `rv32imab_ckpt*/` | 旧 rv32 检查点（`rv32-legacy` 用） |

结果写回 NFS，不留在节点 `/tmp`（节点重启会清空）。

## 3. 给 `eda` 编二进制

- `iprc-jump` 是 Zen 5，`eda` 是 Cascade Lake、glibc 更旧：用 `-march=x86-64-v3 -mtune=generic` 并**静态链接**，或在 `eda` 节点上直接编译。
- trace-model：`make -j16 BUILD_DIR=build_eda EXTRA_CXXFLAGS="-march=x86-64-v3 -mtune=generic" LDFLAGS="-static -lz -lstdc++fs"`，拷到 `spec06_rv64gc/tm/bin/<名字>`。
- `core_tb`（RTL Linux 用）：`THREADS=8 bash scripts/build_soc64_linux.sh $PWD/build/core64lin`，再在 `obj/` 下静态链接：`g++ -static -pthread core_tb.o fp_dpi.o verilated.o verilated_threads.o [verilated_dpi.o] Vsoc_top__ALL.a ../SimDDR.o ../PhysMemory.o "$FMDIR/librefcpu.a" "$FMDIR/lib/softfloat/softfloat.a" "$DS3_LIB" -lz -lpthread -latomic -o ../core_tb_static`（多线程静态链接需 `-Wl,--whole-archive -lpthread -Wl,--no-whole-archive`）。
- `iprc-jump` 上跑 Verilator 前先 `export PATH="$HOME/rv64spec/verilator_src/bin:$PATH"`（系统的 5.020 编不过）。
- `eda` 系统默认 `python3` 是 3.6（脚本不用 `:=`、`match`）；`source /nfs_global/S/houruyao/tools/env_verilator.sh` 后切换到 Python 3.11.18。

### 3.1 在 `eda` 集群上直接跑 Verilator 编译、`lint`、`eq_test` 与 `fm_gate`

> **推荐一键入口**：日常门禁直接使用 `scripts/agent_flow/eda_run_gate.sh`（自动挑空闲 `sim` 节点加锁、同步到统一 `/tmp/ai_huma_gate_work` 保持 `ccache` 100% 命中、并行跑 `lint` + 8 线程 LPT 排序 `fm_gate`、轮询分片跑 3 机 Linux 26 窗并自动释放锁，用法见 [scripts/agent_flow/README.md](../scripts/agent_flow/README.md)）。以下为手动调试参考：

1. **先加 `sim` 锁**（严禁与综合同机混跑，`trap` 保证释放）：

```bash
NODE=$(bash scripts/agent_flow/eda_lock.sh pick --kind sim --min-avail-gb 100)
bash scripts/agent_flow/eda_lock.sh acquire --host "$NODE" --kind sim --tag <job_tag>
# 结束后务必释放：bash scripts/agent_flow/eda_lock.sh release --host "$NODE" --tag <job_tag>
```

2. **同步代码到节点本地 `/tmp/<work>` 并加载环境**（构建过程走本地磁盘与本地 `CCACHE_TEMPDIR=/tmp/ccache_tmp_$USER`，缓存对象共享于 NFS `CCACHE_DIR=/nfs_global/S/houruyao/tools/ccache`、`20G`、`CCACHE_NOHASHDIR=1`、`CCACHE_BASEDIR=/tmp`、`CCACHE_SLOPPINESS=pch_defines,time_macros,include_file_mtime,include_file_ctime`；跨 worktree 复用同一 `TM_DIR`/`DS3_DIR` 或统一 `/tmp` 目录前缀可避免 `-DDS3_CFG_PATH` 宏变化导致 PCH 失效）：

```bash
ssh "$NODE" '
set -euo pipefail
source /nfs_global/S/houruyao/tools/env_verilator.sh
cd /tmp/<work>/rtl

# 注意：function-model 55affa0 提交的是 macOS arm64 softfloat.a，Linux 首次构建必须先放入预编好的 fm 缓存（或覆盖 $SOFTFLOAT_A）
mkdir -p build
cp -a /nfs_global/S/houruyao/tools/fm-55affa0-x64c1 build/fm-55affa0-x64c1

# 1) 全量 lint（含 lint_chip / lint_soc）
LINT_JOBS=32 bash scripts/lint.sh

# 2) 原语/模块等价测试
make prims

# 3) 推荐极速组合：编译 8 线程 FM+SVA+ASSERT+XINIT core_tb（--verilate-jobs 16 + --build-jobs 64，跨 eda-04..10 通用）
#    （已验证 FmCheck 在 eval() 屏障外主线程串行执行、fp_dpi.cpp 带 g_sf_mtx 锁，多线程 100% 线程安全）
SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1 SOC_XINIT_UNIQUE=1 JOBS=64 \
  CORE_VOPT="--threads 8 --verilate-jobs 16" \
  CORE_COPT="-O2 -march=x86-64-v3 -mtune=generic" \
  CORE_OUT="$PWD/build/core_fm_sva_t8" bash tb/core/build.sh

# 4) 78 测 fm_gate（8 线程 core_tb + JOBS=24，直接复用 NFS 缓存 progs；~46.7s 完成，相比单线程提速 6.68×）
JOBS=24 TTG_PROGS=/nfs_global/S/houruyao/tools/progs_rv64gc \
  bash scripts/fm_gate.sh "$PWD/build/core_fm_sva_t8/obj/core_tb" /tmp/<work>/fm_gate_out

# 5) 8 线程 Linux core_tb（已通过 LD_RUN_PATH 嵌入 /nfs_global/S/houruyao/tools/cxx_env/lib，无需 -static 即可在 eda-04..10 直接运行）
THREADS=8 JOBS=64 CORE_COPT="-O2 -march=x86-64-v3 -mtune=generic" \
  bash scripts/build_soc64_linux.sh "$PWD/build/core64lin_t8"
'
```

3. **实测耗时参考（`eda-06`，256C Xeon Gold 6448H，Verilator 5.052 + GCC 13.3.0 + Clang 18.1.8 + 共享 NFS ccache）**：

| 任务 | 并发度 / 参数 | 实测墙钟耗时 | 结果 / 命中率 |
|---|---|---|---|
| `scripts/lint.sh`（41 目录 + `lint_chip` + `lint_soc`） | `LINT_JOBS=32` | **130.5 s**（受单线程整片 `lint_soc` 下界约束） | 0 warnings/errors |
| `tb/core/build.sh`（FM+SVA+ASSERT+XINIT，单线程，冷 ccache） | `JOBS=64`（中载/重载） | **152.2 s**（冷本地）/ **310.0 s**（节点负载 158，verilate 209.9s + cxx 96.0s） | 0/140 命中 |
| `tb/core/build.sh`（FM+SVA+ASSERT+XINIT，热 ccache） | `--verilate-jobs 1` vs `16` vs `32` vs `64`（`JOBS=64`） | **133.8 s** / **111.8 s** / **106.3 s** / **109.5 s**（C++ 编译+链接 **3.2–4.3 s**；改 1 `.sv` 热编 **112.7 s**） | **140/140（100% Direct 命中）**（跨不同 `TM_DIR` 时因 `-DDS3_CFG_PATH` 改变 PCH 仅命中 5/140，建议统一 `TM_DIR`/`DS3_DIR`） |
| `tb/core/build.sh`（FM+SVA+ASSERT+XINIT，**`--threads 8`**，冷 ccache） | `JOBS=64` + `--verilate-jobs 16` | **146.2 s**（verilate 103.1s + cxx 41.2s + skipmask 2.0s） | 0/142 首次填充共享 ccache |
| `scripts/fm_gate.sh`（78 测，全开 FM+SVA+ASSERT+XINIT，单线程） | `THREADS=1`, `JOBS=48` | **312.4 s** | 78/78 PASS，0 周期差异 |
| `scripts/fm_gate.sh`（78 测，全开 FM+SVA+ASSERT+XINIT，**8 线程**） | `THREADS=8`, `JOBS=24` | **46.7 s**（**6.68× 加速**；Top 5 长尾：`pf-stress` 43.0s、`coremark` 32.0s、`timer-mmio` 29.0s、`memory-stress-small` 28.0s、`itt-dispatch` 19.0s） | **78/78 PASS，0 周期差异**，0 FM/SVA 异常 |
| `scripts/build_soc64_linux.sh`（`THREADS=8`） | `JOBS=64` | **141.5 s** | `core_tb` 可独立运行 |
| `scripts/build_progs.sh`（原生 LLVM 18 编 66 个裸机测） | 串行 | **15.9 s** | 66/66，与 `iprc-jump` 逐拍一致 |

`iprc-jump` 本机路径：Linux 镜像 `~/rv64spec/linux_j.bin`；Spike `~/rv64spec/riscv-isa-sim/`；riscv-tests `~/qimeng1-serial-regression/source/baremetal/riscv-tests`。

## 4. 跑 SPEC

1. **先查有没有现成结果**：`MAIN_RECORDS.md`、`EXPLORATION.md`、NFS `res_*`；有就引用。
2. **挑节点**（并行查 `eda-04..10` 的负载和空闲内存）：

```bash
ssh -o ConnectTimeout=5 -o BatchMode=yes login-inband 'for n in eda-04 eda-05 eda-06 eda-07 eda-08 eda-09 eda-10; do
  (out=$(ssh -n -o ConnectTimeout=3 -o BatchMode=yes $n "uptime | sed \"s/.*load average/load/\" | tr -d \"\n\"; free -g | awk \"NR==2{printf \\\" avail=%sG\\\", \\\$7}\"" 2>/dev/null) || out="unreachable"
   echo "$n: $out") &
done; wait' | sort
```

3. **单点口径**：`--mode ckpt --restore-stub <stub> -c 10000000 <ckpt.gz>`（`*nowarmup*` 点加 `-w 0`）；`PMU=1`、`PMU_OUT` 指向结果目录、`DS3_CONFIG=<ini>`、`DS3_OUT` 指向节点本地 `/tmp/<tag>_ds3out_$$`（用完删）。`mcf` / `gcc` 单进程约 3 GB，按空闲内存给并发数。
4. **分片后台启动和查进度**（最慢的点排前面，如 `mcf`）：

```bash
ssh eda-06 'cd /nfs_global/S/houruyao/spec06_rv64gc/tm && (setsid nohup sh -c "xargs -P 32 -L 1 bash ./<run_one>.sh < <jobs_part>" > <tag>_eda06.log 2>&1 < /dev/null &)'
ssh login-inband 'cd /nfs_global/S/houruyao/spec06_rv64gc/tm && find res_<tag> -name "*.res" | wc -l; [ -f res_<tag>/fail.txt ] && wc -l res_<tag>/fail.txt'
```

5. **算分**：程序内 `CPI = Σ w_i' × (周期_i / 指令_i)`（权重在有结果的点上重新归一），`IPC = 1 / CPI`，不对 IPC 直接加权；12 个程序的加速比取几何平均（`tm/cmp_ev5.py`）。386 点几何平均比 `main` 低 1% 以上要查清原因。

## 5. Linux 和综合

- **Linux 26 窗**：`rtl/scripts/linux_segments_cmp.sh <core_tb> <模拟器> <检查点目录> <输出目录>`，`SEGS="s03 s07"` 选窗；RTL 与模型都要传 `DS3_CONFIG`、各自独立的 `DS3_OUT`。`core_tb` 可用 `SOC_TB_MAX_INSTS=<N>` 按提交指令数停机。
- **完整 Linux**：`rtl/scripts/linux_gate.sh`（8 线程静态 `core_tb`）。
- **Yosys**（`eda` 上）：`export PATH=/nfs_global/S/houruyao/tools/oss-cad-suite/bin:$PATH`，`SLANG=/nfs_global/S/houruyao/tools/oss-cad-suite/share/yosys/plugins/slang.so`。
- **DC / PrimeTime（默认 SMIC 12nm 9T）**：`source /eda-tools/modulefiles/init.sh && export PATH="/eda-tools/synopsys/syn/W-2024.09-SP2/bin:/eda-tools/synopsys/prime/W-2024.09-SP2/bin:$PATH"`；默认工艺库为 **SMIC 12nm 9T**（2026 Q2 PDK，角 `ssg_v0p72_-40c_ccs`，标准组合 `RVT + LVT`，可选 `SMIC12_ULVT=1`）：
  - DC/PT `.db` 目录：`/share/personal/S/sunfengye/smic12/SMIC12_PDK/2026_Q2/9T_std_cell/`（`scc12nsfe_90sdb_9tc20_{rvt,lvt,ulvt}_ssg_v0p72_-40c_ccs.db`）；
  - Yosys Tier 1 精简 NLDM `.lib`：`/nfs_global/S/houruyao/fast_ppa_eval/smic12_lib/scc12nsfe_90sdb_9tc20_lvt_ssg_v0p72_-40c_nldm.lib`（源自 `/share/personal/S/chengshuyao/SMIC12_PDK/2026_Q2/9T_std_cell/SCC12NSFE_90SDB_9TC20_LVT_V1P0F/Liberty/0.8v/`，剥离 CCS 波形供 Yosys/ABC 映射，PrimeTime 仍直接读原版完整 CCS `.db`）；
  - SMIC 12nm VMC 内存编译器文档与配置：`/share/personal/S/sunfengye/smic12/memory-compiler-guide/`（引擎 `/eda-tools/software/synopsys/embedit/W-2024.09-SP1/bin/vmc`，1RW 库 `/eda-tools/synopsys/MemoryCompiler/SMIC12SFE/memory/v-comp_sm12n0c41p11sadcl02ms/v-comp_sm12n0c41p11sadcl02ms`）；
  - 快速 PPA 统一入口：`rtl/scripts/fast_ppa.sh --tier 0|1|2a|2b|2c --mod <模块> --host eda-XX`（已默认使用 SMIC 12nm）：
    - **粗筛/面积**：`--tier 0|1`（不用于精细关键路径判据）；
    - **日常精细抠时序主力（Tier 2c + Tier 2b `--pt-only`）**：先从带接缝基线 `.ddc` 跑 `rtl/scripts/extract_char.tcl` + `extract_paths.tcl`（~2 min），再跑 `--tier 2c`（4 核标准 `compile_ultra`，**不加 `--fast`/`-no_design_rule`**，强制 `CHAR_TCL_MISSES=0`），最后用 `--tier 2b --base-ddc <基线.ddc> --replace <设计>:<新.ddc> --pt-only` 跑 ~3 min 全局 PrimeTime CCS STA；
    - **全量签核 + 基线刷新**：夜间 `dc-ultra`（对关键子模块设 `set_ungroup false` 保留接缝）。
- **多 Agent 集群防撞车锁**：同一节点上综合不和 Verilator 同时跑；综合最多 2 个并行，大模块一次 1 个（WORKFLOW 7.5）。所有集群重任务统一经 `scripts/agent_flow/eda_lock.sh`（`pick` / `acquire` / `release` / `status`，锁位于 `/nfs_global/S/houruyao/locks/`，默认全集群 DC 并发上限 `EDA_MAX_DC_JOBS=4`）申请节点槽位。

## 6. 每晚回归

由 `iprc-jump` 上的 cron 触发，规则见 WORKFLOW 第 8 节；脚本和 crontab 写在 `scripts/nightly/`（待写）后在这里补用法。
