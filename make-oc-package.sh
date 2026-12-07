#!/usr/bin/env bash
#
# make-oc-package.sh
# Builds a separate offline package with the OpenShift `oc` CLI (RHEL 9 build, x86_64).
# By default it bundles two versions, 4.18 (the oldest you need) and 4.22 (the newest 4.x), so one
# package fits any cluster from 4.18 up. Run it where there is internet access, directly or via a proxy.
#
# Usage: ./make-oc-package.sh [options]
#   -v, --versions "M ..."  OpenShift 4.x minors (4.18) or exact versions (4.18.56)   (default "4.18 4.22")
#   -o, --out DIR           Where to write the tarball                                 (default .)
#   -p, --proxy URL         Proxy, e.g. http://proxy.corp:3128 (default: $HTTPS_PROXY / $ALL_PROXY)
#       --proxy-user USER   Proxy user; password from $PROXY_PASS or a prompt
#       --cacert FILE       Extra CA bundle (TLS-inspecting proxy)
#       --gpg-fpr FPR       Expected Red Hat signing-key fingerprint (else you confirm the printed one)
#   -y, --yes               Don't prompt
#   -h, --help
#
# Requires: bash, curl, tar, sha256sum (or shasum), gpg (to verify Red Hat's signature).
# Note: the mirror's "stable" channel now points to OpenShift 5.x, so this script never uses it.

set -euo pipefail

