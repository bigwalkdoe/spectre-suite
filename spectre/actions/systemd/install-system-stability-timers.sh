#!/bin/bash
# Install systemd timers for spectre system-stability (Task 7).
# - user timer:  system/stability/check  (lightweight 15-minute health/drift)
# - system timer: spectre-stability-full (daily full run as root)
# - system timer: spectre-security-weekly (Sunday security baseline run)
# Options:
#   --print             Print generated units without installing.
#   --install           Install helper + policy + units; enable timers (root re-exec via pkexec).
#   --uninstall         Remove only spectre-stability-* and spectre-security-weekly units.
#   --migrate-security-monitor [--apply]
#                       Replace the every-15-minute security-monitor.timer with the
#                       daily/weekly security run. Without --apply, print exact commands.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${SPECTRE_REPO_ROOT:-"$(cd "$SCRIPT_DIR/../../.." && pwd)"}"
USER_UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
SYSTEM_UNIT_DIR="${SYSTEMD_UNIT_DIR:-/etc/systemd/system}"
HELPER_DST="${HELPER_DST:-/usr/local/libexec/spectre-stability-privileged}"
POLICY_DST="${POLICY_DST:-/usr/share/polkit-1/actions/org.freedesktop.policykit.exec.policy}"
SPECTRE_BIN="${SPECTRE_BIN:-$(command -v spectre 2>/dev/null || echo /usr/local/bin/spectre)}"
CHECK_SERVICE="spectre-stability-check.service"
CHECK_TIMER="spectre-stability-check.timer"
FULL_SERVICE="spectre-stability-full.service"
FULL_TIMER="spectre-stability-full.timer"
WEEKLY_SERVICE="spectre-security-weekly.service"
WEEKLY_TIMER="spectre-security-weekly.timer"
SECURITY_MONITOR_TIMER="security-monitor.timer"
SECURITY_MONITOR_SERVICE="security-monitor.service"

CHECK_JOB="maintenance/system-stability-check"
FULL_JOB="maintenance/system-stability-full"
WEEKLY_JOB="security/baseline/run"

CHECK_ON_CALENDAR="${STABILITY_CHECK_ON_CALENDAR:-*-*-* *:0/15:00}"
FULL_ON_CALENDAR="${STABILITY_FULL_ON_CALENDAR:-*-*-* 03:30:00}"
WEEKLY_ON_CALENDAR="${STABILITY_WEEKLY_ON_CALENDAR:-*-*-* 04:30:00}"

# Helper/policy source files (same dir as this installer)
HELPER_SRC="${SCRIPT_DIR}/spectre-stability-privileged.sh"
POLICY_SRC="${SCRIPT_DIR}/polkit-policy-stability.xml"
INSTALL_PRIV="${SCRIPT_DIR}/install-system-stability-privileged.sh"

usage() {
  cat <<EOF
Usage: $(basename "$0") [--print|--install|--uninstall|--migrate-security-monitor [--apply]]

Installs systemd timers for spectre system stability:
  - user  $CHECK_TIMER  (lightweight 15-minute check)
  - system $FULL_TIMER  (daily full run, root, Persistent=true, jitter 10min)
  - system $WEEKLY_TIMER (Sunday security baseline run, root)

  --print    Print generated units and install plan (no changes).
  --install  Install helper/policy and units; enable+start timers. Root required.
  --uninstall  Stop/disable/remove only spectre-stability-* and spectre-security-weekly units.
  --migrate-security-monitor [--apply]
              Replace $SECURITY_MONITOR_TIMER with $WEEKLY_TIMER.
              Without --apply, print exact commands and exit 0.

Environment overrides:
  SPECTRE_REPO_ROOT, SPECTRE_BIN, SYSTEMD_UNIT_DIR, XDG_CONFIG_HOME
  STABILITY_CHECK_ON_CALENDAR, STABILITY_FULL_ON_CALENDAR, STABILITY_WEEKLY_ON_CALENDAR
EOF
}

# --- unit generators -------------------------------------------------------
check_service_unit() {
  cat <<EOF
[Unit]
Description=Spectre system stability health check (lightweight 15-minute)
Documentation=file://$PROJECT_ROOT/docs/superpowers/specs/2026-12-18-system-stability-baseline-design.md
After=network.target

[Service]
Type=oneshot
WorkingDirectory=$PROJECT_ROOT
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$SPECTRE_BIN run $CHECK_JOB
Nice=10
IOSchedulingClass=best-effort
IOSchedulingPriority=7
EOF
}

