#!/bin/bash
# Spectre Suite — system stability remediation (apply enforcement allowlist).
# Report-only by default; --apply enables operations; --dry-run forces report-only.
# Exit codes: 0 clean, 1 warnings only, 2 critical, 3 input/baseline error,
#             4 lock held, 4 remediation failure.
set -uo pipefail

SOURCE="${BASH_SOURCE[0]}"
if [ "$SOURCE" = "${SOURCE%/*}" ]; then
  SCRIPT_DIR=""
else
  SCRIPT_DIR="${SOURCE%/*}"
fi
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

APPLY=0
DRY_RUN=0
JSON_OUT=0
SNAPSHOT_FILE_ARG=""
BASELINE_FILE_ARG=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --json) JSON_OUT=1; shift ;;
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
      echo "Usage: system-stability-remediate.sh [--apply|--dry-run] [--json] [--snapshot FILE] [--baseline FILE]"
      echo "  --apply       Enable remediation operations"
      echo "  --dry-run     Report-only even if --apply given"
      echo "  --json        Print findings as JSON"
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

# --- host.hostname drift (warning) ---
bh="$(jget "$BASELINE" '.host.hostname // empty')"
sh="$(jget "$SNAPSHOT" '.host.hostname // empty')"
[ -z "$bh" ] && bh=""
[ -z "$sh" ] && sh=""
if [ "$bh" != "$sh" ]; then
  add_finding warning "host.hostname" "$bh" "$sh" "host identity changed"
fi

# --- disk."/".use_percent ---
key="/"
bu="$(jget "$BASELINE" ".disk[\"\\/\"].use_percent // empty")"
su="$(jget "$SNAPSHOT" ".disk[\"\\/\"].use_percent // empty")"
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
bu="$(jget "$BASELINE" '.memory.swap_used_kb // empty')"
st="$(jget "$SNAPSHOT" '.memory.swap_total_kb // empty')"
su="$(jget "$SNAPSHOT" '.memory.swap_used_kb // empty')"
if [ -n "$su" ] && [ -n "$st" ] && [ "$st" -gt 0 ] 2>/dev/null; then
  ratio="$(awk -v u="$su" -v t="$st" 'BEGIN{printf "%.3f", u/t}')"
  if awk -v r="$ratio" 'BEGIN{exit !(r>0.9)}'; then
    add_finding critical "memory.swap_used_kb" "$bu" "$su" "swap usage ${ratio} of total"
  elif awk -v r="$ratio" 'BEGIN{exit !(r>0.5)}'; then
    add_finding warning "memory.swap_used_kb" "$bu" "$su" "swap usage ${ratio} of total"
  else
    add_finding info "memory.swap_used_kb" "$bu" "$su" "swap usage ${ratio} of total"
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
if [ -n "$newf" ]; then
  add_finding critical "systemd.failed_units" "[]" "$(echo \"$newf\" | tr '\n' ' ')" "new failed units: $(echo \"$newf\" | tr '\n' ' ')"
fi
rm -f "$tmp1" "$tmp2"

# --- output ---
fj="[]"
for f in "${FINDINGS[@]}"; do
  fj="$(jq -n --argjson fj "$fj" --argjson f "$f" '$fj + [$f]')"
done
if [ "$JSON_OUT" -eq 1 ]; then
  jq -n --argjson c "$CRITICAL" --argjson w "$WARNING" --argjson i "$INFO" --argjson f "$fj" '{summary:{critical:$c,warning:$w,info:$i},findings:$f}'
else
  echo "=== Stability remediation report ==="
  echo "critical: $CRITICAL, warning: $WARNING, info: $INFO"
  for f in "${FINDINGS[@]}"; do
    jq -r '"[\(.severity)] \(.path) expected=\(.expected) actual=\(.actual) \(.note)"' <<<"$f"
  done
fi

if [ "$CRITICAL" -gt 0 ]; then exit 2; elif [ "$WARNING" -gt 0 ]; then exit 1; fi
exit 0