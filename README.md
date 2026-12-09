# Vault unseal migration

Moves the `vault-unseal` Vault from OpenShift to one RHEL 9 VM (Vault 2.2.2, offline install).

**Documentation:** [docs/](docs/index.md), published with GitHub Pages (Settings → Pages → deploy from branch `main`, folder `/docs`).

| Script | Output |
|---|---|
| `./make-offline-package.sh` | Vault RPM + signing key + docs, for the VM |
| `./make-oc-package.sh` | `oc` CLI 4.18 and 4.22, for the admin host |

Both run on a machine with internet and support a proxy (`-p`, `--proxy-user`, `--cacert`). Details: [docs/vault-package.md](docs/vault-package.md), [docs/oc-package.md](docs/oc-package.md).