VERSIONS="4.18 4.22"; OUT="."; PROXY="${HTTPS_PROXY:-${https_proxy:-${ALL_PROXY:-${all_proxy:-}}}}"
PROXY_USER=""; CACERT=""; FPR=""; YES=0
BASE="https://mirror.openshift.com/pub/openshift-v4/x86_64/clients/ocp"
KEY_URL="https://access.redhat.com/security/data/fd431d51.txt"

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
log()  { printf '[+] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    -v|--versions) VERSIONS="$2"; shift 2 ;;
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

for v in $VERSIONS; do
  [[ "$v" =~ ^4\.[0-9]+(\.[0-9]+)?$ ]] || die "Bad version '$v': use 4.x or 4.x.y (the 'stable' channel is OpenShift 5 now)"
done
for t in curl tar; do command -v "$t" >/dev/null || die "Missing tool: $t"; done
command -v gpg >/dev/null || die "gpg is required to verify Red Hat's signature"
if command -v sha256sum >/dev/null; then SHA="sha256sum"; else SHA="shasum -a 256"; fi
[[ -z "$CACERT" || -f "$CACERT" ]] || die "CA file not found: $CACERT"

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

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
GNUPGHOME="$WORK/gnupg"; export GNUPGHOME; mkdir -m 700 "$GNUPGHOME"
mkdir -p "$OUT"

# --- Red Hat signing key ---
log "Fetching the Red Hat release key"
dl "$KEY_URL" "$WORK/redhat.asc"
FPRS="$(gpg --batch --show-keys --with-colons "$WORK/redhat.asc" | awk -F: '$1=="fpr"{print $10}')"
echo "Key fingerprint(s):"; echo "$FPRS" | sed 's/^/    /'
if [[ -n "$FPR" ]]; then
  want="$(echo "$FPR" | tr -d ' ' | tr '[:lower:]' '[:upper:]')"
  echo "$FPRS" | grep -qx "$want" || die "Fingerprint mismatch (expected $want)"
elif [[ $YES -eq 0 ]]; then
  echo "Compare with https://access.redhat.com/security/team/key (use a trusted channel)."
  read -r -p "Does it match? [y/N] " a; [[ "$a" =~ ^[Yy]$ ]] || die "Aborted: key not confirmed"
fi
gpg --batch --quiet --import "$WORK/redhat.asc"

# --- Download and verify each version ---
STAGE="$WORK/stage"; mkdir -p "$STAGE/tarballs"
FOUND=""
for v in $VERSIONS; do
  if [[ "$v" =~ ^4\.[0-9]+$ ]]; then dir="stable-$v"; else dir="$v"; fi
  log "oc $v ($dir)"
  dl "$BASE/$dir/sha256sum.txt.gpg" "$WORK/s.gpg"
  gpg --batch --verify "$WORK/s.gpg" 2>&1 | sed 's/^/    /'
  rm -f "$WORK/signed.txt"
  gpg --batch --quiet -o "$WORK/signed.txt" --decrypt "$WORK/s.gpg" 2>/dev/null || die "Could not read the signed checksums for $v"
  # exact version, from the signed file: openshift-client-linux-amd64-rhel9-4.18.56.tar.gz
  line="$(grep -E ' openshift-client-linux-amd64-rhel9-[0-9]+\.[0-9]+\.[0-9]+\.tar\.gz$' "$WORK/signed.txt" | head -1)"
  [[ -n "$line" ]] || die "No RHEL 9 oc build listed for $v"
  file="${line##* }"; exact="${file#openshift-client-linux-amd64-rhel9-}"; exact="${exact%.tar.gz}"
  dl "$BASE/$dir/$file" "$STAGE/tarballs/$file"
  ( cd "$STAGE/tarballs" && echo "$line" | $SHA -c - )
  FOUND="$FOUND $exact"
done

# --- Install helper ---
cat > "$STAGE/install.sh" <<'EOF'
#!/usr/bin/env bash
# Usage: sudo ./install.sh [4.NN]      installs the bundled oc/kubectl and links the chosen one into /usr/local/bin
#        ./install.sh --list           shows the bundled versions
# Default: the newest bundled version. Every version stays available as /opt/oc/<version>/oc.
set -euo pipefail
cd "$(dirname "$0")"
sha256sum -c SHA256SUMS --quiet && echo "Checksums OK"
mapfile -t files < <(ls tarballs/openshift-client-linux-amd64-rhel9-*.tar.gz | sort -V)
ver() { basename "$1" .tar.gz | sed 's/.*rhel9-//'; }
if [[ "${1:-}" == "--list" ]]; then for f in "${files[@]}"; do ver "$f"; done; exit 0; fi
[[ $EUID -eq 0 ]] || { echo "Run as root (sudo)." >&2; exit 1; }
want="${1:-}"; chosen=""
for f in "${files[@]}"; do
  v="$(ver "$f")"; mkdir -p "/opt/oc/$v"; tar xzf "$f" -C "/opt/oc/$v" oc kubectl
  if [[ -z "$want" || "$v" == "$want"* ]]; then chosen="$v"; fi
done
[[ -n "$chosen" ]] || { echo "No bundled version matches '$want'" >&2; exit 1; }
ln -sf "/opt/oc/$chosen/oc" /usr/local/bin/oc; ln -sf "/opt/oc/$chosen/kubectl" /usr/local/bin/kubectl
echo "Linked oc $chosen -> /usr/local/bin/oc"; oc version --client
EOF
chmod 755 "$STAGE/install.sh"

cat > "$STAGE/README.txt" <<EOF
OpenShift CLI (oc) offline package, RHEL 9 x86_64
Bundled versions:$FOUND

  sha256sum -c <package>.tar.gz.sha256        (before extracting)
  tar xzf <package>.tar.gz && cd <package>
  sudo ./install.sh --list                    show the bundled versions
  sudo ./install.sh                           install all; link the newest as /usr/local/bin/oc
  sudo ./install.sh 4.18                      same, but link the 4.18 build

Pick the build within one minor version of your cluster when you can; a newer or older oc still works
for the basic commands used in the Vault migration (exec, cp, scale, port-forward, get, rsync).
Check: oc version   (client and server)
EOF

( cd "$STAGE" && ( cd tarballs && $SHA ./*.tar.gz | sed 's# \./# tarballs/#' ) > SHA256SUMS )

# --- Pack, with no hidden or macOS files ---
NAME="oc-offline-$(echo "$FOUND" | xargs | tr ' ' '+')-rhel9-x86_64"
mv "$STAGE" "$WORK/$NAME"
find "$WORK/$NAME" -name '.*' -not -name . -exec rm -rf {} + 2>/dev/null || true
export COPYFILE_DISABLE=1
tar -C "$WORK" --exclude='.*' --exclude='._*' -czf "$OUT/$NAME.tar.gz" "$NAME"
if tar -tzf "$OUT/$NAME.tar.gz" | grep -E '(^|/)\.' >/dev/null; then die "Hidden files found in the package"; fi
( cd "$OUT" && $SHA "$NAME.tar.gz" | tee "$NAME.tar.gz.sha256" )
log "Done: $OUT/$NAME.tar.gz  (send the .sha256 file by a different path)"
