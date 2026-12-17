# Seal token (later)

!!! info "Not part of the first phase"
    Do this **after** the automated backups and the certificate replacement. Until then, keep using your current workaround when a token expires.

Each downstream Vault (TST, STG, PRD) uses a token to reach the Transit key on the unsealer. If that token expires, the Vault can't unseal at its next restart, and snapshots may fail too.

## Why it expires

A token created without `-period` gets the default TTL (32 days on a default Vault), and renewal can't pass its max TTL. Check the current one on the unsealer:

```bash
vault token lookup -accessor <accessor>      # period 0s, or an expire_time = it will expire
```

## The fix

Use a **periodic orphan token**, one per Vault. The Vault renews it itself (`disable_renewal = false`), and it only expires if renewal fails for the whole period.

```bash
vault token create -orphan -policy=autounseal -period=720h \
  -display-name=autounseal-tst -metadata=env=tst -field=token
```

- The `autounseal` policy needs only `update` on `transit/encrypt/<key>` and `transit/decrypt/<key>`. `renew-self` and `lookup-self` come from the `default` policy.
- Wrapping the token adds nothing when you create and use it on the same host. Skip `-wrap-ttl`.
- Don't log in as root for this. Use an admin token whose policy can create tokens for this role.

## Keep the token out of the ConfigMap

With the token in the `seal "transit"` stanza, anyone who can read ConfigMaps in the namespace can read it. The transit seal reads `VAULT_TOKEN` from the environment when `token` is missing, so:

1. Put the token in a Secret.
2. Inject it with the Helm chart value `server.extraSecretEnvironmentVars` (`envName: VAULT_TOKEN`, with the Secret name and key).
3. Remove the `token =` line from the config.

This needs a `helm upgrade`, so test it on TST first. `VAULT_TOKEN` inside the pod also affects `vault` commands run there, which then use the seal token. The `v` helper in the [review guide](../backup/review.md) sets the token explicitly, so it isn't affected.

## Rotate a token

The script creates a periodic token on the unsealer, stores it in a Secret on one cluster, and prints the accessor. It does **not** restart anything: you restart the pods yourself.

Run it where `vault` and `oc` are installed, with `VAULT_ADDR` set to the unsealer. Save it as `rotate-seal-token.sh`.

```bash
#!/usr/bin/env bash
# Creates a periodic seal token on the unsealer and stores it in a Secret on one cluster.
set -euo pipefail
for t in vault oc; do command -v "$t" >/dev/null || { echo "$t is required" >&2; exit 1; }; done
: "${VAULT_ADDR:?Set VAULT_ADDR to the unsealer address}"

read -r -p "Environment name (tst, stg or prd): " ENVNAME
[[ "$ENVNAME" =~ ^[a-z0-9-]+$ ]] || { echo "Bad name" >&2; exit 1; }
read -r -p "oc context of the $ENVNAME cluster: " CTX
read -r -p "Namespace of the $ENVNAME Vault: " NS
read -r -p "Secret name [vault-seal-token]: " SECRET; SECRET="${SECRET:-vault-seal-token}"
read -r -p "Period [720h]: " PERIOD; PERIOD="${PERIOD:-720h}"
read -r -s -p "Unsealer admin token: " VAULT_TOKEN; echo; export VAULT_TOKEN

OC=(oc --context "$CTX" -n "$NS")
"${OC[@]}" get statefulset >/dev/null          # stops early if the context or namespace is wrong
vault policy read autounseal >/dev/null        # stops early if the policy is missing

TOKEN="$(vault token create -orphan -policy=autounseal -period="$PERIOD" \
  -display-name="autounseal-$ENVNAME" -metadata=env="$ENVNAME" -field=token)"
ACCESSOR="$(VAULT_TOKEN="$TOKEN" vault read -field=accessor auth/token/lookup-self)"

printf '%s' "$TOKEN" | "${OC[@]}" create secret generic "$SECRET" \
  --from-file=VAULT_TOKEN=/dev/stdin --dry-run=client -o yaml | "${OC[@]}" apply -f -
unset TOKEN

echo "Secret $SECRET updated in $NS ($CTX). New token accessor: $ACCESSOR"
echo "Next: restart the pods, standby first, and check that each one unseals."
echo "Then revoke the old token:  vault token revoke -accessor <old-accessor>"
```

Then restart, one pod at a time:

```bash
oc get pod -n $NS -o wide                                   # find the active pod first
oc delete pod -n $NS <standby-pod>                          # the StatefulSet recreates it
oc exec -n $NS <standby-pod> -- vault status | grep -E 'Sealed|HA Mode'    # Sealed false
# repeat for the other standbys, then the active pod last
```

## Detect it before it expires

List one line per Vault in `/etc/vault-seal-tokens.txt` (`<name> <accessor>`), and run the check from a timer on the unsealer or the VM. It writes a Prometheus textfile metric. Alert when `period` is 0 or the TTL is under 14 days.

```bash
#!/usr/bin/env bash
# Writes the TTL and period of each seal token as Prometheus metrics.
set -euo pipefail
: "${VAULT_ADDR:?}" "${VAULT_TOKEN:?}"
LIST="${1:-/etc/vault-seal-tokens.txt}"
OUT="${2:-/var/lib/node_exporter/textfile/vault_seal_tokens.prom}"
TMP="$(mktemp)"
{
  echo "# TYPE vault_seal_token_ttl_seconds gauge"
  echo "# TYPE vault_seal_token_period_seconds gauge"
  while read -r name accessor; do
    [[ -z "${name:-}" || "$name" == \#* ]] && continue
    ttl="$(vault write -field=ttl auth/token/lookup-accessor accessor="$accessor" 2>/dev/null || echo -1)"
    period="$(vault write -field=period auth/token/lookup-accessor accessor="$accessor" 2>/dev/null || echo 0)"
    echo "vault_seal_token_ttl_seconds{name=\"$name\"} $ttl"
    echo "vault_seal_token_period_seconds{name=\"$name\"} $period"
  done < "$LIST"
} > "$TMP"
mv "$TMP" "$OUT"
```

A TTL of `-1` means the lookup failed: the token is gone or expired. Alert on it.

!!! note "Status"
    Tested on a Vault 1.15.2 container: token creation, renewal, transit encrypt and decrypt, both scripts (with a stand-in for `oc`, which confirmed the token goes through stdin and never appears in the arguments), and the metrics output. Not run against a cluster: the real `oc` calls, the pod restarts and the Helm change.
