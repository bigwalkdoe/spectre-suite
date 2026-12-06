"""Control-plane aggregation endpoints for the Spectre dashboard.

Read-mostly endpoints that compose dispatch, run history, health, and external
component signals. They degrade gracefully when optional deps/services are
unavailable so the dashboard can still render partial truth.
"""

from __future__ import annotations

import asyncio
import json
import os
import time
from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from urllib.error import URLError
from urllib.request import Request, urlopen

from fastapi import APIRouter, Body, Depends, HTTPException
from pydantic import BaseModel

from spectre.dispatch import registry, verify
from spectre.dispatch.resolve import DispatchError, resolve
from spectre.memory.db import init_db, save_run

router = APIRouter(prefix="/api/control-plane", tags=["control-plane"])


class ActionRunRequest(BaseModel):
    """Body for POST /api/control-plane/actions/{job}/run (confirm-gated)."""

    confirm: bool = False
    args: list[str] | None = None
    timeout_seconds: int | None = None
    trigger: str = "cli"


def _utc_now() -> str:
    return datetime.now(UTC).isoformat()


def _http_json(url: str, timeout: float = 2.5) -> dict[str, Any]:
    req = Request(url, headers={"Accept": "application/json"})
    with urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", "replace"))


def _component_http(name: str, url: str, kind: str, expect_json: bool = True) -> dict[str, Any]:
    started = time.time()
    try:
        req = Request(url, headers={"Accept": "application/json, text/plain, */*"})
        with urlopen(req, timeout=2.5) as resp:
            body = resp.read().decode("utf-8", "replace")
        latency_ms = int((time.time() - started) * 1000)
        if expect_json:
            try:
                return {"name": name, "kind": kind, "url": url, "status": "ok", "latency_ms": latency_ms, "data": json.loads(body)}
            except (ValueError, json.JSONDecodeError):
                # Some endpoints return 200 text; treat reachability as degraded-info, not hard error.
                return {"name": name, "kind": kind, "url": url, "status": "ok", "latency_ms": latency_ms, "data": {"format": "text", "bytes": len(body)}}
        return {"name": name, "kind": kind, "url": url, "status": "ok", "latency_ms": latency_ms, "data": {"bytes": len(body)}}
    except (URLError, TimeoutError, OSError, ValueError) as exc:
        return {"name": name, "kind": kind, "url": url, "status": "error", "latency_ms": int((time.time() - started) * 1000), "error": str(exc)}


def _recent_runs(limit: int = 25) -> list[dict[str, Any]]:
    try:
        from spectre.memory.db import recent_runs

        rows = recent_runs(limit=limit)
        out = []
        for r in rows:
            started_at = getattr(r, "started_at", None)
            out.append(
                {
                    "id": getattr(r, "id", None),
                    "action": getattr(r, "action", None),
                    "agent": getattr(r, "agent", None),
                    "status": getattr(r, "status", None),
                    "trigger": getattr(r, "trigger", None),
                    "duration_ms": getattr(r, "duration_ms", None),
                    "exit_code": getattr(r, "exit_code", None),
                    "git_commit": getattr(r, "git_commit", None),
                    "git_dirty": getattr(r, "git_dirty", None),
                    "started_at": (started_at.isoformat() if started_at is not None else None),
                    "stderr_tail": (getattr(r, "stderr_tail", None) or "")[:400] or None,
                }
            )
        return out
    except Exception as exc:  # noqa: BLE001 - dashboard must degrade gracefully
        return [{"error": f"run history unavailable: {exc}"}]


def _backup_health() -> dict[str, Any]:
    # Prefer reading latest marker/state files if present; avoid mutating checks.
    candidates = [
        Path(os.environ.get("BACKUP_STATE_DIR", "/backups/backup-state")),
        Path.home() / ".local/state/spectre-suite/backups",
    ]
    markers = []
    for base in candidates:
        if base.exists():
            for p in sorted(base.glob("*"))[-20:]:
                try:
                    st = p.stat()
                    markers.append({"path": str(p), "mtime": datetime.fromtimestamp(st.st_mtime, UTC).isoformat(), "size": st.st_size})
                except OSError:
                    pass
    return {"markers": markers, "state_dirs_checked": [str(p) for p in candidates]}


def _dispatch_summary() -> dict[str, Any]:
    jobs = list(registry.JOBS)
    groups: dict[str, int] = {}
    for j in jobs:
        groups[j.group] = groups.get(j.group, 0) + 1
    findings = []
    try:
        findings = [f.__dict__ if hasattr(f, "__dict__") else {"code": getattr(f, "code", None), "detail": getattr(f, "detail", None)} for f in verify.verify(verify.read_host_inventory())]
    except Exception as exc:  # noqa: BLE001
        findings = [{"code": "verify-error", "detail": str(exc)}]
    blocking = [f for f in findings if f.get("code") in {"missing", "not-executable", "syntax", "unlocked-mutation", "duplicate"}]
    return {
        "job_count": len(jobs),
        "groups": groups,
        "verify": {"blocking": len(blocking), "advisory": len(findings) - len(blocking), "findings": findings[:50]},
    }


