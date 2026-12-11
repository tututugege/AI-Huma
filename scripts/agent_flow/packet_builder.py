#!/usr/bin/env python3
"""
packet_builder.py - Objective evidence packet builder for Reviewer (Codex) gate reviews (G1/G2/G3).

Invoked by Coordinator to harvest tamper-evident facts directly from git diffs, DC/PT QoR &
paths_top.json, SPEC06 summaries, and gate logs without bloating Coordinator context.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(65536)
            if not b:
                break
            h.update(b)
    return h.hexdigest()[:12]


def run_cmd(cmd, cwd=None):
    p = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    return p.returncode, p.stdout.strip(), p.stderr.strip()


def git_diff_summary(repo_dir, base_ref):
    if not os.path.isdir(repo_dir):
        return {"exists": False}
    rc, head, _ = run_cmd(["git", "rev-parse", "--short", "HEAD"], cwd=repo_dir)
    rc2, branch, _ = run_cmd(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=repo_dir)
    # Include both committed delta vs base_ref and uncommitted working tree changes
    _, stat_committed, _ = run_cmd(["git", "diff", "--stat", base_ref + "..HEAD"], cwd=repo_dir)
    _, stat_wt, _ = run_cmd(["git", "diff", "--stat"], cwd=repo_dir)
    _, files_committed, _ = run_cmd(["git", "diff", "--name-only", base_ref + "..HEAD"], cwd=repo_dir)
    _, files_wt, _ = run_cmd(["git", "diff", "--name-only"], cwd=repo_dir)
    files = sorted(set([x for x in (files_committed.splitlines() + files_wt.splitlines()) if x.strip()]))
    return {
        "exists": True,
        "head": head,
        "branch": branch,
        "changed_files": files,
        "stat_committed": stat_committed,
        "stat_wt": stat_wt,
        "is_clean_vs_base": len(files) == 0,
    }


def parse_dc_qor(qor_path):
    if not qor_path or not os.path.isfile(qor_path):
        return None
    txt = open(qor_path, "r", errors="replace").read()
    def grab(pat):
        m = re.search(pat, txt)
        return m.group(1).strip() if m else "N/A"
    return {
        "path": qor_path,
        "sha": sha256_file(qor_path),
        "cpl": grab(r"Critical Path Length:\s*([0-9.\-]+)"),
        "wns": grab(r"Critical Path Slack:\s*([0-9.\-]+)"),
        "tns": grab(r"Total Negative Slack:\s*([0-9.\-]+)"),
        "viol_paths": grab(r"No\. of Violating Paths:\s*([0-9]+)"),
        "leaf_cells": grab(r"Leaf Cell Count:\s*([0-9]+)"),
        "comb_area": grab(r"Combinational Area:\s*([0-9.]+)"),
        "seq_area": grab(r"Noncombinational Area:\s*([0-9.]+)"),
        "macro_area": grab(r"Macro/Black Box Area:\s*([0-9.]+)"),
        "cell_area": grab(r"Cell Area:\s*([0-9.]+)"),
    }


def parse_paths_json(json_path, top_n=5):
    if not json_path or not os.path.isfile(json_path):
        return None
    with open(json_path, "r", errors="replace") as f:
        data = json.load(f)
    return {
        "path": json_path,
        "sha": sha256_file(json_path),
        "design": data.get("design", "?"),
        "hotspots": data.get("hotspots", [])[:top_n],
        "top_paths": data.get("paths", [])[:top_n],
    }


def main():
    ap = argparse.ArgumentParser(description="Build objective Codex review packet")
    ap.add_argument("--gate", required=True, choices=["G1", "G2", "G3"])
    ap.add_argument("--title", required=True, help="Short EXP/change title")
    ap.add_argument("--root", default=".", help="AI-Huma root directory")
    ap.add_argument("--base-ref", default="main", help="Git base ref for diffing submodules")
    ap.add_argument("--rtl-dir", default=None, help="Override rtl worktree path")
    ap.add_argument("--tm-dir", default=None, help="Override trace-model worktree path")
    ap.add_argument("--fm-dir", default=None, help="Override function-model worktree path")
    ap.add_argument("--design-notes", default=None, help="Path to markdown with intent & self-confessed risks")
    ap.add_argument("--spec-summary", default=None, help="Path to SPEC06 cmp_ev5 / agg text output")
    ap.add_argument("--gate-log", action="append", default=[], help="name=path pairs for gate logs (repeatable)")
    ap.add_argument("--base-qor", default=None, help="Baseline DC qor.rpt for apples-to-apples comparison")
    ap.add_argument("--new-qor", default=None, help="New DC qor.rpt")
    ap.add_argument("--char-summary", default=None, help="Tier 2c timing_summary.txt (checked for CHAR_TCL_MISSES)")
    ap.add_argument("--base-paths-json", default=None, help="Baseline white-box paths_top.json")
    ap.add_argument("--new-paths-json", default=None, help="New white-box paths_top.json")
    ap.add_argument("--prev-verdict", default=None, help="Previous Codex verdict JSON if this is round 2 revision")
    ap.add_argument("--out", required=True, help="Output review_packet.md path")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    fm_dir = os.path.abspath(args.fm_dir) if args.fm_dir else os.path.join(root, "function-model")
    tm_dir = os.path.abspath(args.tm_dir) if args.tm_dir else os.path.join(root, "trace-model")
    rtl_dir = os.path.abspath(args.rtl_dir) if args.rtl_dir else os.path.join(root, "rtl")

    fm_g = git_diff_summary(fm_dir, args.base_ref)
    tm_g = git_diff_summary(tm_dir, args.base_ref)
    rtl_g = git_diff_summary(rtl_dir, args.base_ref)

    lines = []
    lines.append("# Reviewer 审查呈批件（Review Packet）")
    lines.append("")
    lines.append("- **闸门**: `%s`" % args.gate)
    lines.append("- **议题**: %s" % args.title)
    lines.append("- **生成时间**: %s" % datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    lines.append("- **三仓改动概况（脚本直采，防手抄）**:")
    lines.append("  - `function-model` (%s @ `%s`): %s" % (
        fm_g.get("branch", "?"), fm_g.get("head", "?"),
        "**0 行改动**" if fm_g.get("is_clean_vs_base") else "%d 个文件改动" % len(fm_g.get("changed_files", []))
    ))
    lines.append("  - `trace-model` (%s @ `%s`): %s" % (
        tm_g.get("branch", "?"), tm_g.get("head", "?"),
        "**0 行改动**" if tm_g.get("is_clean_vs_base") else "%d 个文件改动" % len(tm_g.get("changed_files", []))
    ))
    lines.append("  - `rtl` (%s @ `%s`): %s" % (
        rtl_g.get("branch", "?"), rtl_g.get("head", "?"),
        "**0 行改动**" if rtl_g.get("is_clean_vs_base") else "%d 个文件改动" % len(rtl_g.get("changed_files", []))
    ))
    fast_track_pre = (
        args.gate == "G3"
        and fm_g.get("is_clean_vs_base", False)
        and tm_g.get("is_clean_vs_base", False)
        and not rtl_g.get("is_clean_vs_base", True)
    )
    lines.append("- **Fast-Track 前置条件（仅 RTL 变动，TM/FM 零改动）**: `%s`" % ("CANDIDATE" if fast_track_pre else "NO (Ready-to-Merge)"))
    lines.append("")

    if args.prev_verdict and os.path.isfile(args.prev_verdict):
        lines.append("## 0. 上一轮 Codex 裁决与整改核对（Round 2）")
        lines.append("- 上轮裁决文件: `%s` (sha256: `%s`)" % (args.prev_verdict, sha256_file(args.prev_verdict)))
        lines.append("```json")
        lines.append(open(args.prev_verdict, "r", errors="replace").read().strip())
        lines.append("```")
        lines.append("")

    lines.append("## 1. 设计说明与 Worker 自我风险坦白书")
    if args.design_notes and os.path.isfile(args.design_notes):
        lines.append(open(args.design_notes, "r", errors="replace").read().strip())
    else:
        lines.append("*(警告：未提供 `--design-notes`，请从严审查)*")
    lines.append("")

    lines.append("## 2. 客观代码变更清单（`git diff --stat`）")
    for label, g, d in [("function-model", fm_g, fm_dir), ("trace-model", tm_g, tm_dir), ("rtl", rtl_g, rtl_dir)]:
        if not g.get("is_clean_vs_base", True):
            lines.append("### `%s` (`%s`)" % (label, d))
            lines.append("```text")
            if g.get("stat_committed"):
                lines.append("[Committed vs %s]\n%s" % (args.base_ref, g["stat_committed"]))
            if g.get("stat_wt"):
                lines.append("[Working Tree]\n%s" % g["stat_wt"])
            lines.append("```")
            lines.append("核心变动文件路径（供按需精准抽查）：")
            for f in g.get("changed_files", [])[:30]:
                lines.append("- `%s/%s`" % (d, f))
            lines.append("")

    lines.append("## 3. SMIC 12nm 真实 DC 关键路径与面积对比（脚本直采）")
    bq = parse_dc_qor(args.base_qor)
    nq = parse_dc_qor(args.new_qor)
    if args.char_summary and os.path.isfile(args.char_summary):
        cs_txt = open(args.char_summary, "r", errors="replace").read().strip()
        m = re.search(r"CHAR_TCL_MISSES=(\d+)", cs_txt)
        misses = m.group(1) if m else "MISSING"
        lines.append("- Tier 2c 约束校验: **`CHAR_TCL_MISSES=%s`** (`%s`, sha256: `%s`)" % (
            misses, args.char_summary, sha256_file(args.char_summary)))
    if bq or nq:
        lines.append("| 指标 | Baseline DC | New DC | 变化说明 |")
        lines.append("|---|---:|---:|---|")
        def fmt_delta(b_val, n_val):
            try:
                d = float(n_val) - float(b_val)
                return "%+.4f" % d
            except Exception:
                return "—"
        for k, name in [
            ("wns", "WNS (ns, 越大越好)"),
            ("cpl", "CPL (ns, 越小越好)"),
            ("tns", "TNS (ns)"),
            ("viol_paths", "Violating Paths"),
            ("cell_area", "Total Cell Area (um^2)"),
            ("comb_area", "Comb Area (um^2)"),
            ("seq_area", "Seq Area (um^2)"),
            ("macro_area", "Macro Area (um^2)"),
            ("leaf_cells", "Leaf Cells"),
        ]:
            bv = bq[k] if bq else "N/A"
            nv = nq[k] if nq else "N/A"
            lines.append("| %s | `%s` | `%s` | `%s` |" % (name, bv, nv, fmt_delta(bv, nv)))
        if bq:
            lines.append("- Baseline QoR: `%s` (sha256: `%s`)" % (bq["path"], bq["sha"]))
        if nq:
            lines.append("- New QoR: `%s` (sha256: `%s`)" % (nq["path"], nq["sha"]))
    else:
        lines.append("*(未提供 DC QoR 报告；若为 G3 审查，须拒绝放行)*")
    lines.append("")

    bp = parse_paths_json(args.base_paths_json)
    np = parse_paths_json(args.new_paths_json)
    if bp or np:
        lines.append("### 白盒 Top 关键路径热点（`paths_top.json`）")
        for lbl, pj in [("Baseline", bp), ("New", np)]:
            if not pj:
                continue
            lines.append("- **%s** (`%s`, sha256: `%s`):" % (lbl, pj["path"], pj["sha"]))
            for h in pj["hotspots"]:
                lines.append("  - `%s`: worst_slack=`%.4f ns`, levels=`%d`, count=`%d`" % (
                    h["pair"], h["worst_slack"], h["worst_levels"], h["count"]))
        lines.append("")

    if args.spec_summary and os.path.isfile(args.spec_summary):
        lines.append("## 4. SPEC06 386 实测汇总（脚本直采）")
        lines.append("- 来源: `%s` (sha256: `%s`)" % (args.spec_summary, sha256_file(args.spec_summary)))
        lines.append("```text")
        lines.append("\n".join(open(args.spec_summary, "r", errors="replace").read().splitlines()[:60]))
        lines.append("```")
        lines.append("")

    lines.append("## 5. 门禁验证日志摘要")
    if args.gate_log:
        for item in args.gate_log:
            if "=" in item:
                gname, gpath = item.split("=", 1)
            else:
                gname, gpath = os.path.basename(item), item
            if os.path.isfile(gpath):
                tail = "\n".join(open(gpath, "r", errors="replace").read().splitlines()[-15:])
                lines.append("### %s (`%s`, sha256: `%s`)" % (gname, gpath, sha256_file(gpath)))
                lines.append("```text")
                lines.append(tail)
                lines.append("```")
            else:
                lines.append("- **MISSING GATE LOG**: `%s` (`%s`)" % (gname, gpath))
    else:
        lines.append("*(未附带门禁日志)*")
    lines.append("")

    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w") as f:
        f.write("\n".join(lines) + "\n")
    print("PACKET_BUILT out=%s lines=%d" % (args.out, len(lines)))


if __name__ == "__main__":
    main()
