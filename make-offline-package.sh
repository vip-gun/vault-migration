#!/usr/bin/env bash
#
# make-offline-package.sh
# Builds the offline package for the Vault VM (RHEL 9, x86_64): the signed Vault RPM plus
# HashiCorp's RPM signing key, in one tarball. Run it where there is internet access,
# directly or through a proxy. Everything else comes from Satellite (see docs/unsealer/vault-package.md).
#
# Usage: ./make-offline-package.sh [options]
#   -v, --version X.Y.Z    Vault version                       (default 2.2.2)
#   -o, --out DIR          Where to write the tarball          (default .)
#   -p, --proxy URL        Proxy, e.g. http://proxy.corp:3128
#                          (default: $HTTPS_PROXY / $ALL_PROXY if set)
#       --proxy-user USER  Proxy user; password from $PROXY_PASS or a prompt
#       --cacert FILE      Extra CA bundle (TLS-inspecting proxy)
#       --gpg-fpr FPR      Expected signing-key fingerprint (else you confirm the printed one)
#   -y, --yes              Don't prompt
#   -h, --help
#
# Requires: bash, curl, tar, sha256sum (or shasum). Recommended: gpg, rpm.

set -euo pipefail

VERSION="2.2.2"; OUT="."; PROXY="${HTTPS_PROXY:-${https_proxy:-${ALL_PROXY:-${all_proxy:-}}}}"
PROXY_USER=""; CACERT=""; FPR=""; YES=0

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
log()  { printf '[+] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    -v|--version) VERSION="$2"; shift 2 ;;
    -o|--out) OUT="$2"; shift 2 ;;
    -p|--proxy) PROXY="$2"; shift 2 ;;
    --proxy-user) PROXY_USER="$2"; shift 2 ;;
    --cacert) CACERT="$2"; shift 2 ;;
    --gpg-fpr) FPR="$2"; shift 2 ;;
    -y|--yes) YES=1; shift ;;
    -h|--help) usage 0 ;;
    *) warn "Unknown option: $1"; usage 1 ;;
  esac
done

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Bad version: $VERSION"
for t in curl tar; do command -v "$t" >/dev/null || die "Missing tool: $t"; done
if command -v sha256sum >/dev/null; then SHA="sha256sum"; else SHA="shasum -a 256"; fi
[[ -z "$CACERT" || -f "$CACERT" ]] || die "CA file not found: $CACERT"

# curl options. The proxy password goes through stdin, never on the command line.
CURL=(--fail --location --silent --show-error --retry 3 --connect-timeout 20)
[[ -n "$CACERT" ]] && CURL+=(--cacert "$CACERT")
[[ -n "$PROXY" ]] && { CURL+=(--proxy "$PROXY"); log "Using proxy: ${PROXY//:\/\/*@/://***@}"; }
PROXY_PASS="${PROXY_PASS:-}"
if [[ -n "$PROXY_USER" && -z "$PROXY_PASS" ]]; then read -r -s -p "Proxy password for $PROXY_USER: " PROXY_PASS; echo; fi
dl() {
  if [[ -n "$PROXY_USER" ]]; then
    printf 'proxy-user = "%s:%s"\n' "$PROXY_USER" "$PROXY_PASS" | curl "${CURL[@]}" -K - -o "$2" "$1"
  else
    curl "${CURL[@]}" -o "$2" "$1"
  fi
}

NAME="vault-offline-${VERSION}-rhel9-x86_64"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
D="$WORK/$NAME"; mkdir -p "$D" "$OUT"
RPM="vault-${VERSION}-1.x86_64.rpm"

log "Downloading $RPM and the signing key"
dl "https://rpm.releases.hashicorp.com/RHEL/9/x86_64/stable/$RPM" "$D/$RPM"
dl "https://rpm.releases.hashicorp.com/gpg" "$D/hashicorp-rpm.gpg"

# Confirm the key, then check the RPM signature
if command -v gpg >/dev/null; then
  GNUPGHOME="$WORK/gnupg"; export GNUPGHOME; mkdir -m 700 "$GNUPGHOME"
  FPRS="$(gpg --batch --show-keys --with-colons "$D/hashicorp-rpm.gpg" | awk -F: '$1=="fpr"{print $10}')"
  echo "Signing key fingerprint(s):"; echo "$FPRS" | sed 's/^/    /'
  if [[ -n "$FPR" ]]; then
    want="$(echo "$FPR" | tr -d ' ' | tr '[:lower:]' '[:upper:]')"
    echo "$FPRS" | grep -qx "$want" || die "Fingerprint mismatch (expected $want)"
  elif [[ $YES -eq 0 ]]; then
    echo "Compare with https://www.hashicorp.com/security (use a trusted channel)."
    read -r -p "Does it match? [y/N] " a; [[ "$a" =~ ^[Yy]$ ]] || die "Aborted: key not confirmed"
  fi
else
  warn "gpg not found: fingerprint not shown. Confirm the key on the VM before importing it."
fi
if command -v rpm >/dev/null; then
  rpm --dbpath "$WORK/rpmdb" --initdb 2>/dev/null || mkdir -p "$WORK/rpmdb"
  rpm --dbpath "$WORK/rpmdb" --import "$D/hashicorp-rpm.gpg"
  rpm --dbpath "$WORK/rpmdb" -K "$D/$RPM" | tee "$WORK/k.txt"
  grep -q "signatures OK" "$WORK/k.txt" || die "RPM signature check FAILED"
else
  warn "rpm not found: the signature is checked on the VM with 'rpm -K' (install step 2)."
fi

# Include the guides (Markdown pages from docs/) and a short README
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -d "$HERE/docs" ]]; then
  ( cd "$HERE/docs" && find . -name '*.md' -not -path './.*' | while read -r f; do mkdir -p "$D/docs/$(dirname "$f")"; cp "$f" "$D/docs/$f"; done )
  chmod -R u+rwX,go+rX "$D/docs"
  cat > "$D/README.md" <<EOT
# Vault offline package ($VERSION, RHEL 9 x86_64)

1. Install: docs/unsealer/vault-package.md (section "Install on the VM")
2. Back up the source first: docs/backups/review.md, then docs/backups/backup.md
3. Certificates: docs/certificates/index.md
4. Migrate: docs/unsealer/1-assess.md, then 2 to 5 in order

The same guides are published at https://vip-gun.github.io/vault-migration/
EOT
fi

( cd "$D" && $SHA "$RPM" hashicorp-rpm.gpg > SHA256SUMS )

# No hidden files in the package (and no macOS ._* / extended-attribute files)
find "$D" -name '.*' -not -name . -exec rm -rf {} + 2>/dev/null || true
export COPYFILE_DISABLE=1
tar -C "$WORK" --exclude='.*' --exclude='._*' -czf "$OUT/$NAME.tar.gz" "$NAME"
if tar -tzf "$OUT/$NAME.tar.gz" | grep -E '(^|/)\.' >/dev/null; then die "Hidden files found in the package"; fi
( cd "$OUT" && $SHA "$NAME.tar.gz" | tee "$NAME.tar.gz.sha256" )
log "Done: $OUT/$NAME.tar.gz  (send the .sha256 file by a different path)"
