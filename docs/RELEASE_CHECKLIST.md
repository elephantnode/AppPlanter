# AppPlanter Release Checklist

## 1. Pre-release Validation

- [ ] `xcodebuild test -scheme AppPlanter -destination 'platform=macOS'` passes
- [ ] Start/Stop works for at least two real projects
- [ ] Logs tab updates and log file is created under `~/.appplanter/logs/`
- [ ] A log file past 50 MB moves to `<app-name>.log.1` (only one is kept), and starting the app again removes the `.log.1`
- [ ] URL auto-detection and "Open URL" both work
- [ ] Ports tab refresh and kill action both work
- [ ] Settings toggles persist after app restart

## 2. Safety and Documentation

- [ ] `docs/GUIDE.md` includes known limitations for shell command execution
- [ ] `docs/GUIDE.md` includes troubleshooting for permission, path, and launch failures
- [ ] CHANGELOG includes release notes for the target version
- [ ] License and repository metadata are present and up to date
- [ ] The GitHub Sponsors page that `AppLinks.support` opens is live
- [ ] `TermsView`, README *Terms of Use*, and `LICENSE` say the same thing
- [ ] If the release touches permissions, the hosts helper, certificates or HTTPS, the `appplanter://` URL, or the AI agent integration, run a security review of the changes since the last release tag (for example `/security-review` in Claude Code) and confirm which files it actually read before trusting a "no findings" result

## 3. Build, Sign, and Notarize

`tools/release.sh` archives the app, exports it with Developer ID
(`tools/ExportOptions.plist`), checks the signatures, notarizes the app and the DMG,
staples both, and runs Gatekeeper on them. It stops at the first step that fails.

One-time setup on the release Mac:

- [ ] `Developer ID Application: … (P4Q6T79UFJ)` is in the login keychain (`security find-identity -v -p codesigning`)
- [ ] Store the notarization credentials in the keychain — the app-specific password is prompted for and never passed on the command line:
  `xcrun notarytool store-credentials AppPlanterNotary --apple-id <Apple ID> --team-id P4Q6T79UFJ`

For each release:

- [ ] Set `MARKETING_VERSION` to the release version and raise `CURRENT_PROJECT_VERSION` by one (`agvtool next-version -all`). The build number only ever goes up, and the app and the helper share it. `agvtool` also rewrites `CFBundleVersion` in `AppPlanter/Info.plist` to the literal number; put it back to `$(CURRENT_PROJECT_VERSION)` (`git checkout -- AppPlanter/Info.plist`) so the project setting stays the only source
- [ ] Commit, so the build matches a commit (the script warns about uncommitted changes)
- [ ] Dry run without contacting Apple: `tools/release.sh --skip-notarize`
- [ ] Review the generated DMG in Finder in light and dark appearance: full background and footer visible, native app/Applications icons and labels aligned, no overlap, and no unnecessary chrome. See [DMG design and regeneration](DMG_DESIGN.md)
- [ ] Read back the mounted DMG with `/usr/bin/python3 tools/dmg/verify_layout.py <mount-point>` (Finder settings, Applications link, and both Retina TIFF representations)
- [ ] Full run: `tools/release.sh`
- [ ] The script has checked, for both `AppPlanter.app` and `Contents/MacOS/AppPlanterHostsHelper` in `build/export/`: `Authority=Developer ID Application`, `TeamIdentifier=P4Q6T79UFJ`, a secure timestamp, Hardened Runtime, no `get-task-allow`, and `x86_64 arm64`; and that `Contents/Library/LaunchDaemons/com.elephantnode.AppPlanter.HostsHelper.plist` is in the bundle
- [ ] The `Checksum` step wrote `build/export/AppPlanter-X.Y.Z.dmg.sha256` and its own check reported `OK`
- [ ] Both Gatekeeper checks at the end report `accepted` with `source=Notarized Developer ID`:
  - `spctl --assess --type execute --verbose=2 build/export/AppPlanter.app`
  - `spctl --assess --type open --context context:primary-signature --verbose=2 build/export/AppPlanter-X.Y.Z.dmg`
- [ ] If notarization is rejected, the script prints Apple's log; `xcrun notarytool log <submission id> --keychain-profile AppPlanterNotary` shows it again

