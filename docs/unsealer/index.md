# 3. Unsealer migration

**Goal:** move the unsealer (Vault 1.15.2, Transit auto-unseal for TST, STG and PRD) out of OpenShift onto **one RHEL 9 VM** running Vault 2.2.2. The VM has no internet, only Red Hat Satellite.

## Approach

1. **Build the offline packages** on a machine with internet: the Vault RPM for the VM, and `oc` for the admin host.
2. **Review and back up** the source ([Backups](../backups/index.md)).
3. **Prepare the VM:** install the RPM, configure it, and use a certificate from the new chain ([Certificates](../certificates/index.md)).
4. **Rehearse** the restore on 2.2.2, and an auto-unseal from each downstream version.
5. **Cut over:** final backup, restore on the VM, validate, point the three Vaults at the new address.
6. **Operate:** metrics, a daily snapshot, and decommission the old deployment after a safe period.

Rollback stays possible until the old deployment is removed. Vault 2.x data can't be downgraded, so the old instance is the fallback.

## Pages

| Page | Where you run it |
|---|---|
| [Vault package and install](vault-package.md) | Build on a machine with internet, install on the VM |
| [`oc` CLI package](oc-package.md) | The host that reaches the clusters |
| [1. Assess the source](1-assess.md) | The source |
| [2. Prepare the VM](2-prepare-vm.md) | The VM |
| [3. Rehearse](3-rehearsal.md) | A scratch environment |
| [4. Cut over](4-cutover.md) | Source, VM, the three Vaults |
| [5. Operate](5-operate.md) | The VM |

The certificate for the VM follows [Certificates](../certificates/requirements.md).
