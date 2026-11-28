# mastodon valkey HA

The writable endpoint is `mastodon-valkey-ha-haproxy.mastodon-coolmathgames.svc.cluster.local:6380`. Use this exact hostname for certificate verification. HAProxy passes the client's TLS connection to a node only while that node reports itself master and a majority of the three Sentinels identify it as master. The unsuffixed Service reaches all three nodes and is unsuitable for writes.

## identities and rotation

The application uses the client-only `mastodon-valkey-ha-client` Secret and its `ca.crt`. The HA CA signs only this topology's leaves. The data and Sentinel tiers each have their own server/client leaf because both initiate authenticated peer connections and run TLS probes. HAProxy uses a separate client-only leaf for health checks and never mounts a data-node key. The old standalone queue and its PVC have separate names.

Vault KV v2 path `secret/app/mastodon-coolmathgames/valkey-ha` supplies four independently generated random values named `sentinel`, `replica`, `monitor` and `check`. Data-node health probes authenticate as the PING-only default user with the HA check credential. Sentinel and HAProxy continue using their separate monitor and check accounts.

Mastodon authenticates as the named `mastodon` user from `secret/app/mastodon-coolmathgames/valkey-app`. Its application data and dynamic Sidekiq process keys occupy the dedicated database. The ACL allowlists data commands and restricts Pub/Sub to `timeline:*` and `uniquejobs:changelog`. Operator recovery uses the separately backed-up `secret/app/mastodon-coolmathgames/valkey-recovery` credential with the `recovery` user. Jobs and application pods receive only the application credential.

For an application password rotation, stage a second named ACL and independent Vault secret on all three data nodes, verify access through the writer, then switch workload usernames and Secret references together. Retire the previous ACL after running clients and maintenance hooks have switched. Existing connections and environment variables can outlive a Secret update.

cert-manager renews the 30-day leaves ten days before expiry. Reloader observes the explicitly named Secrets on each workload and triggers rolling replacement. This reloads Valkey/Sentinel's in-memory TLS settings and HAProxy's mounted PEM files. Each tier places one pod on each of three hosts. Both StatefulSets roll one pod at a time, and the proxy rollout allows one unavailable and zero surge. Sentinel's parallel pod management permits concurrent first boot. The three PodDisruptionBudgets cover voluntary evictions.

One unavailable Sentinel leaves exactly quorum two. Before a node drain, credential rotation or another disruption, check all three tiers are ready, all Sentinels agree, and the master has two online replicas. Rotating all credentials at once affects all tiers. A Kubernetes readiness probe alone cannot establish replication catch-up or a writable master. Verify a write with `WAIT 2` on the same connection after recovery. Valkey replication is asynchronous; a normal write acknowledgement alone does not guarantee preservation across a sudden primary failure.

## write-preserving cutover

1. Keep application clients on the old queue while exercising the isolated HA writer. Confirm quorum on all three Sentinels, two online replicas and sufficient capacity. Take a recoverable backup of the source before cutover.
2. At the approved maintenance window, fence **every** source writer, including web, streaming, both Sidekiq roles and scheduled or in-flight maintenance Jobs. Drain busy Sidekiq jobs before stopping workers. Keep the source and its PVC intact and prevent automatic reconciliation from starting either source or target writers during migration.
3. Copy the quiesced dataset into the verified empty HA writer using binary-safe `DUMP`/`RESTORE` with absolute millisecond expiry times (`PEXPIRETIME` and `ABSTTL`). Account for each logical database and keys expiring during the copy. Verify key contents, types, expiry times and queue lengths. Use the same connection for the final write, `WAIT 2` and `WAITAOF 1 2`; require the primary and both replicas to report persistence.
4. Admit only the intended application roles at the HAProxy port. Switch hostname and client identity together, then resume traffic and workers. Verify replica lag, actual job processing, streaming and both public endpoints. Keep the source fenced after target writes start. Reverting the hostname at that point requires first quiescing and copying new target writes back; reopening a stale source would lose queued work.
