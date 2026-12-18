#!/bin/bash
# Tests for prometheus/system-stability-metrics-exporter.sh (Task 8).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
EXPORTER="$PROJECT_ROOT/spectre/actions/prometheus/system-stability-metrics-exporter.sh"

PASS=0
FAIL=0
pass() { echo "✅ $1"; PASS=$((PASS+1)); }
fail() { echo "❌ $1"; FAIL=$((FAIL+1)); }

if [ ! -f "$EXPORTER" ]; then
  echo "❌ exporter missing"
  exit 1
fi
bash -n "$EXPORTER" || fail "exporter passes bash -n"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# Isolate from any real host baseline/snapshot (paths are overridable).
export SPECTRE_STABILITY_ROOT="$T/empty-root"

# --- missing files: valid output with zeros, exit 0 ---
"$EXPORTER" "$T/missing" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then pass "missing files exit 0"; else fail "missing files rc=$rc (want 0)"; fi
if [ -f "$T/missing/system_stability_metrics.prom" ]; then
  pass "missing files wrote metrics"
  # All key metrics present with 0
  for m in spectre_stability_disk_root_use_percent spectre_stability_failed_units spectre_stability_heavy_scanner_15min spectre_stability_remediation_enabled spectre_stability_load1 spectre_stability_memory_available_bytes spectre_stability_baseline_age_seconds spectre_stability_drift_critical; do
    if grep -q "^$m 0$" "$T/missing/system_stability_metrics.prom"; then
      pass "missing files: $m == 0"
    else
      fail "missing files: $m not 0"
    fi
  done
else
  fail "missing files: metrics file not written"
fi

# --- synthetic snapshot/baseline: expected values ---
export SPECTRE_STABILITY_ROOT="$T/root"
mkdir -p "$T/root/state"
python3 <<PYEOF
import json
snap = {
  "schema": {"schema_version": 1, "collected_at": "2026-12-18T00:00:00Z"},
  "host": {"hostname": "testhost"},
  "disk": {"/": {"use_percent": 92}},
  "load": {"load1": 2.5, "load5": 3.0, "load15": 4.0},
  "memory": {"available_bytes": 8000000000},
  "systemd": {"failed_units": ["svc1.service", "svc2.service"]}
}
open("$T/root/state/latest.json","w").write(json.dumps(snap))
PYEOF
echo '{"approved_at":"2026-12-18T00:00:00Z"}' > "$T/root/baseline.meta.json"

"$EXPORTER" "$T/synth" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then pass "synthetic run exit 0"; else fail "synthetic rc=$rc"; fi
M="$T/synth/system_stability_metrics.prom"

if grep -q "^spectre_stability_disk_root_use_percent 92$" "$M"; then pass "disk_root_use_percent == 92"; else fail "disk_root_use_percent wrong: $(grep 'disk_root_use_percent ' "$M" 2>/dev/null | tail -1)"; fi
if grep -q "^spectre_stability_failed_units 2$" "$M"; then pass "failed_units == 2"; else fail "failed_units wrong: $(grep 'failed_units ' "$M" 2>/dev/null | tail -1)"; fi
if grep -q "^spectre_stability_load1 2.5$" "$M"; then pass "load1 == 2.5"; else fail "load1 wrong: $(grep 'load1 ' "$M" 2>/dev/null | tail -1)"; fi
if grep -q "^spectre_stability_load15 4.0$" "$M"; then pass "load15 == 4.0"; else fail "load15 wrong: $(grep 'load15 ' "$M" 2>/dev/null | tail -1)"; fi
if grep -q "^spectre_stability_memory_available_bytes 8000000000$" "$M"; then pass "memory_available == 8000000000"; else fail "memory_available wrong"; fi
if grep -q "^spectre_stability_remediation_enabled 0$" "$M"; then pass "remediation_enabled == 0 (default)"; else fail "remediation_enabled wrong"; fi
# baseline age should be > 0 (since meta is from 2026-12-18 and now is 2026-12-18+)
age="$(grep '^spectre_stability_baseline_age_seconds ' "$M" 2>/dev/null | tail -1 | awk '{print $2}')"
if [ -n "$age" ] && [ "$age" -gt 0 ] 2>/dev/null; then pass "baseline_age_seconds > 0 ($age)"; else fail "baseline_age_seconds not > 0 ($age)"; fi

# --- heavy scanner flag ---
# Synthetic snapshot without a timer key -> should be 0
if grep -q "^spectre_stability_heavy_scanner_15min 0$" "$M"; then pass "heavy_scanner_15min == 0 (no timer)"; else fail "heavy_scanner_15min wrong"; fi

echo
echo "Task 8 (metrics): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
