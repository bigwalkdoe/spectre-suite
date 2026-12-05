# Spectre Suite API

The Spectre suite exposes an authenticated HTTP control plane (FastAPI + Uvicorn)
on `127.0.0.1:8106` by default. This is the executable surface for the suite's
dispatch jobs, workflows, schedules, configuration, and monitoring — and the
backend that the standalone [`spectre-mcp`](https://github.com/bigwalkdoe/spectre-mcp)
server bridges to as MCP tools.

> The suite no longer ships an embedded MCP server (removed in 1.2.0). Use
> `spectre-mcp` for MCP access; this document describes the API it consumes.

## Running the API

As your user (not root — sudo jobs are refused unless the process is root):

```bash
SPECTRE_API_KEY="$(cat ~/.config/spectre/spectre-api-key)" \
  uvicorn spectre.api.main:app --host 127.0.0.1 --port 8106
```

A sample user unit is provided at `systemd/spectre-api.service`.

## Authentication

Every endpoint requires the `X-API-Key` header. The server refuses to start
without `SPECTRE_API_KEY` set (fail closed). Key resolution for clients:
`SPECTRE_API_KEY` env → `SPECTRE_API_KEY_FILE` → `~/.config/spectre/spectre-api-key`
→ `~/.config/spectre/api-key` → `<cwd>/.spectre-api-key`.

## Endpoints

### Meta

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/version` | `{"version": <installed spectre>, "api": "0.3.0", "python": …, "platform": …}` |
| GET | `/api/health` | Liveness |
| GET | `/api/monitoring/health` | Metrics/threshold health (refreshes metric + maintenance rows) |

### Control plane

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/control-plane/overview` | Dashboard overview |
| GET | `/api/control-plane/actions?group=&include_runs=` | Registered jobs (`{count, actions}`) |
| GET | `/api/control-plane/actions/{job}` | Resolved job details (404 unknown) |
| GET | `/api/control-plane/verify` | Registry preflight report |
| GET | `/api/control-plane/runs?limit=&job=` | Recent runs |
| POST | `/api/control-plane/actions/{job}/run` | Run a job (gated body, see below) |

`POST /api/control-plane/actions/{job}/run` accepts an optional JSON body
`{"confirm": bool, "args": [str], "timeout_seconds": int, "trigger": str}`:

- `confirm` not true → preview envelope (`status: "confirmation_required"`, gates, reason); nothing executes.
- `confirm` true + sudo job + non-root process → **HTTP 403** with `run: sudo spectre run <job>`.
- Otherwise the job runs off the event loop and the run is recorded.

### Workflows, schedules, config

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/workflows/definitions` | Workflow definitions |
| POST | `/api/workflows/{name}` | Run a workflow |
| GET | `/api/workflows/history?limit=&workflow=` | Run history with details |
| GET | `/api/schedule` | Merged schedule (database + settings) |
| POST | `/api/schedule?name=&schedule=&workflow=` | Add a schedule |
| DELETE | `/api/schedule/{name}` | Remove a schedule |
| GET | `/api/config` | Redacted settings |
| GET | `/api/config/{key}?profile=` | One redacted value |
| PUT | `/api/config/{key}?value=&profile=` | Set a value |

### Observations

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/events?event_type=&limit=` | Event bus history |
| GET | `/api/reports?report_type=&limit=` | Reports list |
| GET | `/api/reports/{report_id}` | One report |
| GET | `/api/security/summary` | Security summary |
| GET | `/api/system/status` | System status (optionally `?agent=`) |

## Environment gates

Mutating/root behavior is gated by the environment the API runs in:

| Variable | Default | Meaning |
|---|---|---|
| `SPECTRE_MCP_ALLOW_MUTATIONS` | off | Permit mutating job runs through the API. |
| `SPECTRE_MCP_ALLOW_SUDO` | off | Permit root jobs, but only when the process is already root. |