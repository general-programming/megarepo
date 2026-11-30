"""Reconcile native search roles/users from roles.json and the three Vault-backed Secrets."""

import base64
import json
import subprocess
from pathlib import Path

KUBECTL = ["kubectl", "-n", "mastodon-coolmathgames"]
USERS = {
    "mastodon_runtime": "mastodon-search-runtime",
    "mastodon_search_maintenance": "mastodon-search-maintenance",
    "mastodon_metrics": "mastodon-search-metrics",
}
# The administrative password stays inside the Elasticsearch container.
PUT = """
set -eu
auth=$(printf 'elastic:%s' "$(cat "$ELASTICSEARCH_PASSWORD_FILE")" | base64 -w0)
curl --silent --show-error --fail -X PUT -H @/dev/fd/3 \
  -H 'Content-Type: application/json' --data-binary @- \
  "http://127.0.0.1:9200/_security/$1" 3<<<"Authorization: Basic $auth"
"""


def put(path, payload):
    subprocess.run(
        [
            *KUBECTL,
            "exec",
            "-i",
            "sts/mastodon-elasticsearch-master",
            "-c",
            "elasticsearch",
            "--",
            "bash",
            "-c",
            PUT,
            "reconcile",
            path,
        ],
        input=json.dumps(payload),
        text=True,
        stdout=subprocess.DEVNULL,
        check=True,
    )


def main():
    roles = json.loads(Path(__file__).with_name("roles.json").read_text())
    if set(roles) != set(USERS):
        raise ValueError("expected one named role per service identity")
    for user, secret in USERS.items():
        value = subprocess.check_output(
            [*KUBECTL, "get", "secret", secret, "-o", "jsonpath={.data.password}"]
        )
        password = base64.b64decode(value, validate=True).decode()
        if not password:
            raise ValueError(f"missing password in {secret}")
        put(f"role/{user}", roles[user])
        put(f"user/{user}", {"roles": [user], "password": password})
        print(f"reconciled {user}")


if __name__ == "__main__":
    main()
