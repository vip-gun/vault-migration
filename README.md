# Vault unseal migration

Moves the `vault-unseal` Vault (1.15.2, Transit auto-unseal for three downstream Vaults) from OpenShift to one RHEL 9 VM running Vault 2.2.2. The VM has no internet access, only Red Hat Satellite.

## Documentation

The guides are published as a GitHub Pages site: **<https://vip-gun.github.io/vault-migration/>**

The same pages are in [docs/](docs/index.md), if you prefer to read them here:

| Page | Purpose |
|---|---|
| [Vault package and install](docs/vault-package.md) | Build the offline package, install on the VM, check Satellite dependencies |
| [Review and backup](docs/backup.md) | Review the source Vault, then back it up (Raft snapshot or `file` cold copy) |
| [Migration runbook](docs/migration.md) | Rehearsal, cutover, validation, rollback, monitoring |
| [oc CLI package](docs/oc-package.md) | Offline `oc` for OpenShift 4.18 and above |

To publish the site: Settings → Pages → deploy from branch `main`, folder `/docs`.

## Scripts

Run both on a machine with internet. Both support a proxy (`-p`, `--proxy-user`, `--cacert`).

| Script | Output |
|---|---|
| `./make-offline-package.sh` | `vault-offline-2.2.2-rhel9-x86_64.tar.gz`: Vault RPM, signing key, and the install, backup and runbook guides |
| `./make-oc-package.sh` | `oc-offline-<versions>-rhel9-x86_64.tar.gz`: `oc` 4.18 and 4.22 with an install script |

## Recent changes

- Documentation moved to `docs/` and published with GitHub Pages (just-the-docs theme).
- Added the [review and backup guide](docs/backup.md) for the Helm deployment on OpenShift.
- Added the separate [`oc` package](docs/oc-package.md) and `make-oc-package.sh`.
- The Vault package now bundles the install guide (as `README.md`), the runbook and the backup guide.
- The runbook covers certificates (including Microsoft PKI), re-run checks before cutover, and compatibility with the downstream versions 1.15.2, 1.16.3 and 1.18.1.

## Notes

- Backups, tokens and keys are sensitive. Keep them outside this repository. `.gitignore` excludes common patterns, and `.local.env` is local only.
- The built packages (`vault-offline-dist/`, `oc-offline-dist/`) are not tracked in git.
