---
title: Migration runbook
nav_order: 4
---

# Migrate the `vault-unseal` Vault from OpenShift to one RHEL 9 VM (1.15.2 → 2.2.2)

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

## 4. Prepare the VM

After installing the RPM (install step 2):

```bash
sudo install -d -o vault -g vault -m 750 /opt/vault/tls /opt/vault/data
# copy vault.crt, vault.key (mode 640) and ca.pem from your internal CA into /opt/vault/tls, owned by vault
sudo firewall-cmd --permanent --add-port=8200/tcp && sudo firewall-cmd --reload   # if firewalld is used
sudo systemctl enable --now chronyd
```

Certificate requirements and checks are in §4a.

`/etc/vault.d/vault.hcl` (replace the packaged file):

```hcl
ui            = true
disable_mlock = true                 # mandatory with Raft since 1.20
cluster_name  = "vault-unseal"

storage "raft" {
  path    = "/opt/vault/data"
  node_id = "vault-unseal-1"
}

listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "127.0.0.1:8201"
  tls_cert_file   = "/opt/vault/tls/vault.crt"
  tls_key_file    = "/opt/vault/tls/vault.key"
  tls_min_version = "tls12"
  telemetry { unauthenticated_metrics_access = true }   # scrape /v1/sys/metrics; firewall 8200 to your monitoring host
}

telemetry {
  prometheus_retention_time = "30s"
  disable_hostname          = true
}

api_addr     = "https://vault-unseal.example.com:8200"
cluster_addr = "https://vault-unseal.example.com:8201"
# allow_audit_log_prefixing = true      # only for a prefixed file audit device
# plugin_directory = "/etc/vault.d/plugins"
```

```bash
sudo chown root:vault /etc/vault.d/vault.hcl && sudo chmod 640 /etc/vault.d/vault.hcl
sudo -u vault vault operator diagnose -config=/etc/vault.d/vault.hcl -skip=storage   # duplicate keys are an error
```

Don't start Vault yet.

## 4a. Certificates

If a downstream Vault rejects the VM's certificate, it **can't auto-unseal**. So this is a blocker, not a detail.

**What the VM needs**

| Item | Requirement |
|---|---|
| Server cert and key | Issued by your internal CA, in `/opt/vault/tls/vault.crt` and `vault.key`, owned by `vault`, key mode 640 |
| `vault.crt` content | The **full chain**: leaf first, then any intermediates |
| SAN | The exact name the downstream Vaults use (`vault-unseal.example.com`, or the old Route hostname if you reuse it, DNS Option 1 in §8). Add the VM's short name and IP too. |
| Key and signature | RSA up to 8192 bits (larger is rejected on 2.x) or ECDSA P-256/P-384. SHA-256 or stronger. |
| `ca.pem` | The CA chain, for the VM's own CLI (`VAULT_CACERT`) and for monitoring probes |
| Lifetime | One you can renew in time. An expired certificate blocks every downstream restart. |

The RPM generates a self-signed `tls.crt`/`tls.key` at install. They are unused, because `vault.hcl` points at your own files.

**Check before the migration** (on the source and the downstream hosts)

```bash
# 1. What does each downstream Vault trust and send today? Run on each of the 3 (or read the ConfigMap).
grep -A12 'seal "transit"' /etc/vault.d/*.hcl
#    tls_ca_cert        -> the CA it trusts: must be able to verify the new certificate
#    tls_skip_verify    -> if true, certificate problems are hidden today and may show up when you fix it
#    tls_client_cert/key -> the source requires mutual TLS: replicate tls_require_and_verify_client_cert on the VM
#    tls_server_name    -> must match a SAN of the new certificate

# 2. What certificate does the source present now? (A Route means the ROUTER's certificate.)
oc get route -n $NS -o jsonpath='{.items[*].spec.tls}'          # termination: edge, passthrough or reencrypt
openssl s_client -connect <current-host>:443 -servername <current-host> -showcerts </dev/null \
  | openssl x509 -noout -issuer -subject -enddate               # the issuer is the CA downstream Vaults trust now

# 3. Does the source listener use mutual TLS?
grep -E 'tls_require_and_verify_client_cert|tls_client_ca_file' vault-config-cm.yaml helm-values.yaml 2>/dev/null
```

If your internal CA is not already trusted by every downstream Vault, give them the new CA file **before** the switch. Mount it into the **1.18.1 UBI container**, which does not trust your internal CA, and set `tls_ca_cert` to it. A `tls_ca_cert` or `address` change needs a restart of that downstream Vault. Fold it into the rolling restarts in §8. It is **not** a seal migration.

**Verify on the VM** (also in §5a):

