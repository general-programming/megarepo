# OpenViking access

OpenViking (`argocd/apps/erin-apps/openviking`) is served on the tailnet at
`https://openviking.tail285d8f.ts.net`. Every data, admin and MCP route needs a
credential, sent as `X-API-Key: <value>` or `Authorization: Bearer <value>`. Only
`/health`, `/ready`, `/docs`, `/openapi.json` and the static Studio files answer
without one.

The MCP endpoint alone is also public, at `https://viking.owo.me/mcp`, for hosted
clients that cannot join the tailnet. See [Public MCP endpoint](#public-mcp-endpoint).

Services use API keys. Machines use 12-hour tokens issued by Vault. Both work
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
the LAN (`10.0.0.0/8`) or the tailnet (`100.64.0.0/10`).

### Allow a machine

Access is opt-in. A machine that is not listed cannot mint a token. The name in the
list is only a label: it appears in the logs and in Vault, and need not match the
hostname.

1. Add a label to the `openviking_machines` default in
   `terraform/auth/variables.tf`, then run `just plan auth` and `just apply auth`
   in `terraform/`.
2. On the machine, from a checkout of this repository, enroll it with your own
   Vault account. `bao` can be replaced with `vault`. This stores the AppRole
   credentials in `~/.config/vviking`; your own token is not kept.

   ```bash
   export BAO_ADDR=https://sea1-vault-0.tail285d8f.ts.net:8200
   export BAO_TLS_SERVER_NAME=vault-proxy.catgirls.dev
   export BAO_CACERT="$PWD/argocd/apps/erin-apps/openviking/base/vault-auth/vault-ca.pem"
   BAO_TOKEN="$(bao login -method=ldap -token-only username=<you>)" bin/vviking enroll <label>
   unset BAO_ADDR BAO_TLS_SERVER_NAME BAO_CACERT
   bin/vviking write && bin/vviking status
   ```

3. Run `vviking write` every five minutes, with [systemd](#linux-timer) on Linux or
   [launchd](#macos-timer) on macOS. It replaces the token once less than six hours
   are left, and does nothing before that.
4. Add this to your shell profile, with the path to your checkout, and remove any
   key from `~/.openviking/ovcli.conf`:

   ```bash
   export OPENVIKING_CLI_CONFIG_FILE="$("$HOME/src/megarepo/bin/vviking" path)"
   ```

   The Claude Code plugin rereads the file when it changes, so it does not need a
   restart when the token is refreshed.

`vviking status` shows which machine the token names and how long it has left.

#### Linux timer

Run this from the checkout. It adds the directory that holds `bao` to the
service's `PATH`.

```bash
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/vviking.service <<EOF
[Service]
Type=oneshot
Environment=PATH=$(dirname "$(command -v bao || command -v vault)"):/usr/local/bin:/usr/bin:/bin
ExecStart=$PWD/bin/vviking write
EOF
cat > ~/.config/systemd/user/vviking.timer <<EOF
[Timer]
OnStartupSec=10s
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
EOF
systemctl --user daemon-reload
systemctl --user enable --now vviking.timer
loginctl enable-linger   # keep refreshing while logged out
```

Errors are in `journalctl --user -u vviking`.

#### macOS timer

Run this from the checkout, which should not be in Desktop, Documents or
Downloads, because macOS stops background jobs from reading those.

```bash
mkdir -p ~/Library/LaunchAgents ~/Library/Logs
cat > ~/Library/LaunchAgents/dev.catgirls.vviking.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>dev.catgirls.vviking</string>
  <key>ProgramArguments</key>
  <array><string>$PWD/bin/vviking</string><string>write</string></array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$(dirname "$(command -v bao || command -v vault)"):/usr/bin:/bin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>300</integer>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/vviking.log</string>
</dict>
</plist>
EOF
launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/dev.catgirls.vviking.plist
```

Errors are in `~/Library/Logs/vviking.log`. The job does not run while the Mac is
asleep, so a token can be expired for a moment after it wakes. To remove the job,
run `launchctl bootout "gui/$(id -u)/dev.catgirls.vviking"`.

#### Off-site machines

`vviking` reaches Vault at its tailnet address,
`https://sea1-vault-0.tail285d8f.ts.net:8200`, so it works wherever the machine is
connected to the tailnet. The certificate does not name that address, so it
checks for `vault-proxy.catgirls.dev` instead. Public DNS for
`vault-proxy.catgirls.dev` leads to a listener that needs a client certificate,
which `vviking` does not use. Set `BAO_ADDR` to use another address.

### Remove a machine

Remove it from `openviking_machines` and apply. It can no longer mint tokens, and
but one it already holds works for up to 12 hours. To act before the next apply:

```bash
vault write identity/entity/name/openviking-<label> disabled=true
```

This also stops only new tokens.

### Cut off tokens at once

OpenViking checks a token's signature and does not ask Vault about it again, so the
only way to end one early is to replace the signing key. That cuts off every machine
until it mints a new token. API keys are not affected.

1. If a machine is compromised, remove or disable it first, as above. Otherwise it
   can mint a new token.
2. Delete the role and its key, then create them again from `terraform/`:

   ```bash
   vault delete identity/oidc/role/openviking
   vault delete identity/oidc/key/openviking
   just plan auth    # should only create these two
   just apply auth
   ```

3. Restart OpenViking, which remembers signing keys for up to an hour:

   ```bash
   kubectl -n openviking delete pod -l app=openviking
   ```

4. On each remaining machine, replace the token. `vviking` only looks at the expiry
   time, so the timer does not notice that a token was cut off:

   ```bash
   bin/vviking logout && bin/vviking write
   ```

Rotating the key with `verification_ttl=0` is not enough. It drops only the current
key, and tokens signed before the last daily rotation use the one before it.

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

### How long a token lasts

Three values have to agree. Vault refuses a role `ttl` above the key's
`verification_ttl`, and OpenViking refuses a token that lasts longer than
`MAX_LIFETIME_SECS`.

| Setting | File | Value |
| --- | --- | --- |
| Role `ttl` | `terraform/auth/openviking_machines.tf` | 12 hours |
| Key `verification_ttl` | `terraform/auth/openviking_machines.tf` | 13 hours |
| `MAX_LIFETIME_SECS` | `base/vault-auth/vault_auth.py` | 12 hours |

To lengthen the token, deploy the server change before applying Terraform. To
shorten it, run `vault write identity/oidc/role/openviking ttl=<seconds>` before
applying, because Terraform changes the key first and Vault refuses that while the
role's `ttl` is higher. Then replace each machine's token, as in step 4 above,
before deploying the lower server limit.

### How a token is checked

A credential whose first segment decodes to a JSON object is a JWT. It is then
accepted or rejected as one, and never tried as an API key. The server checks:

- the RS256 signature, against the signing keys Vault publishes
- the issuer, the `openviking` audience and the expiry, all of which must be present
- that the lifetime is at most 12 hours and the `machine` claim is not empty

Each request logs the machine and its Vault entity ID, never the token. Search the
pod log for `Vault token accepted` or `Vault token rejected`.

The code is `base/vault-auth/vault_auth.py`, which combines OpenViking's built-in
`api_key` and `oidc` plugins and then starts the normal server. It depends on
OpenViking internals, so the `openviking` workflow runs its tests on every image
upgrade; do not merge one while it fails. The tests start the pinned image with the
shipped config. To run them yourself, with docker:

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

## Public MCP endpoint

`https://viking.owo.me/mcp` reaches the same server through Cloudflare, the
`sea1-traefik` tunnel and Traefik (`sea1/ingress-public.yaml`). It needs a user key,
sent as `Authorization: Bearer <key>`. The root key is refused there, as it is on
the tailnet. Every other path on that hostname returns 404.

A user key allows everything the MCP tools can do: read, write and delete that
user's memories, and read that user's saved credentials. There is no MCP tool for
credentials, but `read` and `grep` return them in plain text from
`viking://user/<user>/privacy`. Its own key can be read back too. Give each hosted
client its own user with the `user` role, and revoke that key if the client no
longer needs it.

- **Rate limit:** 10 requests a second for each client address, with bursts of 50,
  counted separately by each Traefik pod. Beyond that the answer is 429. IPv6
  clients are counted by /64.
- **Long calls:** the server sends a keep-alive every 15 seconds while a tool runs,
  so slow calls are not cut off as idle.
- **File links do not work from outside:** the `download` tool, and `add_resource` and
  `add_skill` for local files, return a link to `/api/v1/...`, which is not public.
  Text and URLs are unaffected, because they stay inside `/mcp`.
- **Logs:** Traefik's access log records the client address and user agent, and
  drops the `Authorization` header.

To close the public endpoint, remove `ingress-public.yaml` from
`sea1/kustomization.yaml`. The tailnet address is not affected.

## Browser access

`cors_origins` lists only the tailnet address. Studio is served from that same
address, and the CLI, the agent plugins and MCP clients are not browsers, so
none of them need another origin.

## Upgrades

The image is pinned by tag and digest in `base/kustomization.yaml`, and Renovate
opens a pull request for each new release. Merge one only when the `openviking`
workflow passes.
