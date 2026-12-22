#!/bin/bash
# Spectre Suite — system stability baseline drift detection.
set -uo pipefail

SOURCE="${BASH_SOURCE[0]}"
if [ "$SOURCE" = "${SOURCE%/*}" ]; then
  SCRIPT_DIR=""
else
  SCRIPT_DIR="${SOURCE%/*}"
fi
source "$SCRIPT_DIR/lib.sh"

JSON_OUT=0
SNAPSHOT_FILE_ARG=""
BASELINE_FILE_ARG=""
while [ "$#" -gt 0 ]; do
  case "$1" in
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
    -h|--help) usage; exit 0 ;;
    *) echo "unknown: $1" >&2; exit 2 ;;
  esac
done

BASELINE="${BASELINE_FILE_ARG:-$BASELINE_FILE}"
SNAPSHOT="${SNAPSHOT_FILE_ARG:-$SNAPSHOT_FILE}"

[ -r "$BASELINE" ] || { echo "baseline not found: $BASELINE" >&2; exit 3; }
[ -r "$SNAPSHOT" ] || { echo "snapshot not found: $SNAPSHOT" >&2; exit 3; }

jget() {
  jq -r "$2" "$1" 2>/dev/null
}

CRITICAL=0; WARNING=0; INFO=0; FINDINGS=()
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
bpsi="$(jget "$BASELINE" '.memory.psi_full // empty')"
spsi="$(jget "$SNAPSHOT" '.memory.psi_full // empty')"
[ -z "$bt" ] && bt=""
[ -z "$bu" ] && bu=""
[ -z "$st" ] && st=""
[ -z "$su" ] && su=""
[ -z "$bpsi" ] && bpsi=""
[ -z "$spsi" ] && spsi=""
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
if [ "$spsi" -gt 0 ] 2>/dev/null; then
  add_finding critical "memory.psi_full" "$bpsi" "$spsi" "memory pressure (full) active"
fi

# --- systemd.failed_units: new failures are critical, resolved ones are info ---
bf="$(jget "$BASELINE" '.systemd.failed_units // []')"
sf="$(jget "$SNAPSHOT" '.systemd.failed_units // []')"
tmp1="$(mktemp)"
tmp2="$(mktemp)"
printf '%s\n' "$bf" | jq -r '.[]' 2>/dev/null | sort -u > "$tmp1"
printf '%s\n' "$sf" | jq -r '.[]' 2>/dev/null | sort -u > "$tmp2"
# comm -23 file1 file2 prints lines unique to file1. New failures are in the
# current snapshot but not the baseline; the old code had this reversed and
# reported resolved failures as new ones.
newf="$(comm -23 "$tmp2" "$tmp1")"
if [ -n "$newf" ]; then
  add_finding critical "systemd.failed_units" "[]" "$(echo "$newf" | tr '\n' ' ')" "new failed units: $(echo "$newf" | tr '\n' ' ')"
fi
resolvedf="$(comm -23 "$tmp1" "$tmp2")"
if [ -n "$resolvedf" ]; then
  add_finding info "systemd.failed_units" "$(echo "$bf" | tr '\n' ' ')" "$(echo "$sf" | tr '\n' ' ')" "failed units resolved since baseline: $(echo "$resolvedf" | tr '\n' ' ')"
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
  echo "=== Stability drift report ==="
  echo "critical: $CRITICAL, warning: $WARNING, info: $INFO"
  for f in "${FINDINGS[@]}"; do
    jq -r '"[\(.severity)] \(.path) expected=\(.expected) actual=\(.actual) \(.note)"' <<<"$f"
  done
fi
if [ "$CRITICAL" -gt 0 ]; then exit 2; elif [ "$WARNING" -gt 0 ]; then exit 1; fi
exit 0
