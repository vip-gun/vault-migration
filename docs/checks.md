# Pre-checks per Vault

Six checks to run on **each** downstream Vault (TST first, then STG, PRD), before the backups and the certificate work. All of them are read-only except step 6, which creates a backup file. Record the results in the table at the end.

!!! warning "Keep the output private"
    Several steps touch tokens and configuration that contain secrets. Work in a private folder **outside this repository**, and never paste raw `token` lines.

## 0. Setup

One shell per Vault. Replace the placeholders.

```bash
export ENVNAME=tst                  # tst, stg or prd
export CTX=<vault-cluster-context>  # oc config get-contexts
export NS=<vault-namespace>
export RELEASE=<helm-release>       # helm --kube-context $CTX list -n $NS
export STS=<statefulset-name>       # oc --context $CTX -n $NS get statefulset
export UCTX=<unsealer-cluster-context>
export UNS=<unsealer-namespace>
export UPOD=<unsealer-pod>          # a running, unsealed unsealer pod

BK=~/vault-checks-$ENVNAME-$(date +%F); mkdir -p "$BK" && chmod 700 "$BK" && cd "$BK"; umask 077

oc_v() { oc --context "$CTX" -n "$NS" "$@"; }       # the Vault cluster
oc_u() { oc --context "$UCTX" -n "$UNS" "$@"; }     # the unsealer cluster

printf 'Vault admin token (this Vault): '; read -rs VAULT_TOKEN; echo
printf 'Unsealer admin token: ';          read -rs UTOKEN; echo

# Run the vault CLI inside a pod. Tokens go through stdin, not the command line.
v() { printf '%s' "$VAULT_TOKEN" | oc_v exec -i "$POD" -- sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }
u() { printf '%s' "$UTOKEN" | oc_u exec -i "$UPOD" -- sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }
```

Set `POD` after step 5 (it needs the active pod). At the end: `unset VAULT_TOKEN UTOKEN; unset -f v u oc_v oc_u`.

## 1. Seal address and port

Does the Vault point at an address the unsealer answers on?

```bash
# The seal stanza, with the token masked
oc_v get cm -o yaml | grep -A14 'seal "transit"' | sed -E 's/(token *= *").*"/\1***"/'

# Pull out the address, then ask the unsealer from inside a Vault pod
ADDR=$(oc_v get cm -o yaml | awk '/seal "transit"/{f=1} f && /^ *address *=/{print; exit}' | sed -E 's/.*"([^"]+)".*/\1/')
echo "$ADDR"
oc_v exec "${STS}-0" -- vault status -address="$ADDR" | grep -E 'Seal Type|Initialized|Sealed'
```

**Good:** `Initialized true`, and the port in `$ADDR` matches the one that answers (443 for a Route). A `connection refused` means the wrong port or a stopped unsealer: see [Check the unsealer link](debugging/unsealer-link.md).

## 2. TLS trust

Which CA does the Vault use to trust the unsealer, and what does it contain?

```bash
# tls_* lines in the stanza (none = it falls back to VAULT_CACERT, then the system CAs)
oc_v get cm -o yaml | grep -A14 'seal "transit"' | grep -E 'tls_' || echo "no tls_* settings"

# The CA bundle the pod uses
CA=$(oc_v exec "${STS}-0" -- sh -c 'echo $VAULT_CACERT'); echo "$CA"
oc_v exec "${STS}-0" -- cat "$CA" > ca-bundle.pem

# What is in it, with end dates
awk -v d="$PWD" '/BEGIN CERT/{n++} {print > (d "/ca-" n ".pem")}' ca-bundle.pem
for f in ca-[0-9]*.pem; do echo "== $f"; openssl x509 -in "$f" -noout -subject -issuer -enddate; done

# Does the chain the unsealer presents verify with that bundle?
HOST=$(echo "$ADDR" | sed -E 's#https?://([^:/]+).*#\1#'); PORT=$(echo "$ADDR" | sed -nE 's#.*:([0-9]+).*#\1#p'); PORT=${PORT:-443}
echo | openssl s_client -connect "$HOST:$PORT" -servername "$HOST" -CAfile ca-bundle.pem 2>&1 | grep -E 'Verify return code|subject=|issuer='
```

**Good:** `Verify return code: 0 (ok)`. Note which certificates are in the bundle (the root and the old sub CA) and their end dates.

## 3. Seal token

