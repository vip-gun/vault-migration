# 1. Backups

**Goal:** automated backups of the three OpenShift Vaults (TST, STG, PRD), and a tested way to restore them. All three use Raft storage.

| Page | Status |
|---|---|
| [Review the source](review.md) | Ready. Read-only inventory of a Vault before any change. |
| [Back up](backup.md) | Ready. Manual Raft snapshot, encrypted and verified. |
| Automated backups (CronJob per cluster) | **To come.** |
| [Restore test](restore-test.md) | Ready (draft). Tested locally; the cluster option isn't tested yet. |

Run the [pre-checks](../plan/checks.md) first. They include a manual backup of each Vault.

## Decisions so far

The automation is **parked** until the open inputs below are settled.

| Topic | Decision or finding |
|---|---|
| TST | HA with 3 pods, and a `vault-active` service exists. The job calls that service, so a leader change during a run is retried. |
| Authentication | Only token auth is enabled on TST, so the job uses its own **periodic token** with a minimal policy (`read` on `sys/storage/raft/snapshot`). It renews itself at each run. Kubernetes auth can replace it in the upgrade phase. |
| Tested | On a Raft Vault 1.15.2 container: that policy takes a snapshot and renews itself, can't read secrets, and can't restore. |
| TLS | The job verifies TLS against `vault-active.<ns>.svc`, which the current certificate doesn't list. Enable the job after the new certificate ([SANs](../certificates/requirements.md#sans-per-vault)). Until then the manual backup is the safety net. |

## Open inputs

- Destination (bucket, RWX volume or other), encryption (public-key recommended), schedule and retention, and alerting.
- Whether `openssl` and `curl` exist in the Vault image on each Vault.
- STG and PRD: single pod or HA, and which auth methods are enabled ([plan](../plan/index.md#open-items)).

If a snapshot fails, see [Raft snapshot errors](../debugging/snapshot-errors.md).
