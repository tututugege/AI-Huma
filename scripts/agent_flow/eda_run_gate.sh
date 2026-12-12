#!/usr/bin/env bash
# eda_run_gate.sh - Unified 256-core EDA gate runner for AI-Huma RTL worktrees
#
# Runs doc_lint (local, <1s) and heavy RTL gates (lint, fm_gate, linux26) natively on eda
# compute nodes via /nfs_global/S/houruyao/tools/env_verilator.sh (Verilator 5.052 + GCC 13.3 +
# shared 20 GiB ccache + 8-thread turbo fm_gate ~46.7s), keeping iprc-jump completely light.
#
# Built-in speedups (zero edits to rtl/scripts/):
#   1. Runs lint (already includes lint_chip + lint_soc) and fm_gate build/run in parallel on 256C
#   2. LPT (longest-job-first) scheduling for fm_gate via descending-sorted REF_CYCLES
#   3. Uniform /tmp/ai_huma_gate_work path for 100% shared ccache direct hits across worktrees
#   4. Round-robin interleaved sharding of Linux 26 windows across up to 3 idle eda nodes
#
# Usage:
#   eda_run_gate.sh --rtl-dir <path> --out-dir <path> [options]
#
# Options:
#   --rtl-dir <dir>       Path to rtl checkout/worktree (required)
#   --out-dir <dir>       Local directory for standardized logs (required)
#   --gates <list>        Comma-separated subset of: doc_lint,lint,fm_gate,linux26 (default: doc_lint,lint,fm_gate)
#   --tag <name>          Job tag for eda_lock.sh (default: basename of rtl-dir + pid)
#   --host <eda-XX>       Force primary sim node (default: auto-pick via eda_lock.sh)
#   --tm-bin <nfs_path>   Trace-model simulator on NFS for linux26 (default: latest in spec06_rv64gc/tm/bin)
#   --linux-nodes <N>     Number of eda sim nodes to shard Linux 26 windows across (default: 3, max: 3)
#   --keep-remote         Do not delete /tmp workdir on eda after completion (debugging only)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
EDA_LOCK="$SCRIPT_DIR/eda_lock.sh"

RTL_DIR=""
OUT_DIR=""
GATES="doc_lint,lint,fm_gate"
TAG=""
HOST=""
TM_BIN=""
LINUX_NODES=3
KEEP_REMOTE=0

NFS_TOOLS="/nfs_global/S/houruyao/tools"
NFS_ENV="$NFS_TOOLS/env_verilator.sh"
NFS_FM_CACHE="$NFS_TOOLS/fm-55affa0-x64c1"
NFS_PROGS="$NFS_TOOLS/progs_rv64gc"
NFS_CKPT="/nfs_global/S/houruyao/linux_ckpt_rv64gc/ck"
NFS_DS3_CFG="/nfs_global/S/houruyao/spec06_rv64gc/tm/ds3cfg/configs/DDR4_8Gb_x8_3200.ini"

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --rtl-dir)     RTL_DIR="$2"; shift 2 ;;
    --out-dir)     OUT_DIR="$2"; shift 2 ;;
    --gates)       GATES="$2"; shift 2 ;;
    --tag)         TAG="$2"; shift 2 ;;
    --host)        HOST="$2"; shift 2 ;;
    --tm-bin)      TM_BIN="$2"; shift 2 ;;
    --linux-nodes) LINUX_NODES="$2"; shift 2 ;;
    --keep-remote) KEEP_REMOTE=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "ERROR: unknown arg: $1" >&2; exit 1 ;;
  esac
done

if [ -z "$RTL_DIR" ] || [ -z "$OUT_DIR" ]; then
  echo "ERROR: --rtl-dir and --out-dir are required" >&2
  usage >&2
  exit 1
fi

RTL_DIR="$(cd "$RTL_DIR" && pwd)"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
[ -n "$TAG" ] || TAG="gate_$(basename "$RTL_DIR")_$$"

