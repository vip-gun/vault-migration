# Vault migration and maintenance

Back up, re-certificate, migrate and upgrade the Vault estate: three Vaults (TST, STG, PRD) on separate OpenShift clusters, and one unsealer that moves to a RHEL 9 VM.

**Guides: <https://vip-gun.github.io/vault-migration/>** (source in [docs/](docs/index.md), plan in [docs/plan/index.md](docs/plan/index.md))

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

## Documentation map

The site and `docs/` follow the four goals, in order: [Plan and pre-checks](docs/plan/index.md), [1. Backups](docs/backups/index.md), [2. Certificates](docs/certificates/index.md), [3. Unsealer migration](docs/unsealer/index.md), [4. Upgrades](docs/upgrades/index.md), and [Debugging](docs/debugging/index.md) for the problems met along the way. Start with the [pre-checks](docs/plan/checks.md).

## Offline packages

Run on a machine with internet. Both scripts support a proxy (`-p`, `--proxy-user`, `--cacert`).

| Script | Output |
|---|---|
| `./make-offline-package.sh` | Vault 2.2.2 RPM, HashiCorp signing key, and the guides, for the VM |
| `./make-oc-package.sh` | `oc` 4.18 and 4.22 with an install script, for the host that reaches the cluster |

Options and install steps: [Vault package](docs/unsealer/vault-package.md), [oc CLI package](docs/unsealer/oc-package.md).
