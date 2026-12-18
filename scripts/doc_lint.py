#!/usr/bin/env python3
"""Lightweight documentation hygiene linter for AI-Huma.

Checks:
  1. Broken relative markdown links across living docs
  2. Stale/deleted keywords lingering in living docs (excludes archive/, LOG.md, MAIN_RECORDS.md, EXPLORATION.md,
     docs/exp/EXP-*.md and rtl/docs/modules/). A line is skipped when it says the name is gone (HISTORICAL_NOTE_RE),
     and so is every line under a heading that does (e.g. the "已删除" sections of trace-model/docs/ENV_VARS.md).
  3. Oversized living docs (> 450 lines) that may need splitting/archiving
  4. TMA freshness: docs/PMU.md §7 EXP-xxx must match the latest SPEC06 386-point EXP-xxx in docs/MAIN_RECORDS.md
Not checked: paths and names inside `code spans` (only the explicit STALE_PATTERNS below), counts, section numbers.
"""
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

LIVING_DIRS = [
    "docs",
    "rtl/docs",
    "rtl/scripts",
    "rtl/sva",
    "rtl/tools/fuzz",
    "trace-model/docs",
    "function-model/docs",
    ".agents",
]

# Single living files outside LIVING_DIRS
LIVING_FILES = [
    "README.md",
    "GEMINI.md",
    "trace-model/README.md",
    "rtl/README.md",
    "function-model/README.md",
]

# Historical / append-only files exempt from stale-keyword and size checks
EXEMPT_STALE = {
    "docs/LOG.md",
    "docs/MAIN_RECORDS.md",
    "docs/EXPLORATION.md",
    "rtl/docs/deviations.md",
    "rtl/docs/09-synthesis-report.md",
}
EXEMPT_STALE_RE = re.compile(r"^docs/exp/EXP-\d+.*\.md$")   # per-experiment records are append-only history

# The 20 front-end switches removed on exp/fe-2ahead (2026-11-28) plus the EXP-051 ones (2026-11-21)
_FE_DELETED = (
    "FE_PRED_ARCH|FE_AH_MODE|FE_SINGLE_PRED|FE_BPU_S3|FE_FAST_OVR|FE_TRAIN_LAT|FE_S2_SUP_TAGE|FE_AH_EX_TAGE|FE_AH_WAYS|"
    "FE_ATAGE_N|FE_AH_CUR_TAG|FE_AH_SEC_TAG|FE_AH_SELF0|FE_ITT_CFG|FE_UFTB_N|FE_UFTB_FAST_FILL|FE_NO_WRB|FE_AFTB_N|"
    "FE_AFTB_W|FE_ICACHE_PIPE|FE_PAIR|FE_IPF|FE_IPF_LAT"
)

STALE_PATTERNS = [
    (r"\bLSU_PIPE_NOWD\b", "deleted env var LSU_PIPE_NOWD (default config now equals RTL)"),
    (r"\bROB_COMPACT\b", "deleted switch ROB_COMPACT (compact ROB is now the only ROB)"),
    (r"\b(?:\d{1,3}\.){3}\d{1,3}\b", "hardcoded IPv4 address (use SSH alias instead)"),
    (r"\b(" + _FE_DELETED + r")\b", "deleted trace-model FE_* switch (fe-2ahead / EXP-051)"),
    (r"\bME_CHECK\b", "deleted env var ME_CHECK (2026-11-16)"),
    (r"\bBPO_LOOP\b", "deleted loop predictor switch BPO_LOOP (2026-11-16)"),
    (r"\bBPU_S2_TAGE_BASE\b", "removed SRAM (single-set BPU, SRAM reset sweep)"),
    (r"\bbpu_ub_track|\bbpu_updq\b|\bbpu_ub_look\b|\bbpu_ftb_tage\.sv", "deleted BPU RTL file"),
    (r"gen_backtop\.py|gen_soc_top\.py", "deleted RTL generator (back_top / soc_top are hand-maintained)"),
    (r"-Wno-UNOPTFLAT", "-Wno-UNOPTFLAT was removed from every lint / build script (2026-11-28)"),
    (r"本机未(安)?装 ?Yosys", "Yosys + yosys-slang are installed on the Mac (only headless Linux dev hosts lack one)"),
    (r"SOC_FM=1[^`]*tb/soc/build\.sh|fm_gate\.sh[^`]*obj/soc_tb\b", "the per-commit FM testbench is tb/core/build.sh -> obj/core_tb"),
    (r"trace-model-pmu/", "old worktree path (now trace-model/scripts/pmu/)"),
    (r"27 ?窗", "the Linux checkpoint library has 26 windows (s01..s26)"),
    (r"\bfleet\.sh\b", "decommissioned fleet.sh flow"),
]

LINK_RE = re.compile(r"\[[^\]]*\]\(([^)]+)\)")
CODE_SPAN_RE = re.compile(r"`[^`]*`")
# Explicit "this is gone / history" markers only (a bare 原 / 曾 also matched 原因 / 原理 / 原则 and hid real hits)
HISTORICAL_NOTE_RE = re.compile(r"删除|删掉|删去|去掉|已停用|已退役|已作废|并不存在|已改正|改名前|不再|不加|不带|历史|removed|deleted")
HEADING_RE = re.compile(r"^#{1,6} ")


