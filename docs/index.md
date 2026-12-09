---
hide:
  - navigation
  - toc
---

# Vault unseal migration

Move the `vault-unseal` Vault (1.15.2, Transit auto-unseal for three downstream Vaults) from OpenShift to **one RHEL 9 VM** running **Vault 2.2.2**. The VM has no internet access, only Red Hat Satellite.

<div class="grid cards" markdown>

-   :material-package-variant: **1. Build the packages**

    ---

    Offline Vault RPM for the VM and `oc` CLI for the admin host, built where there is internet.

    [:octicons-arrow-right-24: Vault package](install/vault-package.md) · [oc package](install/oc-package.md)

-   :material-magnify-scan: **2. Review the source**

    ---

    Read-only inventory of the Helm deployment, tokens and policies, and what breaks on 2.2.

    [:octicons-arrow-right-24: Review](backup/review.md)

-   :material-backup-restore: **3. Back it up**

    ---

    Raft snapshot (no downtime) or a `file` storage cold copy, encrypted and verified.

    [:octicons-arrow-right-24: Backup](backup/backup.md)

-   :material-swap-horizontal: **4. Migrate**

    ---

    Prepare the VM and certificates, rehearse, cut over, switch the downstream Vaults, and roll back if needed.

    [:octicons-arrow-right-24: Runbook](migration/1-assess.md)

</div>

!!! warning "Backups are sensitive"
    Backups, tokens, unseal keys and `k8s-secrets.yaml` give full access to Vault. Keep them outside the repository and encrypted.
