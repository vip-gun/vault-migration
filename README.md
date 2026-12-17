# Vault migration and maintenance

Back up, re-certificate, migrate and upgrade the Vault estate: three Vaults (TST, STG, PRD) on separate OpenShift clusters, and one unsealer that moves to a RHEL 9 VM.

**Guides: <https://vip-gun.github.io/vault-migration/>** (source in [docs/](docs/index.md), plan in [docs/plan.md](docs/plan.md))

## Scope

| Instance | Version | Notes |
|---|---|---|
| TST | 1.16.3 | OpenShift, Raft. Test first. |
| STG | 1.15.2 | OpenShift, Raft |
| PRD | 1.18.1-ubi | OpenShift, Raft |
| Unsealer | 1.15.2 | OpenShift, Transit auto-unseal for the three above. Moves to a RHEL 9 VM running Vault 2.2.2. |

Goals, in priority order:

1. Automated backups of TST, STG and PRD.
2. Replace the certificates on all four Vaults (Microsoft PKI; the sub CA expires in February 2027). Order: TST, STG, PRD, unsealer.
3. Migrate the unsealer onto a dedicated VM (no internet, only Red Hat Satellite).
4. Upgrade TST, STG and PRD to the latest stable version without losing data, especially issued tokens.

## Unsealer migration approach

1. **Build offline packages** on a machine with internet: the Vault RPM for the VM, and `oc` for the admin host.
2. **Review and back up** the source: inventory, tokens, policies, then a Raft snapshot (or a cold copy for `file` storage).
3. **Prepare the VM**: install the RPM, configuration, and a certificate from your Microsoft CA.
4. **Rehearse** the restore on 2.2.2 and an auto-unseal from each downstream version.
5. **Cut over**: final backup, restore on the VM, validate, point the downstream Vaults at the new address.
6. **Operate**: Prometheus metrics, a daily snapshot, and decommission the old deployment after a safe period.

Rollback stays possible until the old deployment is removed: Vault 2.x data can't be downgraded, so the old instance is kept as the fallback.

## Guides

| Section | Pages |
|---|---|
| Install | [Vault package](docs/install/vault-package.md), [oc CLI package](docs/install/oc-package.md) |
| Backup | [Review the source](docs/backup/review.md), [Back up](docs/backup/backup.md) |
| Migration | [Assess](docs/migration/1-assess.md), [Prepare the VM](docs/migration/2-prepare-vm.md), [Certificates](docs/migration/3-certificates.md), [Rehearse](docs/migration/4-rehearsal.md), [Cut over](docs/migration/5-cutover.md), [Operate](docs/migration/6-operate.md) |
| Debugging | [Raft snapshot errors](docs/debugging/snapshot-errors.md), [Certificate renewal](docs/debugging/certificate-renewal.md), [Convert a PFX to PEM](docs/debugging/pfx-convert.md) |

## Offline packages

Run on a machine with internet. Both scripts support a proxy (`-p`, `--proxy-user`, `--cacert`).

| Script | Output |
|---|---|
| `./make-offline-package.sh` | Vault 2.2.2 RPM, HashiCorp signing key, and the guides, for the VM |
| `./make-oc-package.sh` | `oc` 4.18 and 4.22 with an install script, for the host that reaches the cluster |

Options and install steps: [Vault package](docs/install/vault-package.md), [oc CLI package](docs/install/oc-package.md).

## Before you start

- Cluster admin access to the source, a Vault admin token, and the **unseal key holders** available.
- A maintenance window, agreed with the owners of the three downstream Vaults.
- Backups contain secrets. Keep them outside this repository.
