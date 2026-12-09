---
hide:
  - navigation
  - toc
---

<div class="hero" markdown>

# Move the Vault unsealer off OpenShift

One RHEL 9 VM, Vault 2.2.2, fully offline. A tested path from **1.15.2** on OpenShift, with backup, rehearsal and rollback.

[Start with the backup](backup/review.md){ .md-button .md-button--primary }
[Read the runbook](migration/1-assess.md){ .md-button }

</div>

<div class="flow" markdown>
<div class="node" markdown><strong>:material-kubernetes: OpenShift</strong><span>Vault CE 1.15.2 · Helm chart</span></div>
<div class="arrow">➜</div>
<div class="node" markdown><strong>:material-server: RHEL 9 VM</strong><span>Vault 2.2.2 · RPM · systemd · Raft</span></div>
</div>

<div class="badges" markdown>
<span>Transit auto-unseal for 3 Vaults</span>
<span>1.15.2 · 1.16.3 · 1.18.1-ubi</span>
<span>No internet, Satellite only</span>
<span>Downstream upgrades out of scope</span>
</div>

## The plan

<div class="steps" markdown>

<div class="step" markdown>
**Build the offline packages**

Signed Vault RPM for the VM and `oc` for the admin host. [Vault package](install/vault-package.md) · [oc package](install/oc-package.md)
</div>

<div class="step" markdown>
**Review and back up the source**

Inventory, tokens and policies, then a Raft snapshot or a cold copy. [Review](backup/review.md) · [Back up](backup/backup.md)
</div>

<div class="step" markdown>
**Prepare the VM and certificates**

Install, configure, and issue a certificate from your Microsoft CA. [Prepare the VM](migration/2-prepare-vm.md) · [Certificates](migration/3-certificates.md)
</div>

<div class="step" markdown>
**Rehearse**

Restore on 2.2.2 and auto-unseal once from each downstream version. [Rehearse](migration/4-rehearsal.md)
</div>

<div class="step" markdown>
**Cut over**

Final backup, restore, validate, and point the downstream Vaults at the new address. [Cut over](migration/5-cutover.md)
</div>

<div class="step" markdown>
**Operate**

Metrics, a daily snapshot, and decommission the old deployment after a safe period. [Operate](migration/6-operate.md)
</div>

</div>

## Before you start

<div class="grid cards" markdown>

-   :material-shield-key: **Access**

    ---

    Cluster admin on the source, a Vault admin token, and the **unseal key holders** reachable.

-   :material-calendar-clock: **A window**

    ---

    Agreed with the owners of the three downstream Vaults. They can't unseal while the source is down.

-   :material-undo-variant: **Rollback**

    ---

    Vault 2.x data can't be downgraded, so the old instance stays as the fallback until you decommission it.

</div>

!!! warning "Backups are sensitive"
    Backups, tokens, unseal keys and `k8s-secrets.yaml` give full access to Vault. Keep them outside the repository and encrypted.
