# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

AppPlanter is a macOS **menu bar app** that manages local development processes. Users register a dev server (name + working directory + shell command), then start/stop it from the menu bar or the main window. It also lists listening TCP ports, streams process logs, and opens project folders in registered editors/terminals. A Hosts tab gives apps local domains such as `myapp.test` and switches groups of `/etc/hosts` entries, written through a privileged helper.

Pure Xcode project, SwiftUI + AppKit, **zero third-party dependencies**.

- Bundle ID: `com.elephantnode.AppPlanter` (tests: `com.elephantnode.AppPlanterTests`)
- macOS deployment target: 26.1 · `SWIFT_VERSION = 5.0` (the target also builds clean under `6.0`, and `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` is set, so new types are main-actor isolated unless marked `nonisolated`)
- Version is `MARKETING_VERSION` in `project.pbxproj` (currently 1.0.0)

## Build & Test

```bash
xcodebuild -scheme AppPlanter -configuration Debug build
xcodebuild test -scheme AppPlanter -destination 'platform=macOS'

# Single test class / single test
xcodebuild test -scheme AppPlanter -destination 'platform=macOS' \
  -only-testing:AppPlanterTests/ShellCommandValidatorTests
xcodebuild test -scheme AppPlanter -destination 'platform=macOS' \
  -only-testing:AppPlanterTests/AppRegistryStoreTests/testSaveAndLoadApps
```

`AppPlanter` is the only scheme; the `AppPlanterTests` XCTest target is hosted by the app (`TEST_HOST`). A third target, `AppPlanterHostsHelper` (command-line tool, built as a dependency), is the root helper that writes `/etc/hosts`; it is embedded at `Contents/MacOS/` and its launchd plist (`LaunchDaemons/`) at `Contents/Library/LaunchDaemons/`. Files in `Shared/` are compiled into both the app and the helper.

**Tests must never touch the real `/etc/hosts` either.** `HostsStoreTests` injects a `FileHostsBackend` over a temp file; the helper's write path takes its file path as a parameter only for that reason, and is always `/private/etc/hosts` in production.

**Tests must never touch the real keychain, trust settings, or port 443.** `LocalCertificateAuthority` takes its key and trust stores by injection (`MemoryKeyStore` / `MemoryTrustStore`) and `HTTPSProxyServerTests` uses a free port. The tests are hosted by the app, so `HTTPSStore.follow` does nothing when `XCTestConfigurationFilePath` is set; keep that guard.

**Tests must never touch `UserDefaults.standard`.** Because the tests are hosted by the app, the standard domain *is* the developer's real data — the original tests deleted their registered apps on every run. Use `TestDefaults.make(_:)` and pass the result into the store under test. Its suite name must **not** start with the app's bundle identifier: a suite named under `com.elephantnode.AppPlanter` gets entangled with the host app's own domain in `cfprefsd`, and the symptom is not a failing assertion but `The test runner hung before establishing connection.`

Release signing/notarization: `tools/release.sh` (archive → export with Developer ID through `tools/ExportOptions.plist` → signature checks → notarize and staple the app and the DMG → `spctl`; `--skip-notarize` stops before contacting Apple). The notarization credentials come only from the keychain profile `AppPlanterNotary` (`xcrun notarytool store-credentials`); never pass a password on the command line or in an environment variable, and never commit a credential. Do not hand the archive's own `.app` to `notarytool`: an Automatic-signed archive carries the Apple Development signature, and only `-exportArchive` re-signs it with Developer ID. Follow `docs/RELEASE_CHECKLIST.md`.

## Architecture

`docs/ARCHITECTURE_MAP.md` holds the full responsibility matrix — keep it in sync when adding a store or manager.

**Scene composition.** `AppPlanterApp` owns every store as `@StateObject` and declares five scenes: `MenuBarExtra` and the `Window` ids `main`, `terms`, `about` and `help`. There is no `Settings` scene: settings are the `MainTab.settings` tab of the main window. `⌘,` (`AppCommands` replaces `.appSettings`), the menu bar, the Quick Switcher and the HTTPS banner all go through `MainWindowNavigator.showSettings`, so do not use `SettingsLink` or `openSettings`. Windows are opened imperatively via `openWindow(id:)` — first launch opens `terms` if `hasAcceptedTerms` is false, otherwise `main` if enabled.

