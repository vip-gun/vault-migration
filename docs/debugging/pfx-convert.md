# Convert a PFX to PEM files

Your Microsoft CA may hand you a `.pfx` (PKCS#12) file. Vault needs two PEM files: the certificate chain and the **decrypted** private key. This script converts the PFX, asks you for the PFX password and for the names of the output files, and checks that the key matches the certificate.

Needs only `openssl`, which is installed with the Vault RPM.

!!! warning "The key file is not encrypted"
    The output private key has no passphrase. Keep it at mode `600`, and delete the PFX copies you don't need afterwards.

## The script

Save it as `pfx-to-pem.sh` on the VM, then run `bash pfx-to-pem.sh`.

```bash
#!/usr/bin/env bash
# Converts a PFX/PKCS#12 file to a certificate chain PEM and a decrypted private key PEM.
set -euo pipefail
umask 077

command -v openssl >/dev/null || { echo "openssl not found" >&2; exit 1; }

read -r -p "Path to the .pfx file: " PFX
[[ -f "$PFX" ]] || { echo "File not found: $PFX" >&2; exit 1; }

read -r -p "Name of the chain file [fullchain.pem]: " CHAIN;  CHAIN="${CHAIN:-fullchain.pem}"
read -r -p "Name of the key file   [privkey.pem]: " KEY;      KEY="${KEY:-privkey.pem}"
[[ "$CHAIN" != "$KEY" ]] || { echo "The two names must differ" >&2; exit 1; }

for f in "$CHAIN" "$KEY"; do
  if [[ -e "$f" ]]; then
    read -r -p "$f exists. Overwrite? [y/N] " a; [[ "$a" =~ ^[Yy]$ ]] || { echo "Aborted"; exit 1; }
  fi
done

read -r -s -p "PFX password (empty if none): " PFXPASS; echo
export PFXPASS

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"; unset PFXPASS' EXIT

# Newer PFX files use modern encryption; very old ones need -legacy (OpenSSL 3).
P12=(openssl pkcs12 -in "$PFX" -passin env:PFXPASS)
if ! "${P12[@]}" -nokeys -clcerts -out "$TMP/leaf.pem" 2>"$TMP/err"; then
  if ! "${P12[@]}" -legacy -nokeys -clcerts -out "$TMP/leaf.pem" 2>>"$TMP/err"; then
    echo "Could not read the PFX (wrong password?):" >&2; cat "$TMP/err" >&2; exit 1
  fi
  P12+=(-legacy)
fi
"${P12[@]}" -nokeys -cacerts -out "$TMP/chain.pem" 2>/dev/null || : > "$TMP/chain.pem"
"${P12[@]}" -nocerts -nodes -out "$TMP/key.pem"

# Keep only the PEM blocks (drops the "Bag Attributes" text)
pem() { sed -n '/-----BEGIN/,/-----END/p' "$1"; }
{ pem "$TMP/leaf.pem"; pem "$TMP/chain.pem"; } > "$TMP/full.pem"
pem "$TMP/key.pem" > "$TMP/key.clean"

grep -q 'BEGIN CERTIFICATE' "$TMP/full.pem" || { echo "No certificate found in the PFX" >&2; exit 1; }
grep -q 'PRIVATE KEY'       "$TMP/key.clean" || { echo "No private key found in the PFX" >&2; exit 1; }

# The key must belong to the first (server) certificate
c="$(openssl x509 -in "$TMP/leaf.pem" -noout -pubkey | openssl sha256)"
k="$(openssl pkey -in "$TMP/key.clean" -pubout | openssl sha256)"
[[ "$c" == "$k" ]] || { echo "The private key does not match the certificate" >&2; exit 1; }

install -m 644 "$TMP/full.pem"  "$CHAIN"
install -m 600 "$TMP/key.clean" "$KEY"

echo
echo "Written: $CHAIN (mode 644), $KEY (mode 600)"
openssl x509 -in "$CHAIN" -noout -subject -issuer -enddate -ext subjectAltName 2>/dev/null || true
echo "Certificates in $CHAIN: $(grep -c 'BEGIN CERTIFICATE' "$CHAIN")"
echo "Key matches the certificate: yes"
```

## Use the result

Name the output files `vault.crt` and `vault.key` when the script asks, then install them for Vault (see [Prepare the VM](../migration/2-prepare-vm.md)):

```bash
sudo install -o vault -g vault -m 640 vault.crt vault.key /opt/vault/tls/
sudo restorecon -Rv /opt/vault/tls
```

- **Chain order:** the server certificate comes first, followed by the intermediates from the PFX. If the PFX also contains the root, it is included too. Vault accepts that, but the root belongs in `ca.pem` for the clients ([Certificates](../migration/3-certificates.md)).
- **Wrong password:** the script stops with the OpenSSL error. Nothing is written.
- **Old PFX files:** if OpenSSL 3 rejects an old RC2 or 3DES file, the script retries with `-legacy` by itself.
