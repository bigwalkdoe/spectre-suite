<h1 align="center">SPECTRE SUITE ☤</h1>

<p align="center">
  <strong>Linux system maintenance, backup, and monitoring automation, dispatched through one truthful CLI.</strong>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: Proprietary" src="https://img.shields.io/badge/License-Proprietary-6b7280?style=for-the-badge"></a>
  <a href="pyproject.toml"><img alt="Version 1.2.0" src="https://img.shields.io/badge/Version-1.2.0-0ea5e9?style=for-the-badge"></a>
  <a href="pyproject.toml"><img alt="Python 3.11+" src="https://img.shields.io/badge/Python-3.11%2B-3776AB?style=for-the-badge&logo=python&logoColor=white"></a>
  <a href="https://www.linux.org/"><img alt="Linux" src="https://img.shields.io/badge/Platform-Linux-FCC624?style=for-the-badge&logo=linux&logoColor=111827"></a>
</p>

<p align="center">
  <a href="https://github.com/bigwalkdoe/spectre-suite/actions/workflows/lint.yml"><img alt="Lint workflow" src="https://img.shields.io/github/actions/workflow/status/bigwalkdoe/spectre-suite/lint.yml?branch=main&style=flat-square&label=lint"></a>
  <a href="https://github.com/bigwalkdoe/spectre-suite/actions/workflows/test-suite.yml"><img alt="Test suite workflow" src="https://img.shields.io/github/actions/workflow/status/bigwalkdoe/spectre-suite/test-suite.yml?branch=main&style=flat-square&label=tests"></a>
  <a href="https://github.com/bigwalkdoe/spectre-suite/actions/workflows/security-scanning.yml"><img alt="Security scanning workflow" src="https://img.shields.io/github/actions/workflow/status/bigwalkdoe/spectre-suite/security-scanning.yml?branch=main&style=flat-square&label=security"></a>
</p>

<p align="center">
  <sub><code>╭─◆ backups/restic ─◆ prometheus/grafana/alertmanager ─◆ security &amp; maintenance ─◆ registry+provenance ◆─╮</code></sub>
</p>

---

```text
                          ╔══════════════════════════════════════════╗
                          ║   S P E C T R E   S U I T E   ·  ☤      ║
                          ╚══════════════════════════════════════════╝
                    backups · observability · hardening · maintenance · proof
```

## Contents

