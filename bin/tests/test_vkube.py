"""Tests for bin/vkube.

`bao` is stubbed on PATH so the flow runs offline: the stub mints an unsigned
JWT-shaped token whose claims mimic a Vault identity token, and logs each mint.
The kubeconfig tests drive the real kubectl against a throwaway file.
"""

from __future__ import annotations

import base64
import json
import os
import shutil
import subprocess
import textwrap
import time
from datetime import datetime
from pathlib import Path
from typing import Any

import pytest

BIN = Path(__file__).resolve().parent.parent
VKUBE = BIN / "vkube"
REPO_CA = BIN.parent / "infrastructure" / "talos" / "sea1" / "kubernetes-ca.crt"


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    """PATH-stubbed environment with a fake talos dir and a fresh cache."""
    talos = tmp_path / "talos"
    for cluster in ("test1", "sea1"):
        d = talos / cluster
        d.mkdir(parents=True)
        (d / "cluster.env").write_text(
            f"CLUSTER={cluster}\nENDPOINT=https://kube.{cluster}.invalid:6443\n"
        )
        shutil.copy(REPO_CA, d / "kubernetes-ca.crt")

    stub_dir = tmp_path / "stubs"
    stub_dir.mkdir()
    bao = stub_dir / "bao"
    bao.write_text(
        textwrap.dedent("""\
        #!/usr/bin/env python3
        # Mimic: bao read -field=token identity/oidc/token/k8s-<cluster>-<role>
        import base64, json, os, sys, time
        def b64(d):
            return base64.urlsafe_b64encode(json.dumps(d, separators=(",", ":")).encode()).rstrip(b"=").decode()
        path = sys.argv[-1]
        with open(os.environ["_MINTS"], "a") as f:
            f.write(json.dumps({"path": path, "addr": os.environ.get("BAO_ADDR", "")}) + "\\n")
        if os.environ.get("VKUBE_TEST_UNREACHABLE"):
            sys.stderr.write('Error reading %s: Get "%s/v1/%s": dial tcp 127.0.0.1:1: connect: connection refused\\n'
                             % (path, os.environ["BAO_ADDR"], path))
            sys.exit(2)
        if os.environ.get("VKUBE_TEST_DENIED"):
            sys.stderr.write("Error reading %s: Error making API request.\\n\\nURL: GET x\\nCode: 403. Errors:\\n\\n"
                             "* 1 error occurred:\\n\\t* permission denied\\n\\n" % path)
            sys.exit(2)
        if os.environ.get("VKUBE_TEST_GARBAGE"):
            print("not a jwt")
            sys.exit(0)
        cluster = path.split("/")[-1].split("-")[1]
        aud = os.environ.get("VKUBE_TEST_AUD", "k8s-" + cluster)
        now = int(time.time())
        claims = {"iss": "https://vault.invalid/v1/identity/oidc", "sub": "entity-1", "aud": aud,
                  "iat": now, "exp": now + int(open(os.environ["_TTL"]).read()),
                  "username": "erin", "groups": [path.rsplit("-", 1)[1]]}
        print(b64({"alg": "RS256", "kid": "k1"}) + "." + b64(claims) + ".c2ln" + str(now))
        """)
    )
    bao.chmod(0o755)

    ttl = tmp_path / "ttl"
    ttl.write_text("900")
    e = dict(os.environ)
    for k in (
        "VAULT_ADDR",
        "VAULT_TOKEN",
        "BAO_ADDR",
        "BAO_TOKEN",
        "KUBECONFIG",
        "VKUBE_VAULT_ADDR",
    ):
        e.pop(k, None)
    e.update(
        PATH=f"{stub_dir}:{e['PATH']}",
        HOME=str(tmp_path / "home"),
        XDG_RUNTIME_DIR=str(tmp_path / "run"),
        VKUBE_TALOS_DIR=str(talos),
        BAO_ADDR="http://vault.invalid:8200",
        BAO_TOKEN="test-token",
        _MINTS=str(tmp_path / "mints.jsonl"),
        _TTL=str(ttl),
    )
    (tmp_path / "home").mkdir()
    (tmp_path / "run").mkdir()
    return e


def run(env: dict[str, str], *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(VKUBE), *args], check=False, env=env, capture_output=True, text=True
    )


def mints(env: dict[str, str]) -> list[dict[str, str]]:
    p = Path(env["_MINTS"])
    return (
        [json.loads(line) for line in p.read_text().splitlines()] if p.exists() else []
    )


def cache_dir(env: dict[str, str]) -> Path:
    return Path(env["XDG_RUNTIME_DIR"]) / f"vkube-{os.getuid()}"


def claims(token: str) -> dict[str, Any]:
    part = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))


def test_no_args_is_a_usage_error(env: dict[str, str]) -> None:
    r = run(env)
    assert r.returncode != 0
    assert "usage:" in r.stderr


