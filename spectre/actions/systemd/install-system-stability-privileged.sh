#!/bin/bash
# Install spectre-stability-privileged helper and polkit policy
# Must be run as root
set -euo pipefail

HELPER_SRC="/home/deon/dev/github/spectre-suite/spectre/actions/systemd/spectre-stability-privileged.sh"
HELPER_DST="/usr/local/libexec/spectre-stability-privileged"
POLICY_SRC="/home/deon/dev/github/spectre-suite/spectre/actions/systemd/polkit-policy-stability.xml"
POLICY_DST="/usr/share/polkit-1/actions/org.freedesktop.policykit.exec.policy"

usage() {
  cat <<EOF
Usage: $0 [--install|--uninstall]

Install or uninstall the spectre-stability-privileged helper and polkit policy.
- --install: installs helper to /usr/local/libexec/ and policy to /usr/share/polkit-1/actions/
- --uninstall: removes helper and policy files
EOF
  exit 1
}

install_helper() {
  echo "Installing helper..."
  mkdir -p "$(dirname "$HELPER_DST")"
  cp -p "$HELPER_SRC" "$HELPER_DST"
  chmod 755 "$HELPER_DST"
  chown root:root "$HELPER_DST"
  echo "Helper installed to $HELPER_DST"
}

install_policy() {
  echo "Installing polkit policy..."
  mkdir -p "$(dirname "$POLICY_DST")"
  cp -p "$POLICY_SRC" "$POLICY_DST"
  chown root:root "$POLICY_DST"
  chmod 644 "$POLICY_DST"
  echo "Policy installed to $POLICY_DST"
}

uninstall_helper() {
  echo "Uninstalling helper..."
  rm -f "$HELPER_DST"
  echo "Helper removed"
}

uninstall_policy() {
  echo "Uninstalling policy..."
  rm -f "$POLICY_DST"
  echo "Policy removed"
}

case "$1" in
  --install)
    install_helper
    install_policy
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