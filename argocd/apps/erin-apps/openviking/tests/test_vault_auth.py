"""Runs the shipped OpenViking config and image with throwaway credentials.

A stand-in for Vault serves signing keys under the real issuer name, so the
config under test is exactly the ConfigMap in ../base. Needs docker.
"""

from __future__ import annotations

import json
import secrets
import socket
import subprocess
import time
import urllib.error
import urllib.request
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest
import yaml
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import (
    Encoding,
    NoEncryption,
    PrivateFormat,
)
from jose import jwk, jwt

BASE = Path(__file__).resolve().parent.parent / "base"
VAULT_CERTS = BASE.parents[4] / "nix/modules/vault-server/certs"
KEYS_PATH = "/v1/identity/oidc/.well-known/keys"
VAULT_HOST = "vault-proxy.catgirls.dev"
ISSUER = f"https://{VAULT_HOST}:8200/v1/identity/oidc"
DATA = "/api/v1/fs/ls?uri=viking://"
USERS = "/api/v1/admin/accounts/default/users"

ISSUER_SERVER = """
import functools, http.server, ssl
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory="/issuer/www")
server = http.server.ThreadingHTTPServer(("0.0.0.0", 8200), handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain("/issuer/tls.crt", "/issuer/tls.key")
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
"""


def docker(*args: str) -> str:
    return subprocess.run(
        ["docker", *args], check=True, capture_output=True, text=True
    ).stdout.strip()


def private_key() -> str:
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    return key.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption()).decode()


