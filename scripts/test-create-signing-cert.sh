#!/usr/bin/env bash
# Runs create-signing-cert.sh into a temp dir with a fake `security` that fails on any call — no keychain access.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/create-signing-cert.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*"; exit 1; }

mkdir -p "$TMP/fakebin"
cat > "$TMP/fakebin/security" <<FAKE
#!/usr/bin/env bash
echo "\$*" >> "$TMP/security.log"
exit 1
FAKE
chmod +x "$TMP/fakebin/security"

check_openssl() {
    local openssl="$1" out="$TMP/out-$2" info
    PATH="$TMP/fakebin:$PATH" OPENSSL="$openssl" P12_PASSWORD="test-pass" CERT_DAYS=30 \
        bash "$SCRIPT" "$out" > "$TMP/stdout-$2" || fail "$openssl: script failed"

    for f in pare-signing.p12 pare-signing-cert.pem pare-signing-cert.cer; do
        [[ -s "$out/$f" ]] || fail "$openssl: missing $f"
    done
    [[ "$(find "$out" -mindepth 1 | wc -l | tr -d ' ')" == 3 ]] || fail "$openssl: unexpected leftovers in $out"
    [[ "$(stat -f %Lp "$out/pare-signing.p12")" == 600 ]] || fail "$openssl: .p12 is not mode 600"

    local ext
    ext=$(openssl x509 -in "$out/pare-signing-cert.pem" -noout -text)
    grep -q "Subject: CN *= *Pare Self-Signed" <<<"$ext" || fail "$openssl: wrong subject"
    grep -A1 "Extended Key Usage: critical" <<<"$ext" | grep -q "Code Signing" || fail "$openssl: no codeSigning EKU"
    grep -A1 "Key Usage: critical" <<<"$ext" | grep -q "Digital Signature" || fail "$openssl: no digitalSignature"
    grep -A1 "Basic Constraints: critical" <<<"$ext" | grep -q "CA:FALSE" || fail "$openssl: not CA:FALSE"

    # Older macOS `security import` only reads SHA1-3DES bags with a SHA-1 MAC.
    info=$(openssl pkcs12 -in "$out/pare-signing.p12" -passin pass:test-pass -info -noout 2>&1) \
        || fail "$openssl: .p12 does not open with its password"
    grep -q "MAC: sha1" <<<"$info" || fail "$openssl: MAC is not SHA-1: $info"
    [[ "$(grep -c "pbeWithSHA1And3-KeyTripleDES-CBC" <<<"$info")" == 2 ]] || fail "$openssl: bags not 3DES: $info"

    grep -q "security import .* -T /usr/bin/codesign" "$TMP/stdout-$2" || fail "$openssl: import command not printed"

    if PATH="$TMP/fakebin:$PATH" OPENSSL="$openssl" P12_PASSWORD="x" bash "$SCRIPT" "$out" >/dev/null 2>&1; then
        fail "$openssl: overwrote an existing identity"
    fi
}

check_openssl openssl default
[[ -x /usr/bin/openssl ]] && check_openssl /usr/bin/openssl system

if P12_PASSWORD="x" bash "$SCRIPT" "$REPO_ROOT/signing-test" >/dev/null 2>&1 || [[ -e "$REPO_ROOT/signing-test" ]]; then
    rm -rf "$REPO_ROOT/signing-test"
    fail "wrote inside the repository"
fi
if P12_PASSWORD="" bash "$SCRIPT" "$TMP/empty" </dev/null >/dev/null 2>&1; then
    fail "accepted an empty password"
fi

[[ ! -e "$TMP/security.log" ]] || fail "script called security: $(cat "$TMP/security.log")"
echo "PASS"