check_timer_unit() {
  cat <<EOF
[Unit]
Description=Spectre system stability health check timer (15-minute)
Documentation=file://$PROJECT_ROOT/docs/superpowers/specs/2026-12-18-system-stability-baseline-design.md

[Timer]
OnCalendar=$CHECK_ON_CALENDAR
Persistent=false
RandomizedDelaySec=30s
Unit=$CHECK_SERVICE

[Install]
WantedBy=timers.target
EOF
}

full_service_unit() {
  cat <<EOF
[Unit]
Description=Spectre system stability full run (root)
Documentation=file://$PROJECT_ROOT/docs/superpowers/specs/2026-12-18-system-stability-baseline-design.md
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
WorkingDirectory=$PROJECT_ROOT
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$SPECTRE_BIN run $FULL_JOB
Nice=0
IOSchedulingClass=best-effort
IOSchedulingPriority=4
EOF
}

full_timer_unit() {
  cat <<EOF
[Unit]
Description=Spectre system stability full run timer (daily)
Documentation=file://$PROJECT_ROOT/docs/superpowers/specs/2026-12-18-system-stability-baseline-design.md

[Timer]
OnCalendar=$FULL_ON_CALENDAR
Persistent=true
RandomizedDelaySec=10min
Unit=$FULL_SERVICE

[Install]
WantedBy=timers.target
EOF
}

weekly_service_unit() {
  cat <<EOF
[Unit]
Description=Spectre security weekly baseline run (root, HOME=/root)
Documentation=file://$PROJECT_ROOT/docs/superpowers/specs/2026-12-18-system-stability-baseline-design.md
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
WorkingDirectory=$PROJECT_ROOT
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
Environment=HOME=/root
ExecStart=$SPECTRE_BIN run $WEEKLY_JOB
Nice=0
IOSchedulingClass=best-effort
IOSchedulingPriority=4
EOF
}

weekly_timer_unit() {
  cat <<EOF
[Unit]
Description=Spectre security weekly baseline run timer (Sunday)
Documentation=file://$PROJECT_ROOT/docs/superpowers/specs/2026-12-18-system-stability-baseline-design.md

[Timer]
OnCalendar=$WEEKLY_ON_CALENDAR
Persistent=true
RandomizedDelaySec=10min
Unit=$WEEKLY_SERVICE

[Install]
WantedBy=timers.target
EOF
}

print_install_plan() {
  echo "=== Spectre system-stability install plan ==="
  echo "Helper:    $HELPER_DST (0755 root:root)"
  echo "Policy:    $POLICY_DST (0644 root:root)"
  echo "User units: $USER_UNIT_DIR/$CHECK_SERVICE, $USER_UNIT_DIR/$CHECK_TIMER"
  echo "System units: $SYSTEM_UNIT_DIR/$FULL_SERVICE, $SYSTEM_UNIT_DIR/$FULL_TIMER"
  echo "System units: $SYSTEM_UNIT_DIR/$WEEKLY_SERVICE, $SYSTEM_UNIT_DIR/$WEEKLY_TIMER"
  echo
  echo "User timer: $CHECK_TIMER -> $CHECK_JOB ($CHECK_ON_CALENDAR)"
  echo "System timer: $FULL_TIMER -> $FULL_JOB ($FULL_ON_CALENDAR, Persistent=true, jitter 10min)"
  echo "System timer: $WEEKLY_TIMER -> $WEEKLY_JOB ($WEEKLY_ON_CALENDAR, Persistent=true)"
  echo
  echo "Migration (if --migrate-security-monitor --apply):"
  echo "  systemctl stop $SECURITY_MONITOR_TIMER"
  echo "  systemctl disable $SECURITY_MONITOR_TIMER"
  echo "  systemctl mask $SECURITY_MONITOR_TIMER"
  echo "  systemctl enable $WEEKLY_TIMER && systemctl start $WEEKLY_TIMER"
  echo "  Log migration in /var/log/spectre-stability/migration.log"
}

install_units() {
  install -d -m 755 "$SYSTEM_UNIT_DIR"
  full_service_unit > "$SYSTEM_UNIT_DIR/$FULL_SERVICE"
  full_timer_unit > "$SYSTEM_UNIT_DIR/$FULL_TIMER"
  weekly_service_unit > "$SYSTEM_UNIT_DIR/$WEEKLY_SERVICE"
  weekly_timer_unit > "$SYSTEM_UNIT_DIR/$WEEKLY_TIMER"
  check_service_unit > "$USER_UNIT_DIR/$CHECK_SERVICE"
  check_timer_unit > "$USER_UNIT_DIR/$CHECK_TIMER"
  systemctl daemon-reload 2>/dev/null || true
  systemctl enable --now "$FULL_TIMER" 2>/dev/null || true
  systemctl enable --now "$WEEKLY_TIMER" 2>/dev/null || true
  systemctl --user daemon-reload 2>/dev/null || true
  systemctl --user enable --now "$CHECK_TIMER" 2>/dev/null || true
}