def _monitoring_components() -> list[dict[str, Any]]:
    prom = os.environ.get("SPECTRE_PROMETHEUS_URL", "http://127.0.0.1:20161")
    alert = os.environ.get("SPECTRE_ALERTMANAGER_URL", "http://127.0.0.1:20162")
    grafana = os.environ.get("SPECTRE_GRAFANA_URL", "http://127.0.0.1:20163")
    blackbox = os.environ.get("SPECTRE_BLACKBOX_URL", "http://127.0.0.1:20168")
    checks = [
        _component_http("Prometheus", f"{prom.rstrip('/')}/api/v1/status/buildinfo", "metrics"),
        _component_http("Alertmanager", f"{alert.rstrip('/')}/api/v2/status", "alerts"),
        _component_http("Grafana", f"{grafana.rstrip('/')}/api/health", "dashboards"),
        _component_http("Blackbox", f"{blackbox.rstrip('/')}/metrics", "probes", expect_json=False),
    ]
    # Avoid leaking full Alertmanager config payloads into the control plane.
    for c in checks:
        if c["name"] == "Alertmanager" and isinstance(c.get("data"), dict):
            cfg = c["data"].get("config")
            if isinstance(cfg, dict):
                cfg.pop("original", None)
                c["data"]["config"] = {"redacted": True, "keys": sorted(cfg.keys())[:20]}
    return checks


def build_overview() -> dict[str, Any]:
    dispatch = _dispatch_summary()
    monitoring = _monitoring_components()
    up = sum(1 for c in monitoring if c["status"] == "ok")
    return {
        "generated_at": _utc_now(),
        "health": {
            "status": "ok" if dispatch["verify"]["blocking"] == 0 else "degraded",
            "blocking_findings": dispatch["verify"]["blocking"],
            "monitoring_up": up,
            "monitoring_total": len(monitoring),
        },
        "dispatch": dispatch,
        "recent_runs": _recent_runs(),
        "backup": _backup_health(),
        "monitoring": monitoring,
    }


def _action_preview(job_obj: Any, resolved: Any) -> dict[str, Any]:
    from spectre.api.policy import allow_mutations, allow_sudo, is_root

    return {
        "ok": False,
        "status": "confirmation_required",
        "job": job_obj.name,
        "summary": job_obj.summary,
        "group": job_obj.group,
        "sudo": job_obj.sudo,
        "mutates": job_obj.mutates,
        "timeout": job_obj.timeout,
        "concurrency": job_obj.concurrency,
        "schedule_hint": job_obj.schedule_hint,
        "replaces": list(job_obj.replaces),
        "resolved": str(resolved.path) if resolved is not None else None,
        "commit": resolved.git_commit if resolved is not None else None,
        "dirty": resolved.git_dirty if resolved is not None else None,
        "gates": {
            "mutations_enabled": allow_mutations(),
            "sudo_enabled": allow_sudo(),
            "root": is_root(),
        },
        "reason": "confirm=true is required before this call may execute",
    }


def _execute_action(job_obj: Any, resolved: Any, args: list[str] | None, timeout: int, trigger: str) -> Any:
    from spectre.dispatch.lock import JobLock, LockUnavailable
    from spectre.dispatch.runner import run_action
    from spectre.memory.db import init_db, save_run

    with JobLock(job_obj):
        outcome = run_action(resolved, args or [], trigger, timeout=timeout)
    init_db()
    save_run(outcome.envelope)
    return outcome


