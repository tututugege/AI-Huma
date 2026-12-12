#!/usr/bin/env bash
# eda_lock.sh - Lightweight NFS mutex & slot scheduler for eda-04..eda-10
# Enforces WORKFLOW.md §7.5:
#   - synth and sim NEVER run on the same node simultaneously
#   - big_synth (front_top/back_top/mem_top/lsu/bpu/soc_top) is exclusive on a node
#   - small_synth (Tier 2c / small Tier 1/2a) allows at most 2 per node
#   - cluster-wide DC concurrency capped by EDA_MAX_DC_JOBS (default: 4)
#
# Usage:
#   eda_lock.sh status
#   eda_lock.sh acquire --host eda-05 --kind small_synth|big_synth|sim --tag <job_tag> [--ttl 14400]
#   eda_lock.sh release --host eda-05 --tag <job_tag>
#   eda_lock.sh pick --kind small_synth|big_synth|sim [--min-avail-gb 80] [--nodes "eda-04 ..."] [--exclude "eda-06 ..."]
set -euo pipefail

LOCK_DIR="/nfs_global/S/houruyao/locks"
MAX_DC_JOBS="${EDA_MAX_DC_JOBS:-4}"
MAX_SMALL_PER_NODE="${EDA_MAX_SMALL_SYNTH_PER_NODE:-2}"
DEFAULT_NODES="eda-04 eda-05 eda-06 eda-07 eda-08 eda-09 eda-10"

run_nfs() {
  if [ -d "/nfs_global/S/houruyao" ]; then
    bash -c "$1"
  else
    ssh -o ConnectTimeout=5 -o BatchMode=yes login-inband "$1"
  fi
}

cmd="${1:-status}"
shift || true

case "$cmd" in
  status)
    run_nfs "mkdir -p '$LOCK_DIR'; now=\$(date +%s); echo '=== EDA LOCK STATUS (max_dc=$MAX_DC_JOBS) ==='; ls -1 '$LOCK_DIR'/*.lock 2>/dev/null | sort | while read -r f; do
      [ -f \"\$f\" ] || continue
      exp=\$(awk -F= '/^EXPIRES=/{print \$2}' \"\$f\")
      state='ACTIVE'
      if [ -n \"\$exp\" ] && [ \"\$now\" -gt \"\$exp\" ]; then state='EXPIRED'; fi
      echo \"[\$state] \$(basename \"\$f\"): \$(tr '\n' ' ' < \"\$f\")\"
    done || true"
    ;;

  acquire)
    HOST=""
    KIND=""
    TAG=""
    TTL="14400"
    while [ $# -gt 0 ]; do
      case "$1" in
        --host) HOST="$2"; shift 2 ;;
        --kind) KIND="$2"; shift 2 ;;
        --tag)  TAG="$2"; shift 2 ;;
        --ttl)  TTL="$2"; shift 2 ;;
        *) echo "ERROR: unknown arg $1" >&2; exit 1 ;;
      esac
    done
    if [ -z "$HOST" ] || [ -z "$KIND" ] || [ -z "$TAG" ]; then
      echo "ERROR: acquire requires --host, --kind (small_synth|big_synth|sim), and --tag" >&2
      exit 1
    fi
    case "$KIND" in
      small_synth|big_synth|sim) ;;
      *) echo "ERROR: invalid --kind '$KIND'" >&2; exit 1 ;;
    esac

    run_nfs "
set -euo pipefail
mkdir -p '$LOCK_DIR'
exec 9>'$LOCK_DIR/.global.flock'
flock -w 30 9

