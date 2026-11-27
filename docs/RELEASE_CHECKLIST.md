# AppPlanter Release Checklist

## 1. Pre-release Validation

- [ ] `xcodebuild test -scheme AppPlanter -destination 'platform=macOS'` passes
- [ ] Start/Stop works for at least two real projects
- [ ] Logs tab updates and log file is created under `~/.appplanter/logs/`
- [ ] URL auto-detection and "Open URL" both work
- [ ] Ports tab refresh and kill action both work
- [ ] Settings toggles persist after app restart

## 2. Safety and Documentation

- [ ] README includes known limitations for shell command execution
- [ ] README includes troubleshooting for permission, path, and launch failures
- [ ] CHANGELOG includes release notes for the target version
- [ ] License and repository metadata are present and up to date
- [ ] The GitHub Sponsors page that `AppLinks.support` opens is live
- [ ] `TermsView`, README *Terms of Use*, and `LICENSE` say the same thing

## 3. Build, Sign, and Notarize

- [ ] Run the sign and notarize script (requires Apple Developer credentials configured locally)
- [ ] Verify the embedded hosts helper is signed by the same team with Hardened Runtime:
  - `codesign -dv --verbose=2 build/AppPlanter.xcarchive/Products/Applications/AppPlanter.app/Contents/MacOS/AppPlanterHostsHelper` (check `flags=0x10000(runtime)` and `TeamIdentifier`)
  - `codesign --verify --deep --strict build/AppPlanter.xcarchive/Products/Applications/AppPlanter.app`
  - `Contents/Library/LaunchDaemons/com.elephantnode.AppPlanter.HostsHelper.plist` is present
- [ ] Verify notarized app:
  - `spctl --assess --type execute --verbose build/AppPlanter.xcarchive/Products/Applications/AppPlanter.app`
- [ ] Verify notarized DMG:
  - `spctl --assess --type open --context context:primary-signature --verbose build/export/AppPlanter.dmg`

## 4. Clean Machine Sanity Check

- [ ] Install from generated DMG on a secondary Mac/user profile
- [ ] Confirm app launches without removing quarantine manually
- [ ] Confirm first-run behavior and notification prompts are acceptable
- [ ] Confirm menu bar actions behave as expected without Xcode attached
- [ ] Terms: with `hasAcceptedTerms` unset, confirm the menu bar shows only the terms, Help, and Quit, `⌘,` opens the terms, and the main window shows no controls
- [ ] Privacy: register an app whose folder is in Documents, start it, confirm the prompt shows the description; deny it, start again, and confirm the alert opens Files and Folders
- [ ] Hosts: back up `/etc/hosts`, install and approve the helper, turn a domain on and off, run Turn All Off and Turn On Previous, then `diff` against the backup — lines outside AppPlanter's section must be unchanged
- [ ] HTTPS: turn it on for an app, approve the prompt, open `https://` in Safari and Chrome with no warning, check hot reload and the page shown while the app is stopped, confirm a proxy on `127.0.0.1:443` still serves its own sites, then remove the certificate in Settings > General and confirm it is gone from Keychain Access

## 5. Publish

Releases go to the public repository `elephantnode/AppPlanter` — `UpdateChecker`
reads its latest release, so a release published anywhere else is invisible to
installed apps.

- [ ] Tag release in git with semantic version (`vX.Y.Z`)
- [ ] Publish the release in `elephantnode/AppPlanter` (tag `vX.Y.Z`, so the update check can compare versions) with:
  - release note summary
  - known limitations
  - troubleshooting links
- [ ] Upload notarized DMG artifact
