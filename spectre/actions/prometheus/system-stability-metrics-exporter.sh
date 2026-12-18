#!/bin/bash
# Spectre System Stability Metrics Exporter (textfile)
#
# Emits spectre_stability_* Prometheus metrics from the latest snapshot and
# baseline meta. Missing data yields zero/unknown-safe values and exit 0 so
# the metrics timer never fails because one probe is stale.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPECTRE_REPO_ROOT="${SPECTRE_REPO_ROOT:-$(cd "$SCRIPT_DIR/../../.." && pwd)}"
OUTPUT_DIR="${1:-$SPECTRE_REPO_ROOT/prometheus/business-metrics}"
OUT="$OUTPUT_DIR/system_stability_metrics.prom"
TMP="$OUTPUT_DIR/.system_stability_metrics.prom.$$"

# Paths overridable for tests and root vs user runs.
STABILITY_ROOT="${SPECTRE_STABILITY_ROOT:-/var/lib/spectre/system-stability}"
SNAPSHOT_FILE="${SPECTRE_STABILITY_SNAPSHOT:-$STABILITY_ROOT/state/latest.json}"
BASELINE_FILE="${SPECTRE_STABILITY_BASELINE:-$STABILITY_ROOT/baseline.json}"
BASELINE_META_FILE="${SPECTRE_STABILITY_BASELINE_META:-$STABILITY_ROOT/baseline.meta.json}"

# Remediation enabled when --apply was used (set by caller via env in full runs).
REMEDIATION_ENABLED="${SPECTRE_STABILITY_REMEDIATION_ENABLED:-0}"

mkdir -p "$OUTPUT_DIR"
now=$(date +%s)

emit() { printf '%s\n' "$@" >> "$TMP"; }
gauge_help() { emit "# HELP $1 $2" "# TYPE $1 gauge"; }

jget() { jq -r "$2" "$1" 2>/dev/null; }

# --- data availability ---
have_snapshot=0; have_baseline=0; have_meta=0
[ -r "$SNAPSHOT_FILE" ] && have_snapshot=1
[ -r "$BASELINE_FILE" ] && have_baseline=1
[ -r "$BASELINE_META_FILE" ] && have_meta=1

# --- last run / duration ---
last_run=0
duration=0
last_run_epoch=0
if [ -r "$SNAPSHOT_FILE" ]; then
  last_run="$(jget "$SNAPSHOT_FILE" '.schema.collected_at // empty')"
  # epoch from ISO timestamp
  if [ -n "$last_run" ] && command -v date >/dev/null 2>&1; then
    last_run_epoch="$(date -d "$last_run" +%s 2>/dev/null || echo 0)"
  else
    last_run_epoch=0
  fi
fi
if [ "$last_run_epoch" -gt 0 ] 2>/dev/null; then
  last_run_epoch="$(date -d "$last_run" +%s 2>/dev/null || echo "$now")"
fi

# --- drift counts (from snapshot vs baseline; use snapshot summary if available) ---
drift_critical=0
drift_warning=0
drift_info=0
if [ "$have_snapshot" -eq 1 ] && [ "$have_baseline" -eq 1 ]; then
  # If snapshot carries drift summary, prefer it; else compute from disk/memory/systemd quickly.
  dc="$(jget "$SNAPSHOT_FILE" '.drift.summary.critical // empty')"
  dw="$(jget "$SNAPSHOT_FILE" '.drift.summary.warning // empty')"
  di="$(jget "$SNAPSHOT_FILE" '.drift.summary.info // empty')"
  if [ -n "$dc" ] && [ -n "$dw" ] && [ -n "$di" ]; then
    drift_critical="$dc"; drift_warning="$dw"; drift_info="$di"
  else
    # Fallback: compare disk use and swap and failed units (best-effort).
    b_use="$(jget "$BASELINE_FILE" '.disk["/"].use_percent // empty')"
    s_use="$(jget "$SNAPSHOT_FILE" '.disk["/"].use_percent // empty')"
    if [ -n "$b_use" ] && [ -n "$s_use" ] && [ "$b_use" != "$s_use" ]; then
      if [ "$s_use" -ge 90 ] 2>/dev/null; then drift_critical=$((drift_critical+1))
      elif [ "$s_use" -ge 80 ] 2>/dev/null; then drift_warning=$((drift_warning+1))
      else drift_info=$((drift_info+1)); fi
    fi
  fi
fi

# --- disk root use ---
disk_root=0
disk_root="$(jget "$SNAPSHOT_FILE" '.disk["/"].use_percent // empty')"
[ -z "$disk_root" ] && disk_root=0

