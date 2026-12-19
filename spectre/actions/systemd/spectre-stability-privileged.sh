#!/bin/bash
# Spectre Suite — privileged stability helper.
# Installed to /usr/local/libexec/spectre-stability-privileged (0755 root:root).
# Invoked via pkexec (user context) or directly (root timer context).
# Fixed operations only; no shell commands, arbitrary paths, or arguments.
set -euo pipefail

LOCK_DIR="/run/lock"
LOCK_FILE="${LOCK_DIR}/spectre-stability-privileged.lock"
AUDIT_LOG="/var/log/spectre-stability/audit.log"
ROLLBACK_DIR="/var/lib/spectre/system-stability/rollback"
ALLOWLIST="/etc/spectre-stability/allowlist.conf"
PERSIST_SYSCTL="/etc/sysctl.d/90-spectre-stability.conf"

# --- validation helpers ----------------------------------------------------
die() {
  local code="${1:-1}"
  shift
  audit_log "ERROR" "$*"
  echo "ERROR: $*" >&2
  exit "$code"
}

is_root() { [ "$(id -u)" -eq 0 ]; }

# Unit name charset: [a-zA-Z0-9][a-zA-Z0-9_.@-]*
valid_unit_name() {
  local unit="$1"
  [ -n "$unit" ] || return 1
  case "$unit" in
    *[!a-zA-Z0-9_.@-]*) return 1 ;;
    *) return 0 ;;
  esac
}

is_critical_unit() {
  local unit="$1"
  [ -n "$unit" ] || return 0
  case "$unit" in
    sshd|NetworkManager|gdm|sddm|logind|firewalld|auditd|cron|crond|chronyd|systemd-*|plasma*|plymouth*)
      return 0 ;;
  esac
  return 1
}

is_allowed_unit() {
  local unit="$1"
  [ -r "$ALLOWLIST" ] || return 1
  grep -vE '^[[:space:]]*(#|$)' "$ALLOWLIST" | tr -d '\r' |
    sed 's/[[:space:]]*$//' | awk 'length($0) > 0' | grep -Fxq -- "$unit"
}

valid_sysctl_key() {
  case "$1" in
    vm.swappiness|vm.vfs_cache_pressure) return 0 ;;
    *) return 1 ;;
  esac
}

valid_sysctl_value() {
  local key="$1" val="$2"
  # Reject non-integer values before the numeric range check.
  case "$val" in
    ''|*[!0-9]*) return 1 ;;
  esac
  case "$key" in
    vm.swappiness) [ "$val" -ge 0 ] 2>/dev/null && [ "$val" -le 100 ] 2>/dev/null ;;
    vm.vfs_cache_pressure) [ "$val" -ge 0 ] 2>/dev/null && [ "$val" -le 1000 ] 2>/dev/null ;;
    *) return 1 ;;
  esac
}

valid_cleanup_root() {
  case "$1" in
    /tmp|/var/tmp) return 0 ;;
    *) return 1 ;;
  esac
}

valid_age_days() { [ "$1" -ge 1 ] 2>/dev/null && [ "$1" -le 3650 ] 2>/dev/null; }
valid_max_files() { [ "$1" -ge 1 ] 2>/dev/null && [ "$1" -le 100000 ] 2>/dev/null; }

# --- audit logging ---------------------------------------------------------
audit_log() {
  local level="$1"; shift
  local msg="$*"
  local ts pid
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || ts=""
  pid="${$:-}"
  mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null || true
  printf '%s pid=%s level=%s %s\n' "$ts" "$pid" "$level" "$msg" >> "$AUDIT_LOG" 2>/dev/null || true
  if command -v systemd-cat >/dev/null 2>&1; then
    echo "$msg" | systemd-cat -t spectre-stability-privileged -p info 2>/dev/null || true
  fi
}

# --- acquire lock ----------------------------------------------------------
acquire_lock() {
  mkdir -p "$LOCK_DIR" 2>/dev/null || true
  exec 9>"$LOCK_FILE" || die 1 "cannot open lock file"
  flock -n 9 || die 4 "another helper run holds $LOCK_FILE"
}

# --- operation: sysctl-set -------------------------------------------------
op_sysctl_set() {
  local key="$1" val="$2"
  valid_sysctl_key "$key" || die 2 "invalid sysctl key: $key"
  valid_sysctl_value "$key" "$val" || die 2 "invalid sysctl value for $key: $val"

  mkdir -p "$ROLLBACK_DIR" "$(dirname "$PERSIST_SYSCTL")" 2>/dev/null || die 1 "cannot create rollback/persist dirs"

  local current
  current="$(sysctl -n "$key" 2>/dev/null)" || current=""
  if [ "$current" = "$val" ]; then
    audit_log "sysctl-set no-op" "$key=$val (already desired)"
    echo "no-op: $key=$val"
    return 0
  fi

  # Save old value for rollback
  if [ -n "$current" ]; then
    printf '%s\n' "$current" > "$ROLLBACK_DIR/$key.old" 2>/dev/null || true
  fi

  sysctl -w "$key=$val" >/dev/null 2>&1 || die 1 "sysctl -w $key=$val failed"

  # Persist (temp file created in the root-owned rollback dir, not /tmp).
  local tmp
  tmp="$(mktemp "$ROLLBACK_DIR/.sysctl-stability.XXXXXX")"
  if [ -r "$PERSIST_SYSCTL" ]; then
    grep -vE "^[[:space:]]*${key}[[:space:]]*=" "$PERSIST_SYSCTL" > "$tmp" 2>/dev/null || true
  fi
  printf '%s = %s\n' "$key" "$val" >> "$tmp"
  mv "$tmp" "$PERSIST_SYSCTL"
  chown root:root "$PERSIST_SYSCTL"
  chmod 644 "$PERSIST_SYSCTL"

  audit_log "sysctl-set applied" "$key=$val (old=$current)"
  echo "applied: $key=$val (old=$current)"
}

