# Attic on sea1

The [Nix cache](../../../../docs/nix/cache.md) lives at `https://attic.owo.me`.
The [builder](../nix-cache-builder/README.md) runs in the same cluster.

- Direct Traefik terminates TLS using the `attic-owo-me` certificate and sends
  traffic to the proxy in the `attic` pod. The proxy streams requests and
  responses. It follows signed single-chunk redirects only for the private
  sea1 RGW endpoint and Attic chunk paths. Keep the endpoint and path in
  `sea1/nginx.conf` aligned with `sea1/config.yaml`.
- `attic-db` holds metadata and the cache signing key. Keep a consistent
  database export and a copy of the `attic` bucket together. Restoring only
  the database can produce valid signatures over unreachable paths.
- The `attic-bucket` ObjectBucketClaim supplies scoped RGW credentials to the
  API and garbage collector. The Vault secret supplies the RS256 token key.
  Neither secret is mounted by the proxy.
- `attic-gc` runs every 12 hours with three months of default retention.
- DNS points directly at the sea1 ingress. Keep `199.255.18.162` out of
  Attic DNS until its TLS path from all three nodes is fixed. During the
  move it served a localhost certificate to the builder despite passing
  external probes. Test all A and AAAA addresses from both locations.

## Restore and rollback

Freeze pushes and GC together. Keep the source available for reads until
DNS expires. Restore the database into an empty PostgreSQL 18 instance
under the `attic` role, copy the chunk objects to the same bucket name
and preserve the token signing secret. Check references to missing chunks,
then fetch a known single-chunk and multi-chunk NAR using the existing Nix
trust key. Verify a fresh build, push and signed cold substitution before
resuming scheduled jobs.

The old fmt2 database and bucket are a pre-cutover checkpoint. Once sea1
has accepted writes, a rollback must include those writes. Freeze sea1
first, transfer the newer database and chunk delta back, then switch DNS.
Avoid deleting the retained data during Argo CD cleanup.

## New installation only

1. Use the `ceph-bucket` StorageClass and a bound `attic-bucket` claim.
   Existing claims or databases require the restore procedure above.

2. Generate an RS256 token signing key using a trusted secrets workflow.
   Store the base64-encoded private key in Vault at `secret/app/attic-secrets`
   under `ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64`.

3. Sync the sea1 application and check the claim, CNPG replicas and Vault
   synchronization. The existing cache URL and public key should change
   only for a genuinely new installation.

4. Mint a bootstrap token from inside
   the attic pod and use the attic client from anywhere:

   ```sh
   kubectl --context=vkube-admin@sea1 -n attic exec deploy/attic -c attic -- \
     atticadm make-token -f /config/server.toml \
     --sub admin --validity 10y \
     --pull '*' --push '*' --create-cache '*' --configure-cache '*' \
     --configure-cache-retention '*' --destroy-cache '*'

   attic login general-programming https://attic.owo.me/ <admin-token>
   attic cache create general-programming:general-programming
   # public so hosts can substitute without auth; pushing still needs a token
   attic cache configure general-programming:general-programming --public
   # skip paths already served by upstream caches (pushes drop anything
   # signed by these keys — keeps NVIDIA/CUDA closures out of our S3)
   attic cache configure general-programming:general-programming \
     --upstream-cache-key-name cache.nixos.org-1 \
     --upstream-cache-key-name cache.nixos-cuda.org
   attic cache info general-programming:general-programming   # -> "Public Key: general-programming:..."
   ```

5. **Enable the client on all machines**: set `gpNixCache.enable = true` in
   `nix/machines/base.nix` and paste the public key from step 4.

6. **Populate the cache.** `nix-cache-builder` does this automatically; to
   push by hand, run this from `nix/` with the login from step 4:

   ```sh
   just build_cache
   ```
