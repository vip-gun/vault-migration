# Certificate requirements and issuing

If a downstream Vault rejects the VM's certificate, it **can't auto-unseal**. So this is a blocker, not a detail.

**What the VM needs**

| Item | Requirement |
|---|---|
| Server cert and key | Issued by your internal CA, in `/opt/vault/tls/vault.crt` and `vault.key`, owned by `vault`, key mode 640 |
| `vault.crt` content | The **full chain**: leaf first, then any intermediates |
| SAN | See [SANs per Vault](#sans-per-vault). The exact name the downstream Vaults use (`vault-unseal.example.com`, or the old Route hostname if you reuse it, DNS Option 1 in §8). Add the VM's short name and IP too. |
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

## Certificate contents (all four Vaults)

| Item | Value |
|---|---|
| **CN** | The primary DNS name, the same as the first DNS SAN, up to 64 characters. Vault and other Go clients check the SAN and ignore the CN, so the CN is for people and the CA's records. |
| **SAN** | Every name a client or a pod uses, see below. A name missing from the SAN fails verification. |
| Key | RSA 2048 or 3072 (up to 8192), or ECDSA P-256. Generate it on your side, so the key never travels. |
| Signature | SHA-256 or stronger |
| Key usage | `digitalSignature, keyEncipherment` (RSA) or `digitalSignature` (ECDSA) |
| Extended key usage | `serverAuth`. Add `clientAuth` only if the same certificate is used as a client certificate (mutual TLS, `tls_client_cert`). |
| Basic constraints | `CA:FALSE` |
| Validity | Per your CA policy, one you can renew in time |
| What you receive | A Base-64 (PEM) certificate and the issuing chain: intermediate CA first, then the root only if you want it in `ca.pem` |

**Microsoft CA:** use a template based on *Web Server*, set to **Supply in the request** for the subject name, so the CN and SANs come from your CSR. The key doesn't need to be exportable, because you generate it. Ask the PKI team to confirm the CA honours the SANs of the CSR, and check the issued certificate (below), because a CA that ignores them returns a certificate without the extra names. If you get a PFX, convert it with the [PFX script](pfx-convert.md).

## SANs per Vault

**TST, STG and PRD** (replace `<ns>`, `<release>`, `<sts>`):

| SAN | Why |
|---|---|
| DNS: the name clients use (the Route host, or the public name) | External clients |
| DNS: `<release>-active.<ns>.svc` and `<release>-active.<ns>.svc.cluster.local` | The backup job and in-cluster clients, always the leader |
| DNS: `<release>.<ns>.svc` and `<release>.<ns>.svc.cluster.local` | In-cluster clients |
| DNS: `*.<release>-internal.<ns>.svc.cluster.local` (or the three pod names, if the CA refuses wildcards) | Pod names for Raft retry-join and standby redirects, when `api_addr` and `leader_api_addr` use DNS names |
| DNS: `localhost`, IP: `127.0.0.1` | Commands run inside the pod |

Pod IPs can't go in the SAN because they change. Set `api_addr` to a DNS name instead ([Raft snapshot errors](../debugging/snapshot-errors.md)). Use the full `...svc.cluster.local` form for pod names in the config, because OpenSSL's `-checkhost` rejects a short wildcard such as `*.<release>-internal`.

**Unsealer VM:**

| SAN | Why |
|---|---|
| DNS: the host in the `address` of each Vault's seal stanza (`vault-unseal.example.com`, or the Route host if you reuse it) | The three downstream Vaults |
| DNS: the VM's FQDN and short name | Admin and monitoring |
| IP: the VM's address (optional), `127.0.0.1` | Probes and the local CLI |

**Read the real values** (and keep every name the current certificate has):

```bash
oc_v get route -o jsonpath='{range .items[*]}{.spec.host}{"\n"}{end}'        # Route hosts
oc_v get svc -o name                                                         # service names: -active, -internal
oc_v get statefulset "$STS" -o jsonpath='{.spec.serviceName}{"\n"}'            # the headless service
oc_v get cm -o yaml | grep -E 'api_addr|cluster_addr|leader_api_addr|tls_.*_file'   # names the config uses
oc_v get secret -o name | grep -i tls                                        # the Secret that holds the certificate
# The SANs of the certificate in use today (replace <secret> and the key name):
oc_v get secret <secret> -o jsonpath='{.data.vault\.crt}' | base64 -d | openssl x509 -noout -subject -ext subjectAltName
```

## Request the certificate

Generate the key and the CSR on your workstation or the VM, one pair per Vault. Save this as `tst.cnf` and edit the names (tested with OpenSSL 3):

```ini
[req]
prompt = no
default_md = sha256
distinguished_name = dn
req_extensions = ext
[dn]
CN = vault-tst.example.com
O = <organisation>
[ext]
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt
[alt]
DNS.1 = vault-tst.example.com
DNS.2 = <release>-active.<ns>.svc
DNS.3 = <release>-active.<ns>.svc.cluster.local
DNS.4 = <release>.<ns>.svc
DNS.5 = <release>.<ns>.svc.cluster.local
DNS.6 = *.<release>-internal.<ns>.svc.cluster.local
DNS.7 = localhost
IP.1 = 127.0.0.1
```

```bash
umask 077
openssl req -new -newkey rsa:3072 -nodes -keyout tst.key -out tst.csr -config tst.cnf
openssl req -in tst.csr -noout -subject                                   # CN
openssl req -in tst.csr -noout -text | sed -n '/Requested Extensions/,/Signature Algorithm/p'   # SAN, usages
```

Send `tst.csr` to the PKI team, and keep `tst.key` private, outside the repository. For ECDSA, use `-newkey ec -pkeyopt ec_paramgen_curve:prime256v1` and `keyUsage = digitalSignature`.

## Check the certificate you receive

```bash
openssl x509 -in tst.crt -noout -subject -enddate -ext subjectAltName,keyUsage,extendedKeyUsage,basicConstraints
for n in vault-tst.example.com <release>-active.<ns>.svc <release>-0.<release>-internal.<ns>.svc.cluster.local; do
  openssl x509 -in tst.crt -noout -checkhost "$n"; done                    # every name you use must say "does match"
openssl x509 -in tst.crt -noout -checkip 127.0.0.1
diff <(openssl x509 -in tst.crt -noout -pubkey) <(openssl pkey -in tst.key -pubout) && echo "key matches"
```

Then follow [Renewal](renewal.md) for the rollout order.
