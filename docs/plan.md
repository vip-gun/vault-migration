# Project plan

Four goals, in priority order, across four Vault instances in separate OpenShift clusters. This page is the single place for scope, order and open items.

## Environments

| Instance | Version | Cluster | Storage | Notes |
|---|---|---|---|---|
| **TST** | 1.16.3 | OpenShift (TST) | Raft | Test first |
| **STG** | 1.15.2 | OpenShift (STG) | Raft | |
| **PRD** | 1.18.1-ubi | OpenShift (PRD) | Raft | |
| **Unsealer** | 1.15.2 | OpenShift (separate cluster) | Raft | Transit auto-unseal for TST, STG and PRD. Moves to a RHEL 9 VM. |

- The three Vaults auto-unseal through the unsealer. A restore of any of them needs the unsealer and its Transit key.
- The Helm releases were deployed manually. Capture the release values and chart version before any change ([Review the source](backup/review.md), step A1).
- Admin access exists to both clusters and to all Vaults (admin tokens and unseal or recovery keys).

## Goals

| # | Goal | Pages |
|---|---|---|
| 1 | Automated backups of TST, STG and PRD | [Review](backup/review.md), [Back up](backup/backup.md) (manual today, automation to come) |
| 2 | Replace the certificates on all 4 Vaults (issued by a Microsoft PKI) | [Certificates](migration/3-certificates.md), [Certificate renewal](debugging/certificate-renewal.md), [PFX to PEM](debugging/pfx-convert.md) |
| 3 | Migrate the unsealer out of OpenShift, onto a dedicated VM | [Install](install/vault-package.md), [Migration runbook](migration/1-assess.md) |
| 4 | Upgrade TST, STG and PRD to the latest stable version without losing data, especially issued tokens | To come |

Required documentation: a certificate conversion guide and script (done), a procedure to test a restore of Vault data (to come), and anything else useful.

## Order and deadline

The sub CA **expires in February 2027**, so the certificate replacement is the time-critical goal. Aim to finish it by mid-January to keep a buffer.

1. **Backups first.** They are the safety net for everything else.
2. **Certificates:** TST first, to test the whole procedure, then STG, then PRD, then the unsealer.
3. **Unsealer migration.** The new VM gets a certificate from the new chain, so this can replace the unsealer's certificate renewal (see below).
4. **Upgrades:** TST, then STG, then PRD.
5. **Later, separately:** make the seal tokens periodic and move them out of the ConfigMaps ([Seal token](debugging/seal-token.md)). Until then, the current workaround stays.

!!! warning "The unsealer is last in the certificate order"
    Until it is replaced, the unsealer keeps the old chain. If it isn't migrated or renewed before the old sub CA expires, the three Vaults can't unseal at their next restart. Either migrate it first or renew its certificate in place before February.

Before the unsealer's chain changes, each Vault's `tls_ca_cert` (its `seal "transit"` stanza) must trust the new chain. See [Certificate renewal](debugging/certificate-renewal.md).

## Rules that apply to every step

- **Back up before every change**, and record the version on the backup. A snapshot restores only into the same or a newer version, and 2.x data can't be downgraded.
- **Tokens:** they live in Vault's storage, so in-place upgrades and snapshot restores keep them. A rollback restores an older snapshot and loses tokens issued since. Test with canary tokens before and after each upgrade.
- **Restore test:** a scratch Vault must be able to unseal the snapshot, which needs the same Transit key on the unsealer. Rehearse this before relying on it.
- **Roll out one Vault at a time**, and repeat the same checklist for each.

## Checks

The copy-paste commands for the checks on each Vault are on [Pre-checks](checks.md).

## Open items

- Backup destination and retention (S3, NFS, other).
- Exact expiry dates of the sub CA and each leaf certificate.
- Whether the three Vaults are single pod or HA, and the StatefulSet update strategy of each (`oc get sts -n $NS -o jsonpath='{.items[0].spec.updateStrategy}'`).
- Network path from each Vault cluster to the VM's new address (port 8200, egress IPs).
- Whether each Vault trusts the unsealer's chain today ([Check the unsealer link](debugging/unsealer-link.md)).
