# `scripts/agent_flow/` 工具总览

本目录集中存放 **方案 C 多 Agent 协作与 `eda` 集群自动化** 的全部入口脚本（主仓库根下其余仅保留文档检查 `scripts/doc_lint.py` 与 PPA 估算 `scripts/ppa_est.py`）。

## 1. 脚本职责表（按执行顺序）

| 步骤 | 脚本 | 运行位置 | 职责 |
|---|---|---|---|
| **1. 节点锁** | `eda_lock.sh` | `iprc-jump` / `eda` | NFS 节点互斥锁与空闲选机（`sim` vs `synth` 互斥、`big_synth` 独占、`small_synth` 单机≤2、全集群 DC≤4、支持 `--exclude` 多机分片） |
| **2. 一键门禁** | `eda_run_gate.sh` | `iprc-jump` → `eda` (256C) | 统管 `doc_lint`、`lint`、`fm_gate`（8 线程 + 共享 `ccache` **46.7s**）、`linux26`（自动 3 机分片）全流程，自动申请/释放锁、落盘标准化日志与候选 SHA 元数据 |
| **3. 真 DC/PT** | `rtl/scripts/fast_ppa.sh` | `eda` (经 `eda_lock.sh`) | Tier 2c（4 核标准 `compile_ultra` + `*_char.tcl`）与 Tier 2b `--pt-only`（~3 min `.ddc` 换血全局 STA）+ 白盒 `paths_top.json` |
| **4. 证据打包** | `packet_builder.py` | `iprc-jump` (Coordinator) | 直采三仓候选 SHA、工作树洁净度、内嵌 unified `git diff`、DC QoR/`--extra-qor`/`paths_top.json`（含 Top 起终点）与门禁日志，生成自包含 `review_packet.md` |
| **5. 终审放行** | `call_codex_review.sh` | `iprc-jump` (Coordinator) | 串行调用只读 Codex Reviewer（`G2` / `G3`），强制 JSON Schema 裁决，含 2 轮熔断（`exit 76`）与限额暂停（`exit 75`） |

## 2. 常用一键命令

```bash
# 查看集群锁状态
bash scripts/agent_flow/eda_lock.sh status

# 在 256 核 eda 上一键跑全套门禁（自动挑机、加锁、清 /tmp、释放锁）
bash scripts/agent_flow/eda_run_gate.sh \
  --rtl-dir /home/houruyao/AI-Huma/rtl-<mod> \
  --out-dir /home/houruyao/AI-Huma/tmp/worker_<mod> \
  --gates doc_lint,lint,fm_gate,linux26

# Coordinator 打包自包含呈批件并送 Codex G3
python3 scripts/agent_flow/packet_builder.py \
  --gate G3 --title "<title>" \
  --rtl-dir /home/houruyao/AI-Huma/rtl-<mod> \
  --design-notes tmp/worker_<mod>/design_notes.md \
  --gate-log lint=tmp/worker_<mod>/lint.log \
  --gate-log eq_test=tmp/worker_<mod>/eq_test.log \
  --gate-log fm_gate=tmp/worker_<mod>/fm_gate.log \
  --gate-log linux26=tmp/worker_<mod>/linux26.log \
  --gate-log doc_lint=tmp/worker_<mod>/doc_lint.log \
  --base-qor tmp/worker_<mod>/dc_base/qor.rpt \
  --new-qor tmp/worker_<mod>/dc_new/qor.rpt \
  --char-summary tmp/worker_<mod>/dc_new/timing_summary.txt \
  --base-paths-json tmp/worker_<mod>/dc_base/paths_top.json \
  --new-paths-json tmp/worker_<mod>/dc_new/paths_top.json \
  --out tmp/review_<mod>/review_packet_r1.md

bash scripts/agent_flow/call_codex_review.sh \
  --gate G3 \
  --packet tmp/review_<mod>/review_packet_r1.md \
  --out-dir tmp/review_<mod>/r1 \
  --round 1
```

## 3. 证据目录约定（`tmp/worker_<mod>/`）

保持 `tmp/worker_<mod>/` 顶层只放标准化交付物，临时调试日志放 `scratch/`：
- `design_notes.md`、`gate_meta.txt`
- `doc_lint.log`、`lint.log`、`eq_test.log`、`fm_gate.log`、`linux26.log`
- `dc_base/`、`dc_new/`（各含 `qor.rpt`、`timing_summary.txt`、`timing_reg2reg.rpt`、`area.rpt`、`paths_top.json`）
