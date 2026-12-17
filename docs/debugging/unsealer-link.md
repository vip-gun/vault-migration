# Check the unsealer link

Each Vault reaches the unsealer through its `seal "transit"` stanza. Run these checks per Vault (TST, STG, PRD), from its own cluster. They are read-only. Before the unsealer migration, repeat them against the **new VM address**.

## 1. Find what the Vault is configured to use

```bash
oc get cm -n $NS -o yaml | grep -n -A12 'seal "transit"'
# note: address, key_name, mount_path, tls_ca_cert, tls_client_cert, tls_skip_verify, tls_server_name
oc exec -n $NS $POD -- env | grep -E 'VAULT_TOKEN|VAULT_CACERT'      # token source, if set by an env var
```

## 2. Can the pod reach the unsealer, and does it trust it?

```bash
oc exec -n $NS $POD -- vault status -address=https://<unsealer-address>:8200
```

| Result | Meaning |
|---|---|
| Prints `Seal Type`, `Initialized true` | Network and TLS are fine. |
| `connection timed out` | Network: a firewall or NetworkPolicy drops the traffic, or the egress IP isn't allowed. |
| `connection refused` | The host answered but nothing listens on that port. Check the port first (a Route listens on 443, not 8200), then that the unsealer pod is running (`oc get pods`), then `oc get svc,route` on its cluster. |
| `certificate signed by unknown authority` | Network is fine, trust is missing. Add the CA with `-ca-cert=/path/ca.pem` to test: it is the file `tls_ca_cert` points to. |
| `certificate is valid for ..., not ...` | The address isn't in the certificate's SANs. |

If the output shows an expired chain, that is the sub CA problem itself.

## 3. Does the Vault's token still work?

The `token` in the seal stanza is the token itself. Look it up with itself on the unsealer (log in to that cluster first). The token is typed hidden, so it stays out of your shell history:

```bash
printf 'Seal token: '; read -rs SEALTOK; echo
printf '%s' "$SEALTOK" | oc exec -i -n <unsealer-ns> <unsealer-pod> -- \
  sh -c 'VAULT_TOKEN="$(cat)" vault token lookup' |
  grep -E 'accessor|display_name|policies|ttl|expire_time|renewable|period|explicit_max_ttl|orphan'
unset SEALTOK
vault read transit/keys/<key_name>               # run with an admin token: check latest_version
```

| Field | Meaning |
|---|---|
| `period` set | Periodic token that renews forever. This is the safe setup. |
| No `period`, but `expire_time` or `explicit_max_ttl` set | It expires even with `disable_renewal=false`, because renewal can't extend a max TTL. Replace it. |
| `renewable false` | It can't be renewed. Replace it. |

The `token` line in the seal stanza sits in a ConfigMap, readable by anyone who can read ConfigMaps in that namespace. Moving it to a Secret and the `VAULT_TOKEN` environment variable is a good change to make during the upgrades.

## 4. Record

| Vault | Address used | Reachable | TLS trusted | Token ttl |
|---|---|---|---|---|
| TST | | | | |
| STG | | | | |
| PRD | | | | |
