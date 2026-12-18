#!/usr/bin/env bash
# call_codex_review.sh - Read-only Reviewer (Codex) wrapper invoked by Coordinator
# Enforces:
#   - Strictly read-only sandbox (-s read-only --ephemeral)
#   - Strict JSON Schema verdict (--output-schema verdict_schema.json)
#   - Serialized invocation via flock (prevents bursting Plus rate window)
#   - Max 2 review rounds per gate before escalating to Owner (exit 76)
#   - Graceful pause on rate-limit / quota errors (exit 75; NEVER bypasses Reviewer)
#
# Usage:
#   call_codex_review.sh --gate G2|G3 --packet <review_packet.md> --out-dir <dir> [--workdir <dir>] [--round 1|2] [--model <m>]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
[ -f "$REPO_ROOT/local.env" ] && source "$REPO_ROOT/local.env"
CODEX_BIN="${CODEX_BIN:-$(command -v codex || echo codex)}"
POLICY_FILE="$REPO_ROOT/docs/agent_flow/REVIEW_POLICY.md"
SCHEMA_FILE="$REPO_ROOT/docs/agent_flow/verdict_schema.json"
SERIAL_LOCK="/tmp/ai_huma_codex_gatekeeper.flock"

GATE=""
PACKET=""
OUT_DIR=""
WORKDIR="$REPO_ROOT"
ROUND="1"
MODEL="${CODEX_MODEL:-gpt-6.3-astra}"
PROVIDER="${CODEX_PROVIDER:-}"

usage() {
  cat <<EOF
Usage: $(basename "$0") --gate G1|G2|G3 --packet <review_packet.md> --out-dir <dir> [options]
  --workdir <dir>   Working directory for codex read-only inspection (default: $REPO_ROOT)
  --round <1|2>     Review round number (rounds > 2 trip circuit-breaker -> exit 76)
  --model <name>    Optional override for codex -m <model> (default: $MODEL)
  --provider <name> Optional override for codex -c model_provider=<name> (default: $PROVIDER; "" for ChatGPT login)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --gate)     GATE="$2"; shift 2 ;;
    --packet)   PACKET="$2"; shift 2 ;;
    --out-dir)  OUT_DIR="$2"; shift 2 ;;
    --workdir)  WORKDIR="$2"; shift 2 ;;
    --round)    ROUND="$2"; shift 2 ;;
    --model)    MODEL="$2"; shift 2 ;;
    --provider) PROVIDER="$2"; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *) echo "ERROR: Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [ -z "$GATE" ] || [ -z "$PACKET" ] || [ -z "$OUT_DIR" ]; then
  echo "ERROR: --gate, --packet, and --out-dir are required" >&2
  exit 1
fi
if [ ! -x "$CODEX_BIN" ]; then
  echo "ERROR: codex binary not found or not executable: $CODEX_BIN" >&2
  exit 1
fi
if [ ! -f "$PACKET" ] || [ ! -f "$POLICY_FILE" ] || [ ! -f "$SCHEMA_FILE" ]; then
  echo "ERROR: missing packet, policy, or schema file" >&2
  exit 1
fi
if [ "$ROUND" -gt 2 ]; then
  echo "CIRCUIT_BREAKER: gate=$GATE exceeded max 2 Codex review rounds; escalating to human owner." >&2
  exit 76
fi

mkdir -p "$OUT_DIR"
VERDICT_JSON="$OUT_DIR/${GATE}_r${ROUND}_verdict.json"
CODEX_LOG="$OUT_DIR/${GATE}_r${ROUND}_codex.log"
PROMPT_FILE="$OUT_DIR/${GATE}_r${ROUND}_prompt.md"

cat > "$PROMPT_FILE" <<EOF
你正在执行 AI-Huma 项目的 **${GATE} 闸门审查（第 ${ROUND}/2 轮）**。

请严格遵守以下审查宪章（遵循 APPROVE-with-nits 原则：证据齐备且实质达标即放行，只对明确硬件/门禁/时序硬伤发 BLOCKER，次要瑕疵记入 risks_to_record）：

$(cat "$POLICY_FILE")

---

以下是本轮由脚本直采打包的呈批件（Review Packet）：

