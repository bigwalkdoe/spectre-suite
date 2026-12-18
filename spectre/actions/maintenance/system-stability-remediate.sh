#!/bin/bash
# Spectre Suite — system stability remediation (apply enforcement allowlist).
# Report-only by default; --apply enables operations; --dry-run forces report-only.
# Operations: start-unit, sysctl-set, cleanup-temp (when SPECTRE_STABILITY_ENABLE_CLEANUP=1).
# Writes remediation-<timestamp>.json with planned/applied/skipped/failed.
# Exit codes: 0 report completed, 1 warnings only, 2 applied operation failed (--strict),
#             3 input/baseline error, 4 lock held.
set -uo pipefail

SOURCE="${BASH_SOURCE[0]}"
if [ "$SOURCE" = "${SOURCE%/*}" ]; then
  SCRIPT_DIR=""
else
  SCRIPT_DIR="${SOURCE%/*}"
fi
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

jget() {
  jq -r "$2" "$1" 2>/dev/null
}


APPLY=0
DRY_RUN=0
JSON_OUT=0
SNAPSHOT_FILE_ARG=""
BASELINE_FILE_ARG=""
STRICT=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --json) JSON_OUT=1; shift ;;
    --strict) STRICT=1; shift ;;
    --snapshot)
      shift
      [ "$#" -gt 0 ] || { echo "missing --snapshot" >&2; exit 2; }
      SNAPSHOT_FILE_ARG="$1"
      shift
      ;;
    --baseline)
      shift
      [ "$#" -gt 0 ] || { echo "missing --baseline" >&2; exit 2; }
      BASELINE_FILE_ARG="$1"
      shift
      ;;
    -h|--help)
      echo "Usage: system-stability-remediate.sh [--apply|--dry-run] [--json] [--strict] [--snapshot FILE] [--baseline FILE]"
      echo "  --apply       Enable remediation operations"
      echo "  --dry-run     Report-only even if --apply given"
      echo "  --json        Print findings as JSON"
      echo "  --strict      Exit 2 if any applied operation failed"
      echo "  --snapshot FILE  Source snapshot (default: $SNAPSHOT_FILE)"
      echo "  --baseline FILE  Approved baseline (default: $BASELINE_FILE)"
      exit 0
      ;;
    *) echo "unknown: $1" >&2; exit 2 ;;
  esac
done

BASELINE="${BASELINE_FILE_ARG:-$BASELINE_FILE}"
SNAPSHOT="${SNAPSHOT_FILE_ARG:-$SNAPSHOT_FILE}"

[ -r "$BASELINE" ] || { echo "baseline not found: $BASELINE" >&2; exit 3; }
[ -r "$SNAPSHOT" ] || { echo "snapshot not found: $SNAPSHOT" >&2; exit 3; }

# Check lock
stability_lock || { stability_error "another run holds lock"; exit 4; }

# Remediation can only be enabled as root
remediation_enabled() {
  [ "$APPLY" -eq 1 ] && [ "$DRY_RUN" -eq 0 ]
}

FINDINGS=()
add_finding() {
  local sev="$1" path="$2" exp="$3" act="$4" note="$5"
  FINDINGS+=("$(jq -nc --arg s "$sev" --arg p "$path" --arg e "$exp" --arg a "$act" --arg n "$note" '{severity:$s,path:$p,expected:$e,actual:$a,note:$n}')")
  case "$sev" in
    critical) CRITICAL=$((CRITICAL+1)) ;;
    warning) WARNING=$((WARNING+1)) ;;
    *) INFO=$((INFO+1)) ;;
  esac
}

REMEDIATED=()
add_remediated() {
  local op="$1" arg="$2" status="$3" detail="$4"
  REMEDIATED+=("$(jq -nc --arg op "$op" --arg arg_name "$arg" --arg status "$status" --arg detail "$detail" '{operation:$op,arg:$arg_name,status:$status,detail:$detail}')")
}

CRITICAL=0; WARNING=0; INFO=0

