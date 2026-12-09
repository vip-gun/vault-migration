---
title: Vault package and install
nav_order: 2
---

# Vault offline package and install

Installs Vault on one RHEL 9 VM that has no internet but can reach Red Hat Satellite. The migration steps are in [migration.md](migration.md).

The package holds only what Satellite can't provide: the signed Vault RPM and HashiCorp's RPM signing key. Everything else comes from Satellite.

## 1. Build the package (a machine with internet)

Needs `bash`, `curl`, `tar`. `gpg` and `rpm` are recommended, because they let the script check the key and the RPM signature.

```bash
./make-offline-package.sh                      # Vault 2.2.2
./make-offline-package.sh -v 2.2.2 -p http://proxy.corp:3128 --proxy-user alice --cacert /etc/pki/corp-ca.pem
```

| Option | Meaning |
|---|---|
| `-v X.Y.Z` | Vault version. Default `2.2.2`; check <https://releases.hashicorp.com/vault/> first. |
| `-o DIR` | Output directory (default `.`) |
| `-p URL` | Proxy. It also honours `HTTPS_PROXY`, `ALL_PROXY`. |
| `--proxy-user USER` | The password comes from `$PROXY_PASS` or a prompt, never the command line. |
| `--cacert FILE` | Extra CA bundle, for TLS-inspecting proxies |
| `--gpg-fpr FPR` | Expected key fingerprint, otherwise you confirm the printed one |
| `-y` | Don't prompt |

It writes `vault-offline-2.2.2-rhel9-x86_64.tar.gz` and its `.sha256`. Send the `.sha256` by a different path than the tarball.

## 2. Install on the VM

```bash
sha256sum -c vault-offline-2.2.2-rhel9-x86_64.tar.gz.sha256
tar xzf vault-offline-2.2.2-rhel9-x86_64.tar.gz && cd vault-offline-2.2.2-rhel9-x86_64
sha256sum -c SHA256SUMS

# Check the fingerprint against HashiCorp's published one, then import and verify:
gpg --show-keys hashicorp-rpm.gpg
sudo rpm --import hashicorp-rpm.gpg
rpm -K vault-2.2.2-1.x86_64.rpm             # must say: digests signatures OK

sudo dnf install -y ./vault-2.2.2-1.x86_64.rpm   # dependencies come from Satellite
vault version                                    # Vault v2.2.2
```

The RPM does not start the service. It creates the `vault` user, `/usr/bin/vault`, `vault.service`, `/etc/vault.d/` and `/opt/vault/`. It also generates a throwaway self-signed certificate, which you replace with your own. No repo carries Vault, so `dnf update` never changes it. Upgrades are manual.

## 3. Dependencies that are not in the package

The only hard dependency of the RPM is `openssl`. The runbook also uses `jq` (checks, optional) and `chrony` (time sync). `firewalld` is needed only if you use it. Check that Satellite can supply them. All commands are read-only:

```bash
sudo dnf repolist                                  # Satellite repos enabled and reachable?
rpm -q openssl jq chrony firewalld                 # what is already installed
dnf list --available openssl jq chrony firewalld   # what Satellite can install
rpm -qpR vault-2.2.2-1.x86_64.rpm                  # what the Vault RPM requires

# Dry run of the real install: resolves everything from Satellite, installs nothing
sudo dnf install --assumeno ./vault-2.2.2-1.x86_64.rpm jq
```

`--assumeno` ends with "Operation aborted" and exit code 1. That is expected. If a package is missing, ask your Satellite admin to add or enable the BaseOS and AppStream repos in the VM's content view.

`oc` is only needed on the admin workstation that already reaches the cluster, not on the VM.