# --- operation: cleanup-temp -----------------------------------------------
op_cleanup_temp() {
  local root="$1" age_days="$2" max_files="$3"
  valid_cleanup_root "$root" || die 2 "invalid cleanup root: $root"
  valid_age_days "$age_days" || die 2 "invalid age days: $age_days"
  valid_max_files "$max_files" || die 2 "invalid max files: $max_files"

  local count=0
  local deleted=0
  local sampled=()
  local f rf
  while IFS= read -r f; do
    count=$((count + 1))
    [ ${#sampled[@]} -lt 5 ] && sampled+=("$f")
  done < <(find "$root" -type f -not -type l -mtime +"$age_days" 2>/dev/null | sort)

  if [ "$count" -gt 0 ]; then
    local to_delete=0
    [ "$count" -le "$max_files" ] && to_delete="$count" || to_delete="$max_files"
    local i=0
    while IFS= read -r f; do
      # Defense in depth: never delete anything whose resolved path escapes $root.
      rf="$(readlink -f -- "$f" 2>/dev/null || true)"
      case "$rf" in
        "$root"|"$root"/*) ;;
        *) continue ;;
      esac
      [ "$i" -ge "$to_delete" ] && break
      rm -f -- "$f" 2>/dev/null && deleted=$((deleted + 1)) || true
      i=$((i + 1))
    done < <(find "$root" -type f -not -type l -mtime +"$age_days" 2>/dev/null | sort | head -n "$to_delete")
  fi

  local sample_str
  sample_str="$(printf ' %s' "${sampled[@]}")"
  sample_str="${sample_str# }"
  audit_log "cleanup-temp" "root=$root age=$age_days found=$count deleted=$deleted sample=[$sample_str]"
  echo "cleanup-temp: root=$root found=$count deleted=$deleted"
}

# --- operation: start-unit -------------------------------------------------
op_start_unit() {
  local unit="$1"
  valid_unit_name "$unit" || die 2 "invalid unit name: $unit"
  is_critical_unit "$unit" && die 2 "critical unit refused: $unit"
  is_allowed_unit "$unit" || die 2 "unit not in allowlist: $unit"

  if systemctl is-active --quiet "$unit" 2>/dev/null; then
    audit_log "start-unit no-op" "unit=$unit (already active)"
    echo "no-op: $unit (already active)"
    return 0
  fi

  systemctl start "$unit" || die 1 "systemctl start $unit failed"
  if systemctl is-active --quiet "$unit" 2>/dev/null; then
    audit_log "start-unit applied" "unit=$unit"
    echo "applied: unit=$unit started"
  else
    die 1 "unit $unit not active after start"
  fi
}

# --- dispatch --------------------------------------------------------------
usage() {
  cat <<'EOF'
Usage: spectre-stability-privileged <operation> [args]

Operations:
  sysctl-set KEY VALUE      Set an allowlisted sysctl key (vm.swappiness, vm.vfs_cache_pressure).
  cleanup-temp ROOT AGE_DAYS MAX_FILES   Bounded temp/log cleanup (/tmp or /var/tmp).
  start-unit UNIT           Start an allowlisted non-critical systemd unit.
  --help                    Show this help.

Fixed operations only — no shell commands, arbitrary paths, or arguments.
EOF
  exit 0
}

main() {
  [ "$#" -gt 0 ] || { echo "missing operation" >&2; exit 2; }

  local op="$1"; shift

  case "$op" in
    --help|-h) usage ;;
    sysctl-set)
      [ "$#" -eq 2 ] || die 2 "sysctl-set requires KEY VALUE"
      valid_sysctl_key "$1" || die 2 "invalid sysctl key: $1"
      valid_sysctl_value "$1" "$2" || die 2 "invalid sysctl value for $1: $2"
      is_root || die 1 "sysctl-set requires root (use pkexec)"
      acquire_lock
      op_sysctl_set "$1" "$2"
      ;;
    cleanup-temp)
      [ "$#" -eq 3 ] || die 2 "cleanup-temp requires ROOT AGE_DAYS MAX_FILES"
      valid_cleanup_root "$1" || die 2 "invalid cleanup root: $1"
      valid_age_days "$2" || die 2 "invalid age days: $2"
      valid_max_files "$3" || die 2 "invalid max files: $3"
      is_root || die 1 "cleanup-temp requires root (use pkexec)"
      acquire_lock
      op_cleanup_temp "$1" "$2" "$3"
      ;;
    start-unit)
      [ "$#" -eq 1 ] || die 2 "start-unit requires UNIT"
      valid_unit_name "$1" || die 2 "invalid unit name: $1"
      is_critical_unit "$1" && die 2 "critical unit refused: $1"
      is_allowed_unit "$1" || die 2 "unit not in allowlist: $1"
      is_root || die 1 "start-unit requires root (use pkexec)"
      acquire_lock
      op_start_unit "$1"
      ;;
    *) die 2 "unknown operation: $op" ;;
  esac
}

main "$@"