```bash
openssl x509 -in /opt/vault/tls/vault.crt -noout -subject -enddate -ext subjectAltName
openssl verify -CAfile /opt/vault/tls/ca.pem /opt/vault/tls/vault.crt
curl --cacert ca.pem https://vault-unseal.example.com:8200/v1/sys/health -o /dev/null -w '%{http_code}\n'   # from each downstream host
```

**Renewing:** replace the files, then `sudo systemctl reload vault`. This sends SIGHUP, reloads the certificate and does **not** seal Vault. Don't `restart`: that seals it and needs a manual unseal. Alert on expiry under 30 days (§10). Vault's internal cluster certificates need nothing from you.

## 5. Rehearsal (mandatory because of the version jump)

Do **§6 and §7 once on a copy**: take the snapshot while the source keeps running, restore it on the VM, and run all the checks. **Don't** point DNS or any downstream Vault at the VM. Then wipe: `sudo systemctl stop vault && sudo rm -rf /opt/vault/data/*`. Write down how long each step took, which gives you the real cutover window.

Extra rehearsal checks (go/no-go):
- Encrypt on the **old** instance, decrypt on the **new** one:
  ```bash
  ct=$(VAULT_ADDR=<old> vault write -field=ciphertext transit/encrypt/<key> plaintext=$(echo -n test | base64))
  vault write -field=plaintext transit/decrypt/<key> ciphertext=$ct | base64 -d      # on the VM: prints "test"
  ```
- With **each real downstream token** on the VM: `vault token lookup-self` and a `transit/encrypt` call. This proves the policies parse on 2.2.2.
- Best test: restore a copy of a downstream Vault elsewhere, point its `seal "transit"` at the VM, and check that it auto-unseals. **Repeat it once per downstream version: 1.15.2, 1.16.3 and 1.18.1-ubi.** For the UBI container, mount the internal CA file and set `tls_ca_cert` to it, because the image doesn't trust your CA.
- Check the VM log during each clone start for `//` in request paths, or redirects, from a `mount_path` that ends in `/`.
- `journalctl -u vault` has no errors about duplicate attributes, audit devices, mounts or plugins.

## 5a. Re-run these checks right before the cutover

Things change between the rehearsal and the window, so repeat them on the day. Every command is read-only except the test snapshot.

**On the source** (port-forward and `VAULT_TOKEN` as in §2):
```bash
vault status | grep -E 'Version|Sealed|HA Mode|Storage Type'        # 1.15.2, Sealed false, active, expected storage
vault token lookup-self | grep -E 'policies|ttl'                      # admin token still valid
oc get statefulset,pvc -n $NS                                         # PVCs present (your rollback)

# The freeze held: transit key versions equal the baseline
for k in $(vault list -format=json transit/keys | jq -r '.[]'); do
  echo "$k now=$(vault read -format=json transit/keys/$k | jq .data.latest_version) baseline=$(jq .data.latest_version baseline/transit_key_$k.json)"; done

# Policies unchanged and still parse on 2.2.2 (needs the 2.2.2 `vault` binary, e.g. on the VM)
mkdir -p recheck && for p in $(vault policy list); do vault policy read "$p" > "recheck/policy_$p.hcl"; done
for f in recheck/policy_*.hcl; do diff -q "$f" "baseline/$(basename "$f")"; vault policy fmt "$f" >/dev/null 2>&1 || echo "PARSE ERROR: $f"; done

# Audit devices: no exec bit in mode, no prefix, path exists on the VM
vault audit list -detailed -format=json | jq -r 'to_entries[] | select(.value.type=="file") | "\(.key) path=\(.value.options.file_path) mode=\(.value.options.mode // "default") prefix=\(.value.options.prefix // "-")"'

# Downstream tokens: still valid, TTL well above the window, renewable/periodic as recorded
for a in <accessor1> <accessor2> <accessor3>; do vault token lookup -accessor $a | grep -E 'policies|ttl|period|renewable|expire_time'; done

# Dry run of the snapshot: size, duration, and it opens with the 2.2.2 CLI
time oc exec -n $NS ${RELEASE}-0 -- sh -c 'VAULT_TOKEN=<token> vault operator raft snapshot save /tmp/test.snap'
oc cp $NS/${RELEASE}-0:/tmp/test.snap ./test.snap && vault operator raft snapshot inspect test.snap
```

**On the VM:**
```bash
vault version && rpm -q vault                                 # v2.2.2, and the right RPM
systemctl is-active vault; ls -A /opt/vault/data              # stopped and EMPTY (wiped after the rehearsal)
sudo -u vault vault operator diagnose -config=/etc/vault.d/vault.hcl -skip=storage

# Certificate: SAN, expiry, chain
openssl x509 -in /opt/vault/tls/vault.crt -noout -subject -enddate -ext subjectAltName
openssl verify -CAfile /opt/vault/tls/ca.pem /opt/vault/tls/vault.crt
ls -l /opt/vault/tls                                          # owned by vault, key mode 640

getent hosts vault-unseal.example.com                         # name resolves (to the VM after the switch)
sudo firewall-cmd --list-ports                                # 8200/tcp
chronyc tracking | grep -E 'Leap|System time'                 # synchronised
df -h /opt/vault /tmp /backup/vault                           # room for the snapshot and the restore
sudo dnf repolist                                             # Satellite still reachable
```

