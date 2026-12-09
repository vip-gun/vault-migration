---
title: Review and backup
nav_order: 3
---

# Review and back up the Vault instance on OpenShift (Helm deployment)

Work through Part A (review, read-only), then Part B (backup). Related: [migration.md](migration.md).

## Before you start

- [ ] `oc` logged in as cluster admin, plus `helm` and `jq` on your machine
- [ ] A Vault **root or admin token**
- [ ] The **unseal key holders** are known and reachable. A backup is useless without the original unseal keys.

Run everything from **one shell** (bash or zsh), in a private folder **outside any git repository**:

```bash
oc whoami && oc whoami --show-server        # confirm you are on the right cluster
export NS=<vault-namespace>
export RELEASE=<helm-release>               # helm list -n $NS
oc get statefulset -n $NS                   # the StatefulSet name is not always the release name
export STS=<statefulset-name>
export POD=${STS}-0

BK=~/vault-backup-$(date +%F); mkdir -p "$BK" && chmod 700 "$BK" && cd "$BK"
umask 077

printf 'Vault token: '; read -rs VAULT_TOKEN; echo       # typed, not stored in shell history

# Runs the vault CLI inside the pod. The token goes through stdin, not the command line.
v() { printf '%s' "$VAULT_TOKEN" | oc exec -i -n "$NS" "$POD" -- sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }
```

If `v` fails with a certificate error, the pod's `VAULT_ADDR` or `VAULT_CACERT` doesn't match its listener. Check with `oc exec -n $NS $POD -- env | grep VAULT`.

---

## Part A: Review (read-only)

### A1. Deployment

```bash
helm list -n $NS                                         | tee helm-release.txt
helm history $RELEASE -n $NS                             | tee helm-history.txt
helm get values $RELEASE -n $NS -a                       > helm-values.yaml
helm get manifest $RELEASE -n $NS                        > helm-manifest.yaml
oc get statefulset,pod,svc,route,cm,pvc -n $NS -o wide   | tee k8s-objects.txt
oc get statefulset $STS -n $NS -o jsonpath='{.spec.replicas}{"\n"}{.spec.template.spec.containers[0].image}{"\n"}' | tee replicas-image.txt
oc get pvc -n $NS -o custom-columns=NAME:.metadata.name,SIZE:.status.capacity.storage,CLASS:.spec.storageClassName
```

Also check whether something else manages the deployment (Argo CD, an operator, a pipeline). It could undo a scale-down later.

### A2. Status, version, storage and seal

```bash
for p in $(oc get pod -n $NS -o name | grep "/${STS}-[0-9]"); do
  echo "== $p"; oc exec -n $NS ${p#pod/} -- vault status; done | tee vault-status.txt
```