def test_help_does_not_need_vault(env: dict[str, str]) -> None:
    del env["BAO_ADDR"], env["BAO_TOKEN"]
    r = run(env, "--help")
    assert r.returncode == 0
    assert "vkube kubeconfig" in r.stdout


def test_token_is_an_exec_credential(env: dict[str, str]) -> None:
    r = run(env, "token", "test1", "admin")
    assert r.returncode == 0, r.stderr
    cred = json.loads(r.stdout)
    assert cred["apiVersion"] == "client.authentication.k8s.io/v1"
    assert cred["kind"] == "ExecCredential"
    ts = cred["status"]["expirationTimestamp"]
    exp = int(
        datetime.strptime(ts, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=None).timestamp()
        - time.timezone
    )
    assert exp == claims(cred["status"]["token"])["exp"]
    assert mints(env)[0]["path"] == "identity/oidc/token/k8s-test1-admin"


def test_role_defaults_to_view(env: dict[str, str]) -> None:
    assert run(env, "token", "sea1").returncode == 0
    assert mints(env)[0]["path"] == "identity/oidc/token/k8s-sea1-view"


def test_valid_token_is_reused(env: dict[str, str]) -> None:
    first = run(env, "token", "test1", "admin").stdout
    second = run(env, "token", "test1", "admin").stdout
    assert first == second
    assert len(mints(env)) == 1


def test_token_near_expiry_is_reminted(env: dict[str, str]) -> None:
    # Inside the two minute renew margin, so the next call must mint again.
    Path(env["_TTL"]).write_text("60")
    run(env, "token", "test1", "admin")
    run(env, "token", "test1", "admin")
    assert len(mints(env)) == 2


def test_roles_and_clusters_are_cached_separately(env: dict[str, str]) -> None:
    run(env, "token", "test1", "admin")
    run(env, "token", "test1", "view")
    run(env, "token", "sea1", "admin")
    assert len(mints(env)) == 3
    assert sorted(p.name for p in cache_dir(env).glob("*.json")) == [
        "sea1-admin.json",
        "test1-admin.json",
        "test1-view.json",
    ]


def test_cache_is_private(env: dict[str, str]) -> None:
    run(env, "token", "test1", "admin")
    assert (cache_dir(env).stat().st_mode & 0o777) == 0o700
    assert ((cache_dir(env) / "test1-admin.json").stat().st_mode & 0o777) == 0o600


@pytest.mark.parametrize(
    "args", [["token", "test1", "root"], ["token", "../test1"], ["token", "nowhere"]]
)
def test_bad_cluster_or_role_is_rejected_before_vault(
    env: dict[str, str], args: list[str]
) -> None:
    r = run(env, *args)
    assert r.returncode != 0
    assert r.stdout == ""
    assert mints(env) == []


def test_unreachable_vault_is_reported_plainly(env: dict[str, str]) -> None:
    env["VKUBE_TEST_UNREACHABLE"] = "1"
    r = run(env, "token", "test1", "admin")
    assert r.returncode != 0
    assert r.stdout == ""
    assert "cannot reach Vault at http://vault.invalid:8200" in r.stderr
    assert "connection refused" in r.stderr


def test_permission_denied_is_reported(env: dict[str, str]) -> None:
    env["VKUBE_TEST_DENIED"] = "1"
    r = run(env, "token", "test1", "admin")
    assert r.returncode != 0
    assert r.stdout == ""
    assert "minting identity/oidc/token/k8s-test1-admin failed" in r.stderr
    assert "permission denied" in r.stderr


def test_non_jwt_response_is_rejected(env: dict[str, str]) -> None:
    env["VKUBE_TEST_GARBAGE"] = "1"
    r = run(env, "token", "test1", "admin")
    assert r.returncode != 0
    assert "not a JWT" in r.stderr
    assert not (cache_dir(env) / "test1-admin.json").exists()


def test_wrong_audience_is_rejected(env: dict[str, str]) -> None:
    # A sea1 token must never be handed to test1's apiserver, even by mistake.
    env["VKUBE_TEST_AUD"] = "k8s-sea1"
    r = run(env, "token", "test1", "admin")
    assert r.returncode != 0
    assert "expected k8s-test1" in r.stderr
    assert r.stdout == ""


def test_missing_token_is_reported(env: dict[str, str]) -> None:
    del env["BAO_TOKEN"]
    r = run(env, "token", "test1")
    assert r.returncode != 0
    assert "no token" in r.stderr


def test_baked_address_is_the_last_resort(env: dict[str, str]) -> None:
    del env["BAO_ADDR"]
    env["VKUBE_VAULT_ADDR"] = "http://baked.invalid:8201"
    assert run(env, "token", "test1").returncode == 0
    env["VAULT_ADDR"] = "http://explicit.invalid:8201"
    run(env, "logout")
    assert run(env, "token", "test1").returncode == 0
    assert [m["addr"] for m in mints(env)] == [
        "http://baked.invalid:8201",
        "http://explicit.invalid:8201",
    ]


