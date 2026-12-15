# Vault unseal migration

Move the `vault-unseal` Vault from OpenShift to a single RHEL 9 VM, upgrading it from **1.15.2 to 2.2.2** on the way.

**Guides: <https://vip-gun.github.io/vault-migration/>** (source in [docs/](docs/index.md))

## Scope

| | |
|---|---|
| **Source** | Vault CE 1.15.2, Helm chart on OpenShift |
| **Target** | One RHEL 9 x86_64 VM, Vault 2.2.2 from the signed RPM, systemd, Raft storage |
| **Role** | Transit auto-unseal for three downstream Vaults: 1.15.2, 1.16.3 and 1.18.1-ubi |
| **Network** | The VM has no internet, only Red Hat Satellite |
| **Out of scope** | Upgrading the three downstream Vaults (done later). Their only change is the unseal address. |

## Approach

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