Does the token the Vault uses still work, and when does it expire? The token is read from the ConfigMap and sent to the unsealer through stdin. It is never printed.

```bash
oc_v get cm -o yaml |
  awk '/seal "transit"/{f=1} f && /^ *token *=/{print; exit}' |
  sed -E 's/.*"([^"]+)".*/\1/' |
  oc_u exec -i "$UPOD" -- sh -c 'VAULT_TOKEN="$(cat)" vault token lookup' |
  grep -E 'accessor|display_name|policies|ttl|expire_time|renewable|period|explicit_max_ttl|orphan'
```

If it prints nothing, type the token hidden instead:

```bash
printf 'Seal token: '; read -rs T; echo
printf '%s' "$T" | oc_u exec -i "$UPOD" -- sh -c 'VAULT_TOKEN="$(cat)" vault token lookup' | grep -E 'accessor|policies|ttl|expire_time|renewable|period|explicit_max_ttl'
unset T
```

| Result | Meaning |
|---|---|
| `period` set | Safe, it renews forever. |
| No `period`, `expire_time` set | It expires on that date. Write the date down. |
| `renewable false` | It can't be renewed. |
| `permission denied` or `bad token` | It has already expired. |

More: [Seal token](debugging/seal-token.md).

## 4. Transit key and policy

Is the key this Vault uses present and usable on the unsealer?

```bash
KEY=autounseal                              # key_name from step 1
u read "transit/keys/$KEY" | grep -E 'type|latest_version|min_decryption_version|deletion_allowed'
u policy read autounseal
```

**Good:** the key exists, `deletion_allowed false`, and the policy allows only `update` on `transit/encrypt/<key>` and `transit/decrypt/<key>`.

## 5. Deployment, HA and the active pod

```bash
helm --kube-context "$CTX" list -n "$NS"                     | tee helm-release.txt
helm --kube-context "$CTX" history "$RELEASE" -n "$NS"       | tee helm-history.txt
helm --kube-context "$CTX" get values "$RELEASE" -n "$NS" -a > helm-values.yaml    # SENSITIVE: may contain the token
helm --kube-context "$CTX" get manifest "$RELEASE" -n "$NS"   > helm-manifest.yaml

oc_v get statefulset "$STS" -o jsonpath='replicas={.spec.replicas} updateStrategy={.spec.updateStrategy.type} image={.spec.template.spec.containers[0].image}{"\n"}' | tee statefulset.txt
oc_v get pod -o wide | tee pods.txt

for p in $(oc_v get pod -o name | grep "/${STS}-[0-9]"); do
  echo "== $p"; oc_v exec "${p#pod/}" -- vault status | grep -E 'Version|Sealed|Storage Type|Seal Type|HA Mode|Active Node'
done | tee vault-status.txt

oc_v get pod -l vault-active=true -o name        # the active pod, when service registration is enabled
export POD=<active-pod-name>                     # from the line above, or the pod that says "HA Mode active"
v operator raft list-peers | tee raft-peers.txt
```

Write down: the chart version and the release name, whether replicas is 1 or more, and the update strategy (`OnDelete` means pods change only when you delete them). If `helm list` doesn't show the release, it wasn't installed with Helm, and you can't use `helm upgrade` on it.

## 6. Manual backup

Back up the **active** pod (`POD` from step 5). This is also your first test of the backup procedure.

```bash
SNAP=vault-$ENVNAME-$(date +%F-%H%M).snap
v operator raft snapshot save /tmp/backup.snap
oc_v exec "$POD" -- cat /tmp/backup.snap > "$SNAP"
oc_v exec "$POD" -- sha256sum /tmp/backup.snap          # compare with the next line
shasum -a 256 "$SNAP" | tee "$SNAP.sha256"              # Linux: sha256sum
oc_v exec "$POD" -- rm -f /tmp/backup.snap
ls -lh "$SNAP"
```

**Good:** the two hashes are identical and the file isn't empty. Then encrypt and store it off the cluster as in [Back up](backup/backup.md) (step B5). Errors: [Raft snapshot errors](debugging/snapshot-errors.md).

## Results

| Check | TST | STG | PRD |
|---|---|---|---|
| 1. Seal address, port | | | |
| 2. TLS trust, CA bundle contents and end dates | | | |
| 3. Seal token: `period` / `expire_time` | | | |
| 4. Transit key and policy | | | |
| 5. Chart version, replicas, update strategy, active pod | | | |
| 6. Backup taken, hashes match | | | |
