# Restore test

Proves that a backup can be restored and that the restored Vault still honours the **tokens** issued before the snapshot. Run it after the first backup of each Vault, before every upgrade hop (with the target version's image, as an upgrade rehearsal), and then monthly.

Commands use the setup shell from [Pre-checks, step 0](../plan/checks.md#0-setup).

## How it works

The scratch Vault is a fresh single-node Raft Vault that unseals through the **same Transit key on the real unsealer** as the Vault being tested. This is required: a scratch Vault with a different key restores fine, but stays sealed after its first restart (tested).

!!! danger "The scratch Vault holds production data"
    - Isolate it: deny all network egress except to the unsealer. The restored leases, auth methods and secrets engine settings must not be able to reach real backends.
    - Give it its own, short-lived seal token, and revoke it afterwards.
    - Delete its storage when you are done.

## 1. Prepare the source

Before the snapshot, create three **canary tokens** on the Vault under test: one service, one periodic and one batch. They stay valid after the test, so give them a short life.

```bash
CANARY_SERVICE=$(v token create -ttl=48h -display-name=restore-canary -field=token)
CANARY_PERIODIC=$(v token create -period=48h -display-name=restore-canary -field=token)
CANARY_BATCH=$(v token create -type=batch -ttl=48h -display-name=restore-canary -field=token)
```

Then, right before the snapshot, run [Review the source, A3](review.md#a3-vault-content-also-your-baseline-for-after-a-restore) so the baseline files match the snapshot, and take the snapshot ([Back up, B2](backup.md#b2-raft-storage-snapshot-no-downtime)). If your backup is encrypted, decrypt it first: `openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in <file>.enc -out <file>.snap`.

## 2. Seal token for the scratch Vault

On the unsealer, create a policy for the key (here `autounseal`) and a short-lived token. The policy goes in as an argument, because the helper uses stdin for the token.

```bash
u write sys/policies/acl/restore-test-seal policy="$(cat <<'EOF'
path "transit/encrypt/autounseal" { capabilities = ["update"] }
path "transit/decrypt/autounseal" { capabilities = ["update"] }
EOF
)"
SEAL_TOKEN=$(u token create -orphan -policy=restore-test-seal -period=72h -display-name=restore-test -field=token)
```

## 3. Start the scratch Vault

Use the **same version** as the snapshot to test the backup, or the **target version** to rehearse an upgrade. Reuse the seal stanza of the real Vault (address, `tls_*` settings and CA file: [Pre-checks, steps 1 and 2](../plan/checks.md#1-seal-address-and-port)), without the token.

### Option A: a namespace on the cluster

Not tested on a cluster yet. The token comes from `VAULT_TOKEN`; check in the scratch pod that the seal accepts it, and otherwise put it in the `seal` stanza of the ConfigMap.

```bash
export SNS=vault-restore-test; export SPOD=restore-0; export IMAGE=<same image as the Vault, or the target image>
oc_s() { oc --context "$CTX" -n "$SNS" "$@"; }
sv()   { printf '%s' "$SV_TOKEN" | oc_s exec -i "$SPOD" -- sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }

oc --context "$CTX" create namespace "$SNS"

# Egress: only DNS and the unsealer. Fill in the unsealer's address range and port.
cat <<EOF | oc_s apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: restore-test-egress }
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - ports: [{ port: 53, protocol: UDP }, { port: 53, protocol: TCP }, { port: 5353, protocol: UDP }]
    - to: [{ ipBlock: { cidr: <unsealer-ip>/32 } }]
      ports: [{ port: <unsealer-port>, protocol: TCP }]
EOF

printf '%s' "$SEAL_TOKEN" | oc_s create secret generic seal-token --from-file=VAULT_TOKEN=/dev/stdin

cat <<EOF | oc_s apply -f -
apiVersion: v1
kind: ConfigMap
metadata: { name: restore-config }
data:
  vault.hcl: |
    disable_mlock = true
    ui = false
    listener "tcp" { address = "0.0.0.0:8200"  tls_disable = 1 }   # isolated test only
    storage "raft" { path = "/vault/data"  node_id = "restore-test" }
    api_addr = "http://127.0.0.1:8200"
    cluster_addr = "http://127.0.0.1:8201"
    seal "transit" {
      address = "<seal address of the real Vault>"
      key_name = "autounseal"
      mount_path = "transit/"
      disable_renewal = "false"
      # tls_ca_cert = "<as in the real Vault; mount the CA file into this pod>"
    }
---
apiVersion: apps/v1
kind: StatefulSet
metadata: { name: restore }
spec:
  serviceName: restore
  replicas: 1
  selector: { matchLabels: { app: restore } }
  template:
    metadata: { labels: { app: restore } }
    spec:
      containers:
        - name: vault
          image: $IMAGE
          args: ["server", "-config=/vault/config/vault.hcl"]
          envFrom: [{ secretRef: { name: seal-token } }]
          volumeMounts:
            - { name: config, mountPath: /vault/config }
            - { name: data, mountPath: /vault/data }
      volumes:
        - { name: config, configMap: { name: restore-config } }
  volumeClaimTemplates:
    - metadata: { name: data }
      spec: { accessModes: [ReadWriteOnce], resources: { requests: { storage: 2Gi } } }
EOF
oc_s wait --for=condition=Ready pod/"$SPOD" --timeout=180s    # Ready only needs the process; the Vault is still uninitialised
```

### Option B: Docker or Podman on a workstation

Tested with Vault 1.15.2 and 2.2.2 images. The workstation must reach the unsealer. For an unsealer behind an internal CA, mount the CA file and add `"tls_ca_cert":"/ca.pem"` to the `transit` block.

```bash
docker run -d --name restore-test --cap-add IPC_LOCK \
  -e VAULT_LOCAL_CONFIG='{"storage":{"raft":{"path":"/vault/file","node_id":"restore-test"}},"listener":{"tcp":{"address":"0.0.0.0:8200","tls_disable":1}},"api_addr":"http://127.0.0.1:8200","cluster_addr":"http://127.0.0.1:8201","disable_mlock":true,"seal":{"transit":{"address":"<seal address>","token":"'"$SEAL_TOKEN"'","key_name":"autounseal","mount_path":"transit/","disable_renewal":"false"}}}' \
  <image> server
sv() { printf '%s' "$SV_TOKEN" | docker exec -i -e VAULT_ADDR=http://127.0.0.1:8200 restore-test sh -c 'VAULT_TOKEN="$(cat)" vault "$@"' vault "$@"; }
SPOD=restore-test
```

## 4. Initialise and restore

```bash
# Initialise: the scratch Vault auto-unseals through the real key. Its own root token is only needed for the restore.
docker exec -e VAULT_ADDR=http://127.0.0.1:8200 restore-test vault operator init -recovery-shares=1 -recovery-threshold=1   # Docker
oc_s exec "$SPOD" -- vault operator init -recovery-shares=1 -recovery-threshold=1                                            # cluster
export SV_TOKEN=<root token printed by init>

# Copy the snapshot in and restore it
oc_s exec -i "$SPOD" -- sh -c 'cat > /tmp/restore.snap' < <file>.snap                                  # cluster
docker cp <file>.snap restore-test:/tmp/restore.snap; docker exec -u root restore-test chmod 644 /tmp/restore.snap   # Docker
sv operator raft snapshot restore -force /tmp/restore.snap
sleep 10
```

A short `decryption failed` error from `status` right after the restore is normal. After it, the Vault holds the **source's** data, so the source's tokens (not the init root token) are the ones that work.

## 5. Verify

Use an admin token of the source Vault: it works here because the token store was restored.

```bash
export SV_TOKEN=$VAULT_TOKEN
sv status | grep -E 'Version|Sealed|Storage Type'

# Canary tokens: all three must be found, with the right type and TTL
for T in "$CANARY_SERVICE" "$CANARY_PERIODIC" "$CANARY_BATCH"; do
  SV_TOKEN=$T sv token lookup | grep -E 'display_name|type|ttl|period'; echo ---; done

# Same content as the baseline from step 1
sv secrets list -detailed -format=json > after-secrets.json
sv auth list -detailed -format=json    > after-auth.json
sv policy list                         > after-policies.txt
diff <(jq -S 'map_values({type,local,seal_wrap})' secrets.json) <(jq -S 'map_values({type,local,seal_wrap})' after-secrets.json)
diff <(jq -S 'map_values({type})' auth.json) <(jq -S 'map_values({type})' after-auth.json)
diff policies.txt after-policies.txt

# One secret you know, read with your admin token
sv kv get <a-known-path>
```

Then restart the scratch Vault and confirm it unseals on its own:

```bash
oc_s delete pod "$SPOD"; oc_s wait --for=condition=Ready pod/"$SPOD" --timeout=180s; sleep 10; sv status | grep Sealed   # cluster
docker restart restore-test; sleep 10; sv status | grep Sealed                                                          # Docker
```

**For an upgrade rehearsal** (target image), also check:

```bash
oc_s logs "$SPOD" | grep -E '\[(ERROR|WARN)\]'      # Docker: docker logs restore-test
```

and the policy parse and audit checks of [Review the source, A5](review.md#a5-things-that-would-break-after-a-move-or-upgrade) with the target version's `vault` binary.

### Pass criteria

- [ ] The scratch Vault is unsealed and reports the version you expect
- [ ] All three canary tokens are found, with the right type and TTL
- [ ] The three `diff` commands print nothing
- [ ] The known secret reads correctly
- [ ] The scratch Vault unseals again after a restart
- [ ] (Upgrade rehearsal) No unexplained errors in the log

## 6. Clean up

```bash
u token revoke "$SEAL_TOKEN"; u delete sys/policies/acl/restore-test-seal           # the scratch seal token and policy
for T in "$CANARY_SERVICE" "$CANARY_PERIODIC" "$CANARY_BATCH"; do SV_TOKEN=$T; printf '%s' "$T" | oc_v exec -i "$POD" -- sh -c 'VAULT_TOKEN="$(cat)" vault token revoke -self' ; done
oc --context "$CTX" delete namespace "$SNS"                                          # cluster: removes the data too
docker rm -f restore-test                                                            # Docker
rm -f *.snap after-*.json after-policies.txt                                         # local copies
unset SEAL_TOKEN CANARY_SERVICE CANARY_PERIODIC CANARY_BATCH SV_TOKEN
```

## If something goes wrong

| Symptom | Cause and fix |
|---|---|
| Sealed after a restart, `cipher: message authentication failed` | The scratch Vault uses a different Transit key than the source. Use the same key. |
| `permission denied` opening the snapshot | The file isn't readable by the `vault` user (the 2.x images run as non-root). Copy it in as in step 4, or `chmod 644` it. |
| Short `decryption failed` error right after the restore | Normal for a few seconds. |
| Every request is blocked after the restore | An audit device from the source can't write in the scratch Vault. Mount a writable path at the same location. |
| Restore into an **older** version than the snapshot | Not supported: it appears to work, but the old Vault can't load newer mounts. Restore only into the same or a newer version. |

## Status

Tested on local Vault 1.15.2 and 2.2.2 containers: the restore with the same key (tokens, secret, userpass, restart), the sealed result with a different key, the rollback behaviour, and the seal policy and token commands through the helper. Not tested on a cluster: Option A (the manifests, the NetworkPolicy, the `VAULT_TOKEN` environment variable for the seal), and the canary cleanup loop.
