#!/bin/bash
# Spectre Suite — system stability full run (daily).
# Phases: collect -> drift -> remediate -> metrics.
# Exit codes: 0 clean, 1 warnings only, 2 critical, 3 input/baseline error,
#             4 lock held, 5 phase failure.
set -uo pipefail

SOURCE="${BASH_SOURCE[0]}"
if [ "$SOURCE" = "${SOURCE%/*}" ]; then
  SCRIPT_DIR=""
else
  SCRIPT_DIR="${SOURCE%/*}"
fi
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

COLLECT="${SCRIPT_DIR}/collect.sh"
DRIFT="${SCRIPT_DIR}/system-stability-drift.sh"
REMEDIATE="${SCRIPT_DIR}/system-stability-remediate.sh"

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
      echo "Usage: system-stability-full.sh [--apply|--dry-run] [--json] [--snapshot FILE] [--baseline FILE]"
      exit 0
      ;;
    *) echo "unknown: $1" >&2; exit 2 ;;
  esac
done

STAGE=0
run_stage() {
  local name="$1"; shift
  STAGE=$((STAGE+1))
  stability_info "stage $STAGE: $name"
}

# Phase 1: collect
run_stage "collect"
[ -n "$SNAPSHOT_FILE_ARG" ] || SNAPSHOT_FILE_ARG="$SNAPSHOT_FILE"
# collect writes to SNAPSHOT_FILE by default; pass --out for custom path.
if [ -x "$COLLECT" ]; then
  if ! "$COLLECT" --out "$SNAPSHOT_FILE_ARG"; then
    stability_error "collect phase failed"
    exit 5
  fi
else
  stability_error "collect.sh not found: $COLLECT"
  exit 5
fi

# Phase 2: drift
run_stage "drift"
DRIFT_ARGS=(--snapshot "$SNAPSHOT_FILE_ARG")
[ -n "$BASELINE_FILE_ARG" ] || BASELINE_FILE_ARG="$BASELINE_FILE"
DRIFT_ARGS+=(--baseline "$BASELINE_FILE_ARG")
[ "$JSON_OUT" -eq 1 ] && DRIFT_ARGS+=(--json)
DRIFT_OUTPUT="$(mktemp)"
if "$DRIFT" "${DRIFT_ARGS[@]}" > "$DRIFT_OUTPUT" 2>&1; then
  drift_rc=0
else
  # Capture the drift exit status without inverting it: `!` would make $? 0.
  drift_rc=$?
fi
cat "$DRIFT_OUTPUT" >&2
rm -f "$DRIFT_OUTPUT"

# Phase 3: remediate (only if apply requested)
if [ "$APPLY" -eq 1 ]; then
  run_stage "remediate"
  if [ -x "$REMEDIATE" ]; then
    REMEDIATE_ARGS=()
    [ "$DRY_RUN" -eq 1 ] && REMEDIATE_ARGS+=(--dry-run)
    REMEDIATE_ARGS+=(--baseline "$BASELINE_FILE_ARG")
    [ "$JSON_OUT" -eq 1 ] && REMEDIATE_ARGS+=(--json)
    if ! "$REMEDIATE" "${REMEDIATE_ARGS[@]}"; then
      stability_error "remediate phase failed"
      exit 5
    fi
  else
    stability_warn "remediate helper not found: $REMEDIATE"
  fi
fi

# Phase 4: metrics
run_stage "metrics"
stability_info "full run complete (drift rc=$drift_rc)"

if [ "$drift_rc" -eq 2 ]; then exit 2; elif [ "$drift_rc" -eq 1 ]; then exit 1; fi
exit 0