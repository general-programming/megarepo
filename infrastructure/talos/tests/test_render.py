"""Tests for infrastructure/talos/render.sh and the justfile's node lookups, with talosctl and sops stubbed on PATH."""

from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
from pathlib import Path

import pytest

TALOS = Path(__file__).resolve().parent.parent
SCHEMATIC_ID = "ab" * 32
SECRETS = "cluster:\n  id: throwaway\n"

TALOSCTL_STUB = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

args = sys.argv[1:]
entry = {"args": args, "cwd": os.getcwd()}
rc = 0
if args[:2] == ["gen", "config"]:
    entry["secrets"] = Path(args[args.index("--with-secrets") + 1]).read_text()
    out = Path(args[args.index("-o") + 1])
    for role in ("controlplane", "worker"):
        (out / f"{role}.yaml").write_text(f"base: {role}\\n")
elif args[:2] == ["machineconfig", "patch"]:
    patches = [a[1:] for a in args if a.startswith("@")]
    entry["base"] = Path(args[2]).read_text()
    entry["patches"] = patches
    entry["image"] = Path(patches[0]).read_text()
    Path(args[args.index("-o") + 1]).write_text(entry["base"])
elif args[:1] == ["validate"]:
    rc = int(os.environ.get("STUB_VALIDATE_RC", "0"))
with open(os.environ["STUB_LOG"], "a") as f:
    f.write(json.dumps(entry) + "\\n")
