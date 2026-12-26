import pytest

from spectre.license import _validate_server, check


def test_validate_server_rejects_non_https():
    with pytest.raises(ValueError, match="https"):
        _validate_server("http://example.com")


def test_validate_server_accepts_https():
    assert _validate_server("https://arcvanti-devtools.fly.dev") == "https://arcvanti-devtools.fly.dev/"


def test_validate_server_allows_localhost_http():
    assert _validate_server("http://localhost:8080") == "http://localhost:8080/"


def test_check_noop_when_not_enforced(monkeypatch):
    monkeypatch.delenv("DEVTOOLS_ENFORCE", raising=False)
    monkeypatch.delenv("DEVTOOLS_LICENSE_KEY", raising=False)
    check()


def test_check_requires_key_when_enforced(monkeypatch):
    monkeypatch.setenv("DEVTOOLS_ENFORCE", "1")
    monkeypatch.delenv("DEVTOOLS_LICENSE_KEY", raising=False)
    with pytest.raises(RuntimeError, match="DEVTOOLS_LICENSE_KEY is not set"):
        check()


def test_check_posts_key_in_body(monkeypatch):
    import json
    import threading
    from http.server import BaseHTTPRequestHandler, HTTPServer

    captured = {}

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            length = int(self.headers.get("Content-Length", 0))
            captured["path"] = self.path
            captured["body"] = json.loads(self.rfile.read(length).decode())
            payload = b'{"valid": true}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, fmt, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    t = threading.Thread(target=server.handle_request)
    t.start()

    monkeypatch.setenv("DEVTOOLS_ENFORCE", "1")
    monkeypatch.setenv("DEVTOOLS_LICENSE_KEY", "test-key-123")
    monkeypatch.setenv("LICENSE_SERVER", f"http://127.0.0.1:{port}")
    try:
        check()
    finally:
        server.server_close()
        t.join(timeout=2)

    assert captured["path"] == "/license/validate"
    assert captured["body"]["key"] == "test-key-123"
    assert captured["body"]["product"] == "spectre-suite"


def test_tampered_token_rejected_offline(monkeypatch):
    import base64, json, os
    from pathlib import Path
    from spectre.license import _verify_offline, _token_file

    # Build a token with a valid signature shape but flip a payload byte.
    tok = os.environ.get("SPECTRE_LICENSE_TOKEN") or open("/tmp/opencode/token_spectre-suite.txt").read().strip()
    h, p, s = tok.split(".")
    # tamper payload
    raw = base64.urlsafe_b64decode(p + "=" * (-len(p) % 4))
    raw = raw.replace(b"spectre-suite", b"spectre-other")
    bad_p = base64.urlsafe_b64encode(raw).rstrip(b"=").decode()
    tampered = f"{h}.{bad_p}.{s}"

    monkeypatch.setenv("SPECTRE_LICENSE_TOKEN", tampered)
    assert _verify_offline(tampered, "spectre-suite") is False


def test_expired_lease_rejected(monkeypatch):
    import base64, json, time
    # token with offline_until in the past
    import os
    # reuse signing via arcvanti-devtools if available
    try:
        sys_path = __import__("sys").path
        sys_path.insert(0, "/home/deon/dev/github/arcvanti-devtools")
        from license_signing import load_signing_keys, sign_token
    except Exception:
        import pytest
        pytest.skip("signing lib unavailable")
    keys = load_signing_keys()
    tok = sign_token({"aud": "spectre-suite", "sub": "o", "jti": "l", "sku": "s", "tier": "t",
                      "offline_until": int(time.time()) - 10}, keys.private)
    from spectre.license import _verify_offline
    assert _verify_offline(tok, "spectre-suite") is False
