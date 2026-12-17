# Cut over

## 6. Cutover: final backup, then restore

**Backup from OpenShift**

*Raft source:*
```bash
oc exec -n $NS ${RELEASE}-0 -- sh -c 'VAULT_TOKEN=<token> vault operator raft snapshot save /tmp/v.snap'
oc cp $NS/${RELEASE}-0:/tmp/v.snap ./vault-unseal.snap && sha256sum vault-unseal.snap
oc scale statefulset/${RELEASE} -n $NS --replicas=0       # stop writes. Do NOT delete the PVCs (your rollback)
```

*`file` storage source:* scale to 0 first, then copy `/vault/data` from the PVC with a read-only helper pod (`oc rsync` or `tar`), and `sha256sum` it.

Copy the file to the VM and check the sha256 there.

**Restore on the VM**

*Raft snapshot:*
```bash
sudo systemctl enable --now vault
export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/opt/vault/tls/ca.pem
vault operator init -key-shares=1 -key-threshold=1 -format=json > /tmp/temp-init.json   # temporary, only to get a running node
vault operator unseal $(jq -r '.unseal_keys_b64[0]' /tmp/temp-init.json)
VAULT_TOKEN=$(jq -r .root_token /tmp/temp-init.json) vault operator raft snapshot restore -force /tmp/vault-unseal.snap
vault operator unseal          # now with the ORIGINAL keys, until the threshold is reached
shred -u /tmp/temp-init.json
export VAULT_TOKEN=<original admin token>
```

*`file` storage (migrate to Raft), with Vault stopped and `/opt/vault/data` empty:*
```bash
sudo mkdir -p /tmp/migrate && sudo tar xzf vault-data.tgz -C /tmp/migrate && sudo chown -R vault:vault /tmp/migrate
cat > /tmp/migrate.hcl <<'EOF'
storage_source "file"       { path = "/tmp/migrate" }
storage_destination "raft"  { path = "/opt/vault/data"
                              node_id = "vault-unseal-1" }
cluster_addr = "https://vault-unseal.example.com:8201"
EOF
sudo -u vault vault operator migrate -config=/tmp/migrate.hcl     # "Success! All of the keys have been migrated."
sudo systemctl enable --now vault && vault operator unseal         # ORIGINAL keys
```

Vault upgrades its internal data on this first unseal. Watch `journalctl -u vault -f`.

## 7. Validate

```bash
vault status                    # Version 2.2.2, Sealed false, Storage raft
vault operator raft list-peers  # only vault-unseal-1. If old pods (vault-0 ...) show, run: vault operator raft remove-peer <id>
# re-export the baseline files into ./after (the commands of Review, A3 and A4, with `vault` instead of `v`) and compare
diff <(jq -S 'map_values({type,local,seal_wrap})' baseline/secrets.json) <(jq -S 'map_values({type,local,seal_wrap})' after/secrets.json)
diff baseline/policies.txt after/policies.txt
for f in baseline/policy_*.hcl; do diff "$f" after/$(basename "$f"); done
for f in baseline/transit_key_*.json; do
  diff <(jq -S '.data|{latest_version,min_decryption_version,keys}' "$f") <(jq -S '.data|{latest_version,min_decryption_version,keys}' after/$(basename "$f")); done
VAULT_TOKEN=<downstream-token> vault write transit/encrypt/<key> plaintext=dGVzdA==    # for EACH downstream token
```

Re-enable any audit device you disabled, and check that it writes.

## 8. Switch the downstream Vaults

**Option 1, DNS:** lower the TTL, then point the name the downstream Vaults already use at the VM. The certificate needs that name, and the downstream `tls_ca_cert` must trust its CA.

**Option 2, change each downstream `seal "transit"` stanza:** change only `address` (and `tls_ca_cert`, `tls_server_name` if needed). `token`, `key_name` and `mount_path` stay the same. This needs no seal migration. Don't upgrade the downstream version at the same time.

Then restart each downstream cluster one node at a time: standbys first, then `vault operator step-down` on the active node, then restart it. Check each comes back `Sealed false`, `Seal Type transit`. Start with the least critical cluster.

## 9. Rollback

2.2.2 data **can't be downgraded**. Rollback means going back to the untouched OpenShift instance: scale the StatefulSet up, unseal it with the original keys, and revert DNS or the downstream `address`. It works only while **no transit key was rotated and no downstream token or policy changed on the new VM**, so keep the freeze through the soak period. Never restore a 2.2.2 snapshot into the old instance.
