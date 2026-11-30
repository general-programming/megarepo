# test

Intentionally empty.

The `test` ApplicationSet (`argocd/projects/test.yaml`) generates one Application
per **directory** under `argocd/apps/test/*`. With no subdirectories it generates
none, which is the desired state. This file keeps the path in the repo; it is a
file, not a directory, so the generator does not match it.

There is no standing debug workload. Use:

- `kubectl debug node/<node>` — preferred; nothing standing, scoped to one session
- `kubectl -n workpod exec -it ds/workpod -- bash` — the existing DaemonSet
- a Coder workspace, for anything longer-lived

If you add an app here, name the directory `test-*`: the `test` AppProject only
allows destinations matching `test-*`, and it has no `clusterResourceWhitelist`,
so test apps cannot create cluster-scoped resources.