# --- load / memory ---
load1=0; load5=0; load15=0
mem_available=0
if [ -r "$SNAPSHOT_FILE" ]; then
  load1="$(jget "$SNAPSHOT_FILE" '.load.load1 // empty')"
  load5="$(jget "$SNAPSHOT_FILE" '.load.load5 // empty')"
  load15="$(jget "$SNAPSHOT_FILE" '.load.load15 // empty')"
  mem_available="$(jget "$SNAPSHOT_FILE" '.memory.available_bytes // empty')"
fi
[ -z "$load1" ] && load1=0
[ -z "$load5" ] && load5=0
[ -z "$load15" ] && load15=0
[ -z "$mem_available" ] && mem_available=0

# --- failed units ---
failed_units=0
if [ -r "$SNAPSHOT_FILE" ]; then
  failed_units="$(jget "$SNAPSHOT_FILE" '.systemd.failed_units | length // 0' 2>/dev/null || echo 0)"
fi
[ -z "$failed_units" ] && failed_units=0

# --- baseline age ---
baseline_age=0
if [ "$have_meta" -eq 1 ]; then
  meta_ts="$(jget "$BASELINE_META_FILE" '.approved_at // .collected_at // empty')"
  if [ -n "$meta_ts" ]; then
    meta_epoch="$(date -d "$meta_ts" +%s 2>/dev/null || echo 0)"
    [ "$meta_epoch" -gt 0 ] && baseline_age=$((now - meta_epoch))
  fi
fi

# --- heavy scanner 15-min indicator (0/1) ---
heavy_15min=0
if [ -r "$SNAPSHOT_FILE" ]; then
  hs="$(jget "$SNAPSHOT_FILE" '.systemd.timers.security-monitor.timer.next_elapse // empty')"
  # If the heavy 15-min timer is active/next elapse within 15 min, flag 1.
  if [ -n "$hs" ]; then
    hs_epoch="$(date -d "$hs" +%s 2>/dev/null || echo 0)"
    if [ "$hs_epoch" -gt 0 ] 2>/dev/null && [ "$((hs_epoch - now))" -le 900 ] 2>/dev/null; then
      heavy_15min=1
    fi
  fi
fi

# --- remediation enabled ---
remediation_enabled="$REMEDIATION_ENABLED"

# --- emit ---
gauge_help "spectre_stability_last_run_timestamp_seconds" "Unix timestamp of the last stability run snapshot"
emit "spectre_stability_last_run_timestamp_seconds $last_run_epoch"

gauge_help "spectre_stability_run_duration_seconds" "Duration of the last full run (0 if unknown)"
emit "spectre_stability_run_duration_seconds $duration"

gauge_help "spectre_stability_drift_critical" "Count of critical drift findings"
emit "spectre_stability_drift_critical $drift_critical"

gauge_help "spectre_stability_drift_warning" "Count of warning drift findings"
emit "spectre_stability_drift_warning $drift_warning"

gauge_help "spectre_stability_drift_info" "Count of info drift findings"
emit "spectre_stability_drift_info $drift_info"

gauge_help "spectre_stability_disk_root_use_percent" "Root filesystem use percent"
emit "spectre_stability_disk_root_use_percent $disk_root"

gauge_help "spectre_stability_load1" "1-minute load average"
emit "spectre_stability_load1 $load1"

gauge_help "spectre_stability_load5" "5-minute load average"
emit "spectre_stability_load5 $load5"

gauge_help "spectre_stability_load15" "15-minute load average"
emit "spectre_stability_load15 $load15"

gauge_help "spectre_stability_memory_available_bytes" "Available memory bytes"
emit "spectre_stability_memory_available_bytes $mem_available"

gauge_help "spectre_stability_failed_units" "Number of failed systemd units"
emit "spectre_stability_failed_units $failed_units"

gauge_help "spectre_stability_baseline_age_seconds" "Age of the approved baseline in seconds"
emit "spectre_stability_baseline_age_seconds $baseline_age"

gauge_help "spectre_stability_heavy_scanner_15min" "1 if the every-15-minute security scanner timer is active, else 0"
emit "spectre_stability_heavy_scanner_15min $heavy_15min"

gauge_help "spectre_stability_remediation_enabled" "1 if remediation is enabled for the last run, else 0"
emit "spectre_stability_remediation_enabled $remediation_enabled"

mv "$TMP" "$OUT" 2>/dev/null || { rm -f "$TMP"; exit 0; }
exit 0
