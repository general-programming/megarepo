# Hardware health over local IPMI

`ipmi-exporter` runs as a DaemonSet and reads each node's own BMC through
`/dev/ipmi0`. It needs no BMC network access or credentials, and only runs
read commands. Stock Talos v1.14 already loads `ipmi_si`, so nodes need no
schematic, kernel argument or machine-config change.

| What | Where |
| --- | --- |
| Exporter, scrape, network policy | `argocd/apps/infra/monitoring/ipmi-exporter/` |
| Alerts for any cluster | `argocd/apps/infra/victoriametrics/base/alert_rules/alerts-ipmi.yaml` |
| "Node stopped reporting" alert, sea1 only | `argocd/apps/infra/victoriametrics/sea1/alerts-ipmi-missing.yaml` |

To cover another cluster, add `../ipmi-exporter` to its monitoring overlay.
Copy the "stopped reporting" alert only if every node there is metal.

## PSU alerts

| Alert | Fires when |
| --- | --- |
| `PSUInputLost` | the PSU is installed but its input reads under 80 V |
| `PSUFailed` | the BMC calls the PSU critical and its input is fine or unknown |
| `PSURemoved` | a bay that held a PSU in the last day is empty; clears after a day |

A bay that has always been empty never alerts. To run a node on one PSU, pull
the spare. If it has to stay in its bay unplugged, declare it in a rule in the
cluster's `victoriametrics` overlay, so the decision is reviewed and visible:

```yaml
- record: ipmi_psu_unused
  expr: label_set(vector(1), "instance", "sea1-k8s-0", "psu", "2")
```

## When data stops

`IPMIMetricsMissing` fires after 10 minutes without BMC data from a node. PSU
alerts keep firing for 15 minutes after their data ends, so the two overlap. A
PSU alert that resolves while `IPMIMetricsMissing` is firing was not fixed.

## Check a node by hand

```sh
kubectl -n monitoring get pods -l app.kubernetes.io/name=ipmi-exporter -o wide
kubectl -n monitoring exec <pod> -- ipmi-sensors -D OPENIPMI \
  --entity-sensor-names --output-sensor-state -t Power_Supply,Voltage
```

Always pass `-D OPENIPMI`; otherwise FreeIPMI may drive the BMC itself and
collide with the kernel driver.
