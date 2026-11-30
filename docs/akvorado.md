# Akvorado (sea1)

Flow collector (NetFlow/IPFIX/sFlow) for the barf-managed fabric, in
`argocd/apps/erin-apps/akvorado/` on sea1. LibreNMS does SNMP counters;
Akvorado does per-flow analysis.

## Architecture

```
devices --UDP 2055/4739/6343--> inlet --> Kafka --> outlet --> ClickHouse --> console
                                                     |-- SNMP poll --> devices
                                                     '-- BMP :10179 <-- routers
              orchestrator: serves config, owns the ClickHouse schema and Kafka topics
```

- **inlet** pushes flows to Kafka undecoded. It is the only component that must
  see the real exporter source IP.
- **outlet** decodes, enriches (SNMP interface names, BMP routes) and batches
  into ClickHouse. SNMP polling and the BMP receiver live here, not in the inlet.
- **console** delegates auth to a reverse proxy via `Remote-User`; behind
  Tailscale only, it runs single-user.

| Concern | Choice |
| --- | --- |
| ClickHouse | one-replica `ClickHouseCluster` + `KeeperCluster` (`clickhouse-operator`), 200Gi `ceph-rbd-xfs` |
| Kafka | single-broker KRaft StatefulSet (`apache/kafka`), 2 h retention: a buffer, not a record |
| Flow ingress | `akvorado-flows`, Cilium LB-IPAM VIP `10.3.3.1` from pool `sea1-lan`, `externalTrafficPolicy: Local` |
| Console | Tailscale ingress only; it shows the whole traffic matrix |
| Image | `quay.io/akvorado/akvorado:2.4.1`: no `v` in the tag, and ghcr.io refuses anonymous pulls |
| Retention | raw 7 d, 1 m 14 d, 5 m 3 months, 1 h 1 year (`base/config.yaml`) |

## Traps

- **Exporter IP is the key.** One SNAT hop collapses every device into one bogus
  exporter. Hence `externalTrafficPolicy: Local`, and the inlet as a DaemonSet
  kept off nodes labelled `generalprogramming.org/no-lan-vip`
  (`sea1/inlet-nodes.yaml`): a pod on a node that cannot own the VIP
  advertises an endpoint nothing reaches.
- **Inlet policy is default-deny.** `sea1/inlet-netpol.yaml` admits only the
  fabric prefixes barf renders. A device sourcing flows from any other prefix is
  dropped silently and just shows no data:
  `hubble observe --namespace akvorado --verdict DROPPED`.
- **`clickhousedb.cluster` is a one-way door.** It switches to replicated +
  distributed tables with no migration either way; going multi-replica means
  starting the database over. Keeper exists only because `ClickHouseCluster`
  requires `keeperClusterRef`.
- **Sampling rate.** Set it explicitly per exporter. A wrong rate gives
  confidently wrong numbers, not an error.
- **ClickHouse growth.** Raw flows dominate; if the volume fills, cut the
  `interval: 0` TTL first.

## Vault keys (`secret/app/akvorado`)

All three must exist before the pods start; a missing one leaves the consumer
in CreateContainerConfigError.

- **`snmp-credentials.yaml`**: a YAML fragment `!include`d into
  `outlet.metadata.providers[0].credentials`. Credentials are keyed by exporter
  subnet, which an env override cannot express:

  ```yaml
  ::/0:
    communities: <global_meta.snmp_public from projects/barf/network.yml>
  ```

  `!include` resolves relative to the config file's directory, so the
  ConfigMap and this Secret are mounted through one **projected** volume. Never
  paste the community into docs; `barf config diff` redacts it.
- **`clickhouse-password`**: the ClickHouse `default` user, written into users.xml
  by the operator (`defaultUserPassword`, `base/clickhouse.yaml`) and used by
  akvorado via `AKVORADO_CFG_ORCHESTRATOR_CLICKHOUSEDB_PASSWORD`.
- **`valkey-password`**: the console cache, `--requirepass` in `base/valkey.yaml`
  and `AKVORADO_CFG_ORCHESTRATOR_CONSOLE_HTTP_CACHE_PASSWORD` on the orchestrator.

Generate passwords inside Vault so nobody handles a value:

```sh
vault kv patch secret/app/akvorado \
  clickhouse-password="$(vault write -field=random_bytes sys/tools/random/32 format=hex)"
vault kv patch secret/app/akvorado \
  valkey-password="$(vault write -field=random_bytes sys/tools/random/32 format=hex)"
```

`kv patch`, not `kv put`: put replaces the secret and drops
`snmp-credentials.yaml`. VSO only syncs Vault to Kubernetes, hence the manual write.

## Open

- **Flow export.** barf renders VyOS `system flow-accounting`, which current
  VyOS rolling rejects, so `sea1-vpn-leaf-2` exports nothing
  (`projects/barf/network.yml`); only legacy lines on leaf-1 remain. Teach barf the
  current netflow syntax, then RouterOS `/ip traffic-flow` and Arista sFlow.
- **BMP.** The outlet listens on 10179, but `akvorado-flows` exposes no BMP port
  and no router is configured to send.
- **Validate the first exporter**: flows land under the device's own IP (not a
  node IP), interface names resolve (proves pod egress to the management
  prefixes for SNMP), and other sites reach `10.3.3.1` through the sea1 leaf's
  `10.3.2.0/23`.
