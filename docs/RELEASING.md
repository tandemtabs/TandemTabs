# Releasing TandemTabs

TandemTabs ships as a DMG on [GitHub Releases](https://github.com/OMAR-AHMED-SAAD/TandemTabs/releases),
built by CI from a git tag (see [ADR-0003](decisions/0003-distribution-and-license.md)).
The newest stable build is always at:

<https://github.com/OMAR-AHMED-SAAD/TandemTabs/releases/latest/download/TandemTabs.dmg>

## Versioning policy

TandemTabs uses [Semantic Versioning 2.0](https://semver.org): `MAJOR.MINOR.PATCH[-PRERELEASE]`.

| Field | Source |
| --- | --- |
| `CFBundleShortVersionString` (`MARKETING_VERSION`) | The tag, without the `v` (e.g. `v0.3.1` → `0.3.1`) |
| `CFBundleVersion` (`CURRENT_PROJECT_VERSION`) | The CI run number (`github.run_number`), so it always increases |

- **Pre-1.0 (`0.y.z`):** the app is in early development. Any minor bump (`0.2.0` → `0.3.0`) may
  change behavior or the saved-workspace format, and patch bumps are for fixes. There are no
  compatibility promises before 1.0.
- **1.0.0** is the first release with a stable saved-workspace format and a supported feature set.
  After that, MAJOR means breaking changes (for example, persisted data that needs migration or a
  dropped macOS version), MINOR means features, and PATCH means fixes.
- **Pre-releases** use a hyphen suffix: `v0.2.0-beta.1`, `v1.0.0-rc.1`. The release workflow marks
  these as GitHub *pre-releases*, so `releases/latest` keeps pointing at the newest stable version.
  (Prerelease strings in `CFBundleShortVersionString` are fine for Developer ID distribution.
  The Mac App Store would reject them, but TandemTabs is not distributed there.)

## Release steps

1. Make sure `main` is green in CI and `CHANGELOG.md` has the user-facing changes under `## [Unreleased]`.
2. On an up-to-date, clean `main`:
   ```sh
   scripts/bump-version.sh 0.2.0
   ```
   This sets `MARKETING_VERSION` in `project.yml`, turns `[Unreleased]` into `## [0.2.0] - <date>`,
   commits `chore(release): v0.2.0` and creates the annotated tag `v0.2.0`. **It does not push.**
3. Review with `git show HEAD`, then push the commit and the tag:
   ```sh
   git push origin main && git push origin v0.2.0
   ```
4. The **Release** workflow (`.github/workflows/release.yml`) builds and signs the app, notarizes it
   when configured, and creates the GitHub Release with three assets:
   - `TandemTabs-0.2.0.dmg`
   - `TandemTabs-0.2.0.dmg.sha256`
   - `TandemTabs.dmg` (a stable-named copy for the `releases/latest/download/TandemTabs.dmg` link)
5. Check the release page, then download the DMG and launch it on a clean account or Mac if you can.

### Dry run

Use **Actions → Release → Run workflow** and enter a version (e.g. `0.2.0-dryrun`). The workflow
runs the full build, signing and notarization, then uploads the DMGs as a workflow artifact
instead of creating a release. (`workflow_dispatch` only works once the workflow is on `main`.)

### Local build

```sh
scripts/build-release.sh 0.2.0 1     # → build/TandemTabs-0.2.0.dmg (+ .sha256)
```

Without signing environment variables the app is ad-hoc signed. To sign and notarize locally, export
the same variables as CI (see below) with your certificate in the login keychain.

## Signing and notarization

Without any secrets, releases are **ad-hoc signed and not notarized**. They work, but Gatekeeper
blocks the first launch (see [below](#opening-an-unsigned-build-gatekeeper)). Developer ID signing and
notarization need a paid [Apple Developer Program](https://developer.apple.com/programs/) membership
(USD 99/year).

### Required repository secrets

Set these in **Settings → Secrets and variables → Actions → New repository secret**.

| Secret | Required for | Value |
| --- | --- | --- |
| `MACOS_CERTIFICATE_P12_BASE64` | Signing | Base64 of the exported Developer ID Application `.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | Signing | Password chosen when exporting the `.p12` |
| `DEVELOPER_ID_APPLICATION` | Optional | Full identity name, e.g. `Developer ID Application: Jane Doe (AB12CD34EF)`. Auto-detected from the certificate if omitted. |
| `NOTARY_APPLE_ID` | Notarization | Apple ID email of the developer account |
| `NOTARY_TEAM_ID` | Notarization | 10-character Team ID (developer.apple.com → Membership) |
| `NOTARY_PASSWORD` | Notarization | App-specific password for that Apple ID |

Notarization runs only when the certificate secrets **and** all three `NOTARY_*` secrets are set.

### 1. Create the Developer ID Application certificate

1. Enroll in the Apple Developer Program.
2. In Xcode: **Settings → Accounts → (your team) → Manage Certificates… → + → Developer ID Application**.
   You can also create it at developer.apple.com → Certificates → **+** → *Developer ID Application*,
   using a CSR from Keychain Access (Certificate Assistant → Request a Certificate from a Certificate Authority).
   Only the Account Holder can create Developer ID certificates.
3. Confirm it is in your login keychain with its private key:
   ```sh
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```

### 2. Export it as .p12 and base64-encode it

1. In **Keychain Access → login → My Certificates**, expand *Developer ID Application: …* and check
   that the private key is underneath.
2. Right-click the certificate → **Export…** → format *Personal Information Exchange (.p12)* →
   set a strong password (this becomes `MACOS_CERTIFICATE_PASSWORD`).
3. Encode it and copy it to the clipboard:
   ```sh
   base64 -i DeveloperID.p12 | pbcopy
   ```
   Paste it as `MACOS_CERTIFICATE_P12_BASE64`, then delete the `.p12` file:
   ```sh
   rm DeveloperID.p12
   ```

With the GitHub CLI you can skip the clipboard:
```sh
base64 -i DeveloperID.p12 | gh secret set MACOS_CERTIFICATE_P12_BASE64
gh secret set MACOS_CERTIFICATE_PASSWORD        # prompts for the value
```

### 3. Create an app-specific password for notarization

1. Sign in at <https://account.apple.com> → **Sign-In and Security → App-Specific Passwords → +**.
2. Name it (e.g. `TandemTabs notarization`) and copy the generated `xxxx-xxxx-xxxx-xxxx` password.
3. Save the secrets:
   ```sh
   gh secret set NOTARY_APPLE_ID
   gh secret set NOTARY_TEAM_ID
   gh secret set NOTARY_PASSWORD
   ```

To test the credentials locally:
`xcrun notarytool history --apple-id <id> --team-id <team> --password <app-specific-password>`.

### What CI does with them

`release.yml` decodes the `.p12` into a temporary keychain under `$RUNNER_TEMP`, which is deleted at
the end of the job. `scripts/build-release.sh` then:
- signs nested code and the app with `codesign --options runtime --timestamp` (hardened runtime)
- signs the DMG
- runs `xcrun notarytool submit --wait`, then `xcrun stapler staple` on the DMG
- regenerates the SHA-256 file

If notarization is rejected, the script prints the notary log and the job fails.

## Opening an unsigned build (Gatekeeper)

Until Developer ID signing is configured, macOS shows *"TandemTabs" cannot be opened because Apple
cannot check it for malicious software* (or *"…Not Opened"*) the first time you launch it.

1. Open the DMG and drag **TandemTabs** to **Applications**.
2. Open TandemTabs once. macOS blocks it; click **Done** or **OK**.
3. Open **System Settings → Privacy & Security**, scroll to *Security*, and click **Open Anyway** next to
   the TandemTabs message. Authenticate if asked.
4. Open TandemTabs again and choose **Open Anyway** in the dialog.

On macOS 14 you can instead Control-click the app in Finder → **Open** → **Open**. (macOS 15 and
later removed this shortcut, so use System Settings.)

Advanced users can remove the quarantine attribute instead:
`xattr -dr com.apple.quarantine /Applications/TandemTabs.app`.

Verify a download against its checksum file:
```sh
shasum -a 256 -c TandemTabs-<version>.dmg.sha256
```
