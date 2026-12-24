"""Tests for bin/vviking.

`bao` is stubbed on PATH so the flow runs offline: it logs each call and mints
an unsigned JWT-shaped token whose claims mimic a Vault identity token.
"""

from __future__ import annotations

import json
import os
import stat
import subprocess
import textwrap
from pathlib import Path

import pytest

VVIKING = Path(__file__).resolve().parent.parent / "vviking"


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    stubs = tmp_path / "stubs"
    stubs.mkdir()
    (stubs / "bao").write_text(
        textwrap.dedent("""\
        #!/usr/bin/env python3
        import base64, json, os, sys, time
        args, path = sys.argv[1:], " ".join(sys.argv[1:])
        with open(os.environ["_CALLS"], "a") as f:
            call = {"args": args, "token": os.environ.get("BAO_TOKEN", ""), "addr": os.environ["BAO_ADDR"]}
            call.update(name=os.environ.get("BAO_TLS_SERVER_NAME"), ca=os.environ.get("BAO_CACERT"))
            f.write(json.dumps(call) + "\\n")
        if any(name in path for name in os.environ.get("_FAIL", "").split()):
            sys.exit(2)
        if "auth/approle/login" in path:
            print("session")
        elif "/role-id" in path:
            print("role")
        elif "/secret-id" in path:
            print("secret")
        elif "identity/oidc/token/openviking" in path:
            b64 = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b"=").decode()
            ttl = int(os.environ.get("_TTL", "43200"))
            claims = {"sub": "entity-1", "machine": "box", "exp": int(time.time()) + ttl}
            print(b64({"alg": "RS256"}) + "." + b64(claims) + ".c2ln")
        """)
    )
    (stubs / "bao").chmod(0o755)
    (stubs / "uname").write_text("#!/bin/sh\necho Linux\n")
    (stubs / "uname").chmod(0o755)
    (tmp_path / "run").mkdir()
    return {
        "PATH": f"{stubs}:{os.environ['PATH']}",
        "HOME": str(tmp_path),
        "XDG_RUNTIME_DIR": str(tmp_path / "run"),
        "BAO_ADDR": "http://vault.invalid:8200",
        "BAO_TOKEN": "operator",
        "_CALLS": str(tmp_path / "calls.jsonl"),
    }


def run(
    env: dict[str, str], *args: str, **extra: str
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(VVIKING), *args],
        check=False,
        env={**env, **extra},
        capture_output=True,
        text=True,
    )


def calls(env: dict[str, str], needle: str) -> list[dict]:
    path = Path(env["_CALLS"])
    lines = path.read_text().splitlines() if path.exists() else []
    return [call for call in map(json.loads, lines) if needle in " ".join(call["args"])]


def test_enroll_stores_private_credentials(env: dict[str, str]) -> None:
    result = run(env, "enroll", "box")
    assert result.returncode == 0, result.stderr
    assert "secret" not in result.stdout
    credentials = Path(env["HOME"]) / ".config/vviking"
    assert (credentials / "role_id").read_text() == "role\n"
    assert stat.S_IMODE((credentials / "secret_id").stat().st_mode) == 0o600
    assert calls(env, "auth/approle/role/openviking-box/role-id")


def test_failed_enroll_keeps_the_old_credentials(env: dict[str, str]) -> None:
    run(env, "enroll", "box")
    assert run(env, "enroll", "box", _FAIL="secret-id").returncode == 1
    assert (Path(env["HOME"]) / ".config/vviking/secret_id").read_text() == "secret\n"


def test_write_produces_a_private_client_config(env: dict[str, str]) -> None:
    run(env, "enroll", "box")
    assert run(env, "write").returncode == 0
    path = Path(run(env, "path").stdout.strip())
    config = json.loads(path.read_text())
    assert config["url"] == "https://openviking.tail285d8f.ts.net"
    assert config["api_key"] == run(env, "token").stdout.strip()
    assert stat.S_IMODE(path.stat().st_mode) == 0o600
    assert run(env, "status").stdout.startswith("machine=box entity=entity-1 1")


def test_mint_uses_the_machine_login_and_drops_it(env: dict[str, str]) -> None:
    run(env, "enroll", "box")
    run(env, "write")
    assert calls(env, "identity/oidc/token/openviking")[0]["token"] == "session"
    assert calls(env, "token revoke -self")[0]["token"] == "session"


def test_write_reuses_a_fresh_token_and_renews_an_old_one(env: dict[str, str]) -> None:
    run(env, "enroll", "box")
    run(env, "write")
    run(env, "write")
    assert len(calls(env, "auth/approle/login")) == 1
    run(env, "logout")
    run(env, "write", _TTL="21000")
    run(env, "write")
    assert len(calls(env, "auth/approle/login")) == 3


def test_failures_keep_the_current_config(env: dict[str, str]) -> None:
    assert "not enrolled" in run(env, "write").stderr
    run(env, "enroll", "box")
    run(env, "write", _TTL="21000")
    before = run(env, "path").stdout.strip()
    content = Path(before).read_text()
    for failure in ("approle/login", "oidc/token"):
        assert run(env, "write", _FAIL=failure).returncode == 1
        assert Path(before).read_text() == content


def test_rejects_bad_machine_names(env: dict[str, str]) -> None:
    for name in ("", "../x", "Box", "a/b"):
        assert run(env, "enroll", name).returncode == 1
    assert not calls(env, "approle")


def test_default_address_works_off_site(env: dict[str, str]) -> None:
    run(env, "enroll", "box")
    del env["BAO_ADDR"]
    assert run(env, "write").returncode == 0
    call = calls(env, "auth/approle/login")[0]
    assert call["addr"] == "https://sea1-vault-0.tail285d8f.ts.net:8200"
    assert call["name"] == "vault-proxy.catgirls.dev"
    assert "BEGIN CERTIFICATE" in Path(call["ca"]).read_text()


def test_macos_keeps_the_config_out_of_tmp(env: dict[str, str]) -> None:
    uname = Path(env["PATH"].split(":")[0]) / "uname"
    uname.write_text("#!/bin/sh\necho Darwin\n")
    uname.chmod(0o755)
    assert (
        run(env, "path").stdout.strip()
        == f"{env['HOME']}/Library/Caches/vviking/ovcli.conf"
    )
