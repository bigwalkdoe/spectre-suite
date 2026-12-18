#!/bin/bash
# Tests for maintenance/system-stability/collect.sh (Task 2).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
LIB="$PROJECT_ROOT/spectre/actions/maintenance/lib.sh"
COLLECT="$PROJECT_ROOT/spectre/actions/maintenance/collect.sh"

PASS=0
FAIL=0
pass() { echo "✅ $1"; PASS=$((PASS+1)); }
fail() { echo "❌ $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if [ ! -f "$COLLECT" ]; then
  echo "❌ collect.sh missing (expected RED)"
  exit 1
fi
bash -n "$COLLECT" || fail "collect.sh passes bash -n"

# --- full run with --out ---
export SPECTRE_STABILITY_ROOT="$T/root"
export SPECTRE_STABILITY_STATE_DIR="$T/state"
out="$T/snap.json"
if "$COLLECT" --out "$out" >"$T/collect.log" 2>&1; then
  pass "collect --out exits 0"
else
  fail "collect --out exited non-zero"
  cat "$T/collect.log"
fi
if [ -f "$out" ]; then pass "collect --out wrote snapshot"; else fail "snapshot missing at $out"; fi
if [ -f "$out" ] && jq -e . "$out" >/dev/null 2>&1; then pass "snapshot is valid JSON"; else fail "snapshot not valid JSON"; fi
if [ -f "$out" ]; then
  v="$(jq -r '.schema.schema_version' "$out" 2>/dev/null)"
  if [ "$v" = "1" ]; then pass "schema_version == 1"; else fail "schema_version='$v'"; fi
  h="$(jq -r '.host.hostname // empty' "$out" 2>/dev/null)"
  if [ -n "$h" ]; then pass "host.hostname captured ($h)"; else fail "host.hostname missing"; fi
  if jq -e '.disk | has("/") and (.["/"].use_percent != null)' "$out" >/dev/null 2>&1; then
    pass "disk section has mount key"
  else
    fail "disk section missing mount key: $(jq -c '.disk' "$out" 2>/dev/null)"
  fi
fi

# --- missing commands: PATH with only jq -> still exit 0, valid JSON ---
mkdir -p "$T/nobin"
ln -sf "$(command -v jq)" "$T/nobin/jq" 2>/dev/null || true
out2="$T/snap2.json"
if env PATH="$T/nobin" "$COLLECT" --out "$out2" >"$T/collect2.log" 2>&1; then
  pass "collect exits 0 with missing commands"
else
  fail "collect failed with missing commands (see log)"
  cat "$T/collect2.log"
fi
if [ -f "$out2" ] && jq -e . "$out2" >/dev/null 2>&1; then pass "snapshot2 valid JSON"; else fail "snapshot2 not valid JSON"; fi

# --- --out outside state: no state writes elsewhere ---
T2="$(mktemp -d)"
mkdir -p "$T2/home"
if env HOME="$T2/home" XDG_STATE_HOME="" PATH="$PATH" "$COLLECT" --out "$T2/snap.json" >/dev/null 2>&1; then
  if [ ! -e "$T2/home/.local" ]; then pass "--out outside state writes nothing else"; else fail "state written under HOME"; fi
else
  fail "--out outside state run failed"
fi

echo
echo "Task 2: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
