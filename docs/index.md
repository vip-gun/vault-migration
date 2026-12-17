---
hide:
  - navigation
  - toc
---

<div class="hero" markdown>

# Vault: back up, re-certificate, migrate, upgrade

Four Vaults on OpenShift, one unsealer moving to a RHEL 9 VM. Four goals, in priority order, with the checks and commands for each.

[Start with the pre-checks](plan/checks.md){ .md-button .md-button--primary }
[Read the plan](plan/index.md){ .md-button }

</div>

<div class="flow" markdown>
<div class="node" markdown><strong>:material-kubernetes: TST · STG · PRD</strong><span>Vault 1.16.3 · 1.15.2 · 1.18.1-ubi · Raft</span></div>
<div class="arrow">⇠</div>
<div class="node" markdown><strong>:material-server: Unsealer</strong><span>1.15.2 on OpenShift → 2.2.2 on a RHEL 9 VM</span></div>
</div>

<div class="badges" markdown>
<span>Transit auto-unseal</span>
<span>Microsoft PKI, sub CA expires Feb 2027</span>
<span>VM: no internet, Satellite only</span>
<span>No tokens lost</span>
</div>

## The goals

<div class="steps" markdown>

<div class="step" markdown>
**Backups**

Automated backups of TST, STG and PRD, and a tested restore. [Backups](backups/index.md)
</div>

<div class="step" markdown>
**Certificates**

Replace the certificates on all four Vaults before the sub CA expires: TST, STG, PRD, then the unsealer. [Certificates](certificates/index.md)
</div>

<div class="step" markdown>
**Unsealer migration**

Move the unsealer out of OpenShift onto a dedicated VM, offline. [Unsealer migration](unsealer/index.md)
</div>

<div class="step" markdown>
**Upgrades**

Upgrade TST, STG and PRD to the latest stable version without losing issued tokens. [Upgrades](upgrades/index.md)
</div>

</div>

## Before you start

<div class="grid cards" markdown>

-   :material-clipboard-check-outline: **Pre-checks**

    ---

    Six read-only checks per Vault, with copy-paste commands. They include a first manual backup.

    [:octicons-arrow-right-24: Pre-checks](plan/checks.md)

-   :material-calendar-clock: **A window**

    ---

    Agreed with the owners of the three Vaults. They can't unseal while the unsealer is down.

-   :material-bug-outline: **When something fails**

    ---

    Snapshot errors, unsealer reachability and the seal token have their own pages.

    [:octicons-arrow-right-24: Debugging](debugging/index.md)

</div>

!!! warning "Backups are sensitive"
    Backups, tokens, unseal keys and `k8s-secrets.yaml` give full access to Vault. Keep them outside the repository and encrypted.
