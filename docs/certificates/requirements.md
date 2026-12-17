# Certificate requirements and issuing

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

**Check before the migration**

What each Vault trusts today, what the unsealer presents, and whether the chain verifies are the [Pre-checks](../plan/checks.md) (steps 1 and 2). For what depends on the sub CA, and the rollout order, see [Renewal](renewal.md). If the source listener uses mutual TLS, replicate `tls_require_and_verify_client_cert` on the VM:

```bash
oc_v get cm -o yaml | grep -E 'tls_require_and_verify_client_cert|tls_client_ca_file'
```

**Verify on the VM** (the same checks run again in [Rehearse, §5a](../unsealer/3-rehearsal.md)):

```bash
openssl x509 -in /opt/vault/tls/vault.crt -noout -subject -enddate -ext subjectAltName
openssl verify -CAfile /opt/vault/tls/ca.pem /opt/vault/tls/vault.crt
curl --cacert ca.pem https://vault-unseal.example.com:8200/v1/sys/health -o /dev/null -w '%{http_code}\n'   # from each downstream host
```

**Renewing:** replace the files, then `sudo systemctl reload vault`. This sends SIGHUP, reloads the certificate and does **not** seal Vault. Don't `restart`: that seals it and needs a manual unseal. Alert on expiry under 30 days (§10). Vault's internal cluster certificates need nothing from you.

## SANs for the three OpenShift Vaults

The certificate of TST, STG and PRD should list every name a client or a pod uses:

- the public name (or the Route host) that clients use
- `vault-active.<namespace>.svc` and `vault.<namespace>.svc`, so in-cluster jobs such as the backup CronJob verify TLS and always reach the leader
- the pod DNS names (`<release>-0.<release>-internal`, and so on), so Raft retry-join and standby redirects verify when `api_addr` uses a DNS name instead of the pod IP ([Raft snapshot errors](../debugging/snapshot-errors.md))
- `127.0.0.1` for commands run inside the pod