def test_status_shows_claims_but_never_the_token(env: dict[str, str]) -> None:
    token = json.loads(run(env, "token", "test1", "admin").stdout)["status"]["token"]
    r = run(env, "status")
    assert r.returncode == 0
    assert "test1-admin" in r.stdout
    assert "user=erin groups=admin" in r.stdout
    assert token not in r.stdout + r.stderr
    assert token.split(".")[2] not in r.stdout + r.stderr


def test_status_without_tokens_fails(env: dict[str, str]) -> None:
    r = run(env, "status")
    assert r.returncode == 1
    assert "no cached tokens" in r.stdout


def test_logout_one_cluster_keeps_the_other(env: dict[str, str]) -> None:
    run(env, "token", "test1", "admin")
    run(env, "token", "sea1", "admin")
    assert run(env, "logout", "test1").returncode == 0
    assert [p.name for p in cache_dir(env).glob("*.json")] == ["sea1-admin.json"]


def test_logout_clears_the_cache(env: dict[str, str]) -> None:
    run(env, "token", "test1", "admin")
    r = run(env, "logout")
    assert r.returncode == 0
    assert not cache_dir(env).exists()


needs_kubectl = pytest.mark.skipif(
    shutil.which("kubectl") is None, reason="kubectl not on PATH"
)


def kubeconfig(env: dict[str, str]) -> dict[str, Any]:
    out = subprocess.run(
        [
            "kubectl",
            "config",
            "view",
            "--raw",
            "-o",
            "json",
            "--kubeconfig",
            env["VKUBE_KUBECONFIG"],
        ],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    return json.loads(out)


@pytest.fixture
def kc_env(env: dict[str, str], tmp_path: Path) -> dict[str, str]:
    """env plus a kubeconfig that already holds someone else's context."""
    kc = tmp_path / "kubeconfig"
    kc.write_text(
        textwrap.dedent("""\
        apiVersion: v1
        kind: Config
        clusters:
        - name: other
          cluster: {server: "https://other.invalid:6443"}
        users:
        - name: other
          user: {token: keep-me}
        contexts:
        - name: other
          context: {cluster: other, user: other}
        current-context: other
        """)
    )
    env["VKUBE_KUBECONFIG"] = str(kc)
    return env


@needs_kubectl
def test_kubeconfig_adds_an_exec_context_without_clobbering(
    kc_env: dict[str, str],
) -> None:
    r = run(kc_env, "kubeconfig", "test1", "admin")
    assert r.returncode == 0, r.stderr
    cfg = kubeconfig(kc_env)
    assert cfg["current-context"] == "other"
    contexts = {c["name"]: c["context"] for c in cfg["contexts"]}
    assert contexts["other"] == {"cluster": "other", "user": "other"}
    assert contexts["vkube-admin@test1"] == {
        "cluster": "vkube-test1",
        "user": "vkube-admin@test1",
    }
    clusters = {c["name"]: c["cluster"] for c in cfg["clusters"]}
    assert clusters["vkube-test1"]["server"] == "https://kube.test1.invalid:6443"
    assert (
        base64.b64decode(clusters["vkube-test1"]["certificate-authority-data"])
        == REPO_CA.read_bytes()
    )
    users = {u["name"]: u["user"] for u in cfg["users"]}
    assert users["other"] == {"token": "keep-me"}
    ex = users["vkube-admin@test1"]["exec"]
    assert ex["apiVersion"] == "client.authentication.k8s.io/v1"
    assert ex["command"] == str(VKUBE)
    assert ex["args"] == ["token", "test1", "admin"]
    assert ex["interactiveMode"] == "Never"
    assert ex["env"] == [
        {"name": "VKUBE_VAULT_ADDR", "value": "http://vault.invalid:8200"}
    ]
    assert mints(kc_env) == []


@needs_kubectl
def test_kubeconfig_is_idempotent(kc_env: dict[str, str]) -> None:
    run(kc_env, "kubeconfig", "test1", "view")
    first = kubeconfig(kc_env)
    run(kc_env, "kubeconfig", "test1", "view")
    assert kubeconfig(kc_env) == first


@needs_kubectl
def test_kubeconfig_file_is_private(kc_env: dict[str, str], tmp_path: Path) -> None:
    kc_env["VKUBE_KUBECONFIG"] = str(tmp_path / "fresh" / "config")
    assert run(kc_env, "kubeconfig", "sea1").returncode == 0
    assert (Path(kc_env["VKUBE_KUBECONFIG"]).stat().st_mode & 0o777) == 0o600
