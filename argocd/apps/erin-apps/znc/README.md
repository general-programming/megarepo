# ZNC on sea1

Connect over Tailscale to `erin-znc.generalprogramming.org` on TCP 6697 or
16969 using TLS. Both ports reach the same listener. The DNS-only A record
points to the Tailscale operator proxy `svc-znc`. If the proxy is recreated,
check its tailnet address and update the A record. Use the certificate name
for TLS verification. The public load balancers have been retired.

The existing CephFS claim is `znc-data-znc-0` in namespace `znc`. The
process runs as UID 100 and GID 101. Preserve the volume root mode 0700
and the existing files' ownership. Startup waits for `configs/znc.conf`.
The private key and certificate come from `tls-erin-znc`, managed by
cert-manager and watched by Reloader.

## Recovery

Keep only one writer active. The stopped fmt2 volume is a rollback point
from the migration. Before rolling back after new writes, fence sea1 in
Git, save a recovery copy and transfer the latest data back to the target
volume. Confirm the target certificate and restricted routing before
starting a single replica. Do not restore the old public ingress as part
of a data rollback.