**From each downstream host** (and from inside the 1.18.1 UBI container), with Vault running on the VM during the rehearsal, and again after the cutover restore:
```bash
curl -sS --cacert <ca.pem> https://vault-unseal.example.com:8200/v1/sys/health -o /dev/null -w '%{http_code}\n'   # 200 (503 = still sealed)
```

Also confirm the unseal key holders are present, and that the first unseal on the VM is done with the **original** keys.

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
# re-export the baseline into ./after and compare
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

## 10. After cutover: monitoring and backups (single VM)

With Shamir seal, **every Vault restart or VM reboot needs a manual unseal**, so alert fast.

| Monitor | How | Alert on |
|---|---|---|
| Vault health | `GET https://vault-unseal.example.com:8200/v1/sys/health` | anything but `200` (`503` = sealed, `501` = uninitialised). Check it from outside the VM. |
| Metrics | `/v1/sys/metrics?format=prometheus` (enabled in §4) | `vault_core_unsealed == 0`, `vault_core_active == 0` |
| Downstream token TTL | `vault token lookup -accessor <accessor>` | remaining TTL below ~7 days (the token stays valid while downstream Vaults renew it) |
| Certificate expiry | `openssl x509 -enddate -noout -in /opt/vault/tls/vault.crt` | under 30 days |
| Disk | `/opt/vault/data` usage | over 80% |
| Time sync | `chronyc tracking` | offset or unsynchronised |
| Snapshot freshness | age of the newest file in the backup directory | older than one day + margin |

**Snapshots.** Use a token with `read` on `sys/storage/raft/snapshot` in `/etc/vault.d/snapshot.token` (mode 600), and a daily timer:

```bash
sudo tee /usr/local/sbin/vault-snapshot.sh >/dev/null <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
export VAULT_ADDR=https://127.0.0.1:8200 VAULT_CACERT=/opt/vault/tls/ca.pem VAULT_TOKEN="$(cat /etc/vault.d/snapshot.token)"
d=/backup/vault; out="$d/vault-unseal-$(date +%F-%H%M)-$(vault version | awk '{print $2}').snap"
vault operator raft snapshot save "$out" && sha256sum "$out" > "$out.sha256"
ls -1t "$d"/*.snap | tail -n +15 | xargs -r rm -f
EOF
sudo chmod 750 /usr/local/sbin/vault-snapshot.sh && sudo chown root:vault /usr/local/sbin/vault-snapshot.sh
sudo install -d -o vault -g vault -m 700 /backup/vault
printf '[Service]\nType=oneshot\nUser=vault\nExecStart=/usr/local/sbin/vault-snapshot.sh\n' | sudo tee /etc/systemd/system/vault-snapshot.service >/dev/null
printf '[Timer]\nOnCalendar=daily\nPersistent=true\n[Install]\nWantedBy=timers.target\n' | sudo tee /etc/systemd/system/vault-snapshot.timer >/dev/null
sudo systemctl daemon-reload && sudo systemctl enable --now vault-snapshot.timer
```

Copy the snapshots **off the VM** (they are useless if the VM is lost), and restore one on a scratch VM now and then. A snapshot should only be restored on the same or a newer Vault version.

**Soak and decommission.** After 2–4 weeks without problems: `helm uninstall $RELEASE -n $NS`, delete the PVCs and the route, and archive the final 1.15.2 snapshot, encrypted and labelled with its version. Then revoke the root token (`vault token revoke -self`), but keep a scoped admin token.

## Cutover checklist

```
[ ] Unseal keys + admin token available; downstream inventory done
[ ] §3 fixes applied on the source; baseline exported after them
[ ] Rehearsal passed (checks in §5); VM wiped; timings recorded
[ ] Freeze announced; unseal key holders present; downstream token TTLs OK
[ ] §5a checks re-run on the day, all clean
[ ] §4a: every downstream Vault (incl. the UBI container) trusts the new CA and the SAN matches the name it uses
[ ] Final snapshot taken, sha256 verified; old StatefulSet scaled to 0 (PVCs kept)
[ ] Restored on the VM, unsealed with ORIGINAL keys, logs clean
[ ] Baseline diff OK; every downstream token encrypts OK
[ ] DNS switched / downstream config updated; rolling restarts all auto-unsealed
[ ] Monitoring and snapshot timer live; first snapshot restored somewhere else
```
