# Pre-checks per Vault

Six checks to run on **each** downstream Vault (TST first, then STG, PRD), before the backups and the certificate work. They are read-only, except step 6, which creates a backup file. Record the results in the table at the end.

This page also holds the **setup shell** (step 0) used by every other command page: [Review](../backups/review.md), [Back up](../backups/backup.md), [Certificate renewal](../certificates/renewal.md) and the [Debugging](../debugging/index.md) pages.

!!! warning "Keep the output private"
    Several steps touch tokens and configuration that contain secrets. Work in a private folder **outside this repository**, and never paste raw `token` lines.

## 0. Setup

**Before you start**

- [ ] `oc` logged in to both clusters as admin, plus `helm` and `jq` on your machine
- [ ] A Vault **admin token** for this Vault and one for the unsealer
- [ ] The **unseal or recovery key holders** are known and reachable. A backup is useless without them.

One shell (bash or zsh) per Vault. Replace the placeholders.

```bash
export ENVNAME=tst                  # tst, stg or prd
export CTX=<vault-cluster-context>  # oc config get-contexts
export NS=<vault-namespace>
export RELEASE=<helm-release>       # helm --kube-context $CTX list -n $NS
export STS=<statefulset-name>       # oc --context $CTX -n $NS get statefulset
export UCTX=<unsealer-cluster-context>
export UNS=<unsealer-namespace>
export UPOD=<unsealer-pod>          # a running, unsealed unsealer pod

oc --context "$CTX"  whoami --show-server       # confirm both are the clusters you expect
oc --context "$UCTX" whoami --show-server

BK=~/vault-checks-$ENVNAME-$(date +%F); mkdir -p "$BK" && chmod 700 "$BK" && cd "$BK"; umask 077

oc_v()   { oc --context "$CTX" -n "$NS" "$@"; }                      # the Vault cluster
oc_u()   { oc --context "$UCTX" -n "$UNS" "$@"; }                    # the unsealer cluster
helm_v() { helm --kube-context "$CTX" --namespace "$NS" "$@"; }

printf 'Vault admin token (this Vault): '; read -rs VAULT_TOKEN; echo
printf 'Unsealer admin token: ';          read -rs UTOKEN; echo

# Run the vault CLI inside a pod. Tokens go through stdin, not the command line.
v() { printf '%s' "$VAULT_TOKEN" | oc_v exec -i "$POD" -- sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }
u() { printf '%s' "$UTOKEN" | oc_u exec -i "$UPOD" -- sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }
```

`POD` is set in step 5 (it must be the active pod). At the end: `unset VAULT_TOKEN UTOKEN; unset -f v u oc_v oc_u helm_v`.

For the unsealer itself (goal 3), set `CTX`, `NS` and `STS` to the unsealer's values.

If `v` fails with a certificate error, the pod's `VAULT_ADDR` or `VAULT_CACERT` doesn't match its listener: `oc_v exec "$POD" -- env | grep VAULT`.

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

| Result | Meaning |
|---|---|
| `Initialized true` | Network and TLS are fine. The port in `$ADDR` is the one that answers (443 for a Route). |
| `connection timed out` | A firewall or NetworkPolicy drops the traffic, or the egress IP isn't allowed. |
| `connection refused` | The host answered but nothing listens on that port. Check the port first (a Route listens on 443, not 8200), then that the unsealer pod runs (`oc_u get pods`), then `oc_u get svc,route`. |
| `certificate signed by unknown authority` | The network is fine, trust is missing (step 2). |
| `certificate is valid for ..., not ...` | The address isn't in the certificate's SANs. |

Before the unsealer migration, repeat this step with the **new VM address**, from each cluster.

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

Why this happens and how to fix it: [Seal token](../debugging/seal-token.md).

## 4. Transit key and policy

Is the key this Vault uses present and usable on the unsealer?

```bash
KEY=autounseal                              # key_name from step 1
u read "transit/keys/$KEY" | grep -E 'type|latest_version|min_decryption_version|deletion_allowed'
u policy read autounseal
```

**Good:** the key exists, `deletion_allowed false`, and the policy allows only `update` on `transit/encrypt/<key>` and `transit/decrypt/<key>`.

## 5. Deployment, HA and the active pod

Run steps **A1 and A2** of [Review the source](../backups/review.md). Then set the active pod, which every later command needs:

```bash
export POD=<active-pod-name>      # the pod that says "HA Mode active" in A2
```

Write down: the chart version and release name, whether replicas is 1 or more, the update strategy (`OnDelete` means pods change only when you delete them), and whether `helm list` shows the release at all. If it doesn't, the Vault wasn't installed with Helm and you can't `helm upgrade` it.

## 6. Manual backup

Run step **B2** of [Back up](../backups/backup.md) on the active pod. This is also your first test of the backup procedure. Then encrypt and store the file as in **B5**. If it fails: [Raft snapshot errors](../debugging/snapshot-errors.md).

## Results

| Check | TST | STG | PRD |
|---|---|---|---|
| 1. Seal address, port | | | |
| 2. TLS trust, CA bundle contents and end dates | | | |
| 3. Seal token: `period` / `expire_time` | | | |
| 4. Transit key and policy | | | |
| 5. Chart version, replicas, update strategy, active pod | | | |
| 6. Backup taken, hashes match | | | |
