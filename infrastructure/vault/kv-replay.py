#!/usr/bin/env python3
"""Carry KV writes made on OpenBao back to Vault.
  kv-replay.py export <since RFC3339> <file>   against OpenBao, before stopping it
  kv-replay.py import <file>                   against Vault, after starting it
The file holds secret values: keep it on tmpfs, mode 0600."""

import json
import os
import ssl
import sys
import urllib.error
import urllib.request

addr = os.environ["VAULT_ADDR"]
tok = os.environ["VAULT_TOKEN"]
op = urllib.request.build_opener(
    urllib.request.ProxyHandler({}),
    urllib.request.HTTPSHandler(
        context=ssl.create_default_context(cafile=os.environ["VAULT_CACERT"])
    ),
)


def req(m, p, b=None):
    r = urllib.request.Request(
        addr + "/v1/" + urllib.request.quote(p, safe="/?="),
        method=m,
        data=json.dumps(b).encode() if b is not None else None,
        headers={"X-Vault-Token": tok},
    )
    try:
        with op.open(r, timeout=60) as f:
            d = f.read()
            return json.loads(d) if d else {}
    except urllib.error.HTTPError as e:
        d = e.read()
        if e.code == 404:
            return json.loads(d) if d else {}
        raise SystemExit(f"{m} {p}: HTTP {e.code}")


def walk(p):
    for k in (req("LIST", p).get("data") or {}).get("keys") or []:
        if k.endswith("/"):
            yield from walk(p + k)
        else:
            yield p + k


def mounts():
    return [m for m, v in req("GET", "sys/mounts")["data"].items() if v["type"] == "kv"]


if sys.argv[1] == "export":
    since = sys.argv[2]
    out = []
    allk = []
    for m in mounts():
        for k in walk(m + "metadata/"):
            allk.append(k)
            md = req("GET", k)["data"]
            vs = {n: i for n, i in md["versions"].items()}
            if md["updated_time"][:19] < since[:19] and not any(
                (i.get("deletion_time") or "")[:19] >= since[:19] for i in vs.values()
            ):
                continue
            e = {
                "path": k,
                "mount": m,
                "custom_metadata": md.get("custom_metadata"),
                "max_versions": md["max_versions"],
                "cas_required": md["cas_required"],
                "delete_version_after": md["delete_version_after"],
                "versions": [],
            }
            for n in sorted(vs, key=int):
                d = (
                    req(
                        "GET",
                        k.replace(m + "metadata/", m + "data/", 1) + "?version=" + n,
                    ).get("data")
                    or {}
                )
                e["versions"].append(
                    {
                        "n": int(n),
                        "created": vs[n]["created_time"],
                        "deleted": vs[n]["deletion_time"],
                        "destroyed": vs[n]["destroyed"],
                        "data": d.get("data"),
                    }
                )
            out.append(e)
    fd = os.open(sys.argv[3], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump({"keys": allk, "changed": out}, f)
    print(len(allk), "keys,", len(out), "changed since", since)
    for e in out:
        print("  ", e["path"], "versions", [v["n"] for v in e["versions"]])
else:
    with open(sys.argv[2]) as f:
        j = json.load(f)
    here = [k for m in mounts() for k in walk(m + "metadata/")]
    for k in sorted(set(here) - set(j["keys"])):
        print("deleted on OpenBao, still on Vault, decide by hand:", k)
    for e in j["changed"]:
        cur = (req("GET", e["path"]).get("data") or {}).get("versions") or {}
        dp = e["path"].replace(e["mount"] + "metadata/", e["mount"] + "data/", 1)
        last = max(map(int, cur), default=0)
        for v in e["versions"]:
            if v["n"] > last:
                n = req(
                    "POST", dp, {"data": v["data"] or {}, "options": {"cas": last}}
                )["data"]["version"]
                last = n
                if n != v["n"]:
                    print("  version number differs", e["path"], v["n"], "->", n)
                cur[str(n)] = {"deletion_time": "", "destroyed": False}
            c = cur.get(str(v["n"]))
            if c and v["destroyed"] and not c["destroyed"]:
                req(
                    "PUT",
                    e["path"].replace("metadata/", "destroy/", 1),
                    {"versions": [v["n"]]},
                )
            elif c and v["deleted"] and not c["deletion_time"]:
                req(
                    "POST",
                    e["path"].replace("metadata/", "delete/", 1),
                    {"versions": [v["n"]]},
                )
        req(
            "POST",
            e["path"],
            {
                k: e[k]
                for k in (
                    "custom_metadata",
                    "max_versions",
                    "cas_required",
                    "delete_version_after",
                )
                if e[k] is not None
            },
        )
        print("replayed", e["path"])
