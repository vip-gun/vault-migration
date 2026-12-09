# Certificates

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