has_gate() {
  case ",$GATES," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

# Record tamper-evident candidate metadata
RTL_BRANCH="$(git -C "$RTL_DIR" rev-parse --abbrev-ref HEAD)"
RTL_SHA="$(git -C "$RTL_DIR" rev-parse HEAD)"
RTL_DIRTY="$(git -C "$RTL_DIR" status --porcelain | wc -l | tr -d ' ')"
cat > "$OUT_DIR/gate_meta.txt" <<EOF
TIMESTAMP=$(date '+%F %T')
RTL_DIR=$RTL_DIR
RTL_BRANCH=$RTL_BRANCH
RTL_SHA=$RTL_SHA
RTL_DIRTY_FILES=$RTL_DIRTY
GATES=$GATES
TAG=$TAG
EOF

OVERALL_RC=0
SUMMARY=""

# 1) Local doc_lint (<1s, zero load on iprc-jump)
if has_gate doc_lint; then
  rm -f "$OUT_DIR/doc_lint.log"
  set +e
  python3 "$REPO_ROOT/scripts/doc_lint.py" --rtl-dir "$RTL_DIR" > "$OUT_DIR/doc_lint.log" 2>&1
  rc=$?
  set -e
  echo "DOC_LINT_RC=$rc" >> "$OUT_DIR/doc_lint.log"
  SUMMARY="$SUMMARY doc_lint=$rc"
  [ $rc -eq 0 ] || OVERALL_RC=1
fi

NEED_EDA=0
if has_gate lint || has_gate fm_gate || has_gate linux26; then
  NEED_EDA=1
fi

if [ "$NEED_EDA" -eq 0 ]; then
  echo "GATE_SUMMARY sha=${RTL_SHA:0:8} overall_rc=$OVERALL_RC$SUMMARY"
  exit $OVERALL_RC
fi

# Track acquired locks & remote dirs for guaranteed cleanup
HELD_LOCKS=()
REMOTE_STAGING="/nfs_global/S/houruyao/tmp_gate_${TAG}"
# Per-tag local /tmp workdir avoids collisions when multiple sim jobs share one 256C node
REMOTE_WORK="/tmp/ai_huma_gate_${TAG}"

cleanup() {
  for pair in "${HELD_LOCKS[@]:-}"; do
    [ -n "$pair" ] || continue
    h="${pair%%:*}"
    t="${pair#*:}"
    if [ "$KEEP_REMOTE" -eq 0 ]; then
      ssh -o ConnectTimeout=5 -o BatchMode=yes login-inband "ssh -o ConnectTimeout=5 -o BatchMode=yes $h 'rm -rf $REMOTE_WORK /tmp/ai_huma_lin_${TAG}*'" >/dev/null 2>&1 || true
    fi
    bash "$EDA_LOCK" release --host "$h" --tag "$t" >/dev/null 2>&1 || true
  done
  if [ "$KEEP_REMOTE" -eq 0 ]; then
    ssh -o ConnectTimeout=5 -o BatchMode=yes login-inband "rm -rf '$REMOTE_STAGING'" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

# Pick and lock primary eda sim node
if [ -z "$HOST" ]; then
  HOST="$(bash "$EDA_LOCK" pick --kind sim --min-avail-gb 80)"
fi
if [ -z "$HOST" ]; then
  echo "ERROR: no idle eda sim node available" >&2
  exit 2
fi
bash "$EDA_LOCK" acquire --host "$HOST" --kind sim --tag "$TAG" --ttl 14400
HELD_LOCKS+=("${HOST}:${TAG}")
echo "PRIMARY_HOST=$HOST" >> "$OUT_DIR/gate_meta.txt"

# Sync clean sources to NFS staging once (excluding local build/obj_dir/git metadata)
ssh -o BatchMode=yes login-inband "rm -rf '$REMOTE_STAGING' && mkdir -p '$REMOTE_STAGING/rtl' '$REMOTE_STAGING/trace-model' '$REMOTE_STAGING/function-model'"
rsync -az --delete --exclude '.git' --exclude 'build/' --exclude 'obj_dir/' "$RTL_DIR/" "login-inband:$REMOTE_STAGING/rtl/"
rsync -az --delete --exclude '.git' --exclude 'build*/' --exclude 'obj*/' "$REPO_ROOT/trace-model/" "login-inband:$REMOTE_STAGING/trace-model/"
rsync -az --delete --exclude '.git' --exclude 'build/' "$REPO_ROOT/function-model/" "login-inband:$REMOTE_STAGING/function-model/"

# Materialize uniform /tmp/ai_huma_gate_work on primary node (keeps ccache paths identical across runs)
ssh -o BatchMode=yes login-inband "ssh -o BatchMode=yes $HOST '
set -euo pipefail
rm -rf $REMOTE_WORK
mkdir -p $REMOTE_WORK
cp -a $REMOTE_STAGING/rtl $REMOTE_WORK/rtl
cp -a $REMOTE_STAGING/trace-model $REMOTE_WORK/trace-model
cp -a $REMOTE_STAGING/function-model $REMOTE_WORK/function-model
mkdir -p $REMOTE_WORK/rtl/build
cp -a $NFS_FM_CACHE $REMOTE_WORK/rtl/build/
'"

# 2 & 3) Launch lint + fm_gate IN PARALLEL on the 256-core primary sim node
#        (lint.sh already runs lint_chip.sh & lint_soc.sh internally; ~32C + ~64C fits 256C cleanly)
LINT_PID=""
FM_PID=""

if has_gate lint; then
  rm -f "$OUT_DIR/lint.log"
  ssh -o BatchMode=yes login-inband "ssh -o BatchMode=yes $HOST '
set -o pipefail
source $NFS_ENV
cd $REMOTE_WORK/rtl
t0=\$(date +%s)
echo \"=== lint.sh (41 dirs + lint_chip + lint_soc, LINT_JOBS=32) on \$(hostname -s) ===\"
LINT_JOBS=32 bash scripts/lint.sh
rc=\$?
t1=\$(date +%s)
echo \"LINT_WALL=\$((t1-t0))s LINT_RC=\$rc\"
exit \$rc
'" > "$OUT_DIR/lint.log" 2>&1 &
  LINT_PID=$!
fi

if has_gate fm_gate; then
  rm -f "$OUT_DIR/fm_gate.log"
  ssh -o BatchMode=yes login-inband "ssh -o BatchMode=yes $HOST '
set -o pipefail
source $NFS_ENV
cd $REMOTE_WORK/rtl
echo \"=== [1] build core_tb (8T + FM + SVA + ASSERT + XINIT + --verilate-jobs 16) on \$(hostname -s) ===\"
t0=\$(date +%s)
SOC_FM=1 SOC_SVA=1 SOC_ASSERT=1 SOC_XINIT_UNIQUE=1 JOBS=64 \
  CORE_VOPT=\"--threads 8 --verilate-jobs 16\" \
  CORE_COPT=\"-O2 -march=x86-64-v3 -mtune=generic\" \
  CORE_OUT=$REMOTE_WORK/rtl/build/core_fm_t8 \
  bash tb/core/build.sh
rc_b=\$?
t1=\$(date +%s)
echo \"BUILD_WALL=\$((t1-t0))s BUILD_RC=\$rc_b\"
[ \$rc_b -eq 0 ] || exit \$rc_b
echo \"=== [2] fm_gate.sh (78 tests, LPT longest-first, JOBS=24, 8T core_tb) ===\"
t2=\$(date +%s)
# LPT scheduling: sort ref_cycles.txt descending by ref cycles so longest tails start at t=0
grep -v \"^#\" scripts/ref_cycles.txt | grep . | sort -k1,1nr > $REMOTE_WORK/ref_cycles_lpt.txt
REF_CYCLES=$REMOTE_WORK/ref_cycles_lpt.txt JOBS=24 TTG_PROGS=$NFS_PROGS \
  bash scripts/fm_gate.sh \
  $REMOTE_WORK/rtl/build/core_fm_t8/obj/core_tb \
  $REMOTE_WORK/fm_gate_out
rc_g=\$?
t3=\$(date +%s)
echo \"FM_GATE_WALL=\$((t3-t2))s FM_GATE_RC=\$rc_g\"
if [ \$rc_g -eq 0 ]; then
  pass_cnt=\$(grep -c \"^PASS \" $REMOTE_WORK/fm_gate_out/summary.txt || true)
  fail_cnt=\$(grep -c \"^FAIL \" $REMOTE_WORK/fm_gate_out/summary.txt || true)
  diff_cnt=\$(awk \"\\\$1==\\\"PASS\\\" { split(\\\$5, r, \\\"=\\\"); if (\\\$3 != r[2]) d++ } END { print d+0 }\" $REMOTE_WORK/fm_gate_out/summary.txt)
  echo \"FM_CHECK pass=\$pass_cnt fail=\$fail_cnt cycle_diffs=\$diff_cnt\"
  [ \"\$fail_cnt\" -eq 0 ] && [ \"\$pass_cnt\" -ge 78 ] || rc_g=1
fi
exit \$rc_g
'" > "$OUT_DIR/fm_gate.log" 2>&1 &
  FM_PID=$!
fi

if [ -n "$LINT_PID" ]; then
  set +e; wait "$LINT_PID"; rc=$?; set -e
  SUMMARY="$SUMMARY lint=$rc"
  [ $rc -eq 0 ] || OVERALL_RC=1
fi

if [ -n "$FM_PID" ]; then
  set +e; wait "$FM_PID"; rc=$?; set -e
  SUMMARY="$SUMMARY fm_gate=$rc"
  [ $rc -eq 0 ] || OVERALL_RC=1
fi

# 4) Linux 26-window PT/UP with round-robin interleaved sharding across up to 3 idle eda nodes
if has_gate linux26; then
  rm -f "$OUT_DIR/linux26.log"
  if [ -z "$TM_BIN" ]; then
    TM_BIN="$(ssh -o BatchMode=yes login-inband "ls -1t /nfs_global/S/houruyao/spec06_rv64gc/tm/bin/* 2>/dev/null | head -n 1")"
  fi
  if [ -z "$TM_BIN" ]; then
    echo "ERROR: could not locate trace-model binary on NFS; pass --tm-bin" | tee "$OUT_DIR/linux26.log" >&2
    SUMMARY="$SUMMARY linux26=1"
    OVERALL_RC=1
  else
    set +e
    ssh -o BatchMode=yes login-inband "ssh -o BatchMode=yes $HOST '
set -euo pipefail
source $NFS_ENV
cd $REMOTE_WORK/rtl
THREADS=8 JOBS=64 \
  CORE_VOPT=\"--threads 8 --verilate-jobs 16\" \
  CORE_COPT=\"-O2 -march=x86-64-v3 -mtune=generic\" \
  bash scripts/build_soc64_linux.sh $REMOTE_WORK/rtl/build/core_lin_t8
cp -f $REMOTE_WORK/rtl/build/core_lin_t8/obj/core_tb $REMOTE_STAGING/core_tb_lin_t8
'" > "$OUT_DIR/linux26_build.log" 2>&1
    rc_lb=$?
    set -e
    if [ $rc_lb -ne 0 ]; then
      echo "LINUX26_BUILD_FAILED rc=$rc_lb (see $OUT_DIR/linux26_build.log)" | tee "$OUT_DIR/linux26.log"
      SUMMARY="$SUMMARY linux26=$rc_lb"
      OVERALL_RC=1
    else
      SHARD_HOSTS=("$HOST")
      EXCL="$HOST"
      for ((i=2; i<=LINUX_NODES && i<=3; i++)); do
        nh="$(bash "$EDA_LOCK" pick --kind sim --min-avail-gb 80 --exclude "$EXCL" || true)"
        if [ -n "$nh" ]; then
          nt="${TAG}_lin${i}"
          if bash "$EDA_LOCK" acquire --host "$nh" --kind sim --tag "$nt" --ttl 14400 >/dev/null 2>&1; then
            HELD_LOCKS+=("${nh}:${nt}")
            SHARD_HOSTS+=("$nh")
            EXCL="$EXCL $nh"
          fi
        fi
      done
      N_SHARDS="${#SHARD_HOSTS[@]}"
      # Round-robin interleaved sharding spreads late heavy windows (s19..s26) evenly across nodes
      if [ "$N_SHARDS" -eq 3 ]; then
        SHARD_SEGS=(
          "s26 s23 s20 s17 s14 s11 s08 s05 s02"
          "s25 s22 s19 s16 s13 s10 s07 s04 s01"
          "s24 s21 s18 s15 s12 s09 s06 s03"
        )
      elif [ "$N_SHARDS" -eq 2 ]; then
        SHARD_SEGS=(
          "s26 s24 s22 s20 s18 s16 s14 s12 s10 s08 s06 s04 s02"
          "s25 s23 s21 s19 s17 s15 s13 s11 s09 s07 s05 s03 s01"
        )
      else
        SHARD_SEGS=("s26 s25 s24 s23 s22 s21 s20 s19 s18 s17 s16 s15 s14 s13 s12 s11 s10 s09 s08 s07 s06 s05 s04 s03 s02 s01")
      fi

      PIDS=()
      for ((idx=0; idx<N_SHARDS; idx++)); do
        sh_host="${SHARD_HOSTS[$idx]}"
        sh_segs="${SHARD_SEGS[$idx]}"
        sh_log="$OUT_DIR/.lin_shard_${idx}.log"
        ssh -o BatchMode=yes login-inband "ssh -o BatchMode=yes $sh_host '
set -uo pipefail
source $NFS_ENV
WORK=/tmp/ai_huma_lin_${TAG}_${idx}
rm -rf \"\$WORK\" && mkdir -p \"\$WORK\"
export DS3_CONFIG=$NFS_DS3_CFG
export DS3_OUT=\"\$WORK/ds3\"
mkdir -p \"\$DS3_OUT\"
SEGS=\"$sh_segs\" JOBS=6 bash $REMOTE_STAGING/rtl/scripts/linux_segments_cmp.sh \
  $REMOTE_STAGING/core_tb_lin_t8 \
  $TM_BIN \
  $NFS_CKPT \
  \"\$WORK/out\"
rc=\$?
rm -rf \"\$WORK\"
exit \$rc
'" > "$sh_log" 2>&1 &
        PIDS+=($!)
      done

      SHARD_RC=0
      for pid in "${PIDS[@]}"; do
        wait "$pid" || SHARD_RC=1
      done

      {
        echo "=== Linux 26-window PT/UP check (TM_BIN=$TM_BIN, hosts=${SHARD_HOSTS[*]}) ==="
        for ((idx=0; idx<N_SHARDS; idx++)); do
          echo "--- shard $idx (${SHARD_HOSTS[$idx]}: ${SHARD_SEGS[$idx]}) ---"
          cat "$OUT_DIR/.lin_shard_${idx}.log"
          rm -f "$OUT_DIR/.lin_shard_${idx}.log"
        done
      } > "$OUT_DIR/linux26.log"

      PASS_CNT="$(grep -c '^PASS ' "$OUT_DIR/linux26.log" || true)"
      FAIL_CNT="$(grep -c '^FAIL ' "$OUT_DIR/linux26.log" || true)"
      if [ "$PASS_CNT" -eq 26 ] && [ "$FAIL_CNT" -eq 0 ] && [ "$SHARD_RC" -eq 0 ]; then
        LIN_RC=0
      else
        LIN_RC=1
      fi
      echo "== Linux 26-window summary: PASS=$PASS_CNT FAIL=$FAIL_CNT ==" >> "$OUT_DIR/linux26.log"
      echo "LINUX26_RC=$LIN_RC" >> "$OUT_DIR/linux26.log"
      rm -f "$OUT_DIR/linux26_build.log"
      SUMMARY="$SUMMARY linux26=$LIN_RC(${PASS_CNT}/26)"
      [ "$LIN_RC" -eq 0 ] || OVERALL_RC=1
    fi
  fi
fi

echo "GATE_SUMMARY sha=${RTL_SHA:0:8} host=$HOST overall_rc=$OVERALL_RC$SUMMARY"
exit $OVERALL_RC
