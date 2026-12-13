#!/usr/bin/env python3
"""CONNECT-only proxy that lets sops reach Vault transit from a desktop.

sops dials the vault_address stored in each encrypted file
(https://vault-proxy.catgirls.dev:8200) and ignores VAULT_ADDR; that name
resolves to a gated public IP here, while the same TLS listener answers on
10.3.2.24:8200 (sea1-vault-0). sops honours HTTPS_PROXY, so this maps the name to the
internal address. TLS stays end to end, verified against the real hostname.

    python3 -I infrastructure/vault/vault-connect-proxy.py &
    HTTPS_PROXY=http://127.0.0.1:15079 NO_PROXY=factory.talos.dev sops ...
"""

from __future__ import annotations

import argparse
import socket
import threading

DEFAULT_MAP = {"vault-proxy.catgirls.dev:8200": ("10.3.2.24", 8200)}


def pipe(src: socket.socket, dst: socket.socket) -> None:
    try:
        while data := src.recv(65536):
            dst.sendall(data)
    except OSError:
        pass
    finally:
        for s in (src, dst):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


def handle(client: socket.socket, routes: dict[str, tuple[str, int]]) -> None:
    buf = b""
    while b"\r\n\r\n" not in buf and len(buf) < 8192:
        data = client.recv(4096)
        if not data:
            client.close()
            return
        buf += data
    request = buf.split(b"\r\n", 1)[0].decode("latin-1").split()
    if len(request) < 2 or request[0] != "CONNECT" or request[1] not in routes:
        client.sendall(b"HTTP/1.1 403 Forbidden\r\n\r\n")
        client.close()
        return
    try:
        upstream = socket.create_connection(routes[request[1]], timeout=10)
    except OSError:
        client.sendall(b"HTTP/1.1 502 Bad Gateway\r\n\r\n")
        client.close()
        return
    upstream.settimeout(None)
    client.sendall(b"HTTP/1.1 200 Connection established\r\n\r\n")
    threading.Thread(target=pipe, args=(client, upstream), daemon=True).start()
    pipe(upstream, client)


def parse_route(spec: str) -> tuple[str, tuple[str, int]]:
    name, target = spec.split("=", 1)
    host, port = target.rsplit(":", 1)
    return name, (host, int(port))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument(
        "--listen", default="127.0.0.1:15079", help="host:port to listen on"
    )
    ap.add_argument(
        "--route",
        action="append",
        default=[],
        metavar="NAME:PORT=IP:PORT",
        help="replace the default route table (repeatable)",
    )
    args = ap.parse_args()
    routes = dict(parse_route(r) for r in args.route) if args.route else DEFAULT_MAP
    host, port = args.listen.rsplit(":", 1)
    srv = socket.create_server((host, int(port)))
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=handle, args=(conn, routes), daemon=True).start()


if __name__ == "__main__":
    main()
