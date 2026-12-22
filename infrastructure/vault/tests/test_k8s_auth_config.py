"""Tests for infrastructure/vault/k8s-auth-config.sh.

`bao` is stubbed on PATH with the kubernetes auth plugin's write semantics: each
write replaces the whole config and an omitted field resets to its default.
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import subprocess
import textwrap
from pathlib import Path

import pytest

VAULT = Path(__file__).resolve().parent.parent
SCRIPT = VAULT / "k8s-auth-config.sh"
TALOS = VAULT.parent / "talos"
CA_OLD = (TALOS / "tests" / "testdata" / "retired-ca.crt").read_text()
CA_NEW = (TALOS / "sea1" / "kubernetes-ca.crt").read_text()
JWT = "eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJ2YXVsdC1hdXRoIn0.c2lnbmF0dXJl"

STUB = textwrap.dedent("""\
    #!/usr/bin/env python3
    import json, os, sys
    state = os.environ["_STATE"]
    cfg = json.load(open(state))
    args = sys.argv[1:]
    if args[0] == "read":
        out = {k: v for k, v in cfg.items() if k != "token_reviewer_jwt"}
        out["token_reviewer_jwt_set"] = bool(cfg.get("token_reviewer_jwt"))
        print(json.dumps({"data": out}))
    elif args[0] == "write":
        new = {"kubernetes_host": "", "kubernetes_ca_cert": "", "token_reviewer_jwt": "", "issuer": "",
               "disable_iss_validation": True, "disable_local_ca_jwt": False, "pem_keys": [],
               "use_annotations_as_alias_metadata": False}
        for kv in args[2:]:
            k, v = kv.split("=", 1)
            if v.startswith("@"):
                v = open(v[1:]).read()
            new[k] = {"true": True, "false": False}.get(v, v) if k.startswith(("disable", "use_")) else v
        if os.environ.get("_DROP_JWT"):
            new["token_reviewer_jwt"] = ""
        json.dump(new, open(state, "w"))
        with open(os.environ["_LOG"], "a") as f:
            f.write(json.dumps(args) + "\\n")
    """)


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    stubs = tmp_path / "stubs"
    stubs.mkdir()
    (stubs / "bao").write_text(STUB)
    (stubs / "bao").chmod(0o755)
    (tmp_path / "state.json").write_text(
        json.dumps(
            {
                "kubernetes_host": "https://kube.example.invalid:6443",
                "kubernetes_ca_cert": CA_OLD,
                "token_reviewer_jwt": "old-jwt",
                "issuer": "https://kube.example.invalid:6443",
                "disable_iss_validation": True,
                "disable_local_ca_jwt": False,
                "pem_keys": [],
                "use_annotations_as_alias_metadata": False,
            }
        )
    )
    (tmp_path / "bundle.pem").write_text(CA_OLD + CA_NEW)
    (tmp_path / "jwt").write_text(JWT + "\n")
    e = dict(os.environ)
    e.update(
        PATH=f"{stubs}:{e['PATH']}",
        _STATE=str(tmp_path / "state.json"),
        _LOG=str(tmp_path / "log"),
    )
    return e


def run(
    env: dict[str, str], tmp: Path, *extra: str
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(SCRIPT), "kubernetes", str(tmp / "bundle.pem"), str(tmp / "jwt"), *extra],
        check=False,
        env=env,
        capture_output=True,
        text=True,
    )


def der_sha256(pem: str) -> str:
    """SHA-256 of a single PEM certificate's DER, as the script prints it."""
    body = "".join(ln for ln in pem.splitlines() if not ln.startswith("-----"))
    return hashlib.sha256(base64.b64decode(body)).hexdigest()


def state(env: dict[str, str]) -> dict:
    return json.loads(Path(env["_STATE"]).read_text())


def test_dry_run_writes_nothing(env: dict[str, str], tmp_path: Path) -> None:
    r = run(env, tmp_path)
    assert r.returncode == 0, r.stderr
    assert "2 certificate(s)" in r.stdout
    # Computed, not pinned: the CA files in the repo change when a cluster rotates.
    for ca in (CA_OLD, CA_NEW):
        assert f"sha256 {der_sha256(ca)}" in r.stdout
    assert not Path(env["_LOG"]).exists()
    assert state(env)["kubernetes_ca_cert"] == CA_OLD


def test_apply_rewrites_every_field(env: dict[str, str], tmp_path: Path) -> None:
    r = run(env, tmp_path, "--apply")
    assert r.returncode == 0, r.stderr
    s = state(env)
    assert s["kubernetes_ca_cert"] == CA_OLD + CA_NEW
    assert s["token_reviewer_jwt"].strip() == JWT
    assert s["kubernetes_host"] == "https://kube.example.invalid:6443"
    assert s["issuer"] == "https://kube.example.invalid:6443"
    assert s["disable_iss_validation"] is True and s["disable_local_ca_jwt"] is False


def test_jwt_is_never_printed(env: dict[str, str], tmp_path: Path) -> None:
    r = run(env, tmp_path, "--apply")
    assert JWT not in r.stdout + r.stderr
    assert JWT not in Path(env["_LOG"]).read_text()


def test_lost_reviewer_jwt_fails_loudly(env: dict[str, str], tmp_path: Path) -> None:
    env["_DROP_JWT"] = "1"
    r = run(env, tmp_path, "--apply")
    assert r.returncode == 1
    assert "token_reviewer_jwt_set is not true" in r.stderr


@pytest.mark.parametrize(
    "bundle",
    ["", "-----BEGIN EC PRIVATE KEY-----\nx\n-----END EC PRIVATE KEY-----\n" + CA_NEW],
)
def test_bad_bundles_are_refused(
    env: dict[str, str], tmp_path: Path, bundle: str
) -> None:
    (tmp_path / "bundle.pem").write_text(bundle)
    r = run(env, tmp_path, "--apply")
    assert r.returncode == 1
    assert not Path(env["_LOG"]).exists()


def test_not_a_jwt_is_refused(env: dict[str, str], tmp_path: Path) -> None:
    (tmp_path / "jwt").write_text("hunter2\n")
    r = run(env, tmp_path, "--apply")
    assert r.returncode == 1
    assert "hunter2" not in r.stdout + r.stderr
