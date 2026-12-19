# Changelog

All notable changes to the spectre-suite project will be documented in this file.

## [1.2.0] - 2026-12-05

### Removed
- Embedded MCP server (`spectre/mcp` package, `spectre-mcp` console script, `mcp` extra, and `docs/MCP.md`). MCP access now lives in the standalone [`spectre-mcp`](https://github.com/bigwalkdoe/spectre-mcp) server, which bridges the suite API.

### Added
- `docs/API.md` (control-plane endpoint reference) and `systemd/spectre-api.service` (sample user unit for the FastAPI surface on 127.0.0.1:8106).

### Changed
- Act-policy gates moved to `spectre.api.policy` (used by the control-plane run endpoint).

## [Unreleased]

### Added
- MCP server (`spectre-mcp`): local stdio server exposing Spectre's observe and act surfaces as MCP tools, with env-gated mutating/root actions, per-call previews, best-effort secret redaction, and subprocess stdio smoke test.

### Changed
- Web dashboard: data coverage/freshness diagnostics and target/fleet rollups, read-only viewer mode (`?readOnly=1`), alert/metric drill-down links, in-context alert runbooks, action run status persistence/API, and Action Activity UI.
- Dashboard actions: bounded/redacted run status records, read-only runs endpoints (`GET /actions/runs*`), and basic request content-type hardening.

### Changed
- Dashboard trends/reports: persisted global time-range behavior and improved report query/no-data alignment; cAdvisor enablement documented as tuned/opt-in due to prior CPU impact.
- Documentation: updated dashboard/root docs and edge-hardening guidance for sharing profiles, ops workflows, and observability caveats.

### Changed
- License: relicensed from MIT to proprietary (all rights reserved); commercial licenses are offered through Arcvanti Devtools.

## [1.1.1] - 2026-12-05

### Added
- REST API surface for the `spectre-mcp` bridge: `GET /api/monitoring/health`, `GET /api/control-plane/actions` (with `group` and `include_runs`), `GET /api/control-plane/actions/{job}`, `GET /api/control-plane/verify`, `GET /api/control-plane/runs`, redacted `GET /api/config`, merged `GET /api/schedule`, workflow-history details/filter, and API-surface version `0.3.0`.

### Changed
- `POST /api/control-plane/actions/{job}/run` accepts a gated body (`confirm`, `args`, `timeout_seconds`, `trigger`) and runs off the event loop; sudo refusal is now HTTP 403.

## [1.0.0] - 2026-06-21

### Added
- Comprehensive backup automation system
- Performance monitoring and optimization scripts
- Network security hardening and optimization
- Application security scanning and hardening
- Automated system maintenance scripts
- Docker security configuration
- Systemd timers for automation
- Comprehensive monitoring and alerting
- Complete documentation

### Security Features
- SSH hardening with Fail2Ban
- Docker security configurations
- Network security hardening
- Application vulnerability scanning
- Attack surface reduction (localhost-only services)

### Automation
- Daily automated backups at 2 AM
- Weekly system maintenance on Sundays at 3 AM
- Hourly performance and network monitoring
- Daily disk space monitoring at midnight
- Weekly security scans on Saturdays at 4 AM
- Automatic security updates daily at 6:17 AM

### Monitoring
- Disk space alerts (80% threshold)
- Performance alerts (CPU, Memory, Disk)
- Backup completion notifications
- Security scan notifications
- Network monitoring alerts
- System health checks

### Performance Optimizations
- System tuning (swappiness, I/O scheduler, network settings)
- Docker resource limits for all major services
- Network optimization (DNS caching, fast DNS servers)
- File descriptor limits increased

### Storage Management
- 11GB+ space freed during cleanup and optimization
- Docker log rotation (10MB max file size, 3 files)
- Automated cleanup of packages, logs, temporary files
- Backup retention policies (7-30 days)

### Documentation
- Comprehensive README with installation and usage instructions
- Configuration examples and customization guide
- Troubleshooting guide for common issues
- Contributing guidelines
- Installation script for automated setup

## [1.0.1] - 2026-11-13

### Added
- Persistent systemd user timer that runs at 05:00 and catches up backups
  missed while the workstation was asleep or off. The timer runs
  `scripts/backups/run-missed-backups.sh`, which checks backup health first and
  only starts a full backup when something is stale.

### Fixed
- The SELinux exec-label check now targets only scripts referenced by installed
  system unit `ExecStart` lines. This keeps system units working without
  fighting Docker `:z` mounts that relabel the Prometheus directory.
- `scripts/backups/backup-all.sh` now exits non-zero when any component
  (database, Docker volume, configuration, or project backup) fails. Previously
  it logged failures but exited 0, so scheduled full backups could report
  success while health was bad; the catch-up timer now correctly records those
  failures.
- `install.sh` now expands `$USER_NAME` in systemd unit files. The service unit
  templates used quoted heredocs (`<< 'EOF'`), so `User=$USER_NAME` was written
  literally and systemd rejected it with `217/USER` on every scheduled run.
  Templates now use unquoted heredocs (`<< EOF`) so the actual username is
  substituted.

### Changed
- Renamed the project and repository to `spectre-suite`. Documentation,
  deployment identifiers, runtime paths, and backup/replication prefixes now
  use the new name. Existing deployments must move their configuration, logs,
  and backup archives to the new paths and prefixes before upgrading.

### Delivered (previously listed as Planned)
These were tracked here as future work but have since shipped; they are
documented in their own areas rather than re-listed:

- Web dashboard for system monitoring — `web-dashboard/`
- Support for additional Linux distributions — `cloud-deployment/`
- Integration with additional monitoring tools — Prometheus/Grafana/Alertmanager stack
- Advanced security features (IDS/IPS) — `docs/ADVANCED_SECURITY_FEATURES.md`
- Cloud deployment support — `cloud-deployment/`
- Multi-server management — `docs/MULTI_DISTRIBUTION_SUPPORT.md`
- Machine learning for anomaly detection — `spectre/ml/`

## [1.0.2] - 2026-11-13

### Added
- `spectre run <group>` runs all jobs in a registry group sequentially, stopping on first failure, writing one provenance record per job (group job execution)
- `check-security-scan-outcome.sh --append-runbook <path>` appends a timestamped `## security-scan outcome` section (timer status, journal window, `actions verify` output) to a runbook file

### Fixed
- `gitleaks` no longer flags `TEST_API_KEY` test fixtures in `tests/agent/test_api.py` and `tests/agent/test_control_plane_api.py` as generic-api-key leaks (added to path allowlist)

### Security
- `gitleaks` allowlist only covers reviewed synthetic test API keys (`test-api-key-12345`); production credentials remain flagged

## [Unreleased]
