#!/bin/bash
# Tests for maintenance/system-stability/baseline.sh (Task 3).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
LIB="$PROJECT_ROOT/spectre/actions/maintenance/system-stability/lib.sh"
BASELINE="$PROJECT_ROOT/spectre/actions/maintenance/system-stability-baseline.sh"

PASS=0
FAIL=0
pass() { echo "✅ $1"; PASS=$((PASS+1)); }
fail() { echo "❌ $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if [ ! -f "$BASELINE" ]; then
  echo "❌ baseline.sh missing (expected RED)"
  exit 1
fi
bash -n "$BASELINE" || fail "baseline.sh passes bash -n"

export SPECTRE_STABILITY_ROOT="$T/root"
BASE="$T/root/baseline.json"
META="$T/root/baseline.meta.json"

# fixture snapshot
cat > "$T/snap.json" <<'EOF'
{"schema":{"schema_version":1,"collected_at":"2026-12-18T00:00:00Z"},"host":{"hostname":"testhost"}}
EOF

# --- capture ---
if "$BASELINE" capture --snapshot "$T/snap.json" --out "$T/candidate.json" >"$T/cap.log" 2>&1; then
  pass "capture exits 0"
else
  fail "capture exited non-zero"
  cat "$T/cap.log"
fi
if [ -f "$T/candidate.json" ]; then pass "capture wrote candidate.json"; else fail "candidate.json missing"; fi
if [ -f "$T/candidate.json.meta.json" ]; then pass "capture wrote meta sidecar"; else fail "meta sidecar missing"; fi
if [ -f "$T/candidate.json.meta.json" ]; then
  mhash="$(jq -r '.hash' "$T/candidate.json.meta.json" 2>/dev/null)"
  shash="$(sha256sum "$T/candidate.json" | awk '{print $1}')"
  if [ "$mhash" = "$shash" ]; then pass "meta hash matches candidate"; else fail "meta hash '$mhash' != '$shash'"; fi
fi

# --- show before approve ---
out="$("$BASELINE" show 2>&1)"
rc=$?
if echo "$out" | grep -q "missing"; then pass "show reports missing baseline"; else fail "show output: $out"; fi

# --- approve requires --yes ---
if "$BASELINE" approve "$T/candidate.json" >"$T/ap.log" 2>&1; then
  fail "approve without --yes should fail"
else
  pass "approve without --yes fails"
fi

# --- approve with --yes ---
if "$BASELINE" approve "$T/candidate.json" --yes >"$T/ap.log" 2>&1; then
  pass "approve with --yes exits 0"
else
  fail "approve with --yes failed"
  cat "$T/ap.log"
fi
if [ -f "$BASE" ]; then pass "baseline installed at $BASE"; else fail "baseline missing at $BASE"; fi
if [ -f "$META" ]; then pass "baseline meta written"; else fail "baseline meta missing"; fi
if [ -f "$META" ]; then
  mhash="$(jq -r '.hash' "$META" 2>/dev/null)"
  shash="$(sha256sum "$T/candidate.json" | awk '{print $1}')"
  if [ "$mhash" = "$shash" ]; then pass "meta hash matches approved source"; else fail "meta hash mismatch: $mhash vs $shash"; fi
fi
# backup of previous baseline: first approve creates no previous backup (expected); fi

# --- show after approve ---
out="$("$BASELINE" show 2>&1)"
if echo "$out" | grep -q "$shash" 2>/dev/null || echo "$out" | grep -q "$(sha256sum "$T/candidate.json" | awk '{print $1}')"; then
  pass "show reports baseline hash"
else
  fail "show did not report hash: $out"
fi

# --- second approve: previous baseline goes to backup ---
"$BASELINE" capture --snapshot "$T/snap.json" --out "$T/candidate2.json" >/dev/null 2>&1
"$BASELINE" approve "$T/candidate2.json" --yes >/dev/null 2>&1
nb=$(ls "$T/root/backups" 2>/dev/null | wc -l)
if [ "$nb" -ge 1 ]; then pass "second approve created a backup"; else fail "expected at least one backup, got $nb"; fi

echo
echo "Task 3: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