now=\$(date +%s)
# Prune expired locks
for f in '$LOCK_DIR'/*.lock; do
  [ -f \"\$f\" ] || continue
  exp=\$(awk -F= '/^EXPIRES=/{print \$2}' \"\$f\")
  if [ -n \"\$exp\" ] && [ \"\$now\" -gt \"\$exp\" ]; then
    rm -f \"\$f\"
  fi
done

node_sim=0; node_small=0; node_big=0; total_dc=0
for f in '$LOCK_DIR'/*.lock; do
  [ -f \"\$f\" ] || continue
  h=\$(awk -F= '/^HOST=/{print \$2}' \"\$f\")
  k=\$(awk -F= '/^KIND=/{print \$2}' \"\$f\")
  if [ \"\$k\" = 'small_synth' ] || [ \"\$k\" = 'big_synth' ]; then
    total_dc=\$((total_dc + 1))
  fi
  if [ \"\$h\" = '$HOST' ]; then
    case \"\$k\" in
      sim)         node_sim=\$((node_sim + 1)) ;;
      small_synth) node_small=\$((node_small + 1)) ;;
      big_synth)   node_big=\$((node_big + 1)) ;;
    esac
  fi
done

if [ '$KIND' = 'sim' ]; then
  if [ \$node_small -gt 0 ] || [ \$node_big -gt 0 ]; then
    echo \"BUSY: $HOST has active synth locks (small=\$node_small big=\$node_big); refusing sim\" >&2
    exit 2
  fi
elif [ '$KIND' = 'big_synth' ]; then
  if [ \$node_sim -gt 0 ] || [ \$node_small -gt 0 ] || [ \$node_big -gt 0 ]; then
    echo \"BUSY: $HOST is not idle (sim=\$node_sim small=\$node_small big=\$node_big); big_synth needs exclusive node\" >&2
    exit 2
  fi
  if [ \$total_dc -ge $MAX_DC_JOBS ]; then
    echo \"BUSY: cluster DC limit reached (\$total_dc/$MAX_DC_JOBS)\" >&2
    exit 3
  fi
elif [ '$KIND' = 'small_synth' ]; then
  if [ \$node_sim -gt 0 ] || [ \$node_big -gt 0 ]; then
    echo \"BUSY: $HOST has sim/big_synth lock (sim=\$node_sim big=\$node_big)\" >&2
    exit 2
  fi
  if [ \$node_small -ge $MAX_SMALL_PER_NODE ]; then
    echo \"BUSY: $HOST small_synth slots full (\$node_small/$MAX_SMALL_PER_NODE)\" >&2
    exit 2
  fi
  if [ \$total_dc -ge $MAX_DC_JOBS ]; then
    echo \"BUSY: cluster DC limit reached (\$total_dc/$MAX_DC_JOBS)\" >&2
    exit 3
  fi
fi

lock_file='$LOCK_DIR/${HOST}__${TAG}.lock'
cat > \"\$lock_file\" <<EOF
HOST=$HOST
KIND=$KIND
TAG=$TAG
OWNER=\$(whoami)@\$(hostname -s)
STARTED=\$now
EXPIRES=\$((now + $TTL))
EOF
new_dc=\$total_dc
if [ '$KIND' != 'sim' ]; then new_dc=\$((total_dc + 1)); fi
echo \"LOCK_ACQUIRED \$lock_file (cluster_dc=\${new_dc}/$MAX_DC_JOBS)\"
"
    ;;

  release)
    HOST=""
    TAG=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --host) HOST="$2"; shift 2 ;;
        --tag)  TAG="$2"; shift 2 ;;
        *) echo "ERROR: unknown arg $1" >&2; exit 1 ;;
      esac
    done
    if [ -z "$HOST" ] || [ -z "$TAG" ]; then
      echo "ERROR: release requires --host and --tag" >&2
      exit 1
    fi
    run_nfs "rm -f '$LOCK_DIR/${HOST}__${TAG}.lock' && echo 'LOCK_RELEASED ${HOST}__${TAG}.lock'"
    ;;

  pick)
    KIND="small_synth"
    MIN_AVAIL="80"
    NODES="$DEFAULT_NODES"
    EXCLUDE=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --kind)         KIND="$2"; shift 2 ;;
        --min-avail-gb) MIN_AVAIL="$2"; shift 2 ;;
        --nodes)        NODES="$2"; shift 2 ;;
        --exclude)      EXCLUDE="$2"; shift 2 ;;
        *) echo "ERROR: unknown arg $1" >&2; exit 1 ;;
      esac
    done
    # Probe all candidate nodes via login-inband and pick lowest load satisfying memory + lock rules
    ssh -o ConnectTimeout=5 -o BatchMode=yes login-inband "
mkdir -p '$LOCK_DIR'
now=\$(date +%s)
for n in $NODES; do
  case ' $EXCLUDE ' in *\" \$n \"*) continue ;; esac
  (
    busy=0
    small_cnt=0
    for f in '$LOCK_DIR'/\${n}__*.lock; do
      [ -f \"\$f\" ] || continue
      exp=\$(awk -F= '/^EXPIRES=/{print \$2}' \"\$f\")
      [ -n \"\$exp\" ] && [ \"\$now\" -gt \"\$exp\" ] && continue
      k=\$(awk -F= '/^KIND=/{print \$2}' \"\$f\")
      if [ '$KIND' = 'sim' ] && [ \"\$k\" != 'sim' ]; then busy=1; fi
      if [ '$KIND' = 'big_synth' ]; then busy=1; fi
      if [ '$KIND' = 'small_synth' ]; then
        if [ \"\$k\" != 'small_synth' ]; then busy=1; else small_cnt=\$((small_cnt + 1)); fi
      fi
    done
    if [ '$KIND' = 'small_synth' ] && [ \$small_cnt -ge $MAX_SMALL_PER_NODE ]; then busy=1; fi
    if [ \$busy -eq 1 ]; then exit 0; fi
    info=\$(ssh -n -o ConnectTimeout=3 -o BatchMode=yes \$n 'awk \"{print \\\$1}\" /proc/loadavg; free -g | awk \"NR==2{print \\\$7}\"' 2>/dev/null) || exit 0
    load=\$(echo \"\$info\" | sed -n '1p')
    avail=\$(echo \"\$info\" | sed -n '2p')
    if [ -n \"\$load\" ] && [ -n \"\$avail\" ] && [ \"\$avail\" -ge $MIN_AVAIL ]; then
      printf '%08.2f %s avail=%sG\n' \"\$load\" \"\$n\" \"\$avail\"
    fi
  ) &
done
wait
" | sort | head -n 1 | awk '{print $2}'
    ;;

  *)
    echo "Usage: $(basename "$0") <status|acquire|release|pick> [options]" >&2
    exit 1
    ;;
esac
