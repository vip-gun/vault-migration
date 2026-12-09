---
title: Home
nav_order: 1
permalink: /
---

# Vault unseal migration

Move the `vault-unseal` Vault (1.15.2, Transit auto-unseal for three downstream Vaults) from OpenShift to **one RHEL 9 VM** running Vault 2.2.2. The VM has no internet access, only Red Hat Satellite.

| Step | Page | Where |
|---|---|---|
| 1. Build the offline packages | [Vault package and install](vault-package.md), [oc CLI package](oc-package.md) | A machine with internet |
| 2. Review and back up the source | [Review and backup](backup.md) | Your workstation, as cluster admin |
| 3. Migrate | [Migration runbook](migration.md) | Source, VM, downstream hosts |

Backups contain secrets. Keep them, and anything produced by these guides, outside the repository.
