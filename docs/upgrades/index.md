# 4. Upgrades

**Goal:** upgrade TST (1.16.3), STG (1.15.2) and PRD (1.18.1-ubi) to the latest stable version, with no data lost, especially **issued tokens**.

!!! info "Draft"
    This page is a starting point from public documentation, not yet tested on your Vaults. The per-Vault procedure and the token test are still to come.

## Proposed path

2.2.2 was the latest release found in December 2026. HashiCorp's [upgrade guide](https://developer.hashicorp.com/vault/docs/upgrade) doesn't forbid skipping versions, but it says to review the important changes of every version in between and that the data store has no backward-compatibility guarantee. So stage each Vault conservatively:

| Vault | Suggested path |
|---|---|
| PRD 1.18.1-ubi | 1.18.1 → 1.18.5 → **2.2.2** |
| TST 1.16.3 | 1.16.3 → 1.17.6 → 1.18.5 → **2.2.2** |
| STG 1.15.2 | 1.15.2 → 1.15.6 → 1.16.3 → 1.17.6 → 1.18.5 → **2.2.2** |

Go TST first, then STG, then PRD. For each hop: snapshot, rehearse on a scratch Vault of the target version, upgrade, unseal, validate. If a rehearsal shows that a longer hop works, drop the intermediate steps. Verify the patch numbers on [releases.hashicorp.com/vault](https://releases.hashicorp.com/vault/) before relying on them.

## Can a 1.15.2 snapshot go straight onto 2.2.2?

In a test, yes. On a local Raft Vault 1.15.2 with auto-unseal, a snapshot holding a secret, a userpass user and service, periodic and batch tokens was restored with `restore -force` into a **fresh 2.2.2** Vault that used the same Transit key:

| Check on 2.2.2 | Result |
|---|---|
| Service, periodic and batch tokens issued on 1.15.2 | All three still work |
| Secret read, userpass login, secrets engine list | Correct |
| Restart of the 2.2.2 Vault | Unseals by itself |

Limits of this test: one node, small data, only token, userpass and KV, and no HCL config from your Vaults. So it shows the data path works, not that your Vaults will. The 2.x config and policy changes below still apply. Repeat it with a **real snapshot of each Vault** (the restore test described in [Backups](../backups/index.md), with the 2.2.2 image). If every check passes, a direct upgrade is plausible and some intermediate hops can be skipped. HashiCorp still doesn't guarantee the data store across versions, so the staged path stays the cautious default.

!!! danger "Rollback is not a downgrade"
    Restoring a snapshot taken **on 2.2.2** into 1.15.2 appeared to succeed, but the 1.15.2 Vault logged errors for a mount it doesn't know (`agent-registry/`) and ran degraded. Once a Vault has started on 2.x, rolling back means restoring the snapshot taken **before** the upgrade into the old version. Tokens issued since then are lost.

## Changes to check before each Vault

- **1.19:** Vault won't unseal on upgrade if the only audit device is a `file` device with the executable mode bit set. RSA keys are limited to 8192 bits.
- **1.20:** `disable_mlock = true` is required with Raft.
- **2.0:** uncleaned paths such as `//` are rejected, and `sys/rekey` and `generate-root` need a token.
- **2.1:** duplicate HCL attributes always fail, and resource names are lowercased before ACL evaluation.
- **2.2:** `sys/mounts/auth/<path>/tune` requires sudo, and the AWS KMS seal no longer reads the default shared credentials file.

## Keeping tokens

Tokens live in Vault's storage, so in-place upgrades and snapshot restores keep them. Three things can still lose them:

- A **rollback** restores an older snapshot and drops the tokens issued since. 2.x data can't be downgraded, so a rollback means a restore.
- Short-lived tokens **expire** during downtime.
- A restore needs the **same seal key**: the unsealer and its Transit key must stay intact throughout.

The test to write: create canary tokens (service, periodic and batch) before each hop, and verify them afterwards.

Related: [Seal token](../debugging/seal-token.md), [Raft snapshot errors](../debugging/snapshot-errors.md).