# --- host.hostname drift (warning) ---
bh="$(jget "$BASELINE" '.host.hostname // empty')"
sh="$(jget "$SNAPSHOT" '.host.hostname // empty')"
[ -z "$bh" ] && bh=""
[ -z "$sh" ] && sh=""
if [ "$bh" != "$sh" ]; then
  add_finding warning "host.hostname" "$bh" "$sh" "host identity changed"
fi

# --- disk."/".use_percent ---
bu="$(jget "$BASELINE" '.disk["/"].use_percent // empty')"
su="$(jget "$SNAPSHOT" '.disk["/"].use_percent // empty')"
[ -z "$bu" ] && bu=""
[ -z "$su" ] && su=""
if [ "$bu" != "$su" ] && [ -n "$su" ]; then
  sev="info"
  if [ "$su" -ge 90 ] 2>/dev/null; then sev="critical"
  elif [ "$su" -ge 80 ] 2>/dev/null; then sev="warning"; fi
  add_finding "$sev" 'disk["/"].use_percent' "$bu" "$su" "root disk use changed"
fi

# --- memory swap ---
bt="$(jget "$BASELINE" '.memory.swap_total_kb // empty')"
bu_b="$(jget "$BASELINE" '.memory.swap_used_kb // empty')"
st="$(jget "$SNAPSHOT" '.memory.swap_total_kb // empty')"
su="$(jget "$SNAPSHOT" '.memory.swap_used_kb // empty')"
if [ -n "$su" ] && [ -n "$st" ] && [ "$st" -gt 0 ] 2>/dev/null; then
  ratio="$(awk -v u="$su" -v t="$st" 'BEGIN{printf "%.3f", u/t}')"
  if awk -v r="$ratio" 'BEGIN{exit !(r>0.9)}'; then
    add_finding critical "memory.swap_used_kb" "$bu_b" "$su" "swap usage ${ratio} of total"
  elif awk -v r="$ratio" 'BEGIN{exit !(r>0.5)}'; then
    add_finding warning "memory.swap_used_kb" "$bu_b" "$su" "swap usage ${ratio} of total"
  else
    add_finding info "memory.swap_used_kb" "$bu_b" "$su" "swap usage ${ratio} of total"
  fi
fi

# --- systemd.failed_units: new failures are critical ---
bf="$(jget "$BASELINE" '.systemd.failed_units // []')"
sf="$(jget "$SNAPSHOT" '.systemd.failed_units // []')"
tmp1="$(mktemp)"
tmp2="$(mktemp)"
printf '%s\n' "$bf" | jq -r '.[]' 2>/dev/null | sort -u > "$tmp1"
printf '%s\n' "$sf" | jq -r '.[]' 2>/dev/null | sort -u > "$tmp2"
newf="$(comm -23 "$tmp1" "$tmp2")"
rm -f "$tmp1" "$tmp2"
if [ -n "$newf" ]; then
  add_finding critical "systemd.failed_units" "[]" "$(echo "$newf" | tr '\n' ' ')" "new failed units: $(echo "$newf" | tr '\n' ' ')"
fi

# --- remediation operations ---
REMEDIAION_FAILED=0