## 4. Clean Machine Sanity Check

Do this on a second Mac or user account. On the development Mac, every Xcode and `xcodebuild` build leaves another `AppPlanter.app` with the same bundle identifier and build number (DerivedData, scratch directories, mounted DMGs). macOS resolves the helper by those two values, so a development copy can be picked instead of the installed one: the helper is then refused with `Launch Constraint Violation`, and approving it in System Settings changes nothing. If that happens, list the copies with `lsregister -dump | grep -E '^path: .*/AppPlanter\.app'` (`lsregister` is in `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/`), delete the build copies, eject the DMGs, and if the helper still does not start, `sudo sfltool resetbtm` and restart.

- [ ] Install from generated DMG on a secondary Mac/user profile
- [ ] Confirm app launches without removing quarantine manually
- [ ] Confirm first-run behavior and notification prompts are acceptable
- [ ] First launch opens the terms by itself: on an account that has never run AppPlanter, open the installed app once and confirm the **terms window appears without clicking the menu bar icon**. After accepting, quit with the main window closed and launch again (so no window is restored): with **Show window at launch** on, the main window opens by itself; with an app using HTTPS, `https://<its domain>` answers before the menu is ever opened. Launch work must run from `AppDelegate`, not from the menu's content, which appears only once the menu is opened
- [ ] Confirm menu bar actions behave as expected without Xcode attached
- [ ] Terms: with `hasAcceptedTerms` unset, confirm the menu bar shows only the terms, Help, and Quit, `⌘,` opens the terms, and the main window shows no controls
- [ ] URL request: `open "appplanter://add?dir=/tmp/review-test&name=<a registered name>&cmd=npm%20run%20dev%0Aecho%20second-line"` opens **Review App Request** with the warning, both command lines visible, and the line-break concern; **Return** does not add it, and **Add** stays disabled until the name is changed (also in a hand-opened **New App** form)
- [ ] Privacy: register an app whose folder is in Documents, start it, confirm the prompt shows the description; deny it, start again, and confirm the alert opens Files and Folders
- [ ] Hosts: back up `/etc/hosts`, install and approve the helper, turn a domain on and off, run Turn All Off and Turn On Previous, then `diff` against the backup — lines outside AppPlanter's section must be unchanged
- [ ] Undo All Changes: with hosts entries on, HTTPS set up, the helper installed, Launch at Login on, and `plant` installed, run Settings > General > Undo All Changes…, then confirm: `diff` of `/etc/hosts` against the backup taken before the first hosts change shows no difference, `sudo launchctl print system/com.elephantnode.AppPlanter.HostsHelper` fails, Keychain Access has no "AppPlanter Local CA", the login item is gone, `which plant` finds nothing, and the backup in `~/.appplanter/backups/settings-before-undo-*.json` imports back with **Turn On Previous** restoring the entries
- [ ] Helper update: with a helper from an older build still running (protocol version 1), install the new build over it, open the Hosts tab, and confirm **Update Helper** appears and switching an entry works after updating; `ps -ax | grep AppPlanterHostsHelper` shows the helper gone about a minute after the last change
- [ ] Hosts as a standard user: in a non-administrator account, confirm a profile with `127.0.0.1 myapp.test` and `192.168.x.x nas.test` entries turns on, one with a public address (for example `203.0.113.5 myapp.test`) is refused with the "Only administrators can point a name…" message, and one with a real name (for example `127.0.0.1 apple.com`) is refused with the "Only administrators can add names…" message, each leaving `/etc/hosts` unchanged
- [ ] Hosts confirmation: turn on a profile with `192.168.x.x staging.example.com` from the menu bar and confirm a "Write these lines to /etc/hosts?" alert lists that line with no default button — **Return** does nothing and **Escape** cancels; Cancel leaves `/etc/hosts` and the switch unchanged, and **Write to /etc/hosts** writes it. A profile with only `127.0.0.1 myapp.test` turns on without asking
- [ ] One copy at a time: with the released app running, open a Debug build from Xcode and confirm an "AppPlanter is already running" notice names the released copy and its version, the Debug build quits after **OK**, and the released app's apps, hosts switches, and `/etc/hosts` are unchanged. `plant add` run while both are open reaches the released app's Review App Request
- [ ] AI agents: with **Allow AI agents to connect** off, `appplanter-agent apps` says access is off and `~/.appplanter/agent/control.sock` does not exist; turn it on and confirm `ls -l ~/.appplanter/agent` shows the folder `drwx------` and the socket `srw-------`, `appplanter-agent find` in a registered project names it, and `appplanter-agent logs <app>` is refused until **Allow reading logs** is on. Register the tool in Claude Code with the command from the tab, check `/mcp` lists the six tools, and that a `nc -U ~/.appplanter/agent/control.sock` connection gets no answer (not the signed tool)
- [ ] AI agents operating apps: with **Allow agents to start and stop apps** off, `appplanter-agent start <app>` answers that it is off. Turn it on: the first `start` shows "Allow “appplanter-agent CLI” to operate your apps?" with **Don't Allow** as the default and the command answers `approvalRequired`; **Don't Allow** makes the next `start` fail with `clientDenied` without a dialog; after quitting, allowing, and running it again the app starts and the URL is printed once it answers. `stop` waits until it has stopped. An app under **Apps Agents Cannot Operate** answers `appExcluded`. With another process listening on an app's loopback URL port, `start` answers `portInUse` naming that process and leaves it running. `domain <app> off/on` changes `/etc/hosts` and a non-development line still shows the "Write these lines" alert. In Claude Code, asking to start a registered app shows the dialog once and then starts it
- [ ] AI agent requests: with **Accept requests from agents** off, `appplanter-agent request register` answers that requests are off. Turn it on: in an unregistered folder it prints a request id and `pending`, AppPlanter shows **Review App Request** with "The AI agent “appplanter-agent CLI” asked to add this app", **Return** does not add it, and after **Add** `request status <id>` shows `approved` with the app id (Cancel shows `declined`). A second request while one is open answers `busy`. `request domain <app> myapp.test` shows the lines to be written with **Cancel** as the default and writes them on **Add Domain**; `request domain <app> example.com` is refused without a dialog. With a process AppPlanter did not start listening on a port, `request stop-port <port>` shows its pid, name, and command and stops it on **Stop Process**. Ticking "Ignore requests from this agent" makes later requests fail with `clientDenied` without a dialog
- [ ] Log export and stray servers: in the Logs tab, **Copy for AI** puts a header (app, folder, command, status, URL) and the last 300 lines on the clipboard, and **Export…** writes a `-rw-------` file. `appplanter-agent export <app>` prints a path under `~/.appplanter/exports` (folder `drwx------`), and a 21st export removes the oldest. Start a registered app's dev server from Terminal in its folder: the Ports tab marks it "In <app>'s folder" in orange with a count, `appplanter-agent strays` lists it, and `appplanter-agent start <app>` answers `portInUse` mentioning an earlier copy and `request_stop_process`
- [ ] Phase 4: in a `git worktree add` folder of a registered app, `appplanter-agent find` names the original app and branch, and `request worktree --port <n>` opens Review App Request with `<app> (<branch>)`, the worktree folder, and `PORT=<n> <command>`. With **Stop apps an agent started when it disconnects** on, an app started from Claude Code shows the agent's name in the Apps tab and stops when the Claude Code session ends; an app restarted by hand keeps running, and `appplanter-agent start` from Terminal is never stopped.
- [ ] Release helper and development builds: with the released helper installed, a Debug build from Xcode cannot change `/etc/hosts` (its XPC replies are refused by the code-signing requirement), and the released app can
- [ ] HTTPS scope: the Set Up HTTPS sheet lists every domain outside `.test`/`.localhost`/`.internal` that the certificate will cover, warns about them, and the HTTPS checkbox is disabled for an app whose only domain has no dot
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
- [ ] Upload the notarized `build/export/AppPlanter-X.Y.Z.dmg` and `build/export/AppPlanter-X.Y.Z.dmg.sha256` (written by the script after stapling, since stapling changes the DMG)
- [ ] Put the SHA-256 in the release notes too, so it can be compared without trusting the uploaded file alone
- [ ] Download the DMG from the published release and check it: `shasum -a 256 -c AppPlanter-X.Y.Z.dmg.sha256` in the download folder reports `OK`
