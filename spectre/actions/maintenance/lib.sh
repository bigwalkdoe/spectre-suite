#!/bin/bash
# Shared helpers for maintenance/system-stability actions.
# Sourced by the action scripts; never executed directly.
#
# Paths and behavior can be overridden for tests and for root vs. user runs:
#   SPECTRE_STABILITY_ROOT           state root (root: /var/lib/spectre/system-stability)
#   SPECTRE_STABILITY_STATE_DIR      snapshot/log state directory
#   SPECTRE_STABILITY_BASELINE       approved baseline JSON path
#   SPECTRE_STABILITY_HELPER         privileged helper path
#   SPECTRE_STABILITY_ALLOWLIST      allowed-units path
#
# Registry jobs dispatch these scripts unprivileged. Privileged work goes
# through the pkexec helper; the dispatcher itself is never run as root for
# these jobs.

# The path variables below are consumed by the sourcing action scripts.
# shellcheck disable=SC2034


stability_default_root() {
  if [ -n "${SPECTRE_STABILITY_ROOT:-}" ]; then
    printf '%s' "$SPECTRE_STABILITY_ROOT"
  elif [ "$(id -u)" -eq 0 ]; then
    printf '%s' "/var/lib/spectre/system-stability"
  else
    printf '%s' "${XDG_STATE_HOME:-$HOME/.local/state}/spectre-suite/system-stability"
  fi
}

STABILITY_ROOT="$(stability_default_root)"
STATE_DIR="${SPECTRE_STABILITY_STATE_DIR:-$STABILITY_ROOT/state}"
LOG_DIR="${SPECTRE_STABILITY_LOG_DIR:-$STATE_DIR/logs}"
BASELINE_FILE="${SPECTRE_STABILITY_BASELINE:-$STABILITY_ROOT/baseline.json}"
BASELINE_META_FILE="${SPECTRE_STABILITY_BASELINE_META:-$STABILITY_ROOT/baseline.meta.json}"
SNAPSHOT_FILE="${SPECTRE_STABILITY_SNAPSHOT:-$STATE_DIR/latest.json}"
HELPER="${SPECTRE_STABILITY_HELPER:-/usr/local/libexec/spectre-stability-privileged}"
ALLOWLIST="${SPECTRE_STABILITY_ALLOWLIST:-/etc/spectre-stability/allowlist.conf}"

DRY_RUN=0
APPLY=0
JSON_OUT=0
OUT_FILE=""

stability_log() {
  printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:-info}" "${2:-}" >&2
}

stability_info() { stability_log info "$1"; }
stability_warn() { stability_log warn "$1"; }
stability_error() { stability_log error "$1"; }

stability_die() {
  stability_error "$1"
  exit "${2:-1}"
}

need_jq() {
  command -v jq >/dev/null 2>&1 || stability_die "jq is required"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

# Run a probe with a hard timeout; return 1 on failure.
probe() {
  local seconds="$1"
  shift
  have_cmd timeout || return 1
  timeout "$seconds" "$@" 2>/dev/null
}

now_iso() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

now_epoch() {
  date -u +%s
}

sha256_file() {
  have_cmd sha256sum || return 1
  sha256sum "$1" | awk '{print $1}'
}

# Take an exclusive, non-blocking lock for the state dir.
# Exits 4 when another run holds the lock.
stability_lock() {
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  exec 9>"$STATE_DIR/.stability.lock" || return 1
  if ! flock -n 9; then
    stability_error "another system-stability run holds $STATE_DIR/.stability.lock"
    exit 4
  fi
}

parse_common_flags() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      --apply) APPLY=1 ;;
      --json) JSON_OUT=1 ;;
      --out)
        shift
        [ "$#" -gt 0 ] || stability_die "--out requires a path"
        OUT_FILE="$1"
        ;;
      --out=*) OUT_FILE="${1#*=}" ;;
      -h|--help) usage; exit 0 ;;
      *) break ;;
    esac
    shift
  done
}

# remediation is enabled only when --apply was given and --dry-run was not.
remediation_enabled() {
  [ "$APPLY" -eq 1 ] && [ "$DRY_RUN" -eq 0 ]
}

# Run the fixed helper either as root or through pkexec.
# The operation ID and arguments must already be validated by the caller.
run_helper() {
  local op="$1"
  shift
  [ -x "$HELPER" ] || stability_die "privileged helper not executable: $HELPER"
  if [ "$(id -u)" -eq 0 ]; then
    "$HELPER" "$op" "$@"
  elif have_cmd pkexec; then
    pkexec "$HELPER" "$op" "$@"
  else
    stability_die "pkexec not found; re-run as root or install pkexec"
  fi
}

# Critical units are report-only even if someone edits the allowlist.
is_critical_unit() {
  local unit="${1:-}"
  [ -n "$unit" ] || return 0
  case "$unit" in
    sshd|NetworkManager|gdm|sddm|logind|firewalld|auditd|cron|crond|cron.service|crond.service|chronyd|systemd-*|plasma*|plymouth*)
      return 0
      ;;
  esac
  return 1
}

allowed_units() {
  [ -r "$ALLOWLIST" ] || return 1
  grep -vE '^[[:space:]]*(#|$)' "$ALLOWLIST" | tr -d '\r' | sed 's/[[:space:]]*$//' |
    awk 'length($0) > 0'
}

is_allowed_unit() {
  local unit="${1:-}"
  [ -n "$unit" ] || return 1
  is_critical_unit "$unit" && return 1
  allowed_units | grep -Fxq -- "$unit"
}
