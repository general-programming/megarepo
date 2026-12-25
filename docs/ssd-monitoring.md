# SSD health and missing drives

Alerts for a failing SSD on any node, and for a drive that has dropped off a
sea1 metal node. They use metrics that were already collected; nothing extra is
sent to a drive or to iDRAC.

| What | Where |
| --- | --- |
| Drive health alerts for any cluster | `argocd/apps/infra/victoriametrics/base/alert_rules/alerts-smart.yaml` |
| Missing drives and missing data, sea1 only | `argocd/apps/infra/victoriametrics/sea1/alerts-ssd-missing.yaml` |
| Expected drives per node | `ssd_expected`, the first rule in that sea1 file |

Health readings come from smartctl-exporter. Drive counts come from the kernel's
disk list in node-exporter, not from SMART, because a latched SN200 keeps a
controller that is `live` and passes SMART but has no disk behind it.

## Drives on a sea1 node

Each R640 must have at least 10 SSDs:

- 2 system: SATA, `sda` and `sdb`. The storage controller passes them through,
  so Linux sees two real drives. smartctl lists each twice (`sda` and
  `bus_0_megaraid_0`); the rules match them by serial.
- 8 data: NVMe, 7 Intel P4510 and 1 SN200 (`HUSMR7676BDP3Y1`).

If the system drives are ever put in a RAID volume, Linux shows one disk and
`SSDCountLow` fires for them.

## Missing drives

| Alert | Fires when |
| --- | --- |
| `SSDCountLow` | a node has fewer than 2 system or 8 data SSDs, and so fewer than 10 |
| `SSDDisappeared` | a drive seen in the last 7 days is off the bus; names it, and clears when the count is back |
| `NVMeDriveUnusable` | an NVMe controller has no disk or is stuck resetting: a latched SN200 |

**Before touching an SN200, read [sn200-runbook.md](sn200-runbook.md).** Do not
power-cycle the node or send the drive commands to bring it back.

If a drive is missing and no alert names it, look further back. Compare the
serials with those the node has now:

```promql
last_over_time(node_serial:ssd:info{node="sea1-k8s-2"}[60d])
```

A drive that will stay missing for a while can be declared in the sea1 rule
file, so the decision is reviewed and visible. Remove the declaration when the
drive is replaced; until then it hides one missing drive from the count.

```yaml
- record: ssd_known_missing
  expr: label_set(vector(1), "node", "sea1-k8s-2", "role", "data", "serial", "<serial>")
```

## Failing drives

Each alert names the node, device, model and serial.

| Alert | Fires when | Severity |
| --- | --- | --- |
| `SmartDeviceUnhealthy` | the drive fails its own health check, other than for heat | critical |
| `SmartSpareLow` | spare capacity is at or below the drive's threshold | critical |
| `SmartWearHigh`, `SmartWearCritical` | 80% or 95% of rated endurance is used | warning, critical |
| `SmartTemperatureHigh`, `SmartTemperatureCritical` | an NVMe drive reaches its own warning or critical limit | warning, critical |
| `SmartMediaErrorsIncreasing` | unrecoverable errors rose in the last 24 hours | warning |
| `SmartReallocatedSectorsGrowing`, `SmartPendingSectors` | a SATA drive is remapping or cannot read sectors | warning |
| `SmartAttributeBelowThreshold` | a SATA attribute reached the vendor's limit, including temperature | warning |

SATA wear is read from `Drive_Life_Remaining%`, which the current system drives
report. Another SATA model may use another name; add it to
`node_device:smartctl_wear:percent`.

## When data stops

| Alert | Fires when |
| --- | --- |
| `SSDMetricsMissing` | a node sends no disk list or no SMART data for 10 minutes |
| `SSDWithoutSmartData` | one drive in use has no SMART data |
| `SmartReadingsFrozen` | one drive's power-on time has not moved for 6 hours |

smartctl-exporter repeats a drive's last good reading if the drive stops
answering, so a dead drive can look healthy until `SmartReadingsFrozen` fires,
about 7 hours later. A failed scrape of node-exporter is covered by
`NodeExporterDown`.

A drive alert that clears while one of these is firing was not fixed.

## What this cannot see

- An SN200 about to latch. Nothing in its SMART data changes beforehand, and the
  latched one still passes.
- The bay number. The BMC sensors we collect show no fault for the latched drive
  either. Use the serial, or the PCI path in `SSDDisappeared`.
- The name of a drive that vanished from the bus more than 7 days ago. The count
  still alerts.

## Check by hand

```promql
node_role:ssd_present:count
node_nvme_info unless on (instance, serial) node_disk_info
```
