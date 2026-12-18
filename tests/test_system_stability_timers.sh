#!/bin/bash
# Tests for install-system-stability-timers.sh (Task 7).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
INSTALLER="$PROJECT_ROOT/spectre/actions/systemd/install-system-stability-timers.sh"

PASS=0
FAIL=0
pass() { echo "✅ $1"; PASS=$((PASS+1)); }
fail() { echo "❌ $1"; FAIL=$((FAIL+1)); }

if [ ! -f "$INSTALLER" ]; then
  echo "❌ installer missing"
  exit 1
fi
bash -n "$INSTALLER" || fail "installer passes bash -n"

# --- --print contains both schedules/job names ---
out="$("$INSTALLER" --print 2>&1)"
rc=$?
if [ "$rc" -eq 0 ]; then pass "--print exits 0"; else fail "--print rc=$rc"; fi

if echo "$out" | grep -q "maintenance/system-stability-check"; then
  pass "--print contains check job name"
else
  fail "--print missing check job"
fi

if echo "$out" | grep -q "system-stability-full"; then
  pass "--print contains full job name"
else
  fail "--print missing full job"
fi

if echo "$out" | grep -q "0/15:00"; then
  pass "--print contains 15-minute check schedule"
else
  fail "--print missing 15-minute schedule"
fi

if echo "$out" | grep -q "03:30:00"; then
  pass "--print contains daily 03:30 full schedule"
else
  fail "--print missing full schedule"
fi

if echo "$out" | grep -q "Persistent=true"; then
  pass "--print contains Persistent=true"
else
  fail "--print missing Persistent=true"
fi

if echo "$out" | grep -q "RandomizedDelaySec=10min"; then
  pass "--print contains 10min jitter"
else
  fail "--print missing jitter"
fi

# --print should not contain spectre-backup-catchup
if echo "$out" | grep -q "spectre-backup-catchup"; then
  fail "--print unexpectedly contains spectre-backup-catchup"
else
  pass "--print no backup-catchup"
fi

# --- --help ---
"$INSTALLER" --help >/dev/null 2>&1 && pass "--help exits 0" || fail "--help non-zero"

# --- invalid flag exit 2 ---
"$INSTALLER" --bogus >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then pass "invalid flag exits 2"; else fail "invalid flag rc=$rc (want 2)"; fi

# --- --migrate-security-monitor without --apply: print only, no mutating verbs ---
mig_out="$("$INSTALLER" --migrate-security-monitor 2>&1)"
rc=$?
if [ "$rc" -eq 0 ]; then pass "migrate without --apply exits 0"; else fail "migrate rc=$rc"; fi

# Ensure it prints the plan but doesn't call systemctl stop/disable/mask
# (The installer prints exact commands; a stub systemctl would show them).
# We check that --migrate without --apply does not actually invoke systemctl
# by running in an environment where systemctl is a failing stub.
T2="$(mktemp -d)"
mkdir -p "$T2/bin"
cat > "$T2/bin/systemctl" <<'STUB'
#!/bin/bash
echo "STUB-CALLED systemctl $*" >> "$STUB_LOG"
exit 0
STUB
cat > "$T2/bin/pkexec" <<'PKEXEC'
#!/bin/bash
exec "$@"
PKEXEC
chmod +x "$T2/bin/systemctl" "$T2/bin/pkexec"
export STUB_LOG="$T2/stub.log"
export PATH="$T2/bin:$PATH"

"$INSTALLER" --migrate-security-monitor >/dev/null 2>&1
if [ -f "$T2/stub.log" ] && grep -q "systemctl stop" "$T2/stub.log"; then
  fail "migrate without --apply called systemctl"
else
  pass "migrate without --apply does not call systemctl stop/disable"
fi

# --- --migrate-security-monitor --apply would call systemctl (stub records) ---
# Stub pkexec so non-root runs the helper directly, and stub systemctl.
T3="$(mktemp -d)"
mkdir -p "$T3/bin"
cat > "$T3/bin/systemctl" <<'STUB'
#!/bin/bash
echo "STUB-CALLED systemctl $*" >> "$STUB_LOG"
exit 0
STUB
cat > "$T3/bin/pkexec" <<'PKEXEC'
#!/bin/bash
exec "$@"
PKEXEC
chmod +x "$T3/bin/systemctl" "$T3/bin/pkexec"
export STUB_LOG="$T3/stub.log"
export PATH="$T3/bin:$PATH"

# install -d needs root; make the installer skip log write when not root
# by pre-creating the log dir.
mkdir -p /var/log/spectre-stability 2>/dev/null || true
"$INSTALLER" --migrate-security-monitor --apply >/dev/null 2>&1 || true
if [ -f "$T3/stub.log" ] && grep -q "systemctl stop" "$T3/stub.log"; then
  pass "migrate --apply calls systemctl stop"
else
  fail "migrate --apply did not call systemctl stop"
fi

echo
echo "Task 7 (timers): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
