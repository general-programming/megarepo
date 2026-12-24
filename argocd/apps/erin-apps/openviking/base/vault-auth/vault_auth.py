"""OpenViking server that accepts Vault-issued tokens beside API keys.

Registers the auth mode `api_key_or_vault`, then starts the normal server. The
mode is the built-in `api_key` plugin plus the built-in `oidc` plugin for bearer
tokens that are JWTs. See docs/openviking.md.
"""

from __future__ import annotations

import asyncio
import base64
import json
import os
import ssl
import time
from typing import Any

import httpx
from jose import jwk
from jose.exceptions import JOSEError
from openviking.server.auth.plugins.api_key import ApiKeyAuthPlugin, _remove_header
from openviking.server.auth.plugins.oidc import OIDCAuthPlugin, _check_jwt_available
from openviking.server.auth.registry import register_auth_plugin
from openviking.server.identity import ResolvedIdentity, Role
from openviking_cli.exceptions import UnauthenticatedError
from openviking_cli.utils import get_logger

# The openviking logger tree is the one the server sends to stdout.
logger = get_logger("openviking.vault_auth")

CA_FILE = os.environ.get("OPENVIKING_VAULT_CA_FILE", "/app/vault-auth/vault-ca.pem")
ALGORITHM = "RS256"
REQUIRED_CLAIMS = ("iss", "aud", "iat", "exp", "sub", "machine")
MAX_LIFETIME_SECS = 43200
JWKS_MAX_AGE_SECS = 3600
JWKS_RETRY_SECS = 10


def jwt_header(token: str) -> dict[str, Any] | None:
    """The token's JOSE header, or None when it is not a JWT.

    User keys also have three segments, but theirs starts with a base64 account
    ID, which can never decode to a JSON object.
    """
    segment = token.split(".", 1)[0]
    try:
        header = json.loads(
            base64.urlsafe_b64decode(segment + "=" * (-len(segment) % 4))
        )
    except (ValueError, RecursionError):
        return None
    return header if isinstance(header, dict) else None


class VaultTokenVerifier(OIDCAuthPlugin):
    """The built-in OIDC checks, plus the ones it leaves open."""

    def __init__(self) -> None:
        super().__init__()
        self._fetch_lock = asyncio.Lock()
        self._fetched_at = float("-inf")
        self._attempted_at = float("-inf")

    async def initialize(self, app, service, config) -> None:
        if not _check_jwt_available():
            raise RuntimeError("python-jose is required to verify Vault tokens")
        self._ssl = ssl.create_default_context(cafile=CA_FILE)
        await super().initialize(app, service, config)

    async def verify(self, token: str, header: dict[str, Any]) -> dict[str, Any]:
        if header.get("alg") != ALGORITHM or not isinstance(header.get("kid"), str):
            raise UnauthenticatedError("Unsupported token header")
        claims = await self._validate_token(token)
        # python-jose skips the audience and expiry checks when the claim is absent.
        if any(not claims.get(name) for name in REQUIRED_CLAIMS):
            raise UnauthenticatedError("Token is missing a required claim")
        if int(claims["exp"]) - int(claims["iat"]) > MAX_LIFETIME_SECS:
            raise UnauthenticatedError("Token lifetime is too long")
        return claims

    def map_identity(self, claims: dict[str, Any]) -> tuple[str, str]:
        assert self._mapper is not None
        try:
            return self._mapper.map_account_id(claims), self._mapper.map_user_id(claims)
        except ValueError:
            raise UnauthenticatedError(
                "Token does not map to an OpenViking user"
            ) from None

    async def _get_key(self, kid: str):
        """Signing key by ID, from a cache that follows Vault's rotation.

        The built-in cache never drops a key and refetches for every unknown ID.
        """
        if not self._usable(kid):
            async with self._fetch_lock:
                if (
                    not self._usable(kid)
                    and time.monotonic() - self._attempted_at >= JWKS_RETRY_SECS
                ):
                    self._attempted_at = time.monotonic()
                    await self._refresh_keys()
        # While Vault is unreachable a stale key still verifies unexpired tokens.
        if kid not in self._jwks:
            raise UnauthenticatedError("Unknown signing key")
        return self._jwks[kid]

    def _usable(self, kid: str) -> bool:
        return (
            kid in self._jwks
            and time.monotonic() - self._fetched_at < JWKS_MAX_AGE_SECS
        )

    async def _refresh_keys(self) -> None:
        try:
            url = await self._discover_jwks_uri()
            async with httpx.AsyncClient(
                verify=self._ssl, timeout=5, trust_env=False
            ) as client:
                response = await client.get(url)
                response.raise_for_status()
            self._jwks = {
                key["kid"]: jwk.construct(key, ALGORITHM)
                for key in response.json()["keys"]
                if key.get("kty") == "RSA" and key.get("alg") == ALGORITHM
            }
            self._fetched_at = time.monotonic()
        except (httpx.HTTPError, JOSEError, KeyError, TypeError, ValueError) as exc:
            logger.warning("Vault signing key fetch failed: %s", type(exc).__name__)


@register_auth_plugin
class ApiKeyOrVaultAuthPlugin(ApiKeyAuthPlugin):
    """API keys as in `api_key` mode, and Vault tokens as plain users."""

    auth_mode = "api_key_or_vault"

    def __init__(self) -> None:
        super().__init__()
        self._vault = VaultTokenVerifier()
        # Requests are authorized against the same account store as `api_key`
        # mode; this keeps its group and pending-deletion checks.
        self.auth_mode = ApiKeyAuthPlugin.auth_mode

    def validate_config(self, config) -> None:
        super().validate_config(config)
        self._vault.validate_config(config)
        if not config.oidc.jwks_uri:
            raise SystemExit(
                "server.oidc.jwks_uri is required: discovery does not use the pinned Vault certificates"
            )

    async def initialize(self, app, service, config) -> None:
        await self._vault.initialize(app, service, config)
        await super().initialize(app, service, config)

    async def resolve_identity(
        self,
        request,
        *,
        api_key=None,
        x_openviking_account=None,
        x_openviking_user=None,
    ) -> ResolvedIdentity:
        header = jwt_header(api_key) if api_key else None
        if header is None:
            return await super().resolve_identity(
                request,
                api_key=api_key,
                x_openviking_account=x_openviking_account,
                x_openviking_user=x_openviking_user,
            )
        # A JWT is accepted or rejected here; it is never tried as a key.
        try:
            claims = await self._vault.verify(api_key, header)
            account_id, user_id = self._vault.map_identity(claims)
            # Checks that the user exists, and always yields the plain user role.
            identity = await request.app.state.api_key_manager.resolve_oauth_identity(
                account_id, user_id, Role.USER
            )
        except UnauthenticatedError as exc:
            logger.warning("Vault token rejected: %s", exc)
            raise
        # The token decides the identity, as a key does; drop asserted ones.
        _remove_header(request, b"x-openviking-account")
        _remove_header(request, b"x-openviking-user")
        logger.info(
            "Vault token accepted: machine=%s entity=%s user=%s/%s request=%s %s",
            claims["machine"],
            claims["sub"],
            account_id,
            user_id,
            request.method,
            request.url.path,
        )
        return identity


if __name__ == "__main__":
    from openviking_cli.server_bootstrap import main

    main()