def collect_md():
    files = [os.path.join(ROOT, f) for f in LIVING_FILES if os.path.isfile(os.path.join(ROOT, f))]
    for d in LIVING_DIRS:
        p = os.path.join(ROOT, d)
        if not os.path.isdir(p):
            continue
        for dp, dns, fns in os.walk(p):
            # Skip archive/ completely
            dns[:] = [x for x in dns if x != "archive"]
            for fn in sorted(fns):
                if fn.endswith(".md"):
                    files.append(os.path.join(dp, fn))
    return files


def check_tma_freshness():
    """Ensure docs/PMU.md §7 tracks the latest SPEC06 386-point EXP recorded in docs/MAIN_RECORDS.md."""
    mr_path = os.path.join(ROOT, "docs/MAIN_RECORDS.md")
    pmu_path = os.path.join(ROOT, "docs/PMU.md")
    if not (os.path.isfile(mr_path) and os.path.isfile(pmu_path)):
        return None

    latest_spec_exp = None
    in_table = False
    with open(mr_path, encoding="utf-8", errors="ignore") as fp:
        for line in fp:
            if line.startswith("## 记录"):
                in_table = True
                continue
            if in_table and line.startswith("## "):
                break
            if in_table and line.startswith("| 20"):
                # Match rows that ran full SPEC06 386-point evaluation and cite an EXP-xxx
                if re.search(r"SPEC06.*386", line):
                    m = re.search(r"\b(EXP-\d+)\b", line)
                    if m:
                        latest_spec_exp = m.group(1)
                        break

    if not latest_spec_exp:
        return None

    pmu_sec7_exp = None
    in_sec7 = False
    with open(pmu_path, encoding="utf-8", errors="ignore") as fp:
        for line in fp:
            if line.startswith("## 7."):
                in_sec7 = True
                continue
            if in_sec7 and line.startswith("## "):
                break
            if in_sec7:
                m = re.search(r"\b(EXP-\d+)\b", line)
                if m:
                    pmu_sec7_exp = m.group(1)
                    break

    if pmu_sec7_exp != latest_spec_exp:
        return (
            f"docs/PMU.md §7 ({pmu_sec7_exp or 'none'}) lags latest SPEC06 386 record "
            f"in docs/MAIN_RECORDS.md ({latest_spec_exp}); refresh with "
            f"trace-model/scripts/pmu/spec_tma_weighted.py --strict"
        )
    return None


def main():
    broken = []
    stale = []
    oversized = []

    for path in collect_md():
        rel = os.path.relpath(path, ROOT)
        with open(path, encoding="utf-8", errors="ignore") as fp:
            lines = fp.readlines()

        # 1. Relative link check (skip historical logs & inline code spans)
        if rel not in ("docs/LOG.md", "docs/MAIN_RECORDS.md"):
            for idx, line in enumerate(lines, 1):
                clean = CODE_SPAN_RE.sub("", line)
                for m in LINK_RE.finditer(clean):
                    target = m.group(1).strip()
                    if not target or target.startswith(("http://", "https://", "mailto:", "#", "file://")):
                        continue
                    target_file = target.split("#", 1)[0]
                    if not target_file:
                        continue
                    resolved = os.path.normpath(os.path.join(os.path.dirname(path), target_file))
                    if not os.path.exists(resolved):
                        broken.append((rel, idx, target))

        # 2. Stale keyword check (living docs only; skip lines explicitly noting removal/deprecation)
        if rel not in EXEMPT_STALE and not EXEMPT_STALE_RE.match(rel) and not rel.startswith("rtl/docs/modules/"):
            in_history = False
            for idx, line in enumerate(lines, 1):
                if HEADING_RE.match(line):
                    in_history = bool(HISTORICAL_NOTE_RE.search(line))
                    continue
                if in_history or HISTORICAL_NOTE_RE.search(line):
                    continue
                for pat, msg in STALE_PATTERNS:
                    if re.search(pat, line):
                        stale.append((rel, idx, msg))

        # 3. Size check (living docs only)
        if rel not in EXEMPT_STALE and not EXEMPT_STALE_RE.match(rel) and len(lines) > 450:
            oversized.append((rel, len(lines)))

    tma_err = check_tma_freshness()

    print(f"doc_lint: scanned {len(collect_md())} living markdown files")
    if broken:
        print(f"\n[BROKEN LINKS] ({len(broken)}):")
        for rel, idx, t in broken[:30]:
            print(f"  {rel}:{idx} -> {t}")
    if stale:
        print(f"\n[STALE KEYWORDS] ({len(stale)}):")
        for rel, idx, msg in stale[:80]:
            print(f"  {rel}:{idx} -> {msg}")
    if tma_err:
        print(f"\n[STALE TMA]:\n  {tma_err}")
    if oversized:
        print(f"\n[OVERSIZED LIVING DOCS >450 lines] ({len(oversized)}):")
        for rel, n in oversized:
            print(f"  {rel}: {n} lines")

    if not broken and not stale and not tma_err:
        print("doc_lint: OK (0 broken links, 0 stale keywords, TMA up-to-date)")
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
