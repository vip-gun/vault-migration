# Operate and decommission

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