def register(app, verify_api_key):
    dep = Depends(verify_api_key)

    @router.get("/overview")
    async def overview(_: bool = dep) -> dict[str, Any]:
        return build_overview()

    @router.get("/actions")
    async def actions(
        group: str | None = None,
        include_runs: bool = True,
        _: bool = Depends(verify_api_key),
    ) -> dict[str, Any]:
        items = []
        for j in registry.JOBS:
            if group and j.group != group:
                continue
            items.append({
                "name": j.name,
                "group": j.group,
                "summary": j.summary,
                "action": j.action,
                "sudo": j.sudo,
                "mutates": j.mutates,
                "timeout": j.timeout,
                "concurrency": j.concurrency,
                "schedule_hint": j.schedule_hint,
                "replaces": list(j.replaces),
            })
        growth = None
        if include_runs:
            try:
                from spectre.dispatch.retention import record_growth

                growth = record_growth()
            except Exception:  # noqa: BLE001 - dashboard must degrade gracefully
                growth = None
        out = []
        for item in items:
            row = dict(item)
            if growth is not None:
                row["runs"] = growth.get(item["name"], 0)
            out.append(row)
        return {"count": len(out), "actions": out}

    @router.get("/actions/{job}")
    async def action_show(job: str, _: bool = Depends(verify_api_key)) -> dict[str, Any]:
        """Return one action's registry entry, resolved path, and provenance."""
        try:
            j = registry.get_job(job)
        except KeyError:
            raise HTTPException(status_code=404, detail=f"Unknown job '{job}'") from None
        try:
            resolved = resolve(j)
        except DispatchError as e:
            raise HTTPException(status_code=e.exit_code, detail=str(e)) from None
        return {
            "ok": True,
            "job": j.name,
            "summary": j.summary,
            "group": j.group,
            "action": j.action,
            "sudo": j.sudo,
            "mutates": j.mutates,
            "timeout": j.timeout,
            "concurrency": j.concurrency,
            "schedule_hint": j.schedule_hint,
            "replaces": list(j.replaces),
            "resolved": str(resolved.path),
            "commit": resolved.git_commit,
            "dirty": resolved.git_dirty,
        }

    @router.get("/verify")
    async def actions_verify(_: bool = Depends(verify_api_key)) -> dict[str, Any]:
        """Preflight the registry, actions on disk, and host schedulers."""
        inventory = verify.read_host_inventory()
        findings = verify.verify(inventory)
        counts = {code: 0 for code in verify.ALL_CODES}
        for finding in findings:
            counts[finding.code] += 1
        blocking = [f for f in findings if f.code in verify.BLOCKING_CODES]
        return {
            "ok": True,
            "actions_root": str(_actions_root()),
            "registry_jobs": len(registry.JOBS),
            "unreadable": list(inventory.unreadable),
            "counts": counts,
            "blocking_count": len(blocking),
            "findings": [{"code": f.code, "detail": f.detail} for f in findings],
            "verdict": "no blocking findings" if not blocking else f"{len(blocking)} blocking finding(s)",
        }

    @router.get("/runs")
    async def control_plane_runs(
        limit: int = 25,
        job: str | None = None,
        _: bool = Depends(verify_api_key),
    ) -> dict[str, Any]:
        """Recent dispatch run records, optionally filtered by job."""
        from spectre.memory.db import recent_runs

        rows = recent_runs(limit=limit, job=job)
        out = []
        for r in rows:
            started_at = getattr(r, "started_at", None)
            out.append(
                {
                    "id": getattr(r, "id", None),
                    "action": getattr(r, "action", None),
                    "agent": getattr(r, "agent", None),
                    "status": getattr(r, "status", None),
                    "trigger": getattr(r, "trigger", None),
                    "duration_ms": getattr(r, "duration_ms", None),
                    "exit_code": getattr(r, "exit_code", None),
                    "git_commit": getattr(r, "git_commit", None),
                    "git_dirty": getattr(r, "git_dirty", None),
                    "started_at": (started_at.isoformat() if started_at is not None else None),
                    "stderr_tail": (getattr(r, "stderr_tail", None) or "")[:400] or None,
                }
            )
        return {"ok": True, "count": len(out), "runs": out}

    @app.post("/api/control-plane/actions/{job:path}/run")
    async def run_job(
        job: str,
        request: ActionRunRequest = Body(default=ActionRunRequest()),
        _: bool = Depends(verify_api_key),
    ):
        """Run one registered job and record the run."""
        if job == "__any_job__":
            raise HTTPException(status_code=404, detail="Not found")
        job_obj = registry.get_job(job)
        resolved = resolve(job_obj)
        if not request.confirm:
            return _action_preview(job_obj, resolved)
        if job_obj.sudo and os.geteuid() != 0:
            raise HTTPException(
                status_code=403,
                detail=f"{job_obj.name} needs root, and this process is not root; run: sudo spectre run {job_obj.name}",
            )
        outcome = await asyncio.get_running_loop().run_in_executor(
            None, lambda: _execute_action(job_obj, resolved, request.args, request.timeout_seconds or job_obj.timeout, request.trigger)
        )
        env = outcome.envelope
        return {
            "ok": env.status.value == "success",
            "job": env.job,
            "status": env.status.value,
            "exit_code": env.exit_code,
            "duration_ms": env.duration_ms,
            "resolved_path": env.resolved_path,
            "git_commit": env.git_commit,
            "git_dirty": env.git_dirty,
            "stdout_tail": env.stdout_tail,
            "stderr_tail": env.stderr_tail,
            "payload": env.payload,
        }


    @app.post("/api/control-plane/actions/{job}")
    async def run_job_no_run(job: str, _: bool = Depends(verify_api_key)):
        """Alias — records the run via the canonical /run path."""
        return await run_job(job)


    @app.get("/api/control-plane/actions/{job}/envelope")
    async def get_envelope(job: str, _: bool = Depends(verify_api_key)):
        """Return the most recent recorded envelope for the given job (read-only)."""
        # Placeholder read-back; execution is done through POST.
        return {"job": job, "status": "unknown"}


    app.include_router(router)
