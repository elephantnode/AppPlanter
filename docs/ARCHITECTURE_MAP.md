# AppPlanter Architecture Map

This page summarizes the current architecture so each component can be explained quickly.

## 1) Runtime Composition

- Entry point: `AppPlanter/AppPlanterApp.swift`
- Shared state objects:
  - `ProcessManager`
  - `AppRegistryStore`
  - `GroupRegistryStore`
  - `EditorRegistryStore`
  - `PortManager`
  - `SettingsStore`
  - `AppLanguageStore`
  - `HostsStore`
  - `HTTPSStore`
  - `HostsHelperManager`
- Main surfaces:
  - Menu bar (`MenuBarView`)
  - Main window tabs (`ContentView` + tab views: Apps / Editors / Logs / Ports / Hosts / Settings)
  - Apps tab is a two-column split: `GroupSidebarView` (group management, drop target) + the app list
  - Settings tab (`SettingsTabView`): General / Notifications / Command Line / Backup in a left column. Opened from outside through `MainWindowNavigator.showSettings`
  - About/Help/Terms windows

## 2) Responsibility Matrix

| Component | Main responsibility | Inputs | Outputs / Side effects | Dependencies |
| --- | --- | --- | --- | --- |
| `AppPlanterApp` | Compose scenes and inject stores | App launch, user window/menu actions | Opens windows, routes actions to managers | SwiftUI App lifecycle, all stores/managers |
| `AgentService` | Open or close the agent socket with the settings and terms; answer from a snapshot; keep recent requests in memory | `SettingsStore` switches, socket requests | Snapshot of apps, processes, hosts, HTTPS; `activity` for Settings > AI Agents | `AgentControlServer`, `AgentRequestHandler`, all read-only stores |
| `AgentOperator` | Operate registered apps for agents: start (port check, readiness wait, crash log tail), stop, restart, open in editor/terminal/browser, existing hosts items on/off | Resolved `DevApp`, request params, `Environment` closures | `AgentOperationResult` or `AgentError` | `ProcessManager`, `EditorOpener`, `HostsStore.attempt`, `AgentPortConflict`, `AgentReadiness`, `LocalPortProbe` |
| `AgentService` requests | Request tier: open a request in `AgentRequestBook`, reply `pending`, then show the Review App Request sheet (`URLCommandRouter.submitAgentDraft`) or a confirmation alert; carry out the change only on confirmation | `request_*` and `get_request` | `AgentRequestStatus` | `AgentRegistrationDraft`, `AgentDomainRequest`, `AgentStopRequest`, `HostsStore.attempt`, `PortManager.terminateProcess` |
| `AgentLaunchLedger` | Who started each run, and which runs to stop when an MCP session disconnects | Launch records (connection, client, mode, pid), current pids | `startedBy`; app ids to stop | — |
| `GitWorktree` / `AgentWorktreeDraft` | Recognize a git worktree of a registered app; draft its registration | `.git` file and `HEAD`, original app | `worktreeOf`; `DevAppDraft` for Review App Request | `AgentRegistrationDraft` |
| `LogExport` | Log export with a header (app, folder, command, start time, status, URL); tail read; owner-only exports folder | `DevApp`, run state, log file | Document text; file in `~/.appplanter/exports` (0600, 20 newest kept) | `PrivateFiles`, `ProcessLogService` |
| `StrayServerFinder` / `ProcessWorkingDirectory` | Find listeners in registered apps' folders that AppPlanter did not start | Ports, cwd per pid, apps, AppPlanter's running apps | `StrayServer` list (Ports tab, `list_stray_servers`, `portInUse` hint) | `proc_pidinfo`, `AgentAppMatcher`, `PortOwnerMatcher` |
| `AgentControlServer` / `AgentPeerVerifier` | Unix domain socket for `appplanter-agent`; reject peers that are not the signed tool of the same user | Connections, newline-delimited `AgentRequest` | `AgentResponse` lines | `Security` (audit token), `PrivateFiles` |
| `AgentRequestHandler` | Answer `hello`, `list_apps`, `get_app`, `find_app_for_path`, `read_logs`, `list_ports`, `get_hosts_state` | `AgentRequest`, `AgentSnapshot` | JSON results or `AgentError` | `AgentPermissionPolicy`, `AgentAppMatcher`, `LogTail`, `PortManager.fetchListeningPorts`, `PortOwnerMatcher` |
| `appplanter-agent` (`AppPlanterAgent/`) | MCP server on stdio and CLI for agents | MCP JSON-RPC or command-line arguments | Requests over the socket; launches AppPlanter in the background if needed | `MCPSession`, `AgentSocketClient` |
| `SingleInstancePolicy` | Keep one AppPlanter running: a copy opened after another one defers to it | Own and other instances' pids and process start times (`sysctl`) | The earlier instance to defer to, or nil; `AppDelegate` then skips migration and launch work, forwards URLs, shows a notice, and quits | `sysctl` |
| `ContentView` | Main navigation and modal orchestration | User tab/sheet interactions | Calls store CRUD, displays alerts | `AppRegistryStore`, `ProcessManager`, `EditorRegistryStore`, `GroupRegistryStore`, `PortManager` |
| `ProcessManager` | Process lifecycle (one `RunningProcess` per launch), log files, URL detect, notifications | `DevApp` start/stop/open actions, process output | Spawns/kills shell processes, writes raw output to the log file, hands decoded text to `LogStore`, sends notifications | `Process`, `Pipe`, `NSWorkspace`, `UNUserNotificationCenter`, `UserDefaults`, `LogStore` |
| `LogStore` | The on-screen log of each app, kept apart from process state so output does not redraw the whole app | Decoded output, system lines, clear | Batched `textsByAppID` (at most every 100 ms); observed by `LogsTabView` only, which shows it through `LogTextView` (`NSTextView`, appends only) | `ProcessLogService` |
| `AppRegistryStore` | Persist app definitions | CRUD from Apps UI | Reads/writes `registeredDevApps` in `UserDefaults` | `UserDefaults`, `Codable` |
| `GroupRegistryStore` | Persist app groups (name, color, and order; membership lives on `DevApp.groupID`) | CRUD and reorder from Groups UI | Reads/writes `registeredAppGroups` in `UserDefaults` | `UserDefaults`, `Codable` |
| `AppListMigration` | Move legacy `AppGroup.appIDs` membership onto `DevApp.groupID` | Stored apps/groups, or an imported archive | Migrated apps/groups; rewrites `UserDefaults` once, gated by `appListSchemaVersion` | `UserDefaults`, `RegistryPersistence` |
| `AppListGrouping` | Split apps into per-group sections; resolve the sidebar selection (`AppListSelection`) | Apps, groups, current selection | Ordered sections (Ungrouped last), the selection's apps, a selection that falls back to `.all` when its group is gone | — |
| `GroupSidebarView` | Apps tab left column: list, create, reorder, edit, color, delete groups; accept dropped apps | Selection binding, drag payloads | `GroupRegistryStore` CRUD/reorder, `AppRegistryStore.setGroup` | `AppListGrouping`, `DevAppDrag`, both registry stores |
| `DevAppDrag` | Encode/decode the dragged `DevApp.id` | A `DevApp`, or dropped `Data` | `NSItemProvider`, or a validated `UUID` | `UniformTypeIdentifiers` (UTI declared in `Info.plist`) |
| `AppRowReorderController` / `AppRowHandle` | Reorder app and editor rows with the handle: tracking, insertion line, edge scrolling | Mouse events on the handle | `AppRegistryStore.move`, `EditorRegistryStore.move` | `AppOrdering`, `NSTableView` |
| `AppOrdering` | Reorder apps within one section, pinning the rest (editors use it with all their ids) | Apps or editors, drag offsets, the section's rendered ids | Reordered array | — |
| `EditorRegistryStore` | Persist editors and preferred terminal | CRUD from Editors UI | Reads/writes editor lists and terminal choice | `UserDefaults`, `Codable` |
| `EditorOpener` | Open a project folder in a registered editor | `DevApp`, `EditorApp` | Hands the folder to the app via `NSWorkspace`, or runs the editor's open script and then activates the app; a command-only editor (empty `appPath`) just runs its command | `NSWorkspace`, `EditorOpenScript`, `ProcessExecutionController` |
| `EditorOpenScript` | Presets, folder-support check, and execution for editors that need a command instead of a folder (e.g. Orca) | Script text, project folder, app path, login-shell environment | nil on success, or a user-facing failure message; kills the process group on timeout | `Process`, `Bundle` |
| `AppLanguageStore` | App language and whether a relaunch is needed | Settings > General, backup import | Writes the app's own `AppleLanguages`; `AppRelauncher` reopens the app after it quits | `CFPreferences`, `UserDefaults` |
| `SettingsStore` | User preferences and login item registration | Settings toggles | Updates `UserDefaults`, registers app with `SMAppService` | `ServiceManagement`, `UserDefaults` |
| `PortManager` | Inspect listening ports and terminate process by PID | User refresh/kill actions | Executes system commands and updates port list | Shell tooling (`lsof`, `ps`), process signals |
| `ProcessExitClassifier` | Decide whether a process exit was a user stop or a crash | Exit code, whether AppPlanter requested the stop | `.stopped` or `.crashed(exitCode:)` | — |
| `ProcessStopCheck` | Decide whether the process chosen for stopping is still the same listener (same pid, port, and process name) right before SIGTERM and SIGKILL | Target `PortInfo`, a fresh `lsof` list | Bool; `PortManager.terminateProcess` sends nothing when false (`StopOutcome.noLongerListening`) | — |
| `AgentClientName` | Make an agent's self-reported name safe to show in dialogs and to key approvals on: spaces and line breaks become one space, invisible and bidi characters are removed, 80 characters at most | `AgentClientInfo.name` | Display name | `URLRequestReview.isInvisible`, `isLineBreak` |
| `AgentAuditLog` | Record agent calls, requests opened and answered, and stops on disconnect in the unified log (`agent-audit`) | Client name, method, selected parameters, result; `AgentRequestBook` before and after, with the client that opened each request | `os.Logger` entries (no commands, URLs, search terms, or log text) | `AgentRequestStatus` |
| `PortOwnerMatcher` | Decide which registered app owns a listening port | `PortInfo` rows, running apps (launched PID + detected URL port) | Port id → owning app, or nil for processes AppPlanter did not start | — |
| `FolderAccess` | Tell a macOS privacy denial (`EPERM`) from other read failures of a working directory | Path, process output | `ProcessManager.onFolderAccessBlocked` → alert with a link to Files and Folders | `opendir` |
| `MainWindowContent` | Show `ContentView` only after the terms are accepted | `SettingsStore.hasAcceptedTerms` | Opens the terms window otherwise | `ContentView`, `TermsRequiredView` |
| `ShellCommandValidator` | Warn on risky shell command patterns | Shell command text | Warning list for UI confirmation | Regex patterns |
| `URLRequestReview` | What the Review App Request sheet points out | Draft fields, registered apps | Concerns (line breaks, invisible or blank-looking characters, a long command, risky command, same folder) | None |
| `ImportCommandReview` | Which commands a settings import brings in that need a look before they run | `ImportOutcome`, current settings | Apps and editors whose new command or open script has line breaks, invisible characters, or a `ShellCommandValidator` warning | `URLRequestReview` |
| `AppNameConflict` | Refuse a name that would share another app's log file | Name, app being edited, registered apps | The conflicting app, or nil | None |
| `WorkingDirectoryCheck` | Refuse a working directory that is missing, a file, or relative (a missing folder under `/tmp` could later be created by someone else) | Path, app being edited | The problem, or nil | `stat` (off the main thread) |
| `LocalURLValidator` | Enforce the `http`/`https` allowlist on the local URL field | Raw URL text | Display message, or nil when acceptable | — |
| `ProjectCommandDetector` | Guess a start command from the files in a directory | Working directory URL | Suggested command, or nil | `FileManager` |
| `URLCommandParser` | Parse an `appplanter://` URL into a `DevAppDraft` | URL from the CLI, another app, or a web page | Draft values, or a `URLCommandError` | `LocalURLValidator` |
| `URLCommandRouter` | Hold the parsed request until the UI can confirm it | Parsed command from `AppDelegate` | `pendingDraft` for the confirmation sheet, or an error alert | `URLCommandParser`, `ProjectCommandDetector` |
| `CLIInstaller` | Decide whether `plant` is on the login shell's PATH, and copy it there | Login-shell `PATH`, the bundled `plant.sh` | Install state, or a copy into the chosen folder with mode 755 | `FileManager`, `Bundle` |
| `CLISettingsTab` | Install/update/remove UI for the `plant` command | Button actions, login-shell environment | Calls `CLIInstaller`, shows the `.zshrc` hint when the folder is off `PATH` | `CLIInstaller`, `ProcessExecutionController` |
| `SettingsBackup` | Encode/decode the settings archive and compute the result of an import | `SettingsArchive`, current store contents, import mode | New store contents plus an added/skipped summary | `SettingsArchive`, `RegistryPersistence` (file name only) |
| `PrivateFiles` | Keep `~/.appplanter` readable by its owner only (logs hold dev-server output, backups hold commands) | Folder or file URL | Folders created 0700, files 0600; at launch, existing `~/.appplanter`, `logs`, `backups`, `https` tightened to 0700 | `FileManager` |
| `AppLinks` | Single source of every external URL: the AppPlanter page and the developer site on elephantnode.com, the public repository, its Issues, the latest-release API, the GitHub Sponsors page (one common URL, optional per-language pages chosen by the display language through `currentSupport`) | Display language for the Sponsors page | `URL`s | — |
| `UpdateChecker` | Compare the installed version with the latest release (the app's only network request); tells the user, never installs | About window appearance, Retry, an hourly tick that checks at most once a day (`UpdateCheckPolicy`) while the terms are accepted and the setting is on | `.upToDate` / `.available(version:url:)` / `.failed`, shown in About and as a menu bar item | `URLSession`, `AppLinks.latestReleaseAPI`, `lastUpdateCheck` in `UserDefaults` |
| `BackupSettingsTab` | Export/import UI | Save/open panels, confirmation | Writes the archive file, assigns the result to every store, snapshots the previous settings | `SettingsBackup`, all registry stores, `SettingsStore`, `ProcessManager` |
| `HostsStore` | Persist the hosts configuration and apply it to `/etc/hosts` | ON/OFF and edits from the Hosts tab, app rows, menu bar | Commits a change only after the managed block was written; exposes file status and the last failure | `HostsFileBackend`, `HostsPlanBuilder`, `HostsReconciler`, `UserDefaults` |
| `HostsConfigurationEditing` | Every change to the configuration (exclusive groups — off for now, see `HostsFeatures` — Turn All Off with the remembered state, Turn On Previous) | A configuration and one operation | A new configuration; never saves or writes | — |
| `HostsPlanBuilder` | Desired managed-block entries and conflicts | Configuration, entries outside the block | Entries to write, conflicts, invalid entries | `HostnameValidator` |
| `HostsReconciler` | Compare the configuration with the file | Configuration, file text | in sync / out of sync / broken markers | `HostsFileDocument` |
| `HostsWriteReview` | Pick the new lines a hosts write must show and have confirmed (anything but development names on loopback or the local network) | Entries about to be written, entries already in the block | Lines to confirm, shortened list for display | `HostsHelperPolicy` |
| `HostsFileDocument` *(Shared)* | Find, replace, and remove the managed block without touching other lines | File text, entries | New file text, digest | `CryptoKit` |
| `HostsFileUpdater` *(Shared)* | Validate a request and build the new file (runs in the helper) | Current file, expected digest, entries | New file data or `HostsUpdateError` | `HostsFileDocument`, `HostnameValidator` |
| `PrivilegedHostsBackend` | Call the helper over XPC | Entries, expected digest | Asks `protocolVersion` first on the same connection and writes only if it matches (`helperOutdated` otherwise); reply code, 15 s timeout | `NSXPCConnection`, `HostsHelperProtocol`, `HostsHelperCompatibility` |
| `HostsHelperManager` / `HostsHelperRegistration` | Register, approve, update, and remove the LaunchDaemon | Install (Hosts tab) / Update Helper (Hosts tab) / Uninstall (Settings > General) | `SMAppService` status, `compatibility` of the running helper | `ServiceManagement`, `PrivilegedHostsBackend` |
| `HostsHelperPolicy` *(Shared)* | Which addresses the caller may write | Entries, whether the caller is an administrator (`getgrouplist` for gid 80) | Entries a standard user may not write (anything outside loopback and the local network) | — |
| `HostsHelperCompatibility` | Same version as this app or not | Reported `protocolVersion` (nil when the helper does not answer) | `current` / `mismatched` / `unreachable` (registered but no reply, e.g. a helper left running while the app was replaced) / `unknown` (not asked yet); `needsUpdate` for the first two | `HostsHelperConstants` |
| `AppPlanterHostsHelper` *(separate target, root)* | Write `/etc/hosts` atomically | XPC `apply(entriesJSON:expectedDigest:)` from a correctly signed AppPlanter | Replaces the file via a temp file + `rename`, flushes the DNS cache; exits 60 s after its last connection closes (`IdleExit`, on the write queue), so launchd starts the current binary on the next request | `HostsFileUpdater`, `dscacheutil`, `mDNSResponder` |
| `UninstallPlan` | Decide the steps of Undo All Changes | hosts file, helper status, certificate, login item, `plant` | Ordered steps (backup first, hosts block before the helper) or a blocker | `HostsFileDocument`, `HostsHelperRegistration` |
| `UndoChangesSheet` | Review, run, and report Undo All Changes | Settings > General | Runs each step through the owning store, stops at the first failure, shows what is left | `UninstallPlan`, `HostsStore`, `HTTPSStore`, `HostsHelperManager`, `SettingsStore`, `CLIInstaller`, `SettingsBackup` |
| `LocalURLRewriter` | Swap `localhost` in the detected URL for the app's domain | URL, hostname | URL with the same scheme, port, and path | — |
| `HTTPSStore` | Decide whether to serve HTTPS, and run the CA and the proxy | Hosts configuration, app URLs, terms gate, port | Starts/stops `HTTPSProxyServer`; publishes the CA status and any problem | `LocalCertificateAuthority`, `HTTPSRouteBuilder` |
| `HTTPSProxyServer` | Accept on IPv6 loopback, split by SNI, terminate TLS for its own names | Identity, routes | Forwards to the dev server; splices other names to `127.0.0.1` | `Network` |
| `LoopbackListener` / `SocketChannel` | IPv6-only socket bound to `lo0`, usable while IPv4 holds the same port | Port | Accepted sockets from loopback peers only | BSD sockets, `DispatchIO` |
| `LocalCertificateAuthority` | Create, trust, renew, and remove the local CA; issue server certificates | Hostnames | Keychain key, user trust setting, `~/.appplanter/https/` | `Security`, `CryptoKit`, `X509Builder`, `CertificateScope` |
| `X509Builder` | Assemble X.509 certificates (DER) | Names, public key, signing closure | Certificate bytes | — |
| `CertificateScope` | Which names the CA may sign | Hostnames, current scope | Permitted names, uncovered names | `HostnameValidator` |
| `TLSClientHelloParser` | Read SNI from the first bytes without decrypting | Received bytes | Name, none, not TLS, or more data needed | — |
| `HTTPRequestRewriter` | Frame HTTP/1.1 requests and add `X-Forwarded-*`; after a WebSocket upgrade request, hold the client's bytes until the upstream answers `101` | Received bytes, SNI, the upstream's answer to an upgrade | Bytes to forward, or a rejection | — |
| `HTTPSRouteBuilder` | Hostname → dev server, loopback `http` only | Configuration, app URLs, port | Routes | `LocalURLRewriter` |

## 3) Data Stores and Keys

| Store | Key(s) |
| --- | --- |
| `AppRegistryStore` | `registeredDevApps` |
| `GroupRegistryStore` | `registeredAppGroups` |
| `AppListMigration` | `appListSchemaVersion` |
| `EditorRegistryStore` | `registeredEditorApps`, `preferredTerminalApp` |
| `SettingsStore` | `hasAcceptedTerms`, `showWindowAtLaunch`, `notifyOnCrash`, `notifyOnStart` |
| `QuickSwitcherSettingsStore` | `quickSwitcherConfiguration` |
| `AppLanguageStore` | `AppleLanguages` (the app's own domain only, read with `CFPreferencesCopyValue`) |
| `HostsStore` | `hostsConfiguration` |
| `HTTPSStore` | `httpsPort` |
| `LocalCertificateAuthority` | `~/.appplanter/https/authority.json`, `ca.pem` (public data); the key is in the login keychain |
| `ProcessManager` (runtime setting reads) | `notifyOnCrash`, `notifyOnStart` |

## 4) Key Runtime Flows

### App start flow
1. User triggers start from Apps tab or menu bar.
2. `AppPlanterApp`/views route action to `ProcessManager.start(app:)`.
3. `ProcessManager` validates directory and command.
4. Shell process (`/bin/zsh -c`) starts with resolved environment.
5. Off the main thread, output bytes go to the run's log file as-is (`LogFileWriter`, which moves a file past 50 MB to `<name>.log.1` and keeps only that one) and into `OutputBuffer`, which decodes them (`UTF8ChunkDecoder`), keeps at most ~200 KB, and schedules at most one hand-off to the main actor at a time; `LogStore` then publishes at most every 100 ms. A termination cleans up only its own run.
6. URL is detected from output and exposed for Open action.
7. Optional start notification is sent.

### App stop flow
1. User triggers stop.
2. `ProcessManager.stop(app:)` records the `Process` as stop-requested and sends `SIGTERM` to the process group (`terminateAll` on quit does the same).
3. Termination handler asks `ProcessExitClassifier` whether the exit was a stop or a crash. A requested stop is always "Stopped", whatever the exit code — `next start`, for one, exits with 143 (128 + `SIGTERM`).
4. Only an unrequested non-zero exit writes the crash line and sends the optional crash notification.
5. Handles and pipe observers are cleaned up.

### CLI registration flow (`appplanter://`)
1. `plant add …` (`AppPlanter/plant.sh`) percent-encodes its arguments — byte-wise under `LC_ALL=C`, so non-ASCII paths survive — and calls `open "appplanter://add?…"`.
2. `AppDelegate.application(_:open:)` receives the URL. This is deliberately not `.onOpenURL`: with `MenuBarExtra` there may be no window, and on a cold launch the URL arrives before the scenes exist.
3. `URLCommandRouter.handle` parses it with `URLCommandParser`, fills in a command via `ProjectCommandDetector` when `--cmd` was omitted, and publishes a `DevAppDraft`. A draft arriving while one is already pending is dropped, so the sheet never swaps out from under the user.
4. `AppPlanterApp.routeURLCommandIfNeeded` activates the app and opens the `main` window — or, if `hasAcceptedTerms` is false, discards the draft and opens `terms` instead, so a URL cannot bypass the terms gate.
5. `ContentView` presents `EditDevAppSheet` pre-filled with the draft. **Registration happens only when the user clicks Add** — any app or web page can open a URL scheme, so this confirmation, together with `URLRequestReview`'s concerns (which include `ShellCommandValidator`'s warnings), is the security boundary. A name already registered cannot be added (`AppNameConflict`), nor can a folder that does not exist (`WorkingDirectoryCheck`).

### Hosts toggle flow
1. The user turns an app domain or a profile on or off (Hosts tab, app row, or menu bar).
2. `HostsStore` builds the new configuration with `HostsConfigurationEditing` and reads `/etc/hosts` (readable without privileges).
3. `HostsPlanBuilder` computes the managed block; conflicts or invalid entries stop here. If the block would not change, the configuration is committed without writing.
4. Broken markers or a block that no longer matches the saved configuration also stop here — the user chooses Reapply or Turn All Off.
5. `PrivilegedHostsBackend` sends the entries and the file's SHA-256 to the helper. The helper re-validates everything, refuses if the file changed since it was read, and replaces the file atomically.
6. Only on success is the configuration saved. Failures are shown inline in sheets, or as an alert from the menu bar.

### HTTPS flow
1. `HTTPSStore.follow` combines the hosts configuration, the apps' URLs, and the terms gate, and `HTTPSRouteBuilder` turns them into hostname → route.
2. With at least one route and a trusted CA that covers the names, `LocalCertificateAuthority` issues one 30-day certificate for all of them (key in memory only) and `HTTPSProxyServer` starts on `[::1]:port`. Otherwise it does not listen and the Hosts tab shows why.
3. Each connection is peeked by `TLSClientHelloParser`. A name with a route goes to the inner TLS listener; anything else is spliced, still encrypted, to `127.0.0.1` on the same port.
4. The inner side checks `Host` against SNI, rewrites requests with `HTTPRequestRewriter`, and forwards to the dev server on this Mac, or answers with a page that explains why it cannot.
5. Creating or widening the CA happens only from `HTTPSSetupSheet`; the new CA is trusted before the old one is removed, so cancelling keeps what worked.

### Settings import flow
1. User picks a file in `BackupSettingsTab` and chooses Merge or Replace.
2. `SettingsBackup.decode` rejects files that are not archives or use a newer schema version.
3. `SettingsBackup.mergingGroups` deduplicates groups by id and by normalized name, and returns a remap from each incoming group id to the id that survived.
4. `SettingsBackup.apply` rewrites the incoming apps' `groupID` through that remap, merges apps and editors the same way, then runs `AppListMigration.migrate` to carry legacy (schema version 1) membership onto `DevApp.groupID` and to clear any `groupID` that points at a group not present in the result.
5. `SettingsBackup.mergingHosts` brings every hosts item in turned off, and records the ones that were on in the file as `lastEnabled` (remapped onto the surviving app and profile ids), so **Turn On Previous** can restore them.
6. The confirmation dialog shows that precomputed result, so the numbers cannot drift from what is written.
7. On confirm, the current settings are snapshotted to `~/.appplanter/backups/settings-before-import-*.json`, then assigned to each store — groups before apps, so a crash between the two `didSet` saves leaves empty groups rather than apps pointing at groups that were never written.

## 5) Suggested Learning Order (mapped to code)

1. UI composition and dependency wiring: `AppPlanterApp`, `ContentView`
2. Persistence layer basics: `AppRegistryStore`, `GroupRegistryStore`, `EditorRegistryStore`, `SettingsStore`
3. Process runtime control: `ProcessManager`
4. Platform integration: `PortManager`, notifications, login item registration

## Quick Switcher

`AppPlanterApp` owns one `QuickSwitcherController`; `AppDelegate.applicationDidFinishLaunching` connects it independently of menu expansion or main-window creation. Terms acceptance gates global registration, and test hosts suppress it.

- `QuickSwitcherState` derives the groups (`category` in code: All, each group, Ungrouped) and ordered candidates from the existing registries and `AppListGrouping`. Selection is by ID, lives for one session, and is cancelled on target removal, movement, or import.
- `GlobalShortcutService` wraps exclusive Carbon registration, checks known/system symbolic shortcuts, and keeps the previous registration until a replacement succeeds. `QuickSwitcherPanel` receives local key/flags events only while key; it removes observers when hidden.
- `QuickSwitcherController` resolves latest IDs and validates the directory before delegating exclusively to `EditorOpener`. The opener reports failures but has no success-completion contract. Start, stop, and open-in-browser run only when the user chooses that action (`QuickSwitcherAction`); the editor step always starts on an editor, and a changed command or a vanished action runs nothing. No Hosts or HTTPS actions are coupled to selection.
- `QuickSwitcherAction` lists what can be done with the app itself (left of the editors). The controller reaches processes and the browser only through `QuickSwitcherRuntime`, which `AppPlanterApp` builds. `BrowserLaunchService` waits until the started app responds (`BrowserLaunchPolicy`, `LocalPortProbe`) before opening the browser, and gives up if the process stops or restarts.
- `QuickSwitcherAppearance` decides icon colors, monograms, magnification, and entrance delays (pure). `QuickSwitcherIcons` draws the folders, tiles, and the translucent surface.
- `QuickSwitcherSettingsStore` persists `quickSwitcherConfiguration` through injected defaults. Optional `Preferences.quickSwitcher` travels through export, import, and pre-import snapshots. Merge/missing old fields preserve current values; invalid settings are skipped with a warning. Archive schema remains 2.
- `QuickSwitcherPreview` uses memory-only registries and fake opening/registration. `QuickSwitcherTests` cover state, key routing, cancellation, registration rollback, persistence, and backup compatibility. Native focus, physical Hold input, Spaces, and real editor activation require separate runtime verification.

Quick Switcher input lifecycle: fresh shortcut presses open a session; repeats only move an existing selection. Carbon releases reset the repeat latch, while local modifier flags decide Hold completion. Presentation IDs reject old observer callbacks. Stop removes subscriptions/callbacks; isolated deinits release native resources on MainActor. `tools/check_quick_switcher_native.sh` exercises real NSPanel lifecycle and temporary registration with memory-only data and fake opening; it does not synthesize system-wide input or replace physical-key acceptance checks.
