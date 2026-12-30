"""Tests for bin/slop, with `curl` and `bao` stubbed on PATH."""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

SLOP = Path(__file__).resolve().parent.parent / "slop"


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    stubs = tmp_path / "stubs"
    stubs.mkdir()
    (stubs / "curl").write_text(
        '#!/bin/sh\necho "$@" > "$_OUT/args"\ncat > "$_OUT/stdin"\nexit "${_EXIT:-0}"\n'
    )
    (stubs / "bao").write_text("#!/bin/sh\nprintf from-bao\n")
    for stub in stubs.iterdir():
        stub.chmod(0o755)
    (tmp_path / "site").mkdir()
    (tmp_path / "site" / "index.html").write_text("hi")
    base = {k: v for k, v in os.environ.items() if not k.startswith("SLOP_")}
    return {**base, "PATH": f"{stubs}:{os.environ['PATH']}", "_OUT": str(tmp_path)}


def run(env: dict[str, str], *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(SLOP), *args], check=False, env=env, capture_output=True, text=True
    )


def test_publish_prints_the_url_and_hides_the_token(
    env: dict[str, str], tmp_path: Path
) -> None:
    res = run(
        {**env, "SLOP_TOKEN": "hunter2"}, "publish", str(tmp_path / "site"), "a-1"
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout == "https://a-1.slop.owo.me\n"
    args = (tmp_path / "args").read_text()
    assert "-X PUT" in args
    assert "https://publish.slop.owo.me/a-1" in args
    assert "hunter2" not in args + res.stdout + res.stderr
    assert "Bearer hunter2" in (tmp_path / "stdin").read_text()


def test_remove_takes_the_token_from_openbao(
    env: dict[str, str], tmp_path: Path
) -> None:
    assert run(env, "remove", "demo").returncode == 0
    assert "-X DELETE" in (tmp_path / "args").read_text()
    assert "Bearer from-bao" in (tmp_path / "stdin").read_text()


@pytest.mark.parametrize("name", ["publish", "Demo", "a.b", "-a", "a/b", ""])
def test_a_bad_name_sends_nothing(
    env: dict[str, str], tmp_path: Path, name: str
) -> None:
    assert run(env, "publish", str(tmp_path / "site"), name).returncode == 1
    assert run(env, "remove", name).returncode == 1
    assert not (tmp_path / "args").exists()


def test_a_refusal_prints_no_url(env: dict[str, str], tmp_path: Path) -> None:
    res = run({**env, "_EXIT": "22"}, "publish", str(tmp_path / "site"), "demo")
    assert (res.returncode, res.stdout) == (1, "")


def test_a_folder_without_an_index_is_refused(
    env: dict[str, str], tmp_path: Path
) -> None:
    res = run(env, "publish", str(tmp_path), "demo")
    assert res.returncode == 1
    assert not (tmp_path / "args").exists()
