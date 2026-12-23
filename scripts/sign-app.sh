#!/bin/bash
# sign-app.sh <app-bundle> — sign a dev build with a stable identity so Full Disk Access survives rebuilds.
# Ad-hoc signatures pin the cdhash, which changes every build; a real certificate pins identifier + anchor.
# Keeps the linker's ad-hoc signature when no identity is available (CI, fresh machine).
set -euo pipefail

APP=${1:?usage: sign-app.sh <app-bundle>}
SCRIPTS_DIR=$(cd "$(dirname "$0")" && pwd)
ENTITLEMENTS="$SCRIPTS_DIR/PareApp.entitlements"

SELF_SIGNED_CN="Pare Self-Signed"

first_hash() {
	printf '%s\n' "$1" | grep -F "\"$2" | grep -vE 'EXPIRED|REVOKED' | head -1 | awk '{print $2}' || true
}

# Developer ID first (matches release builds), then a local dev certificate, then the release self-signed one.
find_identity() {
	local valid all hash
	valid=$(security find-identity -v -p codesigning 2>/dev/null || true)
	for prefix in "Developer ID Application" "Apple Development"; do
		hash=$(first_hash "$valid" "$prefix")
		if [ -n "$hash" ]; then
			echo "$hash"
			return 0
		fi
	done
	# -v hides untrusted self-signed identities (CSSMERR_TP_NOT_TRUSTED), yet codesign signs with them.
	all=$(security find-identity -p codesigning 2>/dev/null || true)
	hash=$(first_hash "$all" "$SELF_SIGNED_CN\"")
	[ -n "$hash" ] && echo "$hash" && return 0
	return 1
}

IDENTITY=${SIGN_IDENTITY:-$(find_identity || true)}
if [ -z "$IDENTITY" ]; then
	cat >&2 <<MSG
note: no code signing identity found — keeping the ad-hoc signature.
      Full Disk Access will have to be re-granted after every rebuild.
MSG
	exit 0
fi

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")

# --identifier pins the requirement to the bundle ID rather than the binary.
if ! codesign --force --sign "$IDENTITY" \
	--identifier "$BUNDLE_ID" \
	--options runtime \
	--entitlements "$ENTITLEMENTS" \
	"$APP" 2>&1; then
	echo "warning: signing failed — restoring an ad-hoc signature so the app still launches." >&2
	codesign --force --sign - "$APP" >/dev/null 2>&1 || true
	exit 0
fi

codesign --verify --strict "$APP"
codesign -d --requirements - "$APP" 2>&1 | grep '^designated' || true