if remediation_enabled; then
  stability_info "remediation enabled (--apply)"

  # 1. start-unit for allowlisted failed units (never critical/restart)
  if [ -n "$newf" ]; then
    while IFS= read -r unit; do
      [ -z "$unit" ] && continue
      if is_critical_unit "$unit"; then
        add_remediated "start-unit" "$unit" "skipped" "critical unit not remediated"
      elif is_allowed_unit "$unit"; then
        stability_info "remediate: start-unit $unit"
        if run_helper start-unit "$unit"; then
          add_remediated "start-unit" "$unit" "applied" "unit started"
        else
          add_remediated "start-unit" "$unit" "failed" "helper rc=$?"
          REMEDIAION_FAILED=1
        fi
      else
        add_remediated "start-unit" "$unit" "skipped" "unit not in allowlist"
      fi
    done <<< "$newf"
  fi

  # 2. sysctl-set for allowlisted keys when drift equals baseline value
  local_keys="vm.swappiness vm.vfs_cache_pressure"
  for key in $local_keys; do
    b_val="$(jget "$BASELINE" '.sysctl."'$key'" // empty')"
    s_val="$(jget "$SNAPSHOT" '.sysctl."'$key'" // empty')"
    [ -z "$b_val" ] && b_val=""
    [ -z "$s_val" ] && s_val=""
    if [ -n "$b_val" ] && [ -n "$s_val" ] && [ "$b_val" != "$s_val" ]; then
      stability_info "remediate: sysctl-set $key $b_val"
      if run_helper sysctl-set "$key" "$b_val"; then
        add_remediated "sysctl-set" "$key=$b_val" "applied" "drift corrected"
      else
        add_remediated "sysctl-set" "$key=$b_val" "failed" "helper rc=$?"
        REMEDIAION_FAILED=1
      fi
    fi
  done

  # 3. cleanup-temp only when SPECTRE_STABILITY_ENABLE_CLEANUP=1 and temp usage above threshold
  if [ "${SPECTRE_STABILITY_ENABLE_CLEANUP:-0}" -eq 1 ]; then
    tmp_use="$(jget "$SNAPSHOT" '.temp.root_use_percent // empty')"
    if [ -n "$tmp_use" ] && [ "$tmp_use" -gt 80 ] 2>/dev/null; then
      stability_info "remediate: cleanup-temp /tmp 7 10000"
      if run_helper cleanup-temp /tmp 7 10000; then
        add_remediated "cleanup-temp" "/tmp 7d max10000" "applied" "temp usage above 80%"
      else
        add_remediated "cleanup-temp" "/tmp 7d max10000" "failed" "helper rc=$?"
        REMEDIAION_FAILED=1
      fi
    fi
  else
    add_remediated "cleanup-temp" "disabled" "skipped" "SPECTRE_STABILITY_ENABLE_CLEANUP not set"
  fi
else
  stability_info "remediation report-only (no --apply; use --dry-run to force report-only)"
fi

# --- output ---
fj="[]"
for f in "${FINDINGS[@]}"; do
  fj="$(jq -n --argjson fj "$fj" --argjson f "$f" '$fj + [$f]')"
done
rj="[]"
for r in "${REMEDIATED[@]}"; do
  rj="$(jq -n --argjson rj "$rj" --argjson r "$r" '$rj + [$r]')"
done

TS="$(date +%Y%m%d_%H%M%S)"
REMEDIATION_JSON="$STATE_DIR/remediation-$TS.json"

if [ "$JSON_OUT" -eq 1 ]; then
  jq -n \
    --argjson c "$CRITICAL" --argjson w "$WARNING" --argjson i "$INFO" \
    --argjson f "$fj" --argjson r "$rj" \
    '{summary:{critical:$c,warning:$w,info:$i},findings:$f,remediated:$r}'
else
  echo "=== Stability remediation report ==="
  echo "critical: $CRITICAL, warning: $WARNING, info: $INFO"
  echo "remediated: ${#REMEDIATED[@]} operations"
  for f in "${FINDINGS[@]}"; do
    jq -r '"[\(.severity)] \(.path) expected=\(.expected) actual=\(.actual) \(.note)"' <<<"$f"
  done
  for r in "${REMEDIATED[@]}"; do
    jq -r '"[\(.status)] \(.operation) \(.arg) \(.detail)"' <<<"$r"
  done
fi

# Write remediation JSON file
mkdir -p "$STATE_DIR" 2>/dev/null || true
jq -n \
  --arg ts "$TS" \
  --argjson c "$CRITICAL" --argjson w "$WARNING" --argjson i "$INFO" \
  --argjson f "$fj" --argjson r "$rj" \
  '{timestamp:$ts,summary:{critical:$c,warning:$w,info:$i},findings:$f,remediated:$r}' \
  > "$REMEDIATION_JSON"
stability_info "remediation written to $REMEDIATION_JSON"

# Exit codes
if [ "$STRICT" -eq 1 ] && [ "$REMEDIAION_FAILED" -eq 1 ]; then
  exit 2
elif [ "$CRITICAL" -gt 0 ]; then
  exit 2
elif [ "$WARNING" -gt 0 ]; then
  exit 1
fi
exit 0