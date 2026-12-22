"""Tests for infrastructure/talos/check-ca.sh, the guard against re-applying a rotated-out CA.

A retired cluster CA and the sea1 one stand in for "old" and "new": they are distinct, public certificates.
"""

from __future__ import annotations

import base64
import shutil
import subprocess
from pathlib import Path

import pytest

TALOS = Path(__file__).resolve().parent.parent
SCRIPT = TALOS / "check-ca.sh"
CA_A = (TALOS / "tests" / "testdata" / "retired-ca.crt").read_text()
CA_B = (TALOS / "sea1" / "kubernetes-ca.crt").read_text()

pytestmark = pytest.mark.skipif(shutil.which("yq") is None, reason="yq not on PATH")


def b64(pem: str) -> str:
    return base64.b64encode(pem.encode()).decode()


def machine_config(
    ca_pem: str, *, key: bool = True, accepted: list[str] | None = None
) -> str:
    """A multi-document config shaped like render.sh output; only the fields the guard reads."""
    lines = [
        "version: v1alpha1",
        "machine:",
        "    type: controlplane",
        "    ca:",
        f"        crt: {b64(CA_B)}",
        "cluster:",
        "    ca:",
        f"        crt: {b64(ca_pem)}",
    ]
    if key:
        lines.append("        key: c2VjcmV0")
    if accepted:
        lines.append("    acceptedCAs:")
        lines += [f"        - crt: {b64(a)}" for a in accepted]
    lines += ["---", "apiVersion: v1alpha1", "kind: HostnameConfig", "auto: off", ""]
    return "\n".join(lines)


@pytest.fixture
def tree(tmp_path: Path) -> Path:
    shutil.copy(SCRIPT, tmp_path / "check-ca.sh")
    d = tmp_path / "c1"
    (d / "clusterconfig").mkdir(parents=True)
    (d / "kubernetes-ca.crt").write_text(CA_A)
    return tmp_path


def run(tree: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(tree / "check-ca.sh"), "c1"], check=False, capture_output=True, text=True
    )


def test_matching_configs_pass(tree: Path) -> None:
    cc = tree / "c1" / "clusterconfig"
    (cc / "c1-cp.yaml").write_text(machine_config(CA_A))
    (cc / "c1-worker.yaml").write_text(machine_config(CA_A, key=False))
    r = run(tree)
    assert r.returncode == 0, r.stderr
    assert "2 config(s)" in r.stdout


def test_stale_ca_is_refused(tree: Path) -> None:
    cc = tree / "c1" / "clusterconfig"
    (cc / "c1-cp.yaml").write_text(machine_config(CA_A))
    (cc / "c1-worker.yaml").write_text(machine_config(CA_B, key=False))
    r = run(tree)
    assert r.returncode == 1
    assert "c1-worker.yaml: cluster.ca is not c1/kubernetes-ca.crt" in r.stderr
    assert "c1-cp.yaml" not in r.stderr


def test_leftover_accepted_ca_is_refused(tree: Path) -> None:
    (tree / "c1" / "clusterconfig" / "c1-cp.yaml").write_text(
        machine_config(CA_A, accepted=[CA_B])
    )
    r = run(tree)
    assert r.returncode == 1
    assert "acceptedCAs is not empty" in r.stderr


def test_no_generated_configs_is_an_error(tree: Path) -> None:
    r = run(tree)
    assert r.returncode == 1
    assert "no generated configs" in r.stderr


def test_never_prints_key_material(tree: Path) -> None:
    (tree / "c1" / "clusterconfig" / "c1-cp.yaml").write_text(machine_config(CA_B))
    r = run(tree)
    assert "c2VjcmV0" not in r.stdout + r.stderr
    assert b64(CA_B) not in r.stdout + r.stderr
