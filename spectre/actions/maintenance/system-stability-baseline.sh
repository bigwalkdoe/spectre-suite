#!/bin/bash
# Spectre Suite — system stability baseline capture/show/approve.
# capture copies a snapshot to a candidate (with meta sidecar).
# approve installs a candidate as the approved baseline (explicit, --yes
# required; backs up any previous baseline and keeps the last 5 backups).
set -uo pipefail

SOURCE="${BASH_SOURCE[0]}"
if [ "$SOURCE" = "${SOURCE%/*}" ]; then
  SCRIPT_DIR=""
else
  SCRIPT_DIR="${SOURCE%/*}"
fi
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: baseline.sh <mode> [options]

Modes:
  show       Report the approved baseline (path, hash, age, backups).
  capture    Copy a snapshot to a candidate; writes <candidate>.meta.json.
  approve    Install a candidate as the approved baseline (requires --yes).

Options for capture:
  --snapshot FILE   Source snapshot (default: $SNAPSHOT_FILE).
  --out FILE        Candidate path (default: $STABILITY_ROOT/candidate.json).

Options for show:
  --json           Print the baseline info as JSON.
EOF
  exit 2
}

MODE="${1:-}"
case "$MODE" in
  show|capture|approve) ;;
  *) usage ;;
esac
shift
parse_common_flags "$@"

do_capture() {
  local src="" out="" a
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --snapshot)
        shift
        [ "$#" -gt 0 ] || stability_die "--snapshot requires a path"
        src="$1"
        shift
        ;;
      --out)
        shift
        [ "$#" -gt 0 ] || stability_die "--out requires a path"
        out="$1"
        shift
        ;;
      *) break ;;
    esac
  done
  [ -n "$src" ] || src="$SNAPSHOT_FILE"
  out="${out:-$STABILITY_ROOT/candidate.json}"
  [ -r "$src" ] || stability_die "snapshot not found: $src"
  cp -- "$src" "$out" || stability_die "cannot copy $src to $out"
  local hash host collected
  hash="$(sha256_file "$out" 2>/dev/null || echo null)"
  host="$(jq -r '.host.hostname // "unknown"' "$out" 2>/dev/null || echo unknown)"
  collected="$(jq -r '.schema.collected_at // "unknown"' "$out" 2>/dev/null || echo unknown)"
  jq -n --arg h "$hash" --arg c "$collected" --arg host "$host" --arg src "$src" \
    '{hash:$h,collected_at:$c,host:$host,source:$src}' > "$out.meta.json"
  stability_info "candidate: $out (hash $hash)"
}

do_approve() {
  local file="" yes=0 a
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      *) file="$1" ;;
    esac
    shift
  done
  [ -n "$file" ] || stability_die "approve requires a candidate file"
  [ "$yes" -eq 1 ] || { echo "approve requires --yes for non-interactive confirmation" >&2; exit 1; }
  [ -r "$file" ] || stability_die "candidate not found: $file"
  mkdir -p "$STABILITY_ROOT" 2>/dev/null || true
  if [ "$(id -u)" -ne 0 ] && [ ! -w "$STABILITY_ROOT" ]; then
    stability_die "baseline root dir not writable; run as root or set SPECTRE_STABILITY_ROOT"
    exit 3
  fi
  if [ -r "$BASELINE_FILE" ]; then
    mkdir -p "$STABILITY_ROOT/backups" 2>/dev/null || true
    local ts
    ts="$(date +%Y%m%d_%H%M%S)"
    cp -- "$BASELINE_FILE" "$STABILITY_ROOT/backups/baseline-$ts.json" || true
  fi
  local tmp="$BASELINE_FILE.tmp.$$"
  cp -- "$file" "$tmp" && mv "$tmp" "$BASELINE_FILE" || stability_die "cannot install baseline at $BASELINE_FILE"
  local hash
  hash="$(sha256_file "$file" 2>/dev/null || echo null)"
  jq -n --arg h "$hash" --arg t "$(now_iso)" --arg src "$file" \
    '{hash:$h,approved_at:$t,source:$src}' > "$BASELINE_META_FILE"
  # prune backups: keep the newest 5
  if [ -d "$STABILITY_ROOT/backups" ]; then
    ls -1t "$STABILITY_ROOT/backups" 2>/dev/null | tail -n +6 | while read -r f; do
      [ -n "$f" ] && rm -f "$STABILITY_ROOT/backups/$f"
    done
  fi
  stability_info "baseline approved: $BASELINE_FILE (hash $hash)"
}

do_show() {
  echo "Baseline: $BASELINE_FILE"
  if [ ! -r "$BASELINE_FILE" ]; then
    echo "missing"
    exit 0
  fi
  local hash
  hash="$(sha256_file "$BASELINE_FILE" 2>/dev/null || echo null)"
  echo "hash: $hash"
  if [ -r "$BASELINE_META_FILE" ]; then
    cat "$BASELINE_META_FILE"
  else
    echo "meta: missing"
  fi
  local nb=0
  if [ -d "$STABILITY_ROOT/backups" ]; then
    nb="$(ls -1 "$STABILITY_ROOT/backups" 2>/dev/null | wc -l)"
  fi
  echo "backups: $nb"
}

case "$MODE" in
  show) do_show "$@" ;;
  capture) do_capture "$@" ;;
  approve) do_approve "$@" ;;
esac
