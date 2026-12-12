# Self-signed release signing (stable Full Disk Access)

**Status:** script and release wiring are ready and covered by hermetic tests; nothing has been signed with a real self-signed identity yet, and nothing is verified live on macOS 27. The maintainer must create and install the certificate.

## Why

macOS stores a Full Disk Access grant together with the app's *designated requirement* (DR) and re-checks it on every launch. An ad-hoc signature's DR is its code hash, so every update is a new app to TCC ([distribution-adhoc.md](distribution-adhoc.md#full-disk-access--re-grant-after-every-update)). Signed with a certificate, the DR names the bundle ID and the certificate instead:

```
$ codesign -d -r- Pare.app
designated => identifier "com.yudgnahk.pare" and certificate root = H"5c06…"
```

`certificate root = H"…"` (or `leaf`) compares the certificate's SHA-1 hash; it does not ask whether the certificate is trusted. Every build signed with the same key and certificate satisfies the stored requirement, so the grant survives updates.

## What it does not fix

- **Gatekeeper.** The app is still not notarized; first launch still needs **Open Anyway** (or `brew trust` for tap users) and `spctl --assess` still says *rejected*.
- **Trust.** The certificate is not trusted by anyone else's Mac and does not need to be.
- **The switch itself.** Users coming from an ad-hoc build re-grant Full Disk Access one last time (remove the old entry, add the new app). After that, updates keep the grant.

## Create the identity (once)

```bash
bash scripts/create-signing-cert.sh ~/Pare-signing      # prompts for a .p12 password
```

It writes `pare-signing.p12` (key + certificate, mode 600), `pare-signing-cert.pem` and `.cer` to that folder: RSA 2048, CN `Pare Self-Signed`, 10 years, `extendedKeyUsage=codeSigning`, `keyUsage=digitalSignature` (critical), `CA:false`. It refuses a folder inside the repository and never overwrites an existing identity. It **does not touch any keychain**; it prints the commands to run:

```bash
security import ~/Pare-signing/pare-signing.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
security find-identity -p codesigning     # no -v: an untrusted self-signed identity is hidden by -v
```

The `.p12` is exported with SHA1-3DES bags and a SHA-1 MAC. OpenSSL 3+ defaults to AES/PBKDF2 with a SHA-256 MAC, which `security import` rejects with *"MAC verification failed (wrong password?)"* before macOS 15. Both Homebrew OpenSSL and the system LibreSSL (`OPENSSL=/usr/bin/openssl`) produce the compatible format.

If `codesign` later refuses the identity as untrusted, trust it for code signing only in the login keychain: `security add-trusted-cert -p codeSign -k ~/Library/Keychains/login.keychain-db ~/Pare-signing/pare-signing-cert.cer`. Unverified whether this is needed.

## Back up the key

Store the `.p12` and its password in a password manager or encrypted offline storage. **Losing it means a new certificate, a new DR, and every user re-grants Full Disk Access again.** The certificate is valid for 10 years; renewing it changes its hash, so a renewal is another one-time re-grant.

## Sign a release

```bash
SIGN_IDENTITY=<SHA-1 printed by the script> make release-adhoc
```

`release-adhoc.sh` signs the resource bundle and the app with that identity, `--identifier com.yudgnahk.pare`, hardened runtime and `scripts/PareApp.entitlements` (the same flags as `sign-app.sh`). Verification then requires a non-ad-hoc signature, the runtime flag, and a DR naming the bundle ID and a certificate with no `cdhash`. Output is `Pare-<version>-signed.zip/.dmg`. Without `SIGN_IDENTITY` the build stays ad-hoc and unchanged.

`make run-app` (`sign-app.sh`) picks Developer ID, then Apple Development, then `Pare Self-Signed`. A dev build signed with a different certificate has a different DR and replaces the grant for `com.yudgnahk.pare`; use `SIGN_IDENTITY=<same SHA-1> make run-app` to share one grant with releases.

## Publishing a signed release

CI tag releases (`.github/workflows/release.yml`) stay ad-hoc for now: they build without `SIGN_IDENTITY`, publish `Pare-<version>-adhoc.{zip,dmg}` and point the tap cask at the ad-hoc DMG. A signed release is a manual job:

1. Build locally with `SIGN_IDENTITY=<SHA-1> make release-adhoc` and run the checks under [Verify](#verify).
2. Upload the `-signed` assets and a fresh `SHA256SUMS` by hand: `gh release upload <tag> dist/adhoc/Pare-<version>-signed.dmg dist/adhoc/Pare-<version>-signed.zip dist/adhoc/SHA256SUMS --clobber`.
3. Update the tap cask's `url` and `sha256` to the signed DMG by hand.

**Never let a CI ad-hoc release follow a signed one.** The ad-hoc build's DR is its cdhash again, so every user who upgrades re-grants Full Disk Access, and the next signed release costs them another. Until CI signs, every release after the first signed one must be built and published by hand (or the tag-triggered tap update skipped).

Signing in CI needs the `.p12` and its password as repository secrets, imported into a temporary keychain on the runner. Whether the key may leave the maintainer's machine is the maintainer's decision; nothing is wired yet.

## Verify

```bash
codesign -dv dist/adhoc/Pare.app 2>&1 | grep -E "Authority|flags"   # Authority=Pare Self-Signed, flags=…(runtime)
codesign -d -r- dist/adhoc/Pare.app                                 # identifier "com.yudgnahk.pare" and certificate …
codesign --verify --deep --strict dist/adhoc/Pare.app
```

Live check still to do: grant Full Disk Access to build N, install build N+1 signed with the same identity, and confirm Pare still reads protected folders without a re-grant, on macOS 13 and macOS 27.

## Tests

```bash
bash scripts/test-create-signing-cert.sh   # openssl into a temp dir; fails if `security` is called
bash scripts/test-release-adhoc.sh         # fake swift + fake codesign, including the SIGN_IDENTITY path
```
