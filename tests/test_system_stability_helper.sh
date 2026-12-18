#!/bin/bash
# Tests for spectre-stability-privileged helper and installer (Task 5).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
HELPER="$PROJECT_ROOT/spectre/actions/systemd/spectre-stability-privileged.sh"
INSTALLER="$PROJECT_ROOT/spectre/actions/systemd/install-system-stability-privileged.sh"
POLICY_SRC="$PROJECT_ROOT/spectre/actions/systemd/polkit-policy-stability.xml"

PASS=0
FAIL=0
pass() { echo "✅ $1"; PASS=$((PASS+1)); }
fail() { echo "❌ $1"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if [ ! -f "$HELPER" ]; then
  echo "❌ helper missing"
  exit 1
fi
bash -n "$HELPER" || fail "helper passes bash -n"
if [ ! -f "$INSTALLER" ]; then
  echo "❌ installer missing"
  exit 1
fi
bash -n "$INSTALLER" || fail "installer passes bash -n"

# --- --help lists ops ---
out="$("$HELPER" --help 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] && echo "$out" | grep -q "sysctl-set"; then pass "--help lists sysctl-set"; else fail "--help: $(echo "$out" | head -1)"; fi
if echo "$out" | grep -q "cleanup-temp"; then pass "--help lists cleanup-temp"; else fail "--help missing cleanup-temp"; fi
if echo "$out" | grep -q "start-unit"; then pass "--help lists start-unit"; else fail "--help missing start-unit"; fi

# --- unknown operation: exit 2 ---
"$HELPER" bogus >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "unknown operation exits 2"; else fail "unknown op rc=$rc (want 2)"; fi

# --- sysctl-set invalid key: exit 2 ---
"$HELPER" sysctl-set bogus 100 >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "sysctl-set invalid key exits 2"; else fail "invalid key rc=$rc"; fi

# --- sysctl-set invalid value: exit 2 ---
"$HELPER" sysctl-set vm.swappiness 500 >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "sysctl-set invalid value exits 2"; else fail "invalid value rc=$rc"; fi

# --- sysctl-set valid args non-root: exit 1 ---
"$HELPER" sysctl-set vm.swappiness 10 >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 1 ]; then pass "sysctl-set valid non-root exits 1"; else fail "sysctl-set non-root rc=$rc (want 1)"; fi

# --- cleanup-temp invalid root: exit 2 ---
"$HELPER" cleanup-temp /etc 1 10 >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "cleanup-temp invalid root exits 2"; else fail "cleanup-temp invalid root rc=$rc"; fi

# --- cleanup-temp invalid age: exit 2 ---
"$HELPER" cleanup-temp /tmp 0 10 >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "cleanup-temp invalid age exits 2"; else fail "cleanup-temp invalid age rc=$rc"; fi

# --- start-unit invalid name: exit 2 ---
"$HELPER" start-unit "bad name" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "start-unit invalid name exits 2"; else fail "start-unit invalid name rc=$rc"; fi

# --- start-unit critical unit: exit 2 ---
"$HELPER" start-unit sshd >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "start-unit critical unit exits 2"; else fail "start-unit critical rc=$rc"; fi

# --- start-unit unlisted unit: exit 2 ---
"$HELPER" start-unit nginx >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "start-unit unlisted unit exits 2"; else fail "start-unit unlisted rc=$rc"; fi

# --- policy file exists and valid ---
if [ -f "$POLICY_SRC" ]; then pass "polkit policy source exists"; else fail "policy source missing"; fi
if command -v xmllint >/dev/null 2>&1; then
  if xmllint --noout "$POLICY_SRC" 2>/dev/null; then pass "polkit policy is valid XML"; else fail "polkit policy invalid XML"; fi
else
  pass "xmllint not available; skipping XML validation"
fi

echo
echo "Task 5 (helper): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
