#!/bin/bash
# Tests for maintenance/system-stability/drift.sh (Task 4).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
DRIFT="$PROJECT_ROOT/spectre/actions/maintenance/system-stability-drift.sh"

PASS=0
FAIL=0
pass() { echo "✅ $1"; PASS=$((PASS+1)); }
fail() { echo "❌ $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

export SPECTRE_STABILITY_ROOT="$T/root"

# --- no baseline: exit 3 ---
echo '{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"}}' > "$T/snap.json"
if "$DRIFT" --snapshot "$T/snap.json" >"$T/d.log" 2>&1; then
  fail "no baseline should exit 3"
else
  rc=$?
  if [ "$rc" -eq 3 ]; then pass "no baseline exits 3"; else fail "no baseline rc=$rc"; fi
fi

# --- same snapshot: exit 0, zero critical/warning ---
mkdir -p "$T/root"
cat > "$T/root/baseline.json" <<'EOF'
{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0}}
EOF
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0}}
EOF
if "$DRIFT" --snapshot "$T/snap.json" --json > "$T/out.json" 2>"$T/err.log"; then
  pass "same snapshot exits 0"
else
  fail "same snapshot should exit 0 (rc=$?)"
fi
if jq -e '.summary.critical == 0 and .summary.warning == 0' "$T/out.json" >/dev/null 2>&1; then
  pass "same snapshot: zero critical/warning"
else
  fail "summary wrong: $(cat "$T/out.json")"
fi

# --- disk use 92% (critical) ---
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":92,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0}}
EOF
"$DRIFT" --snapshot "$T/snap.json" --json > "$T/out2.json" 2>/dev/null
rc=$?
if [ "$rc" -eq 2 ]; then pass "disk 92% exits 2"; else fail "disk 92% rc=$rc (want 2)"; fi
if jq -e '.summary.critical >= 1' "$T/out2.json" >/dev/null 2>&1; then pass "disk 92% has critical finding"; else fail "no critical finding"; fi

# --- swap usage 95% (critical) ---
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":3900,"psi_full":0}}
EOF
"$DRIFT" --snapshot "$T/snap.json" --json > "$T/out3.json" 2>/dev/null
rc=$?
if [ "$rc" -eq 2 ]; then pass "swap 95% exits 2"; else fail "swap rc=$rc (want 2)"; fi
if jq -e '.summary.critical >= 1' "$T/out3.json" >/dev/null 2>&1; then pass "swap 95% critical"; else fail "swap not critical"; fi

# --- psi_full > 0 (critical) ---
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":1}}
EOF
"$DRIFT" --snapshot "$T/snap.json" --json > "$T/out4.json" 2>/dev/null
rc=$?
if [ "$rc" -eq 2 ]; then pass "psi_full critical exits 2"; else fail "psi rc=$rc"; fi

# --- failed unit resolved since baseline: info only, exit 0 ---
cat > "$T/root/baseline.json" <<'EOF'
{"schema":{"schema_version":1},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0},"systemd":{"failed_units":["old.service"]}}
EOF
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0},"systemd":{"failed_units":[]}}
EOF
"$DRIFT" --snapshot "$T/snap.json" --json > "$T/out5.json" 2>/dev/null
rc=$?
if [ "$rc" -eq 0 ]; then pass "resolved failed unit exits 0"; else fail "resolved failed unit rc=$rc (want 0)"; fi
if jq -e '[.findings[] | select(.severity=="critical")] | length == 0' "$T/out5.json" >/dev/null 2>&1; then
  pass "resolved failed unit is not critical"
else
  fail "resolved failed unit reported critical"
fi
if jq -e '[.findings[] | select(.severity=="info" and (.note|contains("resolved")))] | length == 1' "$T/out5.json" >/dev/null 2>&1; then
  pass "resolved failed unit reported as info"
else
  fail "resolved failed unit not reported as info"
fi

# --- failed unit new since baseline: critical, exit 2 ---
cat > "$T/root/baseline.json" <<'EOF'
{"schema":{"schema_version":1},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0},"systemd":{"failed_units":[]}}
EOF
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1},"host":{"hostname":"testhost"},"disk":{"/":{"use_percent":85,"inodes_total":0,"inodes_used":0}},"memory":{"swap_total_kb":4096,"swap_used_kb":200,"psi_full":0},"systemd":{"failed_units":["new.service"]}}
EOF
"$DRIFT" --snapshot "$T/snap.json" --json > "$T/out6.json" 2>/dev/null
rc=$?
if [ "$rc" -eq 2 ]; then pass "new failed unit exits 2"; else fail "new failed unit rc=$rc (want 2)"; fi
if jq -e '[.findings[] | select(.severity=="critical" and (.actual|contains("new.service")))] | length == 1' "$T/out6.json" >/dev/null 2>&1; then
  pass "new failed unit reported critical"
else
  fail "new failed unit not reported critical"
fi

echo
echo "Task 4: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