$(cat "$PACKET")

---

**执行要求**：
1. 你当前运行在只读沙箱中，严禁尝试修改文件。
2. 为节约审查开销，请优先基于呈批件内容直接判断；仅对呈批件列出的高风险 diff 文件做精准抽查验证（例如 \`git diff\` 或读关键行号），不要漫游无关目录。
3. 最终回复**必须严格符合提供的 JSON Schema**（\`gate\` 必须填 \`"${GATE}"\`）。
EOF

if [ "$PROVIDER" = "packy" ] && [ -z "${PACKY_API:-}" ] && [ -f "$HOME/.bashrc" ]; then
  _packy_line="$(grep -E '^export PACKY_API=' "$HOME/.bashrc" | head -n 1 || true)"
  [ -n "$_packy_line" ] && eval "$_packy_line"
fi

CODEX_ARGS=(exec -s read-only --ephemeral -C "$WORKDIR" --output-schema "$SCHEMA_FILE" -o "$VERDICT_JSON")
[ -n "$PROVIDER" ] && CODEX_ARGS+=(-c "model_provider=$PROVIDER")
[ -n "$MODEL" ] && CODEX_ARGS+=(-m "$MODEL")
CODEX_ARGS+=(-)

# Serialize Codex calls across parallel Gemini agents to protect Plus sliding window
exec 8>"$SERIAL_LOCK"
flock 8

echo "[$(date +%T)] Invoking Reviewer (Codex provider=${PROVIDER:-chatgpt} model=${MODEL:-default}, $GATE round $ROUND/2)..."
"$CODEX_BIN" "${CODEX_ARGS[@]}" < "$PROMPT_FILE" > "$CODEX_LOG" 2>&1
rc=$?

if [ $rc -ne 0 ] || [ ! -s "$VERDICT_JSON" ]; then
  if grep -qiE "rate.?limit|429|quota|usage limit|too many requests" "$CODEX_LOG"; then
    echo "WAIT_CODEX_QUOTA: Codex Plus rate/quota limit hit on $GATE round $ROUND. Pipeline must pause (NEVER bypass)." >&2
    exit 75
  fi
  echo "ERROR: Codex invocation failed (rc=$rc). See $CODEX_LOG" >&2
  tail -n 30 "$CODEX_LOG" >&2
  exit 1
fi

python3 - "$VERDICT_JSON" "$GATE" "$ROUND" <<'PY'
import json, sys
vf, gate, rnd = sys.argv[1], sys.argv[2], int(sys.argv[3])
v = json.load(open(vf))
assert v.get("gate") == gate, f"gate mismatch: {v.get('gate')} vs {gate}"
verdict = v["verdict"]
ft = v["fast_track_eligible"]
if verdict == "APPROVE" and len(v.get("blockers", [])) > 0:
    print("ERROR: invalid verdict (APPROVE with non-empty blockers)", file=sys.stderr)
    sys.exit(2)
if gate != "G3" and ft:
    print("WARN: fast_track_eligible forced false outside G3", file=sys.stderr)
    v["fast_track_eligible"] = False
    json.dump(v, open(vf, "w"), indent=2, ensure_ascii=False)
    ft = False
route = "FAST_TRACK_MAIN" if (verdict == "APPROVE" and ft) else ("READY_TO_MERGE" if (verdict == "APPROVE" and gate == "G3") else verdict)
print(f"CODEX_VERDICT gate={gate} round={rnd} verdict={verdict} fast_track={ft} timing={v['timing_audit']} blockers={len(v['blockers'])} route={route}")
print("SUMMARY:", v["summary"])
for i, b in enumerate(v.get("blockers", []), 1):
    print(f"  BLOCKER {i} [{b['category']}] {b['location']}: {b['issue']} -> FIX: {b['required_fix']}")
if verdict == "APPROVE":
    sys.exit(0)
elif verdict == "REVISE" and rnd >= 2:
    print("CIRCUIT_BREAKER: Round 2 still REVISE; escalating to human owner.", file=sys.stderr)
    sys.exit(76)
elif verdict == "REVISE":
    sys.exit(10)
else:
    sys.exit(20)
PY