**Two different injection styles, deliberately:**
- `ContentView` and its tab views receive stores through `.environmentObject`.
- `MenuBarView` receives **plain value snapshots** (`MenuBarItemData`) plus closures. Menu bar content is rebuilt cheaply and must not hold observable state. When adding a menu bar action, thread it through as another closure in `AppPlanterApp` rather than injecting a store. `AppPlanterApp.menuBarSections` drops hidden apps through `AppListGrouping.menuBarApps` — an app is shown only if its own `showsInMenuBar` and its group's `AppGroup.showsInMenuBar` are both true, so hiding a group never rewrites the apps' own flags — before it branches on whether any groups exist — filter once at the top, since both the flat and the grouped branch build items.

**Testability split.** UI-facing classes are `@MainActor final class ... ObservableObject`; anything with real logic is pulled out into a stateless `enum` namespace so it can be unit tested without the main actor:

| Pure helper | Owner |
| --- | --- |
| `ProcessExecutionController` (build `Process`, resolve login-shell env) | `ProcessManager` |
| `ProcessLogService` (append + ~200 KB cap, log file naming) | `ProcessManager` |
| `LocalURLDetector` (find `localhost` URL in output) | `ProcessManager` |
| `ProcessExitClassifier` (user stop vs. crash; a requested stop is never a crash, whatever the exit code) | `ProcessManager` |
| `PortOwnerMatcher` (match a listening port to a registered app) | `PortsTabView` |
| `ShellCommandValidator` (regex list of dangerous patterns) | edit sheets |
| `LocalURLValidator` (http/https allowlist for the local URL field) | `EditDevAppSheet`, `URLCommandParser` |
| `ProjectCommandDetector` (guess a start command from directory contents) | `EditDevAppSheet`, `URLCommandRouter` |
| `URLCommandParser` (`appplanter://` URL → `DevAppDraft`) | `URLCommandRouter` |
| `CLIInstaller` (is `plant` on PATH, copy it there) | `CLISettingsTab` |
| `EditorOpener` (launch editor with folder, app icons) | editor UI |
| `EditorOpenScript` (open script presets, folder-support check, run with timeout) | `EditorOpener`, `EditorEditSheet` |
| `RegistryPersistence` (corrupt-data backup, load-failure messages) | registry stores |
| `SettingsBackup` (archive encode/decode, import merge rules) | `BackupSettingsTab`, `UndoChangesSheet` |
| `UninstallPlan` (which steps Undo All Changes takes, and when it must not start) | `UndoChangesSheet` |
| `HostsHelperCompatibility` (is the running helper this app's version) | `HostsHelperManager`, `PrivilegedHostsBackend` |
| `AppListMigration` (legacy group membership → `DevApp.groupID`) | `AppPlanterApp.init`, `SettingsBackup.apply` |
| `AppListGrouping` (per-group sections, sidebar selection) | `AppsTabView`, `GroupSidebarView`, menu bar snapshot |
| `AppOrdering` (reorder within one section) | `AppRegistryStore` |
| `DevAppDrag` (drag payload encode/decode) | `AppsTabView`, `GroupSidebarView` |
| `HostnameValidator`, `HostsFileDocument`, `HostsFileUpdater` (in `Shared/`: validation, managed-block edits, building the new file) | `HostsStore`, the helper |
| `HostsConfigurationEditing` (every configuration change, exclusive groups, Turn All Off / Turn On Previous) | `HostsStore`, hosts UI |
| `HostsPlanBuilder` (desired block entries, conflicts) | `HostsStore` |
| `HostsReconciler` (configuration vs. file) | `HostsStore` |
| `HostsProfileText` (hosts-format text ↔ entries) | `HostsProfileEditSheet`, domain fields |
| `LocalURLRewriter` (put the app's domain into its URL, http or https) | `ProcessManager` |
| `X509Builder`, `CertificateScope` (certificate bytes; which names the CA may sign) | `LocalCertificateAuthority` |
| `TLSClientHelloParser`, `HTTPRequestRewriter` (SNI; HTTP/1.1 request framing and `X-Forwarded-*`) | `HTTPSProxyServer` |
| `HTTPSRouteBuilder` (hostname → dev server) | `HTTPSStore` |
| `AppLanguage` (language codes, effective language) | `AppLanguageStore` |
| `FolderAccess` (is a folder blocked by macOS privacy) | `ProcessManager` |
| `ItemColor` (group and app colors, lenient decoding) | `DevApp`, `AppGroup` |
| `QuickSwitcherAction` (what can be done with the app), `BrowserLaunchPolicy` (when a started app can be opened) | `QuickSwitcherController`, `BrowserLaunchService` |
| `QuickSwitcherAppearance` (chosen or automatic icon colors, monograms, magnification) | `QuickSwitcherView`, `GroupSidebarView`, `AppsTabView`, `HostsTabView` |
| `ThemePalette` (light/dark color values; `ThemePaletteTests` checks WCAG contrast of every text/surface pair) | `Theme` |

Follow this pattern for new logic — do not add branching logic directly into a `@MainActor` store.

**Process lifecycle** (`ProcessManager`): commands run as `/bin/zsh -c <command>` with an environment resolved once at launch by `zsh -l -c env` (cached in `resolvedEnvironment`, fetched in a detached task). Stop is `kill(-pid, SIGTERM)` — signalling the process group is what kills the whole `npm run dev` subtree rather than just zsh. All processes are terminated on `NSApplication.willTerminateNotification` (the block-based observer token **must** stay retained). stdout and stderr share one `Pipe`; output is mirrored to memory and to `~/.appplanter/logs/<app-name>.log`.

The child is a process group leader because **Foundation's `Process` already puts it in a new group** — *not* because of the `setpgid` call after `process.run()`. That call always fails with `EACCES`, since the child has already exec'd by the time the parent reaches it, and its return value is discarded. It is dead code: the grouping, and therefore stop, works without it. Do not treat it as load-bearing, and if you remove it, confirm that stopping still takes down the whole subtree.

**Persistence** is `UserDefaults` holding JSON-encoded `Codable` arrays. Each store takes an injected `UserDefaults` (defaulting to `.standard`) and saves from a `didSet` on its `@Published` array, surfacing failures as `persistenceError`.

**The `didSet` must stay guarded by `isLoading`.** `load()` assigns to the same property, so an unguarded observer calls `save()` while loading and overwrites the stored data with an empty array — this destroyed every registered app on a single decode failure. On a decode failure the raw bytes are now copied to `~/.appplanter/backups/` through `RegistryPersistence` and the stored value is left untouched.

**Adding a non-Optional field to `DevApp` requires a hand-written decoder.** The synthesized `init(from:)` calls `decode` for non-Optionals and ignores the property's default, so a new key throws `keyNotFound` on every stored app and `AppRegistryStore.load()` reports the whole registry as corrupt. `DevApp` therefore keeps an explicit `CodingKeys` + `init(from:)` (encoding stays synthesized) and reads `showsInMenuBar` with `decodeIfPresent(...) ?? true`; `AppGroup` does the same for `legacyAppIDs` and `showsInMenuBar` (and `EditGroupSheet` copies the original group before renaming, so an edit keeps the flag). Optional fields like `groupID` are safe as-is. `color` on both types is optional too, but goes through `ItemColor.decodeIfPresent`, which turns an unknown or broken value into nil (automatic) so that a color can never take the registry with it. `AppListMigration.migrateStoredDataIfNeeded` decodes `[DevApp]` from raw `UserDefaults` too, so it is covered by the same decoder.

Keys: `registeredDevApps`, `registeredAppGroups`, `registeredEditorApps`, `preferredTerminalApp`, `hasAcceptedTerms`, `showWindowAtLaunch`, `notifyOnCrash`, `notifyOnStart`, `appListSchemaVersion`, `hostsConfiguration`, `httpsPort`, `quickSwitcherConfiguration`, and `AppleLanguages` (the app language; the same key System Settings writes, so read it with `CFPreferencesCopyValue` for the app domain only — `UserDefaults` would return the system-wide list). Note `ProcessManager` reads the notification keys straight from `UserDefaults` rather than through `SettingsStore`.

**Group membership lives on `DevApp.groupID`, not on `AppGroup`.** One app belongs to at most one group; `AppGroup` carries only `id` and `name`. Its `legacyAppIDs` decodes the old `appIDs` JSON key for migration only and is never encoded — do not reintroduce it as a second source of truth. `AppListMigration.migrateStoredDataIfNeeded` runs from `AppPlanterApp.init()`, which works because `@StateObject`'s initial value is an autoclosure and so no store has loaded yet; migrating there instead of through the stores avoids both the two-store ordering problem and the `isLoading` guard. If either key fails to decode the migration writes nothing and does not advance `appListSchemaVersion`, leaving the backup-and-alert path to the stores.

**`UserDefaults` is the only copy of the user's settings**, so it is one accident away from total loss — a bundle-id change, a sandbox toggle (prefs then move to `~/Library/Containers/com.elephantnode.AppPlanter/Data/Library/Preferences/`), or tests writing to `UserDefaults.standard` all wipe it silently. Settings > Backup (`BackupSettingsTab` + `SettingsBackup`) exports the whole registry to JSON and imports it back in merge or replace mode. `hasAcceptedTerms` is deliberately **not** in the archive — including it would let an imported file bypass the terms gate. `launchAtLogin` is in it even though it lives in `SMAppService`, not `UserDefaults`: it is read at export and applied only by a Replace import. The helper registration, the local CA, and an installed `plant` are state of the Mac, not settings, and stay out of the archive. Any new persisted setting should be added to `SettingsArchive` too, and `SettingsArchive.currentSchemaVersion` bumped only for changes older builds cannot read. It is currently **2**: dropping `appIDs` from the encoded `AppGroup` makes 1.0.0's synthesized decoder throw `keyNotFound` and report a perfectly good file as damaged, so the bump is what gets it to say "update AppPlanter" instead. Version 1 files still import — `SettingsBackup.apply` runs `AppListMigration.migrate` on the way in.

**Hosts.** `HostsStore` keeps the whole configuration (`appDomains`, `groups`, `profiles`, `lastEnabled`) as one JSON value under `hostsConfiguration`, separate from the app registry so a damaged hosts setting cannot take the apps with it. App domains are keyed by `appID` and live here, not on `DevApp`. `isEnabled` is the user's wish; whether it is actually in the file is decided by reading the file (`HostsReconciler`). Every change goes through `HostsStore.commit`/`attempt`, which computes the new configuration, writes the managed block, and **saves only if the write succeeded** — so a failed toggle leaves both the file and the switch as they were. Writes are serialized through a task queue. The store refuses to write when the block no longer matches the saved configuration (external edit or an interrupted write) and offers Reapply / Turn All Off instead of silently overwriting. Import brings hosts items in turned off (`disablingAll`), so reading a file never changes `/etc/hosts`; the items that were on in the file (or, for an all-off file, its own `lastEnabled`) are carried over as `lastEnabled`, remapped onto the ids that survived the merge, so **Turn On Previous** restores them in one step.

**HTTPS.** Which apps use HTTPS is `AppDomainBinding.usesHTTPS` in the hosts configuration; it never changes `/etc/hosts`. `HTTPSProxyServer` listens **only on IPv6 loopback**, because a proxy such as Caddy in Docker may own `127.0.0.1:443`. Browsers try `::1` first, so every name it does not handle (including app domains with HTTPS off) must be spliced, still encrypted, to `127.0.0.1` on the same port — dropping that breaks the other proxy's sites. The outer listener (`LoopbackListener`) is a BSD socket on purpose: `NWListener` fails with `EADDRINUSE` when IPv4 already holds the port, even with IPv6 selected, while `IPV6_V6ONLY` coexists. Port 443 without root only works on a wildcard bind, so the socket is limited to `lo0` with `IPV6_BOUND_IF` *and* every peer is checked. TLS is terminated by an inner `NWListener` on an ephemeral port. ALPN offers only `http/1.1`: one certificate covers every name, and HTTP/2 would let browsers coalesce different apps onto one connection. `Host` must equal SNI on every request, and ambiguous framing is rejected rather than repaired.

## Conventions

- **Localization is mandatory for user-facing text.** Source language `en`, with `ja` in `AppPlanter/Localizable.xcstrings` (~307 strings). Use `String(localized:)` and `String(format: String(localized: "%@ ..."), …)`. The log-truncation notice in `ProcessLogService` is still hardcoded Japanese — localize it if you touch that file.
- **`xcodebuild` does not register new strings in the catalog.** It emits `.stringsdata` under `DerivedData/…/Objects-normal/<arch>/`, but only a build from Xcode.app merges those back into `Localizable.xcstrings`. After adding strings in a CLI-only session, build once in Xcode or merge the emitted `.stringsdata` by hand, otherwise the new keys are silently missing. When editing the catalog directly, keep existing key order — Xcode's collation is locale-aware and re-sorting produces an enormous diff — and verify format specifiers match between `en` and `ja`.
- Inline code comments in this codebase are written in Japanese; match the surrounding file.
- **App rows are reordered only through `AppRowHandle`.** The card keeps `.onDrag` for moving an app to a group; do not add `List.onMove` (the two drags compete and the first one is often lost) or `.onDrop` reordering on the rows (it goes through file promises and stalls the window). `AppsTabView` must not observe `AppRowReorderController`, or the whole list redraws while dragging.
- `Info.plist` is checked in and hand-maintained (`GENERATE_INFOPLIST_FILE = NO`) — add plist keys there, not to build settings. It declares the drag-and-drop UTI `com.elephantnode.AppPlanter.dev-app` under `UTExportedTypeDeclarations`; `DevAppDrag.contentType` uses `UTType(exportedAs:)`, which **traps at runtime** if that declaration is removed.
- README.md and README.ja.md are mirrored; update both.

## Security posture

**App Sandbox is intentionally disabled** (`ENABLE_APP_SANDBOX = NO`, no `.entitlements` file); Hardened Runtime is on. The app cannot be sandboxed — it spawns arbitrary user shell commands, signals arbitrary PIDs via `PortManager` (`lsof` + `SIGTERM`, escalating to `SIGKILL`), and writes outside the container. Do not "fix" this by enabling the sandbox. It also rules out the Mac App Store for this edition, which requires sandboxing; distribution is Developer ID + notarization. (A separate, much smaller App Store edition that only opens project folders is planned; it would be its own sandboxed target, not this one with the sandbox switched on.)

Consequences to respect when changing code:
- `ShellCommandValidator` produces **warnings for user confirmation**, not a block list — it is not a security boundary, and the terms-of-use screen (`TermsView`, gated on `hasAcceptedTerms`) is what sets user expectations. Keep that gate intact.
- `PortManager` can signal **any** process on the machine, including ones the user did not start. Keep the confirmation dialog, keep SIGTERM before SIGKILL, and keep re-checking that the same pid/port/name is still listening before escalating — a bare pid is not safe to `SIGKILL` after a delay because pids get reused.
- **Commands started by AppPlanter count as AppPlanter for macOS privacy (TCC).** The usage descriptions are in `Info.plist` (English) and `InfoPlist.xcstrings`; keep both in step. `FolderAccess.status` calls `opendir`, which blocks while the user answers a prompt, so call it off the main thread, and only after a command fails or prints a denial. Do not ask for Full Disk Access.
- **Nothing but the terms, Help, About, and Quit is reachable before `hasAcceptedTerms`.** `MenuBarView` gets `needsTerms`, window openers go through `AppPlanterApp.showMain`, and `MainWindowContent` is the last line of defence because macOS can open the window itself (restoration, the Window menu).
- `openLocalURL` only opens `http`/`https`; keep the scheme allowlist when touching URL handling.
- **The `appplanter://` URL scheme must never register anything on its own.** `Info.plist` declares the scheme, `AppDelegate.application(_:open:)` hands the URL to `URLCommandRouter`, and the parsed `DevAppDraft` only ever reaches a pre-filled `EditDevAppSheet` — the user's **Add** click is what calls `appStore.add`. Any app or web page on the machine can open the scheme, so that confirmation sheet is the security boundary; do not add a "trusted"/silent path. `routeURLCommandIfNeeded` also discards the draft when `hasAcceptedTerms` is false, which is what keeps the terms gate from being bypassed by a URL. `AppDelegate` is the receiver rather than `.onOpenURL` because a `MenuBarExtra` app may have no window and a cold launch delivers the URL before the scenes exist.
- The `plant` CLI (`AppPlanter/plant.sh`, bundled to `Contents/Resources/` by the synchronized folder) is a thin URL builder with no privileges of its own; it never touches `UserDefaults`, which keeps the app the sole writer of the registry. Its percent-encoding runs byte-wise under `LC_ALL=C` — encoding per character corrupts non-ASCII paths. `CLIInstallerTests` asserts that the script's `SCHEME` still matches `URLCommandParser.scheme`, since changing one alone silently breaks the CLI.
- **Settings > Command Line installs `plant` by copying, never by symlinking.** A symlink into the bundle would make `chmod` follow through to the signed original. `CLIInstaller` also determines installation by searching the **login shell's** `PATH` (via `ProcessExecutionController.fetchShellEnvironment`, off the main thread) rather than a fixed location — a GUI app's own `PATH` comes from launchd and is not what the user sees in Terminal. That also means no new persisted setting, so `SettingsArchive` is unaffected.
- **An editor's `openScript` runs as `/bin/zsh -c <script> appplanter-open <folder> <appPath>`** — for tools like Orca that ignore a folder handed over by `NSWorkspace` (Orca only accepts Markdown files via `open-file`). Keep the folder and app path as positional arguments (`$1`, `$2`); interpolating them into the script text would let a directory name containing `'` or `$` run as a command. Like `DevApp.shellCommand`, the script travels in the backup archive and only runs on the user's click. Presets live in `EditorOpenScript.presetScript(forBundleIdentifier:)`, and the Orca preset calls the CLI inside `Orca.app` rather than `orca` on `PATH`, which Orca's own installer can leave unreadable (a root-owned `lrwx------` symlink). `openScript` is Optional, so no hand-written decoder or `SettingsArchive` schema bump was needed.
- **A command-only editor is an `EditorApp` with an empty `appPath`** (`isCommandOnly`) whose `openScript` is the command, e.g. `cursor .` — it works because the script's working directory is the project folder. `$2` is then empty and no app is activated afterwards; `EditorOpener.isInstalled` is always true for it. Representing it by the empty path rather than a new field keeps old data and archives unchanged, but anything keyed on `appPath` must special-case it — `SettingsBackup.editorIdentity` compares command-only editors by command, otherwise every one of them would collide on `""` during a merge import.
- **`/etc/hosts` is written only by `AppPlanterHostsHelper`**, a LaunchDaemon registered through `SMAppService.daemon` and approved once by the user in System Settings. Its XPC interface takes **entries and an expected SHA-256 only — never a path, a command, or block text**. The helper re-validates every entry with `HostnameValidator`, renders the block itself, refuses if the file changed since the app read it, refuses non-regular or immutable files, and replaces the file through a temp file + `rename` with the original mode and owner. Lines outside the `# >>> AppPlanter managed block` markers are never changed. The helper exits 60 seconds after its last connection closes (`IdleExit`, checked on the write queue so it never exits mid-write); the plist has no `KeepAlive`, so launchd starts the copy inside the current app bundle on the next request. Before every write the app asks `protocolVersion` on the same connection and writes nothing if it differs (`helperOutdated`); the Hosts tab then offers **Update Helper** (unregister → register). Raise `HostsHelperConstants.protocolVersion` whenever the protocol *or the helper's behaviour* changes — it is 2 because version 1 never exits, so only the version tells an old resident process apart. Both sides pin the peer with `setCodeSigningRequirement` (`HostsHelperConstants`: identifier + team `P4Q6T79UFJ`); keep those requirements in sync with the bundle ids and team. Keep the interface this narrow — a root process that accepts arbitrary paths or text would be a privilege-escalation hole for any app that can impersonate the client. `SMAppService` reports `.notFound` for a daemon that has never been registered, so `HostsHelperRegistration` treats that as "not installed" when the plist is bundled.
- **Undo All Changes (Settings > General) is the only way to remove everything AppPlanter added to the Mac**, and its order is load-bearing (`UninstallPlan`): a settings backup first, then the hosts block (`disableAllAndRemoveBlock`), the CA, the helper, the login item, and `plant`. The block can only be removed through the helper, so when a block is present and the helper is not `.enabled` the plan has a blocker and nothing runs — unregistering the helper first would strand the block. `plant` is removed only if `CLIInstaller.isAppPlanterScript` recognizes it. Registered apps, settings, and `~/.appplanter` are never deleted; the sheet shows the commands instead.
- **The local CA is a trust anchor on the user's Mac; keep it narrow.** `X509Builder.makeAuthority` writes critical name constraints: reserved TLDs, otherwise only exact registered domains (never a whole custom TLD such as `.plant`), and it excludes all IP addresses, which DNS constraints do not cover. The key is non-extractable in the login keychain, trust is user-domain and SSL-only, and nothing creates or widens it except `HTTPSSetupSheet`. `authority.json` is only a record: it is used only if its certificate matches the keychain key, and every issued certificate is evaluated with `SecTrust` before use. The key and trust are never part of `SettingsArchive`. Upstreams are limited to loopback `http`, and the proxy does not listen before the terms are accepted.
- **The Quick Switcher never selects a start or stop action by itself.** The editor step starts on an editor; if the selected action disappears, or the app's command changes, nothing runs. `LocalPortProbe` connects only to loopback addresses and sends nothing.
- The only network call in the app is `UpdateChecker` hitting the GitHub releases API. Nothing else should phone home.

## Distribution

AppPlanter is open source under the MIT License (`LICENSE`), and the public repository `elephantnode/AppPlanter` holds the source, the releases and the Issues. Every external URL the app opens — that repository, its Issues, the latest-release API, and the GitHub Sponsors page — is defined once in `AppLinks`; change links there. Sponsoring is optional and unlocks nothing, so it never needs a licence check. The terms text exists in three places that must agree: `TermsView`, the README *Terms of Use* section, and `LICENSE`.
