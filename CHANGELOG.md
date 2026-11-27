# Changelog

All notable changes to AppPlanter will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

First public test version. AppPlanter is free, open-source software under the MIT License.
The source, releases, and Issues live in `elephantnode/AppPlanter`, and the About window
links to GitHub Sponsors for anyone who wants to support development.

### Removed
- **Breaking:** the Groups tab. Groups are now managed in the left column of the Apps
  tab, which is where their effect is visible. The main window has four tabs again.
- **Breaking:** bulk start/stop of a group. Launching several dev servers at once
  proved unreliable — the processes race for the same ports. Start apps individually.

### Added
- macOS privacy prompts for protected folders now say why AppPlanter needs access, and
  AppPlanter explains what to do when macOS blocks an app's working directory.
- Choose the language of AppPlanter (English, Japanese, or the system setting) in
  **Settings > General**. It changes after a relaunch and is included in backups.
- `plant` command-line tool: `plant add --cmd "npm run dev"` registers the current
  folder. It opens the pre-filled **New App** form through the `appplanter://` URL
  scheme, and nothing is registered until you click **Add**. Install it from
  **Settings > Command Line**.
- The **New App** form suggests a start command from the files in the folder.
- Choose a color for each group and app, or leave it on Automatic. Colors appear in the
  Apps and Hosts tabs and in the Quick Switcher, and are included in backups.
- Editors can be registered as a command only, without an app — for example
  `cursor .` to open Cursor in IDE mode. **New Editor** now opens the editor form,
  where you choose **Command line only** or browse for an `.app` as before.
- Editor icons can be the app's own icon or an SF Symbol with a preset color, chosen
  from **Icon > Choose…** in the editor form.
- The About window links to the feedback page and to GitHub Sponsors, where you can
  support development.
- Groups now split the registered apps into separate lists. Each app belongs to at
  most one group, set from the **Group** menu in the app editor or by ticking apps
  while editing a group.
- The Apps tab is now two columns: groups on the left, the selected group's apps on
  the right. The left column also creates, reorders, renames, and deletes groups.
- An app can be assigned to a group by dragging it onto the left column, from its
  right-click **Move to Group** menu, or from the **Group** menu in the app editor.
- Searching always looks through every group, whatever is selected on the left.
- The menu bar is divided by group. Apps stay at the top level of the menu bar, so
  reaching an action takes the same number of steps as before, and the menu is
  unchanged until you create your first group.
- A whole group can be hidden from the menu bar from its right-click menu in the Apps
  tab. Apps keep their own **Show in Menu Bar** setting, so showing the group again
  restores them as they were.
- **HTTPS** for app domains: `https://myapp.test` opens without a browser warning. A
  local certificate authority, limited to local names and the domains you register, is
  created on your Mac and trusted for your user account after you approve it. The proxy
  listens only on `::1` and leaves proxies on `127.0.0.1` (such as Caddy in Docker)
  working on the same port. The port and the certificate are in Settings > General.
- **Hosts** tab: give an app a local domain such as `myapp.test` and turn it on or
  off; while it is on, **Open URL** uses the domain and keeps the port. Sets of
  `/etc/hosts` entries can be grouped into profiles and switched one at a time or
  several at once, from the Hosts tab or the menu bar. **Turn All Off** removes
  every entry AppPlanter wrote, and **Turn On Previous** brings them back.
  AppPlanter edits only its own marked section of `/etc/hosts`, through a helper
  you approve once in System Settings. Hosts settings are included in backups and
  are imported turned off.
- Architecture reference page: `docs/ARCHITECTURE_MAP.md`
- Release checklist: `docs/RELEASE_CHECKLIST.md`
- Signing/notarization helper script: `scripts/sign_and_notarize.sh`
- Unit test target `AppPlanterTests` with tests for:
  - `ShellCommandValidator`
  - `LocalURLDetector`
  - `AppRegistryStore`
  - `GroupRegistryStore`
  - `EditorRegistryStore`
  - `AppListMigration`
  - `AppListGrouping` / `AppOrdering`

### Changed
- Apps are reordered by their handle (≡), which works on the first try and scrolls the list
  at its edges. The right-click menu also has **Move Up** and **Move Down**.
- The app editor is laid out again so that long labels no longer push fields out of the
  window, and it previews the app's icon as you change the name and color.
- Nothing but the terms of use, Help, About, and Quit is available until the terms are accepted.
- The Quick Switcher has a new look: a Dock-like shelf with colored folders and tiles,
  a floating toolbar, and motion that follows the selection. It stays still when
  **Reduce motion** is on.
- Move left in the Quick Switcher's editor step to start the app, or to start it and open
  it in the default browser once it responds. A running app can be stopped or opened.
- Settings are now a tab of the main window instead of a separate window. `⌘,` and
  **Settings…** in the menu bar open that tab.
- AppPlanter stays under the MIT License, and the source is published. Downloads,
  update checks, and feedback use `elephantnode/AppPlanter`.
- Settings, notifications, the update check, and the app editor fields are now
  translated into Japanese.
- App group membership moved from `AppGroup.appIDs` onto `DevApp.groupID`. Stored
  settings are migrated once on launch, and a copy of the previous data is written to
  `~/.appplanter/backups/`. Apps that belonged to several groups keep the first one.
- Settings backup format is now schema version 2. Version 1 files still import (their
  group membership is migrated on the way in), but AppPlanter 1.0.0 cannot read a
  version 2 file and will say so instead of reporting a damaged file.
- Refactored `ProcessManager` by splitting responsibilities into:
  - `ProcessExecutionController` (process/environment setup)
  - `ProcessLogService` (log formatting/trimming/file names)
  - `AppNotificationService` (permission and delivery)
  - `LocalURLDetector` (URL extraction and normalization)

### Fixed
- Stopping an app with **Stop** no longer reports it as crashed. Servers such as
  Next.js `next start` exit with code 143 on `SIGTERM`, which used to show
  "Exited with code 143" and send a crash notification. A non-zero exit is now a
  crash only when AppPlanter did not ask the process to stop.

## [1.0.0] - 2026-04-21

Initial release.

### Added
- **Apps tab** — register dev servers with a name, working directory, and shell command
- **Start / Stop** — launch and terminate processes via zsh with full login shell environment
- **Local URL** — optional fixed URL per app; auto-detected from log output when not set
- **Groups tab** — group multiple apps for one-click bulk start/stop
- **Editors tab** — register editor apps (VS Code, Cursor, Zed, etc.) and open projects directly
- **Logs tab** — live stdout/stderr viewer per process, capped at ~200 KB; logs saved to `~/.appplanter/logs/`
- **Ports tab** — list TCP LISTEN ports with PID and process name; kill any process from the UI
- **Menu bar** — start, stop, open URL, open in terminal, open in editor, view logs without opening the main window
- **Notifications** — system notifications on process start and crash
- **Localization** — English and Japanese
