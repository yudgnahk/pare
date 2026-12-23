#!/usr/bin/env bash
# create-signing-cert.sh [OUT_DIR] — make a self-signed code-signing identity (.p12) for Pare releases.
# Never touches a keychain: it only prints the commands to install the identity. See docs/distribution-selfsigned.md.
#
# Env: CERT_CN (default "Pare Self-Signed"), CERT_DAYS (default 3650), P12_PASSWORD (prompted if unset),
#      OPENSSL (default: openssl on PATH; /usr/bin/openssl is LibreSSL and also works).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-${OUT_DIR:-$HOME/Pare-signing}}"
CERT_CN="${CERT_CN:-Pare Self-Signed}"
CERT_DAYS="${CERT_DAYS:-3650}"
OPENSSL="${OPENSSL:-openssl}"

die() { echo "error: $*" >&2; exit 1; }

command -v "$OPENSSL" >/dev/null || die "$OPENSSL not found."
[[ "$CERT_DAYS" =~ ^[0-9]+$ ]] || die "CERT_DAYS must be a number of days."

inside_repo() {
    case "$1/" in "$REPO_ROOT/"* | "$(cd "$REPO_ROOT" && pwd -P)/"*) return 0 ;; esac
    return 1
}
[[ "$OUT_DIR" == /* ]] || OUT_DIR="$PWD/$OUT_DIR"
inside_repo "$OUT_DIR" && die "OUT_DIR is inside the repository; keep the private key out of git."
umask 077
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd -P)"
inside_repo "$OUT_DIR" && die "OUT_DIR resolves inside the repository; keep the private key out of git."

P12="$OUT_DIR/pare-signing.p12"
PEM="$OUT_DIR/pare-signing-cert.pem"
CER="$OUT_DIR/pare-signing-cert.cer"
# Overwriting the key would change the certificate hash and cost every user a Full Disk Access re-grant.
for f in "$P12" "$PEM" "$CER"; do
    [[ -e "$f" ]] && die "$f already exists; refusing to overwrite an existing signing identity."
done

if [[ -z "${P12_PASSWORD:-}" ]]; then
    [[ -t 0 ]] || die "set P12_PASSWORD or run interactively."
    read -rsp "Password for the .p12 backup: " P12_PASSWORD; echo
    read -rsp "Repeat password: " confirm; echo
    [[ "$P12_PASSWORD" == "$confirm" ]] || die "passwords do not match."
fi
[[ -n "$P12_PASSWORD" ]] || die "an empty .p12 password is not allowed."
export P12_PASSWORD

WORK="$(mktemp -d "$OUT_DIR/.work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Same extensions Keychain Access's "Code Signing" certificate type uses.
cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
[dn]
CN = $CERT_CN
[codesign]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CNF

"$OPENSSL" genrsa -out "$WORK/key.pem" 2048 2>/dev/null
"$OPENSSL" req -new -x509 -key "$WORK/key.pem" -sha256 -days "$CERT_DAYS" \
    -config "$WORK/cert.cnf" -extensions codesign -out "$WORK/cert.pem"

# OpenSSL 3+ defaults to AES/PBKDF2 + SHA-256 MAC, which `security import` rejects before macOS 15.
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$CERT_CN" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -passout env:P12_PASSWORD -out "$WORK/pare-signing.p12"
"$OPENSSL" pkcs12 -in "$WORK/pare-signing.p12" -passin env:P12_PASSWORD -noout >/dev/null 2>&1 \
    || die "the generated .p12 does not read back."
"$OPENSSL" x509 -in "$WORK/cert.pem" -outform DER -out "$WORK/cert.cer"

mv "$WORK/pare-signing.p12" "$P12"
mv "$WORK/cert.pem" "$PEM"
mv "$WORK/cert.cer" "$CER"
chmod 644 "$PEM" "$CER"

SHA1="$("$OPENSSL" x509 -in "$PEM" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
ENDS="$("$OPENSSL" x509 -in "$PEM" -noout -enddate | sed 's/notAfter=//')"

cat <<DONE
Created (no keychain was changed):
  $P12   private key + certificate, password-protected
  $PEM
  $CER
  CN "$CERT_CN", SHA-1 $SHA1, valid until $ENDS

Back up the .p12 and its password NOW (password manager or encrypted offline storage).
Losing it means the next release has a new certificate and every user re-grants Full Disk Access once more.

To install into the login keychain, review and run these yourself:

  security import "$P12" -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
  security find-identity -p codesigning        # expect $SHA1 "$CERT_CN" (CSSMERR_TP_NOT_TRUSTED is fine)

Optional, only for unattended signing (otherwise click "Always Allow" on the first codesign prompt):

  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -l "$CERT_CN" ~/Library/Keychains/login.keychain-db

Then sign a release with:

  SIGN_IDENTITY=$SHA1 make release-adhoc
DONE
