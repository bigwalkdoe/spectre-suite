"""Optional license enforcement for paid builds.

Enforcement is opt-in: set DEVTOOLS_ENFORCE=1 to require a valid key from
DEVTOOLS_LICENSE_KEY against LICENSE_SERVER before the command runs. Open
source and source builds are unaffected.
"""

from __future__ import annotations

import os
from urllib.parse import urljoin, urlparse

import httpx


def _validate_server(server: str) -> str:
    parsed = urlparse(server)
    host = parsed.hostname or ""
    is_local = host in {"localhost", "127.0.0.1", "::1"}
    if parsed.scheme != "https" and not is_local:
        raise ValueError(f"LICENSE_SERVER must use https (got scheme {parsed.scheme!r})")
    if not parsed.scheme or not parsed.netloc:
        raise ValueError("invalid LICENSE_SERVER URL")
    return server.rstrip("/") + "/"


def check() -> None:
    """Check the license when enforcement is enabled.

    Returns None when not enforcing or when the key validates.
    Raises RuntimeError on invalid/missing license.
    """
    if os.getenv("DEVTOOLS_ENFORCE") != "1":
        return

    key = os.getenv("DEVTOOLS_LICENSE_KEY")
    if not key:
        raise RuntimeError("DEVTOOLS_ENFORCE=1 but DEVTOOLS_LICENSE_KEY is not set")

    server = os.getenv("LICENSE_SERVER", "https://arcvanti-devtools.fly.dev")
    base = _validate_server(server)
    url = urljoin(base, "license/validate")

    try:
        resp = httpx.post(
            url,
            json={"key": key, "product": "spectre-suite"},
            timeout=10.0,
            follow_redirects=False,
        )
    except Exception as exc:
        raise RuntimeError("license server unreachable") from exc

    if resp.status_code >= 400:
        raise RuntimeError(f"license validation failed with HTTP status {resp.status_code}")

    try:
        body = resp.json()
    except Exception as exc:
        raise RuntimeError("invalid license server response") from exc

    if not body.get("valid"):
        raise RuntimeError(
            "invalid or expired license key (set DEVTOOLS_LICENSE_KEY or purchase a license)"
        )
