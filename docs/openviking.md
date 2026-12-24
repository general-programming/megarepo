# OpenViking access

OpenViking (`argocd/apps/erin-apps/openviking`) is served on the tailnet at
`https://openviking.tail285d8f.ts.net`. It runs with `server.auth_mode` set to
`api_key`: every data, admin and MCP route needs a key, sent as
`X-API-Key: <key>` or `Authorization: Bearer <key>`. Only `/health`, `/ready`,
`/docs`, `/openapi.json` and the static Studio files answer without one.

## Which key to use

| Key | Use it for |
| --- | --- |
| Root key (`root-api-key` in Vault at `secret/app/openviking`) | Administration only: accounts, users and keys. It cannot read or write memories, so it does not work in a client. Never put it in a client or service configuration. |
| User key | Everything else. It acts as one OpenViking user and sees that user's memories plus `viking://resources`. |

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

## Browser access

`cors_origins` lists only the tailnet address. Studio is served from that same
address, and the CLI, the agent plugins and MCP clients are not browsers, so
none of them need another origin.

## Upgrades

The image is pinned by tag and digest in `base/kustomization.yaml`, and Renovate
opens a pull request for each new release.
