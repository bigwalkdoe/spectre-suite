---
name: spectre-suite
description: Operate a Linux host through the Spectre Suite dispatcher - list and verify registered jobs, inspect their sudo/mutates metadata, run backups, monitoring exporters, security scans and maintenance jobs, and review run provenance via the spectre CLI (or its suite API). Use when asked to back up, monitor, harden, clean up or audit this machine with Spectre.
---

# spectre-suite

Linux system maintenance, backup and monitoring automation, dispatched through one truthful CLI. One way in for agents: the **`spectre` dispatcher** (the suite API on `127.0.0.1:8106` is the control plane behind it and behind `spectre-mcp`).

## When to use it

- A backup, restic snapshot/verify/prune or backup-health check should run.
- You need the host's registered jobs, their schedules or their provenance.
- Security scans, hardening checks, cleanup or maintenance jobs are requested.
- You are diagnosing the monitoring stack (Prometheus/Grafana/Alertmanager/dashboard).

Don't run individual scripts directly - the dispatcher and registry are the source of truth.

## Quick start

```bash
# From source (no host install)
python3 -m spectre.cli.main actions list
python3 -m spectre.cli.main actions verify
python3 -m spectre.cli.main run maintenance/system-health-check

# Installed
spectre actions list
spectre run backups/backup-all
```

- `install.sh` is root/host-mutating - review it before running; only `spectre` should be installed into `/usr/local/bin`.
- Monitoring stack needs `.env` credentials: `cp .env.example .env`, then replace the `generate-a-secure-password` / `generate-a-secure-token` placeholders with real values (and rebuild `POSTGRES_EXPORTER_DSN` to match `POSTGRES_PASSWORD`), then `docker compose -f docker-compose.monitoring.yml up -d`.

## The optimal loop

1. **Verify before trusting** - `spectre actions verify` cross-checks registry ↔ disk ↔ scheduler. Runtime state is authoritative, not this README.
2. **Inspect the job** - `spectre actions show <group>/<job>` for `sudo`, `mutates`, `timeout`, `schedule_hint`, `concurrency`.
3. **Preview when supported** - append `-- --dry-run` or `-- --help` (e.g. `spectre run backups/restic/prune -- --dry-run`).
4. **Dispatch** - `spectre run <job>`; `sudo spectre run <job>` only when metadata says `sudo: true`.
5. **Review provenance** - check the run result and status records, not just the exit code.

## Rules of thumb

- Respect `sudo` and `mutates` metadata: never run a mutating or root job without the user's explicit request.
- Confirm actual schedules with `crontab -l`, `systemctl list-timers --all`, `systemctl --user list-timers --all` - cron does not catch up after sleep; use persistent timers for catch-up-sensitive jobs.
- Secrets live outside the repo: `RESTIC_CONFIG` (mode 600), Alertmanager notification secrets via `setup-notification-channels`, API keys via `spectre-api-key` files.
- Backup health means verified archives/markers, not "the log looked fine".
- The suite API runs as your user, not root; sudo jobs are refused with 403 unless the process is root and `SPECTRE_MCP_ALLOW_SUDO=1`.

## Command map

| Goal | Command |
|---|---|
| List registered jobs | `spectre actions list` |
| Job details | `spectre actions show <group>/<job>` |
| Registry/host consistency | `spectre actions verify` |
| Run a job | `spectre run <group>/<job> [-- args]` |
| Full backup | `spectre run backups/backup-all` |
| Backup health | `spectre run backups/check-backup-health` |
| Restic backup/verify/prune | `spectre run backups/restic/{backup,verify,prune}` |
| Security scans | `spectre run security/scan-docker-images`, `security/scan-dependencies` |
| Hardening (root) | `sudo spectre run security/run-security-hardening` |
| Notification setup | `spectre run setup-notification-channels -- --test` |
| Suite API | `SPECTRE_API_KEY="$(cat ~/.config/spectre/spectre-api-key)" uvicorn spectre.api.main:app --host 127.0.0.1 --port 8106` |

## Troubleshooting

- **`spectre` not found** - the package is not installed; run from source with `python3 -m spectre.cli.main <cmd>`.
- **`actions verify` reports a mismatch** - registry, disk and scheduler disagree; trust `verify` output over the README and fix the registry or scheduler.
- **Sudo job refused** - it needs `sudo` (or the API process running as root with the sudo gate); read `actions show` first.
- **`docker compose` refuses to start monitoring** - `.env` credentials are missing (`GRAFANA_ADMIN_PASSWORD`, `POSTGRES_PASSWORD`, `REDIS_PASSWORD`, `POSTGRES_EXPORTER_DSN`).
- **Restic job fails** - `RESTIC_CONFIG` is not exported or points at a nonexistent env file.
- **Dashboard shows blanks** - check its explicit coverage/error states; it reports disabled exporters honestly rather than zeros.
- **Alertmanager does not substitute env vars** - use the notification setup flow instead of editing the config directly.

## For other agents

- **MCP clients**: this repo ships no embedded MCP server (removed in 1.2.0) - use `spectre-mcp` against the suite API.
- **API automation**: `X-API-Key` against `127.0.0.1:8106`; see `docs/API.md` for endpoints and gates.
