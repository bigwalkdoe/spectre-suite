#!/bin/bash
# Install spectre-stability-privileged helper and polkit policy/rule.
# Must be run as root.
set -euo pipefail

HELPER_SRC="/home/deon/dev/github/spectre-suite/spectre/actions/systemd/spectre-stability-privileged.sh"
HELPER_DST="/usr/local/libexec/spectre-stability-privileged"
POLICY_SRC="/home/deon/dev/github/spectre-suite/spectre/actions/systemd/polkit-policy-stability.xml"
POLICY_DST="/usr/share/polkit-1/actions/org.spectre.stability.policy"
RULE_SRC="/home/deon/dev/github/spectre-suite/spectre/actions/systemd/polkit-rule-spectre-stability.js"
RULE_DST="/etc/polkit-1/rules.d/99-spectre-stability.rules"
GROUP="spectre"
ALLOWLIST_DST="/etc/spectre-stability/allowlist.conf"
STATE_ROOT="/var/lib/spectre/system-stability"
ROLLBACK_DIR="$STATE_ROOT/rollback"
AUDIT_LOG="/var/log/spectre-stability/audit.log"

usage() {
  cat <<EOF
Usage: $0 [--install|--uninstall]

Install or uninstall the spectre-stability-privileged helper and polkit policy.
- --install: creates the spectre group, installs helper (0750 root:spectre),
  polkit action + rule (helper restricted to active spectre group members),
  allowlist (0640 root:spectre), and root-owned state/log dirs.
- --uninstall: removes helper, policy, and rule files.
EOF
  exit 1
}

ensure_group() {
  if ! getent group "$GROUP" >/dev/null 2>&1; then
    echo "Creating system group $GROUP..."
    groupadd -r "$GROUP" 2>/dev/null || groupadd "$GROUP"
  fi
}

install_helper() {
  echo "Installing helper..."
  mkdir -p "$(dirname "$HELPER_DST")"
  cp -p "$HELPER_SRC" "$HELPER_DST"
  chown root:"$GROUP" "$HELPER_DST"
  chmod 750 "$HELPER_DST"
  echo "Helper installed to $HELPER_DST (0750 root:$GROUP)"
}

install_policy() {
  echo "Installing polkit policy + rule..."
  mkdir -p "$(dirname "$POLICY_DST")"
  cp -p "$POLICY_SRC" "$POLICY_DST"
  chown root:root "$POLICY_DST"
  chmod 644 "$POLICY_DST"
  echo "Policy installed to $POLICY_DST"

  mkdir -p "$(dirname "$RULE_DST")"
  cp -p "$RULE_SRC" "$RULE_DST"
  chown root:root "$RULE_DST"
  chmod 644 "$RULE_DST"
  echo "Polkit rule installed to $RULE_DST"
}

install_state() {
  echo "Installing state/log dirs and allowlist..."
  mkdir -p "$STATE_ROOT" "$ROLLBACK_DIR" /var/log/spectre-stability /etc/spectre-stability
  chown root:"$GROUP" "$STATE_ROOT" "$ROLLBACK_DIR" /var/log/spectre-stability /etc/spectre-stability
  chmod 750 "$STATE_ROOT" "$ROLLBACK_DIR" /var/log/spectre-stability /etc/spectre-stability
  # Harden existing state files: readable only by root and the spectre group.
  if [ -d "$STATE_ROOT" ]; then
    find "$STATE_ROOT" -maxdepth 1 -type f 2>/dev/null | while read -r sf; do
      chown root:"$GROUP" "$sf" 2>/dev/null || true
      chmod 640 "$sf" 2>/dev/null || true
    done
  fi
  if [ -d "$STATE_ROOT/state" ]; then
    find "$STATE_ROOT/state" -maxdepth 1 -type f 2>/dev/null | while read -r sf; do
      chown root:"$GROUP" "$sf" 2>/dev/null || true
      chmod 640 "$sf" 2>/dev/null || true
    done
  fi
  if [ -f "$ALLOWLIST_DST" ]; then
    chown root:"$GROUP" "$ALLOWLIST_DST"
    chmod 640 "$ALLOWLIST_DST"
  fi
  if [ -f "$AUDIT_LOG" ]; then
    chown root:"$GROUP" "$AUDIT_LOG"
    chmod 640 "$AUDIT_LOG"
  fi
  echo "State dirs/allowlist permissions set (root:$GROUP)"
}

uninstall_helper() {
  echo "Uninstalling helper..."
  rm -f "$HELPER_DST"
  echo "Helper removed"
}

uninstall_policy() {
  echo "Uninstalling polkit policy + rule..."
  rm -f "$POLICY_DST" "$RULE_DST"
  echo "Policy and rule removed"
}

case "${1:-}" in
  --install)
    ensure_group
    install_helper
    install_policy
    install_state
    echo "Installation complete"
    ;;
  --uninstall)
    uninstall_helper
    uninstall_policy
    echo "Uninstallation complete"
    ;;
  --help|-h)
    usage
    ;;
  *)
    echo "Unknown option: $1"
    usage
    ;;
esac
