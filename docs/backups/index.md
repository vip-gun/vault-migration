# 1. Backups

**Goal:** automated backups of the three OpenShift Vaults (TST, STG, PRD), and a tested way to restore them. All three use Raft storage.

| Page | Status |
|---|---|
| [Review the source](review.md) | Ready. Read-only inventory of a Vault before any change. |
| [Back up](backup.md) | Ready. Manual Raft snapshot, encrypted and verified. |
| Automated backups (CronJob per cluster) | **To come.** |
| Restore test | **To come.** A scratch Vault must unseal the snapshot with the same Transit key on the unsealer. |

Run the [pre-checks](../plan/checks.md) first. They include a manual backup of each Vault.

## Inputs needed for the automation

The open inputs (storage destination, retention, single pod or HA) are tracked in the [plan](../plan/index.md#open-items). The job calls the `vault-active` service, and the certificate must list it as a SAN ([SANs](../certificates/requirements.md#sans-for-the-three-openshift-vaults)).

If a snapshot fails, see [Raft snapshot errors](../debugging/snapshot-errors.md).
