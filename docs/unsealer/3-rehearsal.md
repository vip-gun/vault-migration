# Rehearse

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
