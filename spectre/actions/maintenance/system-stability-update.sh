#!/bin/bash
# Spectre Suite — system stability baseline candidate generation (update mode).
# Generates a reviewed candidate from a snapshot; does not install it as the
# approved baseline. The approved baseline is installed only via baseline approve.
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
Usage: system-stability-update.sh [--snapshot FILE] [--out FILE] [--json]

Options:
  --snapshot FILE   Source snapshot (default: $SNAPSHOT_FILE).
  --out FILE        Candidate path (default: $STABILITY_ROOT/candidate.json).
  --json            Print candidate info as JSON.
  -h|--help         Show this help.
EOF
  exit 2
}

parse_common_flags "$@"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --snapshot)
      shift
      [ "$#" -gt 0 ] || stability_die "--snapshot requires a path"
      SNAPSHOT_FILE_ARG="$1"
      shift
      ;;
    --out)
      shift
      [ "$#" -gt 0 ] || stability_die "--out requires a path"
      CANDIDATE_OUT="$1"
      shift
      ;;
    --json) JSON_OUT=1; shift ;;
    *) break ;;
  esac
done

SNAPSHOT="${SNAPSHOT_FILE_ARG:-$SNAPSHOT_FILE}"
CANDIDATE_OUT="${CANDIDATE_OUT:-$STABILITY_ROOT/candidate.json}"

[ -r "$SNAPSHOT" ] || stability_die "snapshot not found: $SNAPSHOT"
mkdir -p "$STABILITY_ROOT" 2>/dev/null || true
cp -- "$SNAPSHOT" "$CANDIDATE_OUT" || stability_die "cannot copy $SNAPSHOT to $CANDIDATE_OUT"

hash="$(sha256_file "$CANDIDATE_OUT" 2>/dev/null || echo null)"
host="$(jq -r '.host.hostname // "unknown"' "$CANDIDATE_OUT" 2>/dev/null || echo unknown)"
collected="$(jq -r '.schema.collected_at // "unknown"' "$CANDIDATE_OUT" 2>/dev/null || echo unknown)"
jq -n --arg h "$hash" --arg c "$collected" --arg host "$host" --arg src "$SNAPSHOT" \
  '{hash:$h,collected_at:$c,host:$host,source:$src}' > "$CANDIDATE_OUT.meta.json"

if [ "$JSON_OUT" -eq 1 ]; then
  jq -n --arg path "$CANDIDATE_OUT" --arg hash "$hash" --arg meta "$CANDIDATE_OUT.meta.json" \
    '{candidate:$path,hash:$hash,meta:$meta}'
else
  echo "Candidate generated: $CANDIDATE_OUT"
  echo "hash: $hash"
  echo "meta: $CANDIDATE_OUT.meta.json"
fi
exit 0