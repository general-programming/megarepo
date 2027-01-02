#!/usr/bin/env bash
set -euo pipefail
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
openssl req -new -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 400 \
    -addext basicConstraints=critical,CA:TRUE,pathlen:0 -addext keyUsage=critical,keyCertSign,cRLSign \
    -subj /CN=wiki-local -keyout ca.key -out ca.crt
for side in php gate; do
    usage=serverAuth
    if [[ $side == gate ]]; then usage=clientAuth; fi
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj "/CN=$side" -keyout tls.key -out tls.csr
    openssl x509 -req -in tls.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
        -extfile <(printf 'extendedKeyUsage=%s\nsubjectAltName=DNS:dokuwiki\n' "$usage") -out tls.crt
    if [[ ${1:-} == --local ]]; then
        mkdir -p "$2/$side"
        cp ca.crt tls.crt tls.key "$2/$side/"
    else
        bao kv put "secret/app/dokuwiki/$side" ca.crt=@ca.crt tls.crt=@tls.crt tls.key=@tls.key
    fi
done