sys.exit(rc)
"""

SOPS_STUB = """#!/usr/bin/env bash
[ -n "${STUB_SOPS_FAIL:-}" ] && { echo "sops: no Vault" >&2; exit 1; }
[ "$1" = -d ] && exec cat "$2.plain"
exit 2
"""


def write(path: Path, text: str, mode: int | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    if mode is not None:
        path.chmod(mode)


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    """PATH with the stubs first, a private TMPDIR and the talosctl call log."""
    bindir = tmp_path / "bin"
    write(bindir / "talosctl", TALOSCTL_STUB, 0o755)
    write(bindir / "sops", SOPS_STUB, 0o755)
    (tmp_path / "tmp").mkdir()
    return {
        **os.environ,
        "PATH": f"{bindir}:{os.environ['PATH']}",
        "TMPDIR": str(tmp_path / "tmp"),
        "STUB_LOG": str(tmp_path / "talosctl.log"),
    }


@pytest.fixture
def tree(tmp_path: Path) -> Path:
    """A talos/ directory holding render.sh, the justfile and one cluster c1 with a CP and a worker."""
    root = tmp_path / "talos"
    root.mkdir()
    shutil.copy(TALOS / "render.sh", root / "render.sh")
    shutil.copy(TALOS / "justfile", root / "justfile")
    write(root / "check-ca.sh", "#!/usr/bin/env bash\nexit 0\n", 0o755)
    c = root / "c1"
    write(
        c / "cluster.env",
        "CLUSTER=c1\nENDPOINT=https://c1.example:6443\nCONTRACT=v1.13.0\n"
        "TALOS=v1.14.6\nK8S=1.37.2\nINSTALL_DISK=/dev/sda\n",
    )
    write(
        c / "nodes.tsv",
        "# host\tip\trole\tschematic\tinstaller\n\n"
        "cp-1\t10.0.0.1\tcontrolplane\ts\tmetal-installer-secureboot\n"
        "wk-1\t10.0.0.2\tworker\ts\tmetal-installer\n",
    )
    write(c / "talsecret.sops.yaml.plain", SECRETS)
    write(c / "talsecret.sops.yaml", "encrypted\n")
    write(c / "schematics" / "s.id", SCHEMATIC_ID + "\n")
    for p in (
        "all/02-b.yaml",
        "all/01-a.yaml",
        "all/notes.txt",
        "controlplane/01-c.yaml",
        "worker/01-w.yaml",
        "node/cp-1/01-n.yaml",
        "staged/01-s.yaml",
    ):
        write(c / "patches" / p, "machine: {}\n")
    write(c / "clusterconfig" / "talosconfig", "context: c1\n")
    return root


def render(tree: Path, env: dict[str, str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(tree / "render.sh"), "c1"],
        cwd=tree,
        env=env,
        check=False,
        capture_output=True,
        text=True,
    )


def calls(env: dict[str, str]) -> list[dict]:
    log = Path(env["STUB_LOG"])
    if not log.exists():
        return []
    return [json.loads(line) for line in log.read_text().splitlines()]


def patch_calls(env: dict[str, str]) -> dict[str, dict]:
    """machineconfig patch calls keyed by the output file name."""
    out = {}
    for c in calls(env):
        if c["args"][:2] == ["machineconfig", "patch"]:
            out[Path(c["args"][c["args"].index("-o") + 1]).name] = c
    return out


needs_just = pytest.mark.skipif(shutil.which("just") is None, reason="just not on PATH")


def just(
    tree: Path, env: dict[str, str], *args: str
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["just", "--justfile", str(tree / "justfile"), *args],
        cwd=tree,
        env=env,
        check=False,
        capture_output=True,
        text=True,
    )


def talosctl_runs(env: dict[str, str]) -> list[list[str]]:
    return [c["args"] for c in calls(env)]


def test_patch_order_per_role_and_node(tree: Path, env: dict[str, str]) -> None:
    r = render(tree, env)
    assert r.returncode == 0, r.stderr
    p = patch_calls(env)
    assert set(p) == {"cp-1.yaml", "wk-1.yaml"}
    assert p["cp-1.yaml"]["base"] == "base: controlplane\n"
    assert p["cp-1.yaml"]["patches"][1:] == [
        "patches/all/01-a.yaml",
        "patches/all/02-b.yaml",
        "patches/controlplane/01-c.yaml",
        "patches/node/cp-1/01-n.yaml",
    ]
    assert p["wk-1.yaml"]["base"] == "base: worker\n"
    assert p["wk-1.yaml"]["patches"][1:] == [
        "patches/all/01-a.yaml",
        "patches/all/02-b.yaml",
        "patches/worker/01-w.yaml",
    ]


def test_install_image_from_row_and_talos_tag(tree: Path, env: dict[str, str]) -> None:
    assert render(tree, env).returncode == 0
    p = patch_calls(env)
    assert (
        f"image: factory.talos.dev/metal-installer-secureboot/{SCHEMATIC_ID}:v1.14.6"
        in p["cp-1.yaml"]["image"]
    )
    assert (
        f"image: factory.talos.dev/metal-installer/{SCHEMATIC_ID}:v1.14.6"
        in p["wk-1.yaml"]["image"]
    )


def test_gen_config_pins_contract_and_secrets(tree: Path, env: dict[str, str]) -> None:
    assert render(tree, env).returncode == 0
    gen = next(c for c in calls(env) if c["args"][:2] == ["gen", "config"])
    a = gen["args"]
    assert a[2:4] == ["c1", "https://c1.example:6443"]
    for flag, value in (
        ("--talos-version", "v1.13.0"),
        ("--kubernetes-version", "1.37.2"),
        ("--install-disk", "/dev/sda"),
        ("--output-types", "controlplane,worker"),
    ):
        assert a[a.index(flag) + 1] == value
    assert {"--with-docs=false", "--with-examples=false"} <= set(a)
    assert gen["secrets"] == SECRETS


def test_every_node_config_is_validated(tree: Path, env: dict[str, str]) -> None:
    assert render(tree, env).returncode == 0
    validated = [
        c["args"][c["args"].index("-c") + 1]
        for c in calls(env)
        if c["args"][0] == "validate"
    ]
    assert validated == ["clusterconfig/cp-1.yaml", "clusterconfig/wk-1.yaml"]
    assert all("--mode" in c["args"] for c in calls(env) if c["args"][0] == "validate")


def test_validate_failure_fails_render(tree: Path, env: dict[str, str]) -> None:
    r = render(tree, {**env, "STUB_VALIDATE_RC": "1"})
    assert r.returncode != 0
    assert "wk-1.yaml" not in patch_calls(env)


def test_sops_failure_stops_before_gen_config(tree: Path, env: dict[str, str]) -> None:
    r = render(tree, {**env, "STUB_SOPS_FAIL": "1"})
    assert r.returncode != 0
    assert calls(env) == []


@pytest.mark.parametrize("content", [None, ""])
def test_missing_or_empty_schematic_id_fails(
    tree: Path, env: dict[str, str], content: str | None
) -> None:
    sid = tree / "c1" / "schematics" / "s.id"
    if content is None:
        sid.unlink()
    else:
        sid.write_text(content)
    assert render(tree, env).returncode != 0
    assert patch_calls(env) == {}


@needs_just
def test_upgrade_refuses_missing_schematic_id(tree: Path, env: dict[str, str]) -> None:
    (tree / "c1" / "schematics" / "s.id").unlink()
    assert just(tree, env, "upgrade", "c1", "cp-1").returncode != 0
    assert talosctl_runs(env) == []


def test_outputs_private_and_tempdir_removed(tree: Path, env: dict[str, str]) -> None:
    assert render(tree, env).returncode == 0
    cc = tree / "c1" / "clusterconfig"
    assert stat.S_IMODE(cc.stat().st_mode) == 0o700
    for f in ("cp-1.yaml", "wk-1.yaml"):
        assert stat.S_IMODE((cc / f).stat().st_mode) == 0o600
    assert list(Path(env["TMPDIR"]).iterdir()) == []


@needs_just
def test_diff_targets_the_rows_ip_dry_run(tree: Path, env: dict[str, str]) -> None:
    r = just(tree, env, "diff", "c1", "wk-1", "-e", "127.0.0.1:15000")
    assert r.returncode == 0, r.stderr
    (args,) = talosctl_runs(env)
    assert args == [
        "--talosconfig",
        "clusterconfig/talosconfig",
        "-n",
        "10.0.0.2",
        "apply-config",
        "--dry-run",
        "-f",
        "clusterconfig/wk-1.yaml",
        "-e",
        "127.0.0.1:15000",
    ]


@needs_just
@pytest.mark.parametrize("recipe", ["diff", "apply", "upgrade"])
def test_unknown_node_never_reaches_talosctl(
    tree: Path, env: dict[str, str], recipe: str
) -> None:
    """An empty -n would fall back to the talosconfig's default node."""
    r = just(tree, env, recipe, "c1", "nope")
    assert r.returncode != 0
    assert "no node nope in c1/nodes.tsv" in r.stderr
    assert talosctl_runs(env) == []


@needs_just
def test_upgrade_image_from_row(tree: Path, env: dict[str, str]) -> None:
    r = just(tree, env, "upgrade", "c1", "cp-1")
    assert r.returncode == 0, r.stderr
    (args,) = talosctl_runs(env)
    assert args[args.index("-n") + 1] == "10.0.0.1"
    assert args[args.index("--image") + 1] == (
        f"factory.talos.dev/metal-installer-secureboot/{SCHEMATIC_ID}:v1.14.6"
    )


@needs_just
def test_diff_all_skips_comments_and_blank_rows(
    tree: Path, env: dict[str, str]
) -> None:
    r = just(tree, env, "diff-all", "c1")
    assert r.returncode == 0, r.stderr
    assert [a[a.index("-n") + 1] for a in talosctl_runs(env)] == [
        "10.0.0.1",
        "10.0.0.2",
    ]
