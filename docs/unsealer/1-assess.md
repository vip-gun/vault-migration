# Assess the source

**Scope:** the Vault CE 1.15.2 instance on OpenShift provides **Transit auto-unseal** for other (*downstream*) Vaults. It moves, with all its data, to **one RHEL 9 VM** running Vault 2.2.2 with Integrated Storage (Raft). The encrypted data and the keyring move unchanged, so the **original unseal keys** still unseal it, and the transit keys and downstream tokens keep working.

Install Vault on the VM first with [Vault package and install](vault-package.md).

**One VM means:** if it is down, downstream Vaults can't *restart or unseal*. Running ones stay up. Keep tested snapshots and the offline package, so you can rebuild on a new VM.

---

## 1. Before you start (blockers)

- [ ] The **original unseal keys** (threshold number of shares). Without them the data can't be decrypted.
- [ ] A **root or admin token** valid on the source. From 2.0 on, `generate-root` and `rekey` also need a token, so create one **on 1.15.2 now** if you don't have one.
- [ ] A list of every **downstream Vault**: its `seal "transit"` stanza (address, key name, mount path, token). Don't upgrade the downstream Vaults in this project.
- [ ] A **change freeze** during the work: no transit key rotation, no policy or token changes on `vault-unseal`, no downstream restarts.

## 2. Discovery (on the source)

Start the freeze, then run [Review the source](../backups/review.md), steps **A2 to A4**. The folder it writes (`secrets.json`, `auth.json`, `audit.json`, `policies.txt`, `policy_*.hcl`, `transit_key_*.json`, `tokens.tsv`) is your **baseline**. Keep it as `baseline/`: [Cut over, §7](4-cutover.md) re-exports the same files from the VM and diffs them.

Downstream Vaults renew their token on the source. Renewals after your final snapshot are lost, so keep the remaining TTL of each token well above the cutover window. Periodic tokens are ideal.

## 3. Fix what breaks on 2.2.2 (on the source, before the final snapshot)

Data upgrades automatically on the first unseal. These are the things that fail:

1. **Duplicate attributes in policies** are rejected (for example `capabilities` twice in one `path` block). A bad policy on a downstream token **stops downstream auto-unseal**. Detect them with [Review the source, A5](../backups/review.md#a5-things-that-would-break-after-a-move-or-upgrade) (it works on copies, so the baseline stays unchanged), then fix with `vault policy write <name> fixed.hcl` on the source (tokens reference policies by name).
2. **File audit devices** (also detected in A5): a device with any executable bit in `mode` (for example `0755`) errors at unseal: disable it and re-enable it with `mode=0600`. A `prefix` option needs `allow_audit_log_prefixing = true` in `vault.hcl`. If an enabled audit device can't write, Vault **blocks all requests**, so create the audit path on the VM, owned by `vault`.
3. **Policies with `deny`:** 2.2.2 matches explicit deny paths case-insensitively. Review them.
4. **Kubernetes auth method** stops working outside the cluster: reconfigure or remove it. Copy any **custom plugins** to the VM and set `plugin_directory`.
5. `sys/rekey` and `sys/generate-root` need an authenticated token (keep an admin token).

The rehearsal (§5) is the real test.
