# fmt2-core-0 retirement

`fmt2-core-0` (Ubuntu 24.04; 79.110.170.4, vlan5 10.65.67.6, vlan1000
10.255.1.8) is being dismantled. DHCP already lives in Kea on NixOS
`fmt2-core`; everything below still runs on the old box. Access: [vssh](../vssh.md).

## Move or retire

- [ ] **DNS on 10.65.67.6** (dnsmasq, Salt state `dns_server`). `fmt2-core`
      serves the same zone on 10.65.67.5. Clients still querying .6:
      `fmt2-vault-00/01/02` (10.65.67.24–26; -02 sends ~95% of the traffic),
      `79.110.170.32` (not in NetBox), the vlan1000 gateway 10.255.1.1, the
      IPMI of `fmt2-hv-14-07-52-101/102/104`, and `router-portland`
      (10.65.67.13). Gear with static resolvers never moves via DHCP — repoint
      each by hand. Census of the last week:
      `sudo grep -E '^Nov (2[2-9]) ' /var/log/dnsmasq-queries.log | grep -oE ' from [0-9a-f.:]+' | sort | uniq -c | sort -rn`
      (adjust the date). Retire when only 127.0.0.1 remains.
- [ ] **TACACS+** — docker container `tacacs` on `10.65.67.6:49`; network gear
      authenticates against that IP (`infrastructure/docker_compose/tacacs/`).
      Rehome it (fmt2-core or k8s) and update the gear, or move the .6 address
      to the successor. Stage a local-auth fallback on the gear first: a botch
      locks out the switches.
- [ ] **Legacy LibreNMS** — already replaced by
      `argocd/apps/erin-apps/librenms` (sea1); the old vhost
      `nms.as208590.net` is quarantined to a 503
      (`infrastructure/librenms/legacy-nginx-quarantine.conf`). Still running
      behind it: mariadb, redis, oauth2-proxy (127.0.0.1:4180), snmpd and the
      `librenms`/`php` crons. Stop them once nothing in the old database is
      wanted; the certbot timer only serves this vhost.
- [ ] **OOB reverse proxies** — nginx vhosts `oob-apc-a/b`, `oob-laserjet-ilo`,
      `oob-tik` (port 80 + 8001) and `isos`. Port to fmt2-core or an ingress.
- [ ] **TFTP** — `tftpd-hpa` on udp/69. The fmt2 PXE chain points at
      `fmt2-netboot` (10.65.67.2), not here; confirm nothing fetches from .6
      (tftpd-hpa only logs RRQs with `-v`), then drop it.
- [ ] **WireGuard `wg0`** — 172.19.69.4/24, routes 192.168.3.0/24. One of four
      peers handshakes; the other three never have. Map what rides the live
      peer, then recreate it on fmt2-core or fold it into Tailscale.
- [ ] **Consul agent** (10.255.1.8:8301) — check its registered services, then
      `consul leave`.
- [ ] **node_exporter :9100** — re-point whatever scrapes it.

Dies with the host once confirmed unused: `bird6` (no protocols configured),
`ceph-crash`, `rpcbind`, fail2ban, lldpad, chrony, tailscale.

## Repo cleanup once .6 stops answering

- Remove `salt/state/dns_server/`, its `top.sls` entry and the `dnsserver`
  branch in `salt/pillar/firewalld/init.sls`. The public zone there also lists
  `dns` unconditionally, opening 53 on every firewalld host; drop that once
  the `dnsserver` grain is set wherever DNS really runs.
- Clear the stale `dhcpserver` NetBox tag on `sea1-core` and `sea420-core`
  (Kea hosts; the Salt `dhcp_server` state is already gone).
- Update `infrastructure/docker_compose/tacacs/README.MD`, which pins .6.

## Power-off

1. A quiet week on the dnsmasq log plus `tcpdump` on 49/69/80/443.
2. Delete `/etc/dnsmasq.d/98-query-logging.conf` and
   `/var/log/dnsmasq-queries.log` — a full record of internal query traffic.
3. Power off, `ipa host-del fmt2-core-0.ipa.generalprogramming.org`, NetBox
   status → decommissioned, delete its key on the Salt masters
   (`salt-minion` is running on it).