uninstall_units() {
  for u in "$FULL_TIMER" "$WEEKLY_TIMER"; do
    systemctl disable --now "$u" 2>/dev/null || true
  done
  for u in "$CHECK_TIMER"; do
    systemctl --user disable --now "$u" 2>/dev/null || true
  done
  rm -f "$SYSTEM_UNIT_DIR/$FULL_SERVICE" "$SYSTEM_UNIT_DIR/$FULL_TIMER" \
        "$SYSTEM_UNIT_DIR/$WEEKLY_SERVICE" "$SYSTEM_UNIT_DIR/$WEEKLY_TIMER" \
        "$USER_UNIT_DIR/$CHECK_SERVICE" "$USER_UNIT_DIR/$CHECK_TIMER"
  systemctl daemon-reload 2>/dev/null || true
  systemctl --user daemon-reload 2>/dev/null || true
  echo "Removed spectre-stability-* and spectre-security-weekly units (security-monitor untouched)."
}

migrate_security_monitor() {
  local apply="${1:-0}"
  local log="/var/log/spectre-stability/migration.log"
  if [ "$apply" -eq 0 ]; then
    echo "Would migrate $SECURITY_MONITOR_TIMER -> $WEEKLY_TIMER:"
    echo "  systemctl stop $SECURITY_MONITOR_TIMER"
    echo "  systemctl disable $SECURITY_MONITOR_TIMER"
    echo "  systemctl mask $SECURITY_MONITOR_TIMER"
    echo "  systemctl enable $WEEKLY_TIMER && systemctl start $WEEKLY_TIMER"
    echo "  Log migration to $log"
    return 0
  fi
  install -d -m 755 /var/log/spectre-stability 2>/dev/null || true
  systemctl stop "$SECURITY_MONITOR_TIMER" 2>/dev/null || true
  systemctl disable "$SECURITY_MONITOR_TIMER" 2>/dev/null || true
  systemctl mask "$SECURITY_MONITOR_TIMER" 2>/dev/null || true
  systemctl enable "$WEEKLY_TIMER" 2>/dev/null || true
  systemctl start "$WEEKLY_TIMER" 2>/dev/null || true
  printf '%s migrated %s -> %s (security-monitor masked)\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$SECURITY_MONITOR_TIMER" "$WEEKLY_TIMER" >> "$log"
  echo "Migrated $SECURITY_MONITOR_TIMER -> $WEEKLY_TIMER"
}

case "${1:-}" in
  --print)
    print_install_plan
    echo
    echo "# $CHECK_SERVICE"; check_service_unit
    echo
    echo "# $CHECK_TIMER"; check_timer_unit
    echo
    echo "# $FULL_SERVICE"; full_service_unit
    echo
    echo "# $FULL_TIMER"; full_timer_unit
    echo
    echo "# $WEEKLY_SERVICE"; weekly_service_unit
    echo
    echo "# $WEEKLY_TIMER"; weekly_timer_unit
    exit 0
    ;;
  --migrate-security-monitor)
    shift
    local_apply=0
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --apply) local_apply=1; shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
      esac
    done
    migrate_security_monitor "$local_apply"
    exit 0
    ;;
  --uninstall)
    uninstall_units
    exit 0
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  "")
    echo "no action specified; use --print, --install, --uninstall, or --migrate-security-monitor" >&2
    exit 2
    ;;
  --install)
    if [ "$(id -u)" -ne 0 ]; then
      if command -v pkexec >/dev/null 2>&1; then
        pkexec "$0" "$@"
        exit $?
      fi
      echo "error: --install requires root (or pkexec)" >&2
      exit 1
    fi
    # Install helper/policy if sources exist
    if [ -f "$HELPER_SRC" ] && [ -f "$INSTALL_PRIV" ]; then
      "$INSTALL_PRIV" --install
    else
      echo "warning: helper/policy sources not found; skipping install" >&2
    fi
    install_units
    echo "Installed system-stability timers."
    exit 0
    ;;
  *)
    echo "unknown argument: $1" >&2
    usage >&2
    exit 2
    ;;
esac