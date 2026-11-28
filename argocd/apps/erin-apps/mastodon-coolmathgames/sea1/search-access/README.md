# mastodon search identities

Vault Secrets Operator syncs the runtime, index-maintenance and exporter passwords. Elasticsearch stores the native users and roles in its security index. On cluster rebuild or a change to roles.json, set KUBECONFIG to the intended cluster, confirm all three VaultStaticSecrets have synced, then run `python3 reconcile.py` from this directory with operator access. The script reads the three workload passwords through Kubernetes. Administrative authentication stays inside the Elasticsearch node.

For password rotation, coordinate the native user change and client rollout. Running pods retain environment variables until restarted. To preserve availability, stage a second named identity, validate it, switch consumers including hooks and cron jobs, and retire the first after old clients drain. Verify a document write, mapping maintenance and a metrics scrape independently.
