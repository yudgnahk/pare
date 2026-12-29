#!/usr/bin/env bash
# Exercises release-adhoc.sh against a fake `swift` (tiny clang binaries) — no Swift build.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/fake-swift" <<FAKE
#!/usr/bin/env bash
arch=""; show=0
while [[ \$# -gt 0 ]]; do
    case "\$1" in --arch) arch="\$2"; shift ;; --show-bin-path) show=1 ;; esac
    shift
done
out="$TMP/bin-\$arch"
[[ -n "\${FAKE_SHARED_BIN:-}" ]] && out="$TMP/bin-shared"
if (( show )); then echo "\$out"; exit 0; fi
mkdir -p "\$out/Pare_PareCore.bundle/Contents/Resources"
echo 'int main(void){return 0;}' | clang -x c -arch "\$arch" -o "\$out/PareApp" -
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>x.Pare-PareCore-resources</string><key>CFBundlePackageType</key><string>BNDL</string></dict></plist>' > "\$out/Pare_PareCore.bundle/Contents/Info.plist"
echo '{"version":1,"entries":[]}' > "\$out/Pare_PareCore.bundle/Contents/Resources/app-catalog.json"
FAKE
chmod +x "$TMP/fake-swift"

# Per-arch bin dirs, then one shared dir (newer SwiftPM: each --arch build overwrites the last).
for shared in "" 1; do
    FAKE_SHARED_BIN="$shared" SWIFT_BIN="$TMP/fake-swift" DIST_DIR="$TMP/dist" SKIP_DISK_CHECK=1 FORCE_BUILD=1 \
        bash "$REPO_ROOT/scripts/release-adhoc.sh"

    for f in Pare.app Pare-1.0-adhoc.zip Pare-1.0-adhoc.dmg SHA256SUMS; do
        [[ -e "$TMP/dist/$f" ]] || { echo "FAIL: missing $f"; exit 1; }
    done
    archs=$(lipo -archs "$TMP/dist/Pare.app/Contents/MacOS/PareApp")
    [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || { echo "FAIL: archs '$archs' (shared='$shared')"; exit 1; }
done

# SIGN_IDENTITY path: a fake codesign records the identity flags, signs ad-hoc for real, and reports a certificate DR.
mkdir -p "$TMP/fakebin"
cat > "$TMP/fakebin/codesign" <<FAKE
#!/usr/bin/env bash
echo "\$*" >> "$TMP/codesign.log"
case "\$1" in
    -dv) printf 'Identifier=com.yudgnahk.pare\nCodeDirectory v=20500 flags=0x10000(runtime)\n' >&2; exit 0 ;;
    -dvv) printf 'Identifier=com.yudgnahk.pare\nCodeDirectory v=20500 flags=0x10000(runtime)\nAuthority=Pare Self-Signed\n' >&2; exit 0 ;;
    -d) [[ "\$2" == "-r-" ]] && { echo "designated => \$FAKE_DR"; exit 0; } ;;
esac
args=(); prev=""
for a in "\$@"; do
    [[ "\$prev" == "--sign" && "\$a" != "-" ]] && a="-"
    args+=("\$a"); prev="\$a"
done
exec /usr/bin/codesign "\${args[@]}"
FAKE
chmod +x "$TMP/fakebin/codesign"

run_signed() {
    rm -f "$TMP/codesign.log"
    PATH="$TMP/fakebin:$PATH" FAKE_DR="$1" SIGN_IDENTITY="Pare Self-Signed" ARCHS=arm64 \
        SWIFT_BIN="$TMP/fake-swift" DIST_DIR="$TMP/dist" SKIP_DISK_CHECK=1 FORCE_BUILD=1 \
        bash "$REPO_ROOT/scripts/release-adhoc.sh"
}

run_signed 'identifier "com.yudgnahk.pare" and certificate root = H"0123456789abcdef0123456789abcdef01234567"' \
    || { echo "FAIL: SIGN_IDENTITY release did not succeed"; exit 1; }
for f in Pare-1.0-signed.zip Pare-1.0-signed.dmg; do
    [[ -e "$TMP/dist/$f" ]] || { echo "FAIL: missing $f"; exit 1; }
done
grep -q -- "--sign Pare Self-Signed --identifier com.yudgnahk.pare --options runtime --entitlements .*PareApp.entitlements .*Pare.app\$" \
    "$TMP/codesign.log" || { echo "FAIL: app not signed with identity + runtime + entitlements"; cat "$TMP/codesign.log"; exit 1; }
if grep -q -- "--sign - " "$TMP/codesign.log"; then echo "FAIL: ad-hoc signing used despite SIGN_IDENTITY"; exit 1; fi

if run_signed 'cdhash H"0123456789abcdef0123456789abcdef01234567"' > "$TMP/neg.log" 2>&1; then
    echo "FAIL: a cdhash designated requirement was accepted with SIGN_IDENTITY"; exit 1
fi
grep -q "pins a cdhash" "$TMP/neg.log" || { echo "FAIL: cdhash rejected for the wrong reason"; cat "$TMP/neg.log"; exit 1; }
echo "PASS"
