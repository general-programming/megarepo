"""Tests for infrastructure/vault/vault-connect-proxy.py against a local echo upstream."""

from __future__ import annotations

import socket
import subprocess
import sys
import threading
import time
from collections.abc import Iterator
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "vault-connect-proxy.py"


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


@pytest.fixture
def echo_port() -> Iterator[int]:
    srv = socket.create_server(("127.0.0.1", 0))

    def serve() -> None:
        while True:
            try:
                c, _ = srv.accept()
            except OSError:
                return
            with c:
                while data := c.recv(4096):
                    c.sendall(data)

    threading.Thread(target=serve, daemon=True).start()
    yield srv.getsockname()[1]
    srv.close()


@pytest.fixture
def proxy(echo_port: int) -> Iterator[int]:
    port = free_port()
    p = subprocess.Popen(
        [
            sys.executable,
            "-I",
            str(SCRIPT),
            "--listen",
            f"127.0.0.1:{port}",
            "--route",
            f"vault.example.invalid:8200=127.0.0.1:{echo_port}",
        ]
    )
    for _ in range(50):
        try:
            socket.create_connection(("127.0.0.1", port), timeout=0.1).close()
            break
        except OSError:
            time.sleep(0.05)
    yield port
    p.terminate()
    p.wait()


def connect(port: int, target: str) -> tuple[bytes, socket.socket]:
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall(f"CONNECT {target} HTTP/1.1\r\nHost: {target}\r\n\r\n".encode())
    return s.recv(4096), s


def test_routed_name_is_tunnelled(proxy: int) -> None:
    status, s = connect(proxy, "vault.example.invalid:8200")
    with s:
        assert status.startswith(b"HTTP/1.1 200")
        s.sendall(b"ping")
        assert s.recv(4) == b"ping"


@pytest.mark.parametrize(
    "target", ["other.example.invalid:8200", "vault.example.invalid:443"]
)
def test_anything_else_is_refused(proxy: int, target: str) -> None:
    status, s = connect(proxy, target)
    s.close()
    assert status.startswith(b"HTTP/1.1 403")
