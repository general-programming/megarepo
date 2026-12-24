# OpenViking access

OpenViking (`argocd/apps/erin-apps/openviking`) is served on the tailnet at
`https://openviking.tail285d8f.ts.net`. Every data, admin and MCP route needs a
credential, sent as `X-API-Key: <value>` or `Authorization: Bearer <value>`. Only
`/health`, `/ready`, `/docs`, `/openapi.json` and the static Studio files answer
without one.

Services use API keys. Machines use 15-minute tokens issued by Vault. Both work
at the same time.

## Which credential to use

| Credential | Use it for |
| --- | --- |
| Root key (`root-api-key` in Vault at `secret/app/openviking`) | Administration only: accounts, users and keys. It cannot read or write memories, so it does not work in a client. Never put it in a client or service configuration. |
| User key | Everything else. It acts as one OpenViking user and sees that user's memories plus `viking://resources`. |
| Vault token | Machines. It acts as the configured OpenViking user, always with the plain user role. |

A user holds exactly one key, and keys do not expire. Give each service its own
user so that its key can be rotated or revoked without affecting anything else.
A separate user has separate memories: it can use `viking://resources`, but it
cannot read another user's memories. A service that needs a person's memories
has to hold that person's key, and shares it with whatever else uses it.

## Create, rotate and revoke

These commands keep the root key out of the shell history and process list.

```bash
OV_URL=https://openviking.tail285d8f.ts.net
OV_ROOT_KEY="$(vault kv get -field=root-api-key secret/app/openviking)"
ov_admin() {
  curl -fsS -H @<(printf 'X-API-Key: %s\n' "$OV_ROOT_KEY") \
    -H 'Content-Type: application/json' "$@"
}
users="$OV_URL/api/v1/admin/accounts/default/users"
```

**Create** a user for a service, here `capy`. The response is the only place
the key is shown, so write it straight to a private file, move it to the
service's secret store, and delete the file.

```bash
(umask 077; ov_admin "$users" -d '{"user_id": "capy", "role": "user"}' \
  | jq -r .result.user_key > capy.key)
```

**Check** it. The response names the user and role:

```bash
curl -fsS -H @<(printf 'X-API-Key: %s\n' "$(cat capy.key)") "$OV_URL/health"
```

**Rotate** it. The old key stops working immediately, so update the service
straight after:

```bash
(umask 077; ov_admin -X POST "$users/capy/key" | jq -r .result.user_key > capy.key)
```

**Revoke** it and keep the memories by rotating and discarding the new key:

```bash
ov_admin -X POST "$users/capy/key" > /dev/null
```

**Remove** the user as well. This also deletes its memories and cannot be undone:

```bash
ov_admin -X DELETE "$users/capy"
```

List the users, without their keys, with
`ov_admin "$users?include_credentials=false"`.

The root key itself is the `root-api-key` field in Vault. After changing it, the
pod restarts with the new value; user keys are not affected.

## Vault tokens for machines

`vviking` logs in to Vault with the machine's own AppRole, mints a token from
`identity/oidc/token/openviking`, and writes an OpenViking client config that
holds it. No long-lived OpenViking key is stored on the machine. The AppRole
credentials are long-lived, but all they can do is mint this token, and only from
`10.0.0.0/8`.

### Allow a machine

Access is opt-in. A machine that is not listed cannot mint a token. The name in the
list is only a label: it appears in the logs and in Vault, and need not match the
hostname.

1. Add a label to the `openviking_machines` default in
   `terraform/auth/variables.tf`, then run `just plan auth` and `just apply auth`
   in `terraform/`.
2. On the machine, with `BAO_ADDR` and `BAO_CACERT` set as in the unit below and
   your own Vault token, run `bin/vviking enroll <label>`. This stores the
   AppRole credentials in `~/.config/vviking`. Your token is not kept.
