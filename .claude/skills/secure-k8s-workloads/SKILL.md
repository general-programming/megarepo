---
name: secure-k8s-workloads
description: Review or harden a new or existing Kubernetes workload, including its ingress, internal service identities, datastore permissions, encryption, and network policies. Use for a security review, a staged production migration, or verification of workload isolation.
---

# secure a kubernetes workload

Copy the relevant checkboxes into the review or rollout record. Mark a box complete with the manifest, observation, or test that supports it. Record unknowns and exceptions with their scope, owner, and next check. For a review, report findings. Apply changes only within the requested deployment scope.

## establish the baseline

- [ ] Identify the cluster, namespace, GitOps owner and exact rendered overlay. Trace each hop from ingress through application and datastore. Include workers, hooks, CronJobs, exporters, backup jobs, operators, probes, replication and failover. Record caller, destination, protocol, port, identity and purpose.
- [ ] **New workload** — derive dependencies from configuration and exercise startup, a real user action, maintenance and recovery in an isolated deployment before opening public ingress.
- [ ] **Existing workload** — record health, error rate, worker lag and replication before enforcement. Compare flow logs over a representative work cycle with active integration settings. Exercise infrequent jobs or mark them unverified. Aggregate by role, port and verdict to avoid retaining request contents.

## secure the boundaries

- [ ] Use TLS with verified hostnames on network hops. Prefer mTLS for internal callers that can carry an identity. Name each authorized client and server, configure SAN verification and scope certificate issuance. Keep ordinary public clients on their intended authentication path. When a client lacks native TLS, evaluate a loopback-only adapter and block direct access to the plaintext port.
- [ ] Declare issuers and certificates in Git. Keep signing keys and workload private keys in separately authorized Secrets. Check who may issue certificates, read keys or create pods that mount them. Establish leaf renewal, workload reload and overlapping CA rollover. Validate a new connection after rotation. [CA issuer operations](https://cert-manager.io/docs/configuration/ca/)
- [ ] Split runtime, migration/index administration, metrics and recovery credentials. Grant only the needed database/schema/index, commands and pub/sub channels. Test the application's client library, including its handshake and batch operations. Mount each credential only in its consumer. Check jobs and chart-generated environment variables for inherited admin credentials.
- [ ] Verify encryption at rest independently for Kubernetes Secrets in etcd, workload volumes, snapshots and off-cluster backups. Record the active encryption provider or storage policy, who can decrypt, and evidence for existing data. For a provider change, account for previously written records. Verify an authorized restore and recovery-key availability in isolation. [Kubernetes encryption at rest](https://kubernetes.io/docs/tasks/administer-cluster/encrypt-data/)
- [ ] Give pods a dedicated identity when needed. Disable automatic service-account tokens for API-independent pods. Inspect effective RBAC and Secret access. Check non-root execution, restricted capabilities, seccomp, privilege escalation, writable paths and host access against the workload's actual needs.
- [ ] Isolate ingress and egress by role. Check the union of matching policies and the CNI's enforcement. Match namespace and pod together for cross-namespace callers. Allow the real target port, cluster DNS over TCP/UDP, required peers, operators and scrapers. For external APIs use supported FQDN policy or a controlled egress proxy. Record endpoints that require broad internet access and why. [NetworkPolicy semantics](https://kubernetes.io/docs/concepts/services-networking/network-policies/)

## prove the change and retire the old path

- [ ] Render and dry-run the target overlay. Check selectors against live pod labels, Service target ports and EndpointSlices. Stage certificates, credentials and listeners before switching clients. Keep a working rollback point. For a stateful move, fence writers and define how to preserve writes accepted after cutover.
- [ ] Test one intended caller and one denied caller at **each changed boundary**. Distinguish DNS failure, network drop, TLS rejection, and datastore authorization. For mTLS try no certificate and an unauthorized identity. For database ACLs pair a real operation with an expected denial on a disposable fixture. Clean up test data.
- [ ] Observe end-to-end requests and background processing, scheduled maintenance, monitoring and HA as applicable. Confirm the intended Git revision, successful hooks and steady-state replicas. Check denial counters during the test window. Record the sample duration and any failed probes.
- [ ] After confirming actual clients have switched, remove obsolete broad grants and plaintext listeners. Recheck the old path is denied and the intended path still works. Confirm GitOps/workload references and recovery needs before pruning Secrets, services or PVCs. Revisit the review when dependencies, integrations or chart versions change.

For a worked example and reusable manifest locations, see the [SEA1 rollout lessons](references/sea1-lessons.md).
