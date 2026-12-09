# Back up the source

Use the **same shell** as the [review](review.md) (variables `NS`, `STS`, `POD`, the `v` helper and the private folder).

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
- [ ] Restore tested on a scratch Vault. For this migration that is the rehearsal ([runbook §5](../migration/4-rehearsal.md)).