| Field | Expected / meaning |
|---|---|
| `Version` | `1.15.2` |
| `Sealed` | `false` (a sealed Vault can't be reviewed or snapshotted) |
| `Storage Type` | `raft` → backup **B2**. `file` → backup **B3**. |
| `Seal Type` | `shamir` expected. A KMS seal means the same seal stanza and KMS access are needed to restore. |
| `HA Mode` | With several pods, set `POD` to the **active** one: `export POD=<active-pod>` |

Check the token, and for Raft the peers:

```bash
v token lookup | grep -E 'display_name|policies|ttl'
v operator raft list-peers | tee raft-peers.txt          # raft only
oc get cm -n $NS -o yaml | grep -nE 'storage "|path *=|seal "|tls_|plugin_directory|audit' | tee config-lines.txt
```

### A3. Vault content (also your baseline for after a restore)

```bash
v secrets list -detailed -format=json > secrets.json
v auth list -detailed -format=json    > auth.json
v audit list -detailed -format=json   > audit.json
v policy list                         > policies.txt
for p in $(v policy list | grep -vx root); do v policy read "$p" > "policy_$p.hcl"; done   # root has no document
v plugin list -format=json            > plugins.json

jq -r 'to_entries[] | "\(.key)  \(.value.type)"' secrets.json auth.json

# Transit keys, for every transit mount
for m in $(jq -r 'to_entries[] | select(.value.type=="transit") | .key' secrets.json); do
  m=${m%/}
  for k in $(v list -format=json $m/keys | jq -r '.[]'); do
    v read -format=json $m/keys/$k > "transit_key_${m//\//_}_$k.json"
    jq -r --arg n "$m/$k" '"\($n) latest_version=\(.data.latest_version) min_decrypt=\(.data.min_decryption_version) type=\(.data.type)"' "transit_key_${m//\//_}_$k.json"
  done
done | tee transit-summary.txt
```

### A4. Tokens (find the ones the downstream Vaults use)

```bash
for a in $(v list -format=json auth/token/accessors | jq -r '.[]'); do
  v token lookup -format=json -accessor "$a" 2>/dev/null |
    jq -r '.data | [.accessor, .display_name, (.policies|join(",")), "ttl=\(.ttl)", "period=\(.period // 0)", "renewable=\(.renewable)", "orphan=\(.orphan)"] | @tsv'
done | tee tokens.tsv
```

Identify the three downstream tokens (Vault 1.15.2, 1.16.3 and 1.18.1-ubi) by their policies. Match them against each downstream `seal "transit"` stanza. A TTL near zero is a problem to fix before any maintenance. Periodic tokens are ideal.

### A5. Things that would break after a move or upgrade

```bash
# File audit devices: no executable bit in mode, no prefix
jq -r 'to_entries[] | select(.value.type=="file") | "\(.key) path=\(.value.options.file_path) mode=\(.value.options.mode // "default") prefix=\(.value.options.prefix // "-")"' audit.json

# Policies using deny or templates (review them)
grep -lE '"deny"|\{\{' policy_*.hcl

# Auth methods and plugins that depend on the cluster or on custom binaries
jq -r '.[] | .type' auth.json
```

Duplicate attributes in policies are rejected by 2.2.2. Check with a 2.2.2 `vault` binary (on the VM or your machine). `policy fmt` rewrites the file it is given, so run it on copies:

```bash
mkdir -p fmt-check && cp policy_*.hcl fmt-check/
for f in fmt-check/*.hcl; do vault policy fmt "$f" >/dev/null 2>&1 || echo "PARSE ERROR: $f"; done
```

The built-in `default` policy uses `{{...}}` templates, so it appears in the `grep` above. That is expected. See runbook §3.

### A6. Record the result

| Item | Value |
|---|---|
| Cluster / namespace / StatefulSet | |
| Vault version / image | |
| Storage type / seal type | |
| Replicas / active pod | |
| Unseal threshold and key holders | |
| Transit mount(s) and key(s) | |
| Downstream token accessors | |
| Audit devices / plugins / other issues | |

**Stop here** if you don't have the unseal keys, Vault is sealed, or a downstream token is about to expire.

---

## Part B: Backup

### B1. Save the Kubernetes side (both storage types)

```bash
oc get statefulset,svc,route,cm,serviceaccount,rolebinding,pvc -n $NS -o yaml > k8s-resources.yaml
oc get secret -n $NS -o yaml > k8s-secrets.yaml        # SENSITIVE: TLS keys and tokens
```

### B2. Raft storage: snapshot (no downtime)

`POD` must be the active pod (A2).

```bash
SNAP=vault-1.15.2-$(date +%F-%H%M).snap
v operator raft snapshot save /tmp/backup.snap
oc exec -n $NS $POD -- cat /tmp/backup.snap > "$SNAP"
oc exec -n $NS $POD -- sha256sum /tmp/backup.snap      # compare with the next line
shasum -a 256 "$SNAP" | tee "$SNAP.sha256"             # Linux: sha256sum
oc exec -n $NS $POD -- rm -f /tmp/backup.snap
```

The two hashes must be identical and the file must not be empty (`ls -lh "$SNAP"`). The 1.15.2 CLI can't inspect a snapshot. With a newer CLI: `vault operator raft snapshot inspect "$SNAP"`.

Skip to **B4**.

### B3. `file` storage: cold copy (causes downtime)

While Vault is down, downstream Vaults that restart **can't unseal**. Agree a window, and have the unseal key holders present.

```bash
REPLICAS=$(oc get statefulset $STS -n $NS -o jsonpath='{.spec.replicas}')
IMAGE=$(oc get statefulset $STS -n $NS -o jsonpath='{.spec.template.spec.containers[0].image}')
PVC=data-${STS}-0                      # confirm with: oc get pvc -n $NS
oc scale statefulset/$STS -n $NS --replicas=0
oc wait -n $NS --for=delete pod/$POD --timeout=180s

cat <<EOF | oc apply -n $NS -f -
apiVersion: v1
kind: Pod
metadata:
  name: vault-pvc-reader
spec:
  restartPolicy: Never
  containers:
    - name: reader
      image: $IMAGE
      command: ["sleep", "3600"]
      volumeMounts:
        - { name: data, mountPath: /vault/data, readOnly: true }
  volumes:
    - name: data
      persistentVolumeClaim: { claimName: $PVC, readOnly: true }
EOF
oc wait -n $NS --for=condition=Ready pod/vault-pvc-reader --timeout=180s

TAR=vault-1.15.2-filedata-$(date +%F-%H%M).tgz
oc exec -n $NS vault-pvc-reader -- tar czf - -C /vault/data . > "$TAR"
tar tzf "$TAR" | head && shasum -a 256 "$TAR" | tee "$TAR.sha256"
oc delete pod vault-pvc-reader -n $NS
```

If `tar` reports *permission denied*, give the reader pod the same `securityContext` as the StatefulSet.

**Then choose:**
- **Normal backup:** start Vault again and **unseal** it:
  ```bash
  oc scale statefulset/$STS -n $NS --replicas=$REPLICAS
  oc exec -it -n $NS $POD -- vault operator unseal      # repeat with enough key shares
  v status
  ```
- **Final backup for the migration cutover:** leave it scaled to 0, and keep the PVCs.

### B4. Optional extra: volume snapshot

Only if your storage supports CSI snapshots (`oc get volumesnapshotclass`). It is an extra safety net, not a replacement for B2 or B3.

```bash
cat <<EOF | oc apply -n $NS -f -
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata:
  name: vault-data-$(date +%Y%m%d-%H%M)
spec:
  volumeSnapshotClassName: <class>
  source:
    persistentVolumeClaimName: data-${STS}-0
EOF
oc get volumesnapshot -n $NS          # wait for READYTOUSE=true
```

### B5. Protect and store

```bash
cd ~ && tar czf vault-backup-$(date +%F).tgz "$(basename "$BK")"
openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -in vault-backup-$(date +%F).tgz -out vault-backup-$(date +%F).tgz.enc
shasum -a 256 vault-backup-$(date +%F).tgz.enc > vault-backup-$(date +%F).tgz.enc.sha256
# Verify that it decrypts, BEFORE removing anything
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in vault-backup-$(date +%F).tgz.enc | tar tzf - | head
```

- Copy the `.enc` and `.sha256` files off your machine, to your backup store.
- Keep the passphrase in a password manager, **separate** from the file and from the unseal keys.
- Then remove the plaintext copies: `rm -rf "$BK" ~/vault-backup-$(date +%F).tgz`

### B6. Finish

```bash
unset VAULT_TOKEN; unset -f v
```

- [ ] Hashes match, and the encrypted archive decrypts
- [ ] Copy stored off the cluster and off your machine
- [ ] Labelled with the Vault version (restore only on the same or a newer version)
- [ ] Vault is unsealed again (unless this was the cutover)
- [ ] Restore tested on a scratch Vault. For this migration that is the rehearsal (runbook §5).
