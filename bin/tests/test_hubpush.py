"""Tests for bin/hubpush, with `bao`, `curl` and `docker` stubbed on PATH."""

from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path

import pytest

HUBPUSH = Path(__file__).resolve().parent.parent / "hubpush"
PASSWORD = "hunter2-admin"

STUBS = {
    "bao": """#!/usr/bin/env bash
[ -n "${FAIL_BAO:-}" ] && exit 2
printf '%s' "$ADMIN_PASSWORD"
""",
    "curl": """#!/usr/bin/env bash
printf '%s\\n' "$@" >>"$LOG/curl"
while [ $# -gt 0 ]; do [ "$1" = -K ] && cat "$2" >"$LOG/curl-config"; shift; done
echo '{"token": "short-lived"}'
""",
    "docker": """#!/usr/bin/env bash
echo "$*" >>"$LOG/docker"
case "$1" in
  context) echo unix:///ctx.sock ;;
  push)
    cp "$DOCKER_CONFIG/config.json" "$LOG/config.json"
    echo "$DOCKER_CONFIG" >"$LOG/config-dir"
    echo "${DOCKER_HOST:-}" >"$LOG/host"
    exit "${PUSH_RC:-0}" ;;
esac
""",
}


@pytest.fixture
def env(tmp_path: Path) -> dict[str, str]:
    stubs = tmp_path / "stubs"
    stubs.mkdir()
    for name, body in STUBS.items():
        (stubs / name).write_text(body)
        (stubs / name).chmod(0o755)
    log = tmp_path / "log"
    log.mkdir()
    home = tmp_path / "home"
    home.mkdir()
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("DOCKER_", "HUBPUSH_", "GIT_"))
    }
    return env | {
        "PATH": f"{stubs}:{os.environ['PATH']}",
        "HOME": str(home),
        "LOG": str(log),
        "ADMIN_PASSWORD": PASSWORD,
    }


def run(env: dict[str, str], *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(HUBPUSH), *args], check=False, env=env, capture_output=True, text=True
    )


def test_builds_then_pushes_with_a_throwaway_config(
    env: dict[str, str], tmp_path: Path
) -> None:
    ctx = tmp_path / "ctx"
    ctx.mkdir()
    r = run(env, "library/thing:v2", str(ctx), "-f", "Dev.Dockerfile")
    image = "hub.generalprogramming.org/library/thing:v2"
    assert (r.returncode, r.stdout.strip()) == (0, image), r.stderr
    log = Path(env["LOG"])
    docker = (log / "docker").read_text().splitlines()
    assert docker[0] == f"build -t {image} -f Dev.Dockerfile {ctx}"
    assert docker[-1] == f"push {image}"
    assert json.loads((log / "config.json").read_text()) == {
        "auths": {"hub.generalprogramming.org": {"registrytoken": "short-lived"}}
    }
    assert (log / "host").read_text().strip() == "unix:///ctx.sock"
    assert "scope=repository:library/thing:pull,push" in (log / "curl").read_text()
    assert not Path((log / "config-dir").read_text().strip()).exists()
    assert not (Path(env["HOME"]) / ".docker").exists()


def test_admin_password_stays_off_the_command_line(env: dict[str, str]) -> None:
    r = run(env, "--image", "thing:dev", "library/thing:v2")
    assert r.returncode == 0, r.stderr
    log = Path(env["LOG"])
    assert PASSWORD in (log / "curl-config").read_text()
    for text in (
        (log / "curl").read_text(),
        (log / "docker").read_text(),
        r.stdout,
        r.stderr,
    ):
        assert PASSWORD not in text


def test_failed_push_fails_and_cleans_up(env: dict[str, str]) -> None:
    r = run(env | {"PUSH_RC": "1"}, "--image", "thing:dev", "library/thing:v2")
    assert r.returncode == 1
    assert r.stdout == ""
    assert not Path((Path(env["LOG"]) / "config-dir").read_text().strip()).exists()


def test_tag_defaults_to_the_commit(env: dict[str, str], tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    git = [
        "git",
        "-C",
        str(repo),
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@t",
        "-c",
        "commit.gpgsign=false",
    ]
    subprocess.run([*git, "init", "-q"], check=True)
    subprocess.run([*git, "commit", "-q", "--allow-empty", "-m", "x"], check=True)
    sha = subprocess.check_output(
        [*git, "rev-parse", "--short=12", "HEAD"], text=True
    ).strip()
    assert run(env, "library/thing", str(repo)).stdout.strip().endswith(f":{sha}")
    (repo / "new").touch()
    assert run(env, "library/thing", str(repo)).stdout.strip().endswith(f":{sha}-dirty")


@pytest.mark.parametrize(
    "args", [(), ("thing", "."), ("library/thing:v1",), ("library/thing:v1", "/nope")]
)
def test_bad_arguments_never_reach_docker(
    env: dict[str, str], args: tuple[str, ...]
) -> None:
    assert run(env, *args).returncode != 0
    assert not (Path(env["LOG"]) / "docker").exists()


def test_no_vault_access_stops_before_the_push(env: dict[str, str]) -> None:
    r = run(env | {"FAIL_BAO": "1"}, "--image", "thing:dev", "library/thing:v2")
    assert r.returncode != 0
    assert "push" not in (Path(env["LOG"]) / "docker").read_text()