- [What Spectre Suite is](#-what-spectre-suite-is)
- [Feature map](#-feature-map)
- [Visuals & screenshots](#-visuals--screenshots)
- [Quick start](#-quick-start)
- [Unified dispatch model](#-unified-dispatch-model)
- [Schedule reference](#-schedule-reference-host-dependent)
- [Monitoring stack](#-monitoring-stack)
- [Restic](#-restic-adopted)
- [Security & metrics notes](#-security--metrics-notes)
- [System stability baseline](#-system-stability-baseline)
- [Project layout](#-project-layout)
- [Testing](#-testing)
- [Documentation](#-documentation)
- [License](#-license)

## ▸ What Spectre Suite is

Spectre Suite is a Linux operations suite for a single host (or a small set of hosts you manage). It provides one `spectre` command to run and inspect operational jobs for:

- **Backups:** local backup jobs, Restic snapshot workflows, verification, and retention/prune helpers
- **Monitoring:** Prometheus, Grafana, Alertmanager, exporters, and an operator web dashboard
- **Security and maintenance:** hardening checks, scans, cleanup/health jobs, and reporting
- **Control plane:** an authenticated local API used by the web dashboard and by `spectre-mcp`

Use the `spectre` dispatcher as the source of truth for what can run. Do not run scripts directly unless a doc explicitly says so; scheduled and manual jobs should go through:

```text
┌─[ dispatch fabric ]──────────────────────────────────────────────────────────┐
│                                                                              │
│   operator / timer / cron                                                    │
│          │                                                                   │
│          ▼                                                                   │
│   spectre run <job> ──► registry resolve ──► action/exporter ──► provenance  │
│          ▲                                                                   │
│          └── spectre actions verify  ·  registry ↔ disk ↔ scheduler [gate]  │
│                                                                              │
└──────────────────────────────────────────────────────────────────────────────┘
```

> [!IMPORTANT]
> **Runtime state is authoritative.** This README describes the project, but your host may differ. Before trusting a schedule, timer, or action, verify with:
> - `spectre actions list` / `spectre actions verify` (registered jobs and host/registry consistency)
> - `crontab -l` (user cron)
> - `systemctl list-timers --all` and `systemctl --user list-timers --all` (system/user timers)

---

## ✦ Feature map

| Component | Default local address | What it is |
|---|---|---|
| **Suite API** | `http://127.0.0.1:8106` | Authenticated control plane (jobs/workflows/schedules/config/monitoring) |
| **Web dashboard** | `http://localhost:20160` | Static operator UI (reads via local API/proxy as configured) |
| **Prometheus** | `http://localhost:20161` | Metrics and alert queries |
| **Alertmanager** | `http://localhost:20162` | Alert routing/notifications |
| **Grafana** | `http://localhost:20163` | Dashboards |

| Area | What it covers |
|---|---|
| **Web dashboard** | Operator view at `http://localhost:20160`: Overview, System Health, Active Alerts, Containers, Resource Trends, Security, Backup, and Reports (24h/7d/30d/90d) with JSON/CSV export. Auto-refresh with countdown, keyboard shortcuts (`R`/`?`/`Esc`), chart CSV export, and dark/light themes. |
| **Dispatch** | `spectre run <job>`, `spectre actions list/show/verify`; registry metadata (`sudo`, `mutates`, `timeout`, `schedule_hint`, `concurrency`) and run provenance. |
| **Backups** | Database, Docker volume, config, and project backups; replication, encryption/verification helpers; missed-backup catch-up; adopted **restic** engine with tag-scoped retention and degraded-offsite behavior. |
| **Monitoring** | Prometheus + Grafana + Alertmanager, Blackbox exporter, business/security textfile exporters, restic marker metrics, dashboards/provisioning. |
| **Security** | IDS/IPS helpers (Suricata/OSSEC via `security/install-ids-ips`), Docker/API/network hardening actions, dependency/image scan helpers, Trivy image scan and SBOM/file-integrity baseline actions, OPA policies (including compatibility/version/admission reports), Spectre agent security metrics with port/identity collision detection. |
| **Maintenance** | Cache/temp/download/resource cleanup, disk/performance checks, DB vacuum, system health, compliance/audit helpers, and safe automated self-maintenance (scheduled backup trimming/prune, 15-minute posture maintenance). |
| **Network & performance** | VPN/network hardening/monitoring and optimization/right-sizing actions where implemented (review `sudo`/`mutates`). |
| **ML (optional)** | ML anomaly pipeline/actions where dependencies/config are present. |

<details>
<summary><strong>Not implemented in this repository</strong> (avoid assuming these exist)</summary>

Loki, Promtail, Wazuh orchestration/management (a `security/baseline/check-wazuh-status` status check exists), OWASP ZAP orchestration, SonarQube orchestration, PgBouncer/read-replica/Vault deployment, or k6/Locust harnesses.

</details>

---

## ◈ Visuals & screenshots

```text
╔═◈═ preview ═════════════════════════════════════════════════════════════════╗
║  terminal captures · illustrative observability · safe capture workflow     ║
╚═════════════════════════════════════════════════════════════════════════════╝
```

<p align="center">
  <img src="assets/monitoring-preview.svg" alt="Illustrative Spectre Suite monitoring preview" width="100%">
</p>

<table>
  <tr>
    <td align="center" width="33%">
      <strong>CLI surface</strong><br>
      <img src="assets/spectre-cli-help.png" alt="spectre --help terminal screenshot" width="100%">
    </td>
    <td align="center" width="33%">
      <strong>Action registry</strong><br>
      <img src="assets/spectre-actions-list.png" alt="spectre actions list terminal screenshot" width="100%">
    </td>
    <td align="center" width="34%">
      <strong>Truth gate</strong><br>
      <img src="assets/spectre-actions-verify.png" alt="spectre actions verify terminal screenshot" width="100%">
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <strong>Job metadata</strong><br>
      <img src="assets/spectre-actions-show.png" alt="spectre actions show terminal screenshot" width="100%">
    </td>
    <td align="center" colspan="2">
      <sub><code>◆ rendered locally · ◆ real command output · ◆ themes/ANSI modes available</code></sub><br><br>
      <img src="assets/spectre-actions-verify-light.png" alt="spectre actions verify light theme sample" width="88%">
      <br><sub>light-theme sample (generator: <code>--theme light --suffix-theme</code>)</sub>
    </td>
  </tr>
</table>

```text
╭─[ capture workflow ]────────────────────────────────────────────────────────╮
│ Terminal PNGs are regenerated locally from real `spectre` output:           │
│   python3 assets/render_terminal_screenshots.py --commands all              │
│   python3 assets/render_terminal_screenshots.py --theme dark --theme light  │
│   python3 assets/render_terminal_screenshots.py --color ansi --theme nord   │
│                                                                             │
│ Grafana/Alertmanager: use the browser/desktop workflow in assets/README.md  │
│ on a SAFE, redacted/demo view. A local monitoring stack may expose targets, │
│ instance labels, internal IPs, routes, or config, do not commit live      │
│ dashboard/status captures without review and redaction.                     │
╰─────────────────────────────────────────────────────────────────────────────╯
```

---

## ▸ Quick start

```text
  ◆ inspect  →  ◆ verify  →  ◆ dispatch  →  ◆ review provenance
      │             │            │                  │
      └─────────────┴────────────┴─ verify before you trust ─┘
```

### Option A: Run from source (no host install)

```bash
git clone https://github.com/bigwalkdoe/spectre-suite.git
cd spectre-suite

# Inspect available jobs and registry/host consistency
python3 -m spectre.cli.main actions list
python3 -m spectre.cli.main actions verify

# Run a job through the dispatcher
python3 -m spectre.cli.main run maintenance/system-health-check
python3 -m spectre.cli.main run backups/backup-all -- --help
```

### Option B: Use an installed `spectre` command

If the package is installed and `spectre` is on your `PATH`, use:

```bash
spectre actions list
spectre actions verify
spectre run maintenance/system-health-check
```

### Install / host integration notes

```text
╭─ caution ───────────────────────────────────────────────────────────────────╮
│ install.sh is root/host-mutating. Review it before running.                 │
│ Use it only when you want this machine to be managed by Spectre Suite.      │
│ Prefer the installed `spectre` CLI and systemd timers that invoke           │
│ `spectre run <job>`. Only `spectre` should be installed into /usr/local/bin │
│ (not individual legacy scripts).                                            │
╰─────────────────────────────────────────────────────────────────────────────╯
```

For sleep/resume-safe catch-up (checks backup health first; runs only when stale):

```bash
./spectre/actions/systemd/install-backup-catchup-timer.sh
```

---

## ▸ Unified dispatch model

```text
spectre/actions/<group>/<job>.sh          # Canonical job implementations
spectre/monitoring/exporters/*            # Canonical exporter implementations
spectre/policies/*                        # OPA policies and baseline.json
spectre/dispatch/registry_data.json       # Registry source of truth (dispatch metadata)
```

```bash
# From source
python3 -m spectre.cli.main actions list
python3 -m spectre.cli.main actions show backups/backup-all
python3 -m spectre.cli.main actions verify
python3 -m spectre.cli.main run backups/backup-all

# If installed on PATH
spectre actions list
spectre run backups/backup-all
```

> [!NOTE]
> Legacy `scripts/` compatibility paths have been retired from the tracked tree. Use `spectre run <job>` and canonical paths; CI guardrails prevent reintroducing tracked `scripts/` paths.

---

## ▸ Schedule reference (host-dependent)

This table shows common jobs and their `spectre run` targets. It is **not a guarantee** that these jobs are enabled on your host.

Rules:
- Each job should have **one** scheduler path (cron *or* systemd timer), not both.
- Confirm actual schedules with `crontab -l`, `systemctl list-timers --all`, `systemctl --user list-timers --all`, and `spectre actions verify`.

| Typical job | `spectre run` target | Notes |
|---|---|---|
| Database backup | `backups/backup-databases` | Run on the schedule you configure |
| Full backup | `backups/backup-all` | Run on the schedule you configure |
| Backup health check | `backups/check-backup-health` | Verifies archives/markers, not just logs |
| Missed-backup catch-up | `backups/run-missed-backups` | Use a persistent systemd timer; checks health before running |
| Restic backup | `backups/restic/backup` | Local-first, tag-scoped |
| Restic verify | `backups/restic/verify` | Scheduled verification |
| DB vacuum | `maintenance/vacuum-databases` | Run on the schedule you configure |
| Cleanup / performance | `maintenance/*`, `performance/*` | Depends on host configuration |
| Metrics exporters | `prometheus/*-metrics-exporter` | Usually cron/timer-driven textfile exporters |

> **Cron does not catch up after sleep.** Use persistent systemd timers for catch-up-sensitive jobs.
> **Check health signals, not only logs.** Exporters and alerts should use verified health/status signals.

---

## ▸ Monitoring stack

Credentials are **required**. `docker compose` refuses to start without them.

```bash
cp .env.example .env
$EDITOR .env   # GRAFANA_ADMIN_PASSWORD, POSTGRES_PASSWORD, REDIS_PASSWORD, POSTGRES_EXPORTER_DSN

docker compose -f docker-compose.monitoring.yml up -d
```

```text
Default local access points (verify compose bindings on your host):
  Grafana      → http://localhost:20163
  Prometheus   → http://localhost:20161
  Alertmanager → http://localhost:20162
  Blackbox     → http://localhost:20168
  Dashboard    → http://localhost:20160
```

> **Upgrading an existing deployment:** `POSTGRES_PASSWORD` initializes a new `postgres-data` volume only. To rotate an existing volume, use `ALTER USER ... PASSWORD ...` or recreate the volume (data loss).

### Alertmanager notifications

Alertmanager config does not do `${VAR}` substitution. Use the notification setup flow (writes a gitignored secret file, mode `0600`):

```bash
SLACK_WEBHOOK_URL='https://hooks.slack.com/services/...' \
  spectre run setup-notification-channels -- --test
```

`Watchdog` acts as a dead-man's-switch alert. See `prometheus/alertmanager-secrets/README.md`.

### Web dashboard

The static operator view is served at `http://localhost:20160` (bind-mounted read-only
from `web-dashboard/` and served by nginx). It provides a lightweight way to monitor
and operate the stack without opening Grafana/Prometheus directly.

| Page | Contents |
|---|---|
| Overview | Quick stats, alerts/security/backup summaries, diagnostics, action activity |
| System Health | CPU / memory / disk / network and live health checks |
| Active Alerts | Prometheus alerts with severity filters, drill-down links, and in-context runbooks |
| Containers | Container inventory/filter with coverage-aware states (e.g. cAdvisor disabled guidance) |
| Resource Trends | Chart.js trends (1h/6h/24h/7d, persisted) with CSV export |
| Security | Agent/baseline status, unresolved findings, severity breakdown |
| Backup | Backup & restic health/verify/offsite, repo size/free |
| Reports | Historical trends (24h/7d/30d/90d) for backup/security/alerts/system with JSON/CSV export |

**Features:** auto-refresh with countdown, keyboard shortcuts (`R`/`?`/`Esc`), snapshot/chart export,
dark/light themes, and drill-down links to Prometheus/Alertmanager/Grafana. Diagnostics shows query
health plus metric coverage/freshness and target rollups (explicit missing/disabled reasons). Viewer mode
(`?readOnly=1`) disables operator actions in UI; allowlisted token-protected actions queue triggers and
expose run status/activity via `GET /actions/runs*` (backed by host handler status records).

Prometheus is read same-origin through `/api/` (proxied to Prometheus). The dashboard degrades to
explicit coverage/error states rather than misleading blanks when exporters/targets are unavailable.
Source: `web-dashboard/`, `web-dashboard/actions-backend/`, `prometheus/`. See `web-dashboard/README.md`
for deployment profiles and hardening guidance.

---

## ▸ Restic backup engine

Spectre Suite includes a Restic-based backup workflow. It is **local-first** and **tag-scoped** (so prune/retention only affects Spectre-managed snapshots). Offsite sync failures are reported as **degraded** but do not fail the local backup. Existing backup producers and `check-backup-health.sh` remain intact.

```bash
# Store secrets outside the repo
cp config/backups/restic/env.example "$HOME/.secrets/spectre-suite-backups.env"
chmod 600 "$HOME/.secrets/spectre-suite-backups.env"
export RESTIC_CONFIG="$HOME/.secrets/spectre-suite-backups.env"

spectre run backups/restic/backup
spectre run backups/restic/verify
# Space reclamation (tag-scoped prune; preview with -- --dry-run)
spectre run backups/restic/prune
```

Retention is configurable in `$RESTIC_CONFIG` (`RESTIC_KEEP_HOURLY=24`, `RESTIC_KEEP_DAILY=30`, `RESTIC_KEEP_WEEKLY=12`, `RESTIC_KEEP_MONTHLY=12`, `RESTIC_KEEP_LAST=1`, defaults preserved) while forget/prune remains tag-scoped. Optional user timers: `spectre/actions/systemd/install-restic-timer.sh`, `spectre/actions/systemd/install-restic-verify-timer.sh`, `spectre/actions/systemd/install-restic-prune-timer.sh` (daily prune), `spectre/actions/systemd/install-backup-trim-timer.sh` (daily conservative local backup artifact trimming via `spectre run backups/trim-backup-artifacts -- --dry-run`). **Never commit passwords/keys/backend credentials.** See `docs/migration/2026-11-06-absorb-spectre-backup.md`.

---

## ▸ Security & metrics notes

```bash
# Examples (review sudo/mutates before running)
spectre run security/scan-docker-images
spectre run security/scan-dependencies
sudo spectre run security/run-security-hardening
opa check spectre/policies/
```

`spectre run prometheus/security-metrics-exporter` (scheduled) publishes Spectre agent findings as node-exporter textfile metrics. Key signals include `spectre_agent_up` / `spectre_agent_up_reason`; finding counts are omitted (not zeroed) when agent state is unknown/untrusted. The agent API is fail-closed (`X-API-Key` required). Configure via `SPECTRE_AGENT_URL`, `SPECTRE_API_KEY_FILE` (default `<repo>/.spectre-api-key`, mode `0600`), `SPECTRE_TIMEOUT`.

`security/security-posture-maintenance` runs as a lightweight 15-minute self-maintenance cycle (user timer: `spectre/actions/systemd/install-security-posture-maintenance-timer.sh`) to refresh posture/status signals and apply only safe, idempotent fixes (state/export refresh, managed stale-temp cleanup). Use `-- --dry-run` or `-- --check-only` to preview; no service restarts or risky config/network changes by default.

---

## ▸ System stability baseline

System stability baseline: collect snapshots, capture/approve an explicit baseline at `/var/lib/spectre/system-stability/`, compare drift (report-only), and remediate through a narrow allowlist via the root-owned pkexec helper (`/usr/local/libexec/spectre-stability-privileged` + polkit annotation). Timers: 15-minute user check (`spectre-stability-check`), daily 03:30 system full run (`spectre-stability-full`), weekly security run (`spectre-security-weekly`); the every-15-minute `security-monitor` is masked after migration. `spectre_stability_*` metrics are exported by the metrics exporter.

Full rollout phases, allowlist reference, kill switch, rollback, and the security-monitor migration command: [`docs/runbooks/system-stability-baseline.md`](docs/runbooks/system-stability-baseline.md).

---

## ◇ Project layout

```text
spectre-suite/
├── assets/                      # README visuals and screenshot/capture helpers
├── config/                      # Configuration templates (including restic)
├── docs/                        # Runbooks, migration notes, specs, and plans
├── grafana-dashboards/          # Dashboard and provisioning assets
├── prometheus/                  # Prometheus, alert rules, and Alertmanager assets
├── spectre/
│   ├── actions/                 # Canonical dispatched job implementations
│   ├── agents/                  # Agent integrations and metrics helpers
│   ├── api/, cli/, daemon/      # Python surfaces (CLI, API, daemon, services)
│   ├── dispatch/                # Registry, resolution, verification, provenance
│   ├── monitoring/              # Exporters and monitoring assets
│   └── policies/                # OPA policies and baseline definitions
├── systemd/                     # Unit/timer files and helpers
├── tests/                       # Shell and Python test suites
├── web-dashboard/               # Static operator dashboard (HTML/JS/CSS/nginx)
├── docker-compose.monitoring.yml
├── pyproject.toml
└── README.md
```

---

## ▸ Testing

```bash
# Run the shell test suite
bash tests/run_tests.sh

# Run dispatcher/registry verification checks
python3 - <<'PY'
from spectre.dispatch.verify import read_host_inventory, verify

print(verify(read_host_inventory()))
PY
```

---

## ▸ Suite API

Spectre Suite includes an authenticated local HTTP API (FastAPI + Uvicorn) that exposes dispatch jobs, workflows, schedules, configuration, and monitoring.

- **Default bind:** `127.0.0.1:8106` (local only)
- **Auth:** `X-API-Key` (or configured API key mechanism; see `docs/API.md`)
- **Purpose:** control plane for the web dashboard and for the standalone [`spectre-mcp`](https://github.com/bigwalkdoe/spectre-mcp) server
- **MCP:** this repo does **not** ship an embedded MCP server (removed in 1.2.0). Use `spectre-mcp` for MCP clients.

Run as your normal user (not root). Sudo jobs are refused with HTTP 403 unless the process is root and `SPECTRE_MCP_ALLOW_SUDO=1` is set.

```bash
SPECTRE_API_KEY="$(cat ~/.config/spectre/spectre-api-key)" \
  uvicorn spectre.api.main:app --host 127.0.0.1 --port 8106
```

A sample user unit is provided at `systemd/spectre-api.service`. Full endpoint and authentication reference: [`docs/API.md`](docs/API.md).

---

## ▸ Documentation

| Document | Purpose |
|---|---|
| [`docs/API.md`](docs/API.md) | Suite API: endpoints, auth, env gates |
| [`docs/DISASTER_RECOVERY.md`](docs/DISASTER_RECOVERY.md) | RTO/RPO and recovery procedures |
| [`docs/RUNBOOKS.md`](docs/RUNBOOKS.md) | Incident runbooks |
| [`docs/runbooks/system-stability-baseline.md`](docs/runbooks/system-stability-baseline.md) | System stability baseline runbook (rollout phases, allowlist, kill switch, rollback, security-monitor migration) |
| [`docs/TESTING_AND_CICD.md`](docs/TESTING_AND_CICD.md) | Test suite and CI/CD |
| [`docs/ADVANCED_SECURITY_FEATURES.md`](docs/ADVANCED_SECURITY_FEATURES.md) | IDS/IPS, threat detection notes |
| [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) | Troubleshooting guide |

---

## ▸ License

Proprietary, see [`LICENSE`](LICENSE). Source is visible for evaluation and
integration; use, modification, and distribution are governed by the
proprietary license.

<p align="center">
  <sub>┄┄┄  spectre suite  ·  keep runtime truth authoritative  ·  <code>spectre actions verify</code>  ┄┄┄</sub>
</p>

## License

Evaluate locally. For supported/production use, get a commercial license at [Arcvanti Devtools](https://arcvanti-devtools.fly.dev/catalog/) — or get the [Bundle](https://arcvanti-devtools.fly.dev/catalog/) for all tools.

### Activate a license

```bash
export DEVTOOLS_LICENSE_KEY="your-license-key"
export DEVTOOLS_ENFORCE=1
spectre --help
```

License validation is opt-in. When `DEVTOOLS_ENFORCE=1`, Spectre validates the key once at startup against the Arcvanti license server (`LICENSE_SERVER` overrides the default). When unset, no license check runs.
