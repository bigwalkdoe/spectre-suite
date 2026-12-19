# System stability baseline — rollout, allowlist, rollback, kill switch

This runbook covers the system stability baseline feature (collect → baseline capture/approve → drift → remediate → timers → metrics), the remediation allowlist, the kill switch, rollback steps, and the security-monitor migration.

## Deployed layout

| Item | Path |
|---|---|
| Helper (root-owned, fixed operations only) | `/usr/local/libexec/spectre-stability-privileged` (0755, root:root) |
| Dedicated narrow polkit rule | `/usr/share/polkit-1/actions/org.spectre.stability.policy` (action `org.spectre.stability.privileged`, `allow_active=yes`, `allow_inactive=no`, `allow_any=no`, annotates `org.freedesktop.policykit.exec.path` = helper path) |
| Shipped polkit policy | `/usr/share/polkit-1/actions/org.freedesktop.policykit.policy` (unchanged; pre-edit backup at `/var/backups/spectre/policy/org.freedesktop.policykit.policy.pre-edit`) |
| Remediation allowlist | `/etc/spectre-stability/allowlist.conf` (one unit name per line; `#` comments and blank lines ignored) |
| State root | `/var/lib/spectre/system-stability/` (`baseline.json`, `baseline.meta.json`, `candidate.json`, `state/latest.json`, `rollback/`, `backups/`) |
| Audit log | `/var/log/spectre-stability/audit.log` |
| Migration log | `/var/log/spectre-stability/migration.log` |
| Metrics output | `<repo>/prometheus/business-metrics/system_stability_metrics.prom` (via `spectre/actions/prometheus/system-stability-metrics-exporter.sh`) |

## Timers deployed

- `spectre-stability-check.{service,timer}` (user unit, `/home/deon/.config/systemd/user` or `$XDG_CONFIG_HOME/systemd/user`): every 15 min (`OnCalendar=*-*-* *:0/15:00`), `Persistent=false`, jitter 30s; job `maintenance/system-stability-check`.
- `spectre-stability-full.{service,timer}` (system, `/etc/systemd/system`): daily 03:30 (`OnCalendar=*-*-* 03:30:00`), `Persistent=true`, jitter 10 min; job `maintenance/system-stability-full`.
- `spectre-security-weekly.{service,timer}` (system): Sunday 04:30, `Persistent=true`; job `security/baseline/run`. **Not enabled unless requested** (`--enable-security-weekly`).
- `security-monitor.timer`/`.service` are **masked** (symlinks to `/dev/null`) after the migration to the weekly security run.

## Baseline workflow (repo-relative commands)

```bash
# 1. Collect a snapshot (read-only; default: <root>/state/latest.json)
bash spectre/actions/maintenance/collect.sh
# 2. Capture a candidate from the latest snapshot
bash spectre/actions/maintenance/system-stability-baseline.sh capture
# 3. Approve the candidate explicitly (writes baseline.json + baseline.meta.json,
#    backs up any previous baseline under <root>/backups/)
bash spectre/actions/maintenance/system-stability-baseline.sh approve <candidate.json> --yes
# 4. Drift (report-only comparison of live state vs approved baseline)
bash spectre/actions/maintenance/system-stability-drift.sh
# 5. Remediate (report-only by default; no helper calls unless --apply)
bash spectre/actions/maintenance/system-stability-remediate.sh
```

The lightweight check job (`spectre run maintenance/system-stability-check`) is a read-only health/drift check on the 15-minute user timer.

## Remediation allowlist

- Unit allowlist: `/etc/spectre-stability/allowlist.conf` (one unit name per line).
- Critical units are always report-only, even if listed: `sshd`, `NetworkManager`, `gdm`, `sddm`, `logind`, `firewalld`, `auditd`, `cron`, `crond`, `cron.service`, `crond.service`, `chronyd`, `systemd-*`, `plasma*`, `plymouth*`.
- Helper operations (fixed, validated; invalid op/args exit 2; valid invocation as non-root exits 1 — pkexec is the supported path):
  - `sysctl-set KEY VALUE`: keys `vm.swappiness` (0–100), `vm.vfs_cache_pressure` (0–1000).
  - `cleanup-temp ROOT AGE_DAYS MAX_FILES`: `ROOT` is exactly `/tmp` or `/var/tmp`; age 1–3650 days; max 1–100000 files.
  - `start-unit UNIT`: unit name charset-validated; must be in the allowlist and not critical.
- Remediation is opt-in: default and `--dry-run` are report-only; only `--apply` (without `--dry-run`) enables operations.
- Destructive actions (backup prune, heavy-scanner replacement) are gated and never run from remediate.

## Metrics

`spectre_stability_*` metrics are exported by `spectre/actions/prometheus/system-stability-metrics-exporter.sh` to `<repo>/prometheus/business-metrics/system_stability_metrics.prom` (read the latest snapshot + baseline meta; missing data yields zeros/0-safe values, exit 0).

## Rollout phases

1. **Observe** — collect baseline, capture, approve; drift is report-only. No changes.
2. **Non-destructive auto** — remediation (start-unit for allowlisted non-critical failed units, sysctl-set for allowlisted keys matching the baseline) may run when enabled via `--apply`; dry-run first. cleanup-temp only with `SPECTRE_STABILITY_ENABLE_CLEANUP=1` and above-threshold temp usage.
3. **Gated** — destructive actions (backup prune, heavy-scanner replacement) require explicit gating; the security-monitor migration is a separate explicit command.

## Kill switch

```bash
# Disable timers (system + user)
systemctl disable --now spectre-stability-full.timer
systemctl --user disable --now spectre-stability-check.timer
# Remove the helper (root)
rm -f /usr/local/libexec/spectre-stability-privileged
# Remove the narrow polkit rule (leaves the shipped org.freedesktop.policykit.policy untouched)
rm -f /usr/share/polkit-1/actions/org.spectre.stability.policy
# Restore sysctl values from the rollback dir (see helper sysctl-set rollback)
# Restore the previous baseline from <root>/backups/baseline-<timestamp>.json
```

## Rollback

- Timers: `bash spectre/actions/systemd/install-system-stability-timers.sh --uninstall` (removes only `spectre-stability-*` and `spectre-security-weekly` units; does not touch `security-monitor`).
- Helper/policy: re-copy the pre-edit polkit policy (path above); remove the helper; the helper installer supports `--uninstall` for the helper file.
- sysctl: restore saved old values from `/var/lib/spectre/system-stability/rollback/` (written by the helper's `sysctl-set` rollback).
- Baseline: restore from `/var/lib/spectre/system-stability/backups/baseline-<timestamp>.json`.

## Security-monitor migration

Preview (no changes):

```bash
bash spectre/actions/systemd/install-system-stability-timers.sh --migrate-security-monitor
```

Apply (stop/disable/mask `security-monitor.timer`, enable the weekly security run, write the migration log):

```bash
bash spectre/actions/systemd/install-system-stability-timers.sh --migrate-security-monitor --apply
```

## Installer commands (root; re-exec via pkexec when non-root)

```bash
bash spectre/actions/systemd/install-system-stability-privileged.sh --install
bash spectre/actions/systemd/install-system-stability-timers.sh --install
```
