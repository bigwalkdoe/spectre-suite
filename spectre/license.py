"""Optional license enforcement for paid builds.

Hybrid enforcement (opt-in): set DEVTOOLS_ENFORCE=1.

  1. Offline: if a signed license token is available (SPECTRE_LICENSE_TOKEN env
     var or the cache file from a previous online check) and verifies against
     the vendored public key within its expiry/audience, allow without network.
  2. Online: otherwise require DEVTOOLS_LICENSE_KEY and validate against
     LICENSE_SERVER; on success, cache the returned signed token for offline use.

Open source and source builds (DEVTOOLS_ENFORCE unset) are unaffected.
"""

from __future__ import annotations

import base64
import json
import os
import time
from pathlib import Path
from urllib.parse import urljoin, urlparse

import httpx
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from cryptography.hazmat.primitives.serialization import load_pem_public_key

PRODUCT = "spectre-suite"


def _validate_server(server: str) -> str:
    parsed = urlparse(server)
    host = parsed.hostname or ""
    is_local = host in {"localhost", "127.0.0.1", "::1"}
    if parsed.scheme != "https" and not is_local:
        raise ValueError(f"LICENSE_SERVER must use https (got scheme {parsed.scheme!r})")
    if not parsed.scheme or not parsed.netloc:
        raise ValueError("invalid LICENSE_SERVER URL")
    return server.rstrip("/") + "/"


def _b64url_decode(text: str) -> bytes:
    padding = "=" * (-len(text) % 4)
    return base64.urlsafe_b64decode(text + padding)


def _public_key_path() -> Path:
    env = os.getenv("SPECTRE_LICENSE_PUBLIC_KEY")
    if env:
        return Path(env)
    return Path(__file__).resolve().parent / "pki" / "license_public_key.pem"


def _token_file() -> Path:
    env = os.getenv("SPECTRE_LICENSE_TOKEN_FILE")
    if env:
        return Path(env)
    base = os.getenv("XDG_DATA_HOME") or str(Path.home() / ".local" / "share")
    return Path(base) / "spectre" / "license.token"


def _stored_token() -> str | None:
    env = os.getenv("SPECTRE_LICENSE_TOKEN")
    if env:
        return env
    p = _token_file()
    try:
        return p.read_text().strip() or None
    except OSError:
        return None


def _verify_offline(token: str, product: str) -> bool:
    """Return True if the token is valid, unexpired, and audience-matched."""
    try:
        parts = token.split(".")
        if len(parts) != 3:
            return False
        header_b64, payload_b64, sig_b64 = parts
        pubkey_path = _public_key_path()
        if not pubkey_path.is_file():
            return False
        pub = load_pem_public_key(pubkey_path.read_bytes())
        if not isinstance(pub, Ed25519PublicKey):
            return False
        signature = _b64url_decode(sig_b64)
        pub.verify(signature, f"{header_b64}.{payload_b64}".encode())
        claims = json.loads(_b64url_decode(payload_b64))
    except (InvalidSignature, ValueError, json.JSONDecodeError, OSError):
        return False

    now = int(time.time())
    # Offline validity boundary = earliest of exp and offline_until (SDK parity).
    bounds = [v for v in (claims.get("exp"), claims.get("offline_until")) if v is not None]
    if bounds and min(bounds) <= now:
        return False
    if "nbf" in claims and claims["nbf"] is not None and claims["nbf"] > now:
        return False
    if claims.get("aud") is not None and claims.get("aud") != product:
        return False
    return True


def check() -> None:
    """Check the license when enforcement is enabled.

    Returns None when not enforcing or when a valid (offline or online) license
    is available. Raises RuntimeError on invalid/missing license.
    """
    if os.getenv("DEVTOOLS_ENFORCE") != "1":
        return

    product = PRODUCT
    token = _stored_token()

    # 1) Offline: valid, unexpired cached token -> allow without network.
    if token and _verify_offline(token, product):
        return

    # 2) Online: require the key, validate, and cache the returned token.
    key = os.getenv("DEVTOOLS_LICENSE_KEY")
    if not key:
        raise RuntimeError("DEVTOOLS_ENFORCE=1 but DEVTOOLS_LICENSE_KEY is not set")

    server = os.getenv("LICENSE_SERVER", "https://arcvanti-devtools.fly.dev")
    base = _validate_server(server)
    url = urljoin(base, "license/validate")

    try:
        resp = httpx.post(
            url,
            json={"key": key, "product": product},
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

    # Best-effort: persist the signed token for future offline checks.
    returned = body.get("token")
    if returned:
        try:
            _token_file().parent.mkdir(parents=True, exist_ok=True)
            _token_file().write_text(returned)
        except OSError:
            pass
