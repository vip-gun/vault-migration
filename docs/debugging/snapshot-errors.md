# Raft snapshot errors

These errors were seen on the three downstream Vaults. Commands use the `v` helper and the variables from the [review guide](../backup/review.md). Causes 1 and 2 are the usual ones.

## `incomplete snapshot, unable to read SHA256SUMS.sealed file`

Check in this order.

**1. You ran it on a standby pod.** A snapshot must be taken on the **active** node.

```bash
v operator raft list-peers          # the node with State "leader"
v status | grep -E 'HA Mode|Active Node'
export POD=<leader-pod>
```

**2. The seal can't be used.** The snapshot is sealed with the seal key. If the Transit token a downstream Vault uses against the unsealer has expired or has no TTL left, the snapshot fails even though Vault looks healthy.

```bash
# On the failing Vault: seal errors in the log
oc logs -n $NS $POD --tail=200 | grep -iE 'seal|transit|permission denied|expired|token'

# On the unsealer: is the token this Vault uses still valid?
vault token lookup -accessor <accessor>      # check ttl, expire_time, renewable
```

If it has expired, issue a new periodic token on the unsealer with the Transit policy, put it in the downstream seal stanza (or its `VAULT_TOKEN`), and restart that Vault. The unsealer must be reachable for that restart to unseal.

**3. Timeout, space or permission.**

- Large snapshots can exceed the CLI's 60-second default: `VAULT_CLIENT_TIMEOUT=300 vault operator raft snapshot save ...`
- `df -h /tmp` inside the pod. A full or read-only `/tmp` fails the same way.
- The token needs `read` on `sys/storage/raft/snapshot`.

## `redirect failed: ... x509: certificate is valid for 127.0.0.1, not <pod-ip>`

The pod you ran against is a **standby**. It forwarded the request to the active node's advertised address (`api_addr`, usually the pod IP), and the certificate doesn't list that IP. It only covers `127.0.0.1`.

Run the snapshot on the active pod, where the CLI calls `127.0.0.1`:

```bash
oc get pod -n $NS -o wide | grep <pod-ip-from-the-error>    # the active pod
export POD=<that-pod-name>
v status | grep -E 'HA Mode|Active Node'                    # should say: active
v operator raft snapshot save /tmp/backup.snap
```

!!! warning "Don't skip verification"
    `-tls-skip-verify` makes the error go away, but it turns off certificate checks for a command that handles your whole data set.

The active node can move after a restart or election, so check `list-peers` again before each backup.

**Longer term:** any client that follows a standby's redirect fails verification, because the pod IP isn't in the certificate. When you reissue the certificate (see [Certificate renewal](certificate-renewal.md)), set `api_addr` to a DNS name that is in the SAN list.
