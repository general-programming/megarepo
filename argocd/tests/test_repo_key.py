"""Tests for argocd/repo-key.sh.

bao and kubectl are stubbed on PATH: the bao stub keeps one KV value per path in
a directory, and the kubectl stub serves and records an Argo repository Secret.
"""

from __future__ import annotations

import base64
import os
import subprocess
import textwrap
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "repo-key.sh"


def keypair(path: Path) -> str:
    """Generate an ed25519 key at path; returns its public fingerprint."""
    subprocess.run(
        ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(path)], check=True
    )
    out = subprocess.run(
        ["ssh-keygen", "-l", "-f", str(path)],
        check=True,
        capture_output=True,
        text=True,
    )
    return out.stdout.split()[1]


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    """PATH-stubbed environment with an empty fake Vault and cluster."""
    stubs = tmp_path / "stubs"
    stubs.mkdir()
    (tmp_path / "vault").mkdir()
    (stubs / "bao").write_text(
        textwrap.dedent("""\
        #!/usr/bin/env python3
        # Mimic: bao kv get -mount=secret -field=F PATH ; bao kv put -mount=secret PATH F=-
        import os, sys
        args = [a for a in sys.argv[1:] if not a.startswith("-")]
        store = os.environ["_VAULT"]
        if args[:2] == ["kv", "get"]:
            f = os.path.join(store, args[2].replace("/", "_"))
            if not os.path.exists(f):
                sys.stderr.write("No value found at secret/data/%s\\n" % args[2]); sys.exit(2)
            sys.stdout.write(open(f).read())
        elif args[:2] == ["kv", "put"]:
            assert args[3].endswith("=-"), args
            open(os.path.join(store, args[2].replace("/", "_")), "w").write(sys.stdin.read())
        else:
            sys.exit("unexpected bao call: %r" % sys.argv[1:])
        """)
    )
    (stubs / "kubectl").write_text(
        textwrap.dedent("""\
        #!/usr/bin/env python3
        # Real kubectl renders manifests client-side; cluster calls hit a file.
        import os, subprocess, sys
        argv = sys.argv[1:]
        live = os.environ["_LIVE"]
        if "--dry-run=client" in argv or "--local" in argv:
            sys.exit(subprocess.run([os.environ["_REAL_KUBECTL"], *argv], stdin=sys.stdin).returncode)
        with open(os.environ["_CALLS"], "a") as f:
            f.write(" ".join(argv) + "\\n")
        if "get" in argv:
            if not os.path.exists(live):
                sys.stderr.write("Error from server (NotFound)\\n"); sys.exit(1)
            sys.stdout.write(open(live).read())
        elif "apply" in argv:
            open(os.environ["_APPLIED"], "w").write(sys.stdin.read())
        else:
            sys.exit("unexpected kubectl call: %r" % argv)
        """)
    )
    for s in stubs.iterdir():
        s.chmod(0o755)
    real = subprocess.run(
        ["bash", "-c", "command -v kubectl"], check=True, capture_output=True, text=True
    ).stdout.strip()
    return {
        **os.environ,
        "PATH": f"{stubs}:{os.environ['PATH']}",
        "_VAULT": str(tmp_path / "vault"),
        "_LIVE": str(tmp_path / "live-key-b64"),
        "_CALLS": str(tmp_path / "kubectl-calls"),
        "_APPLIED": str(tmp_path / "applied.yaml"),
        "_REAL_KUBECTL": real,
        "XDG_RUNTIME_DIR": str(tmp_path),
    }


def run(env: dict[str, str], *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(SCRIPT), *args], check=False, env=env, capture_output=True, text=True
    )


def test_store_then_seed_writes_the_repository_secret(
    env: dict[str, str], tmp_path: Path
) -> None:
    fp = keypair(tmp_path / "key")
    private = (tmp_path / "key").read_text()

    stored = run(env, "store", "sea1", str(tmp_path / "key"))
    assert stored.returncode == 0, stored.stderr
    assert fp in stored.stdout

    seeded = run(env, "seed", "sea1")
    assert seeded.returncode == 0, seeded.stderr
    applied = Path(env["_APPLIED"]).read_text()
    assert "name: repo-2664472272" in applied
    assert "argocd.argoproj.io/secret-type: repository" in applied
    assert (
        base64.b64encode(b"git@github.com:general-programming/megarepo.git").decode()
        in applied
    )
    assert base64.b64encode(private.encode()).decode() in applied
    assert (
        "--context vkube-admin@sea1 -n argocd apply" in Path(env["_CALLS"]).read_text()
    )


def test_private_key_never_reaches_stdout_or_stderr(
    env: dict[str, str], tmp_path: Path
) -> None:
    keypair(tmp_path / "key")
    body = (tmp_path / "key").read_text().splitlines()[1]
    for args in (("store", "sea1", str(tmp_path / "key")), ("seed", "sea1")):
        res = run(env, *args)
        assert body not in res.stdout + res.stderr


def test_save_adopts_a_live_key_without_a_trailing_newline(
    env: dict[str, str], tmp_path: Path
) -> None:
    fp = keypair(tmp_path / "key")
    stripped = (tmp_path / "key").read_text().rstrip("\n")
    Path(env["_LIVE"]).write_text(base64.b64encode(stripped.encode()).decode())

    saved = run(env, "save", "fmt2")
    assert saved.returncode == 0, saved.stderr
    assert fp in saved.stdout
    assert run(env, "check", "fmt2").returncode == 0


def test_check_fails_when_cluster_and_vault_differ(
    env: dict[str, str], tmp_path: Path
) -> None:
    keypair(tmp_path / "a")
    keypair(tmp_path / "b")
    assert run(env, "store", "sea1", str(tmp_path / "a")).returncode == 0
    Path(env["_LIVE"]).write_text(
        base64.b64encode((tmp_path / "b").read_bytes()).decode()
    )

    res = run(env, "check", "sea1")
    assert res.returncode == 1
    assert "different key" in res.stderr


def test_seed_without_a_stored_key_fails_and_applies_nothing(
    env: dict[str, str],
) -> None:
    res = run(env, "seed", "sea1")
    assert res.returncode == 1
    assert "store sea1" in res.stderr
    assert not Path(env["_APPLIED"]).exists()


def test_store_rejects_a_file_that_is_not_a_key(
    env: dict[str, str], tmp_path: Path
) -> None:
    (tmp_path / "junk").write_text("not a key\n")
    res = run(env, "store", "sea1", str(tmp_path / "junk"))
    assert res.returncode == 1
    assert not any(Path(env["_VAULT"]).iterdir())
