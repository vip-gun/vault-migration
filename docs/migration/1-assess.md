# Assess the source

**Scope:** the Vault CE 1.15.2 instance on OpenShift provides **Transit auto-unseal** for other (*downstream*) Vaults. It moves, with all its data, to **one RHEL 9 VM** running Vault 2.2.2 with Integrated Storage (Raft). The encrypted data and the keyring move unchanged, so the **original unseal keys** still unseal it, and the transit keys and downstream tokens keep working.

Install Vault on the VM first with [Vault package and install](../install/vault-package.md).

**One VM means:** if it is down, downstream Vaults can't *restart or unseal*. Running ones stay up. Keep tested snapshots and the offline package, so you can rebuild on a new VM.

---

## 1. Before you start (blockers)

- [ ] The **original unseal keys** (threshold number of shares). Without them the data can't be decrypted.
- [ ] A **root or admin token** valid on the source. From 2.0 on, `generate-root` and `rekey` also need a token, so create one **on 1.15.2 now** if you don't have one.
- [ ] A list of every **downstream Vault**: its `seal "transit"` stanza (address, key name, mount path, token). Don't upgrade the downstream Vaults in this project.
- [ ] A **change freeze** during the work: no transit key rotation, no policy or token changes on `vault-unseal`, no downstream restarts.

## 2. Discovery (on the source)

```bash
oc exec -n $NS ${RELEASE}-0 -- vault status    # note Storage Type (raft or file) and Seal Type (expect shamir)
oc port-forward -n $NS svc/${RELEASE} 8200:8200 &
export VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=true VAULT_TOKEN=<admin-token>

# Baseline to compare with later
mkdir baseline && cd baseline
vault secrets list -detailed -format=json > secrets.json
vault auth list -detailed -format=json    > auth.json
vault audit list -detailed -format=json   > audit.json 2>/dev/null || true
vault policy list > policies.txt
for p in $(vault policy list); do vault policy read "$p" > "policy_$p.hcl"; done
for k in $(vault list -format=json transit/keys | jq -r '.[]'); do
  vault read -format=json transit/keys/$k > "transit_key_$k.json"; done
vault token lookup <downstream-token>   # per downstream: note accessor, ttl, period, policies
cd ..
```

Downstream Vaults renew their token on the source. Renewals after your final snapshot are lost, so keep the remaining TTL of each token well above the cutover window. Periodic tokens are ideal.

## 3. Fix what breaks on 2.2.2 (on the source, before the final snapshot)

Data upgrades automatically on the first unseal. These are the things that fail:

1. **Duplicate attributes in policies** are rejected (for example `capabilities` twice in one `path` block). A bad policy on a downstream token **stops downstream auto-unseal**. Quick check, using the 2.2.2 binary on the VM or your workstation, then fix with `vault policy write <name> fixed.hcl` on the source (tokens reference policies by name):

   ```bash
   for f in baseline/policy_*.hcl; do vault policy fmt "$f" >/dev/null 2>&1 || echo "PARSE ERROR: $f"; done
   ```
2. **File audit devices:** `jq` on `audit.json`. A device with any executable bit in `mode` (for example `0755`) errors at unseal: disable it and re-enable it with `mode=0600`. A `prefix` option needs `allow_audit_log_prefixing = true` in `vault.hcl`. If an enabled audit device can't write, Vault **blocks all requests**, so create the audit path on the VM, owned by `vault`.
3. **Policies with `deny`:** 2.2.2 matches explicit deny paths case-insensitively. Review them.
4. **Kubernetes auth method** stops working outside the cluster: reconfigure or remove it. Copy any **custom plugins** to the VM and set `plugin_directory`.
5. `sys/rekey` and `sys/generate-root` need an authenticated token (keep an admin token).

The rehearsal (§5) is the real test.
