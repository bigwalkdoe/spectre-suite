"""Act policy gates for the Spectre suite API.

Ported from the former `spectre.mcp.policy` module when the embedded MCP server
was removed (suite 1.2.0); the MCP-side copy now lives in `spectre-mcp`
(`spectre_mcp.security.suite_policy`). The suite API keeps its own copy because
`POST /api/control-plane/actions/{job}/run` evaluates the same gates for
preview responses.

The authorization model is two-layered by design:

- The environment gate (`SPECTRE_MCP_ALLOW_MUTATIONS` / `SPECTRE_MCP_ALLOW_SUDO`)
  is the real authorization. An operator turns it on at server launch.
- The per-call `confirm` flag is the preview/run courtesy. Without it the API
  returns a preview and executes nothing; with it and with the gates open, the
  act is allowed.
"""

from __future__ import annotations

import os
from dataclasses import dataclass

MUTATIONS_ENV = "SPECTRE_MCP_ALLOW_MUTATIONS"
SUDO_ENV = "SPECTRE_MCP_ALLOW_SUDO"

_TRUE = frozenset({"1", "true", "yes", "on"})


@dataclass(frozen=True)
class Decision:
    """Outcome of one act-policy evaluation."""

    allowed: bool
    status: str
    reason: str | None = None


def allow_mutations() -> bool:
    """Whether the operator enabled mutating actions on this server."""
    return os.environ.get(MUTATIONS_ENV, "").strip().lower() in _TRUE


def allow_sudo() -> bool:
    """Whether the operator enabled root execution on this server."""
    return os.environ.get(SUDO_ENV, "").strip().lower() in _TRUE


def is_root() -> bool:
    """Whether this server process runs as root."""
    return os.geteuid() == 0


def evaluate(
    *,
    confirm: bool,
    mutates: bool,
    sudo: bool,
    mutations_enabled: bool,
    sudo_enabled: bool,
    root: bool,
) -> Decision:
    """Decide one act call.

    Order matters: the confirmation gate is checked first, then the mutation
    gate, then the sudo gate (root check before the sudo env gate, so a
    non-root process always gets the actionable "run: sudo spectre run" reason).
    A refused or previewed call never executes.
    """
    if not confirm:
        return Decision(
            allowed=False,
            status="confirmation_required",
            reason="confirm=true is required before this call may execute",
        )
    if mutates and not mutations_enabled:
        return Decision(
            allowed=False,
            status="refused",
            reason=f"mutating actions require {MUTATIONS_ENV}=1",
        )
    if sudo and not root:
        return Decision(
            allowed=False,
            status="refused",
            reason="this action requires root; run: sudo spectre run <job>",
        )
    if sudo and root and not sudo_enabled:
        return Decision(
            allowed=False,
            status="refused",
            reason=f"root access requires {SUDO_ENV}=1",
        )
    return Decision(allowed=True, status="ok")