class Server:
    def __init__(self, url: str, name: str, issuer: str, root_key: str) -> None:
        self.url, self.name, self.issuer, self.root_key = url, name, issuer, root_key
        self.signing_key = private_key()
        self.user_key = ""

    def request(
        self, path: str, credential: str = "", body: Any = None, **headers: str
    ) -> tuple[int, str, Any]:
        headers = {"Content-Type": "application/json", **headers}
        if credential:
            headers["Authorization"] = f"Bearer {credential}"
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(self.url + path, data=data, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                return response.status, response.read().decode(), response.headers
        except urllib.error.HTTPError as error:
            return error.code, error.read().decode(), error.headers

    def status(self, path: str, credential: str = "", **headers: str) -> int:
        return self.request(path, credential, **headers)[0]

    def admin(self, path: str, body: Any) -> Any:
        status, text, _ = self.request(path, self.root_key, body)
        assert status == 200, text
        return json.loads(text)["result"]

    def token(
        self,
        *,
        key: str = "",
        kid: str = "test-key",
        algorithm: str = "RS256",
        **changes: Any,
    ) -> str:
        now = int(time.time())
        claims = {
            "iss": ISSUER,
            "aud": "openviking",
            "sub": "entity-1",
            "machine": "box",
            "iat": now,
            "exp": now + 900,
        }
        claims = {k: v for k, v in {**claims, **changes}.items() if v is not None}
        return jwt.encode(
            claims, key or self.signing_key, algorithm=algorithm, headers={"kid": kid}
        )

    def mcp(self, credential: str) -> tuple[int, str]:
        accept = {"Accept": "application/json, text/event-stream"}
        params = {
            "protocolVersion": "2025-06-18",
            "capabilities": {},
            "clientInfo": {"name": "test", "version": "1"},
        }
        status, text, headers = self.request(
            "/mcp",
            credential,
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": params},
            **accept,
        )
        if status != 200:
            return status, text
        if session := headers.get("Mcp-Session-Id"):
            accept["Mcp-Session-Id"] = session
        self.request(
            "/mcp",
            credential,
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            **accept,
        )
        call = {"name": "list", "arguments": {"uri": "viking://"}}
        status, text, _ = self.request(
            "/mcp",
            credential,
            {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": call},
            **accept,
        )
        return status, text

    def logs(self) -> str:
        result = subprocess.run(
            ["docker", "logs", self.name], check=True, capture_output=True, text=True
        )
        return result.stdout + result.stderr


@pytest.fixture(scope="module")
def server(tmp_path_factory: pytest.TempPathFactory) -> Iterator[Server]:
    tmp = tmp_path_factory.mktemp("openviking")
    image = yaml.safe_load((BASE / "kustomization.yaml").read_text())["images"][0]
    image_ref = f"{image['name']}:{image['newTag']}"
    deployment = yaml.safe_load((BASE / "deployment.yaml").read_text())
    container = deployment["spec"]["template"]["spec"]["containers"][0]
    (tmp / "ov.conf").write_text(
        yaml.safe_load((BASE / "configmap.yaml").read_text())["data"]["ov.conf"]
    )

    www = tmp / "issuer/www"
    (www / KEYS_PATH.lstrip("/")).parent.mkdir(parents=True)
    (tmp / "issuer/serve.py").write_text(ISSUER_SERVER)
    # Same shape as the pinned Vault certificates: self-signed, not a CA.
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "ec",
            "-pkeyopt",
            "ec_paramgen_curve:P-256",
            "-nodes",
            "-days",
            "1",
        ]
        + ["-subj", "/CN=vault-test", "-addext", f"subjectAltName=DNS:{VAULT_HOST}"]
        + ["-addext", "basicConstraints=critical,CA:FALSE"]
        + [
            "-addext",
            "keyUsage=critical,digitalSignature",
            "-addext",
            "extendedKeyUsage=serverAuth",
        ]
        + ["-keyout", str(tmp / "issuer/tls.key"), "-out", str(tmp / "issuer/tls.crt")],
        check=True,
        capture_output=True,
    )
    (tmp / "issuer/tls.key").chmod(0o644)

    suffix = secrets.token_hex(4)
    network, issuer, name = (
        f"ov-test-{part}-{suffix}" for part in ("net", "issuer", "server")
    )
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    server = Server(f"http://127.0.0.1:{port}", name, issuer, secrets.token_hex(24))
    public = jwk.construct(server.signing_key, "RS256").public_key().to_dict()
    public = {k: v.decode() if isinstance(v, bytes) else v for k, v in public.items()}
    (www / KEYS_PATH.lstrip("/")).write_text(
        json.dumps({"keys": [{**public, "kid": "test-key", "use": "sig"}]})
    )

    docker("network", "create", network)
    try:
        docker(
            "run", "-d", "--name", issuer, "--network", network, "--network-alias", VAULT_HOST,
            "-v", f"{tmp}/issuer:/issuer:ro", "--entrypoint", "python", image_ref, "/issuer/serve.py",
        )  # fmt: skip
        docker(
            "run", "-d", "--name", name, "--network", network, "-p", f"127.0.0.1:{port}:1933",
            # Embedding calls must not leave the machine.
            "--add-host", "openrouter.ai:127.0.0.1",
            "-e", f"OPENVIKING_ROOT_API_KEY={server.root_key}", "-e", "OPENVIKING_OPENROUTER_API_KEY=unused",
            "-v", f"{tmp}/ov.conf:/app/.openviking/ov.conf:ro",
            "-v", f"{BASE}/vault-auth/vault_auth.py:/app/vault-auth/vault_auth.py:ro",
            "-v", f"{tmp}/issuer/tls.crt:/app/vault-auth/vault-ca.pem:ro",
            "--entrypoint", container["command"][0], image_ref, *container["command"][1:], *container["args"],
        )  # fmt: skip
        deadline = time.monotonic() + 180
        while True:
            try:
                if server.status("/health") == 200:
                    break
            except OSError:
                pass
            assert time.monotonic() < deadline, server.logs()[-4000:]
            time.sleep(1)
        # The live user is an admin, so this also proves tokens do not inherit it.
        server.user_key = server.admin(USERS, {"user_id": "default", "role": "admin"})[
            "user_key"
        ]
        yield server
    finally:
        subprocess.run(
            ["docker", "rm", "-fv", name, issuer], check=False, capture_output=True
        )
        subprocess.run(
            ["docker", "network", "rm", network], check=False, capture_output=True
        )


def test_ca_bundle_is_the_pinned_vault_certificates() -> None:
    pinned = "".join(path.read_text() for path in sorted(VAULT_CERTS.glob("*.crt")))
    assert (BASE / "vault-auth/vault-ca.pem").read_text() == pinned


def test_valid_token_reads_data_as_the_mapped_user(server: Server) -> None:
    status, text, _ = server.request("/health", server.token())
    assert status == 200
    health = json.loads(text)
    assert (health["account_id"], health["user_id"], health["role"]) == (
        "default",
        "default",
        "user",
    )
    assert server.status(DATA, server.token()) == 200
    assert server.status(DATA, **{"X-API-Key": server.token()}) == 200


def test_token_never_grants_admin(server: Server) -> None:
    listing = USERS.removesuffix("/default/users")
    assert server.status(listing, server.root_key) == 200
    assert server.status(listing, server.token()) == 403
    assert server.status(listing, server.token(role="root", groups=["admin"])) == 403
    # Nor can it obtain the user's long-lived key.
    status, text, _ = server.request(f"{USERS}/default/key", server.token(), {})
    assert status == 403, text
    assert "api_key" not in server.request(USERS, server.token())[1]


def test_invalid_tokens_are_rejected(server: Server) -> None:
    now = int(time.time())
    valid = server.token()
    header, payload, signature = valid.split(".")
    rejected = {
        "expired": server.token(iat=now - 1800, exp=now - 900),
        "wrong audience": server.token(aud="k8s-sea1"),
        "wrong issuer": server.token(iss="https://vault.invalid/v1/identity/oidc"),
        "bad signature": server.token(key=private_key()),
        "tampered payload": f"{header}.{server.token(machine='other').split('.')[1]}.{signature}",
        "missing signature": f"{header}.{payload}.",
        "header only": header,
        "unknown key": server.token(kid="other-key"),
        "shared secret": server.token(key="secret", algorithm="HS256"),
        "no expiry": server.token(exp=None),
        "no audience": server.token(aud=None),
        "no issuer": server.token(iss=None),
        "no machine": server.token(machine=None),
        "blank machine": server.token(machine=""),
        "long lived": server.token(exp=now + 86400),
    }
    accepted = {
        name for name, token in rejected.items() if server.status(DATA, token) != 401
    }
    assert not accepted
    assert server.status(DATA, valid) == 200


def test_token_lifetime_limit(server: Server) -> None:
    now = int(time.time())
    assert server.status(DATA, server.token(iat=now, exp=now + 43200)) == 200
    assert server.status(DATA, server.token(iat=now, exp=now + 43201)) == 401


def test_user_key(server: Server) -> None:
    assert server.status(DATA, server.user_key) == 200
    assert server.status(DATA) == 401
    assert server.status(DATA, "not-a-key") == 401


def test_revoked_user_key_leaves_tokens_working(server: Server) -> None:
    old = server.user_key
    server.user_key = server.admin(f"{USERS}/default/key", {})["user_key"]
    assert server.status(DATA, old) == 401
    assert server.status(DATA, server.user_key) == 200
    assert server.status(DATA, server.token()) == 200


def test_root_key_is_for_administration_only(server: Server) -> None:
    assert server.status(USERS, server.root_key) == 200
    assert server.status(DATA, server.root_key) == 403


def test_mcp_with_each_credential(server: Server) -> None:
    for credential in (server.token(), server.user_key):
        status, text = server.mcp(credential)
        assert status == 200, text
        assert '"isError":false' in text and "resources" in text, text
    assert server.mcp(server.root_key)[0] == 403
    assert server.mcp(server.token(aud="other"))[0] == 401


def test_log_names_the_machine_but_never_the_token(server: Server) -> None:
    token = server.token(machine="audit-box", sub="entity-audit")
    assert server.status(DATA, token) == 200
    logs = server.logs()
    assert (
        "machine=audit-box entity=entity-audit user=default/default request=GET /api/v1/fs/ls"
        in logs
    )
    assert token not in logs and token.split(".")[2] not in logs


def test_known_signing_keys_outlive_vault(server: Server) -> None:
    assert server.status(DATA, server.token()) == 200
    docker("stop", "-t", "0", server.issuer)
    assert server.status(DATA, server.token()) == 200
    assert server.status(DATA, server.user_key) == 200
