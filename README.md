# Vault unseal migration

Moves the `vault-unseal` Vault (1.15.2, Transit auto-unseal for three downstream Vaults) from OpenShift to one RHEL 9 VM running Vault 2.2.2. The VM has no internet access, only Red Hat Satellite.

## Documentation

The guides are published as a GitHub Pages site: **<https://vip-gun.github.io/vault-migration/>**

The site is built from [docs/](docs/index.md) with [MkDocs Material](https://squidfunk.github.io/mkdocs-material/) by the GitHub Actions workflow [pages.yml](.github/workflows/pages.yml) on every push to `main`.

| Section | Pages |
|---|---|
| Install | [Vault package](docs/install/vault-package.md), [oc CLI package](docs/install/oc-package.md) |
| Backup | [Review the source](docs/backup/review.md), [Back up](docs/backup/backup.md) |
| Migration | [Assess](docs/migration/1-assess.md), [Prepare the VM](docs/migration/2-prepare-vm.md), [Certificates](docs/migration/3-certificates.md), [Rehearse](docs/migration/4-rehearsal.md), [Cut over](docs/migration/5-cutover.md), [Operate](docs/migration/6-operate.md) |

One-time setup: Settings → Pages → Source: **GitHub Actions**.

Preview locally: `pip install -r requirements-docs.txt && mkdocs serve`.

## Scripts

Run both on a machine with internet. Both support a proxy (`-p`, `--proxy-user`, `--cacert`).

| Script | Output |
|---|---|
| `./make-offline-package.sh` | `vault-offline-2.2.2-rhel9-x86_64.tar.gz`: Vault RPM, signing key, and the guides (`docs/` plus a short `README.md`) |
| `./make-oc-package.sh` | `oc-offline-<versions>-rhel9-x86_64.tar.gz`: `oc` 4.18 and 4.22 with an install script |

## Recent changes

- Documentation split into Install, Backup and Migration sections, built with MkDocs Material and deployed by GitHub Actions.
- Added the [review and backup guide](docs/backup/review.md) for the Helm deployment on OpenShift.
- Added the separate [`oc` package](docs/install/oc-package.md) and `make-oc-package.sh`.
- The Vault package now bundles the whole `docs/` tree and a short `README.md`.
- The runbook covers certificates (including Microsoft PKI), re-run checks before cutover, and compatibility with the downstream versions 1.15.2, 1.16.3 and 1.18.1.

## Notes

- Backups, tokens and keys are sensitive. Keep them outside this repository. `.gitignore` excludes common patterns, and `.local.env` is local only.
- The built packages (`vault-offline-dist/`, `oc-offline-dist/`) are not tracked in git.