3. Refresh the token every five minutes with a systemd user timer. Adjust the two
   checkout paths, and `PATH` if `bao` is installed elsewhere:

   ```ini
   # ~/.config/systemd/user/vviking.service
   [Service]
   Type=oneshot
   Environment=BAO_ADDR=https://vault-proxy.catgirls.dev:8200
   Environment=BAO_CACERT=%h/src/megarepo/argocd/apps/erin-apps/openviking/base/vault-auth/vault-ca.pem
   Environment=PATH=%h/.nix-profile/bin:/usr/bin:/bin
   ExecStart=%h/src/megarepo/bin/vviking write
   ```

   ```ini
   # ~/.config/systemd/user/vviking.timer
   [Timer]
   OnStartupSec=10s
   OnUnitActiveSec=5min

   [Install]
   WantedBy=timers.target
   ```

   ```bash
   systemctl --user enable --now vviking.timer
   loginctl enable-linger   # keep refreshing while logged out
   ```

4. Point clients at the config with
   `OPENVIKING_CLI_CONFIG_FILE="$(vviking path)"`, and remove any key from
   `~/.openviking/ovcli.conf`. The Claude Code plugin rereads the file when it
   changes, so it does not need a restart when the token is refreshed.

`vviking status` shows which machine the token names and how long it has left.

### Remove a machine

Remove it from `openviking_machines` and apply. It can no longer mint tokens, and
the last one it holds expires within 15 minutes. To act before the next apply:

```bash
vault write identity/entity/name/openviking-<label> disabled=true
```

### Which user a machine acts as

Every machine acts as the `default` user in the `default` account, so all of them
share one set of memories. The mapping is `server.oidc.identity` in
`base/configmap.yaml`. The user has to exist already; a token never creates one.
To give one machine its own memories, create a user for it and map on the
`machine` claim, listing every machine:

```json
"user_id": {
  "source": "claim",
  "claim": "machine",
  "mapping": {"laptop": "default", "build-box": "build-box"}
}
```

A machine missing from `mapping` maps to a user named after its label, and is
rejected if there is no such user.

### How a token is checked

A credential whose first segment decodes to a JSON object is a JWT. It is then
accepted or rejected as one, and never tried as an API key. The server checks:

- the RS256 signature, against the signing keys Vault publishes
- the issuer, the `openviking` audience and the expiry, all of which must be present
- that the lifetime is at most an hour and the `machine` claim is not empty

Each request logs the machine and its Vault entity ID, never the token. Search the
pod log for `Vault token accepted` or `Vault token rejected`.

The code is `base/vault-auth/vault_auth.py`, which combines OpenViking's built-in
`api_key` and `oidc` plugins and then starts the normal server. It depends on
OpenViking internals, so run its tests before merging an image upgrade. They start
the pinned image with the shipped config and need docker:

```bash
uv run --no-project --with pytest --with pyyaml --with 'python-jose[cryptography]' \
  pytest argocd/apps/erin-apps/openviking/tests bin/tests/test_vviking.py
```

### Vault connection

The pod only needs Vault to fetch its public signing keys. CoreDNS already
resolves `vault-proxy.catgirls.dev` to the local Vault node, and no network policy
limits this pod's outgoing traffic. `base/vault-auth/vault-ca.pem` is a copy of the
certificates in `nix/modules/vault-server/certs`; update both when one changes. The
tests fail if they differ.

If Vault is down, API keys keep working. Machines keep working until their current
token expires, as long as the pod had already fetched the keys.

### Differences from plain key authentication

- A user cannot rotate their own key; an administrator does it as shown above.
- Download and upload links always carry the plain user role.

## Browser access

`cors_origins` lists only the tailnet address. Studio is served from that same
address, and the CLI, the agent plugins and MCP clients are not browsers, so
none of them need another origin.

## Upgrades

The image is pinned by tag and digest in `base/kustomization.yaml`, and Renovate
opens a pull request for each new release. Run the tests above before merging one.
