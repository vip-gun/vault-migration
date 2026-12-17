# Project plan

Four goals, in priority order, across four Vault instances in separate OpenShift clusters. This page is the single place for scope, order and open items.

## Environments

| Instance | Version | Cluster | Storage | Notes |
|---|---|---|---|---|
| **TST** | 1.16.3 | OpenShift (TST) | Raft | Test first. HA with 3 pods, `vault-active` service exists, only token auth enabled. |
| **STG** | 1.15.2 | OpenShift (STG) | Raft | |
| **PRD** | 1.18.1-ubi | OpenShift (PRD) | Raft | |
| **Unsealer** | 1.15.2 | OpenShift (separate cluster) | Raft | Transit auto-unseal for TST, STG and PRD. Moves to a RHEL 9 VM. |

- The three Vaults auto-unseal through the unsealer. A restore of any of them needs the unsealer and its Transit key.
- The Helm releases were deployed manually. Capture the release values and chart version before any change ([Pre-checks, step 5](checks.md#5-deployment-ha-and-the-active-pod)).
- Admin access exists to both clusters and to all Vaults (admin tokens and unseal or recovery keys).

## Goals

| # | Goal | Pages |
|---|---|---|
| 1 | Automated backups of TST, STG and PRD | [Backups](../backups/index.md) |
| 2 | Replace the certificates on all 4 Vaults (issued by a Microsoft PKI) | [Certificates](../certificates/index.md) |
| 3 | Migrate the unsealer out of OpenShift, onto a dedicated VM | [Unsealer migration](../unsealer/index.md) |
| 4 | Upgrade TST, STG and PRD to the latest stable version without losing data, especially issued tokens | [Upgrades](../upgrades/index.md) (draft) |

Required documentation: a certificate conversion guide and script (done), a procedure to test a restore of Vault data (to come), and anything else useful.

## Order and deadline

The sub CA **expires in February 2027**, so the certificate replacement is the time-critical goal. Aim to finish it by mid-January to keep a buffer.

1. **Backups first.** They are the safety net for everything else.
2. **Certificates:** TST first, to test the whole procedure, then STG, then PRD, then the unsealer.
3. **Unsealer migration.** The new VM gets a certificate from the new chain, so this can replace the unsealer's certificate renewal.
4. **Upgrades:** TST, then STG, then PRD ([Upgrades](../upgrades/index.md)).
5. **Later, separately:** make the seal tokens periodic and move them out of the ConfigMaps ([Seal token](../debugging/seal-token.md)). Until then, the current workaround stays.

The unsealer is last in the certificate order. Until it is replaced or migrated it keeps the old chain: see [Certificates](../certificates/index.md).

## Rules that apply to every step

- **Back up before every change**, and record the version on the backup. A snapshot restores only into the same or a newer version, and 2.x data can't be downgraded.
- **Tokens:** see [Upgrades, Keeping tokens](../upgrades/index.md#keeping-tokens).
- **Restore test:** rehearse a restore before relying on a backup ([Backups](../backups/index.md)).
- **Roll out one Vault at a time**, and repeat the same checklist for each.

## Checks

The copy-paste commands for the checks on each Vault are on [Pre-checks](checks.md).

## Open items

- Backup destination and retention (S3, NFS, other).
- Exact expiry dates of the sub CA and each leaf certificate ([Pre-checks, step 2](checks.md#2-tls-trust)).
- Whether STG and PRD are single pod or HA, and the update strategy of each ([Pre-checks, step 5](checks.md#5-deployment-ha-and-the-active-pod)). TST is HA with 3 pods.
- Which auth methods STG and PRD have enabled (TST has only token auth).
- Network path from each Vault cluster to the VM's new address ([Pre-checks, step 1](checks.md#1-seal-address-and-port)).
