# Changelog

All notable changes to AppPlanter will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

## [1.5.4] - 2026-12-14

### Security
- **The confirmation before writing to /etc/hosts shows every line.** It listed the
  first 20 lines and summed up the rest as "and N more", but wrote all of them, so a
  line placed after the 20th could reach the hosts helper unseen. Every line is now
  listed in a scrolling field with the number of lines, and nothing that needs a
  confirmation is written when no confirmation can be shown.
- **AppPlanter checks again that it is the same process right before stopping it.** The
  Ports tab and an agent's stop request wait for you without a time limit; if the
  process ended in the meantime and its process ID was reused, the stop signal could
  reach an unrelated process. AppPlanter now sends nothing unless the same process ID,
  port, and name are still listening, and says so.
- **Less information reaches AI agents and notifications.** `list_ports` includes a
  command line only for apps AppPlanter started and servers in a registered app's
  folder, since other processes' arguments can contain tokens. An agent's self-reported
  name has line breaks and invisible or bidirectional characters removed before it is
  shown in a dialog. The start notification shows the folder instead of the command.
- **Limits on the local HTTPS proxy.** At most 128 connections are kept on each side,
  and a connection that sends no request within 30 seconds is closed, so another
  program on this Mac can no longer use up AppPlanter's connections. After a WebSocket
  upgrade request, nothing more is passed on until the dev server agrees; if it refuses,
  what follows is checked as a normal request. Open WebSocket connections (hot reload)
  have no idle limit.
- **What AI agents do is recorded in the macOS log.** Every agent call, every request
  opened or answered, and every app stopped when an agent disconnects are written to the
  unified log (category `agent-audit`), without commands, URLs, or log text. See
  [AI agents](docs/AI_AGENTS.md) for the `log show` command.
- **Importing settings points out commands to check.** The confirmation before an
  import lists new app commands and editor scripts with line breaks, invisible
  characters, or dangerous patterns, and **Cancel** is then the default button.

### Fixed
- **Stopping an app's port from the Ports tab no longer reports a crash.** A port that
  belongs to an app AppPlanter started is now stopped the same way as the app's Stop
  button.

### Changed
- The GitHub Actions workflow pins its actions to commit hashes, and Dependabot proposes
  their updates.
- Releases include a SHA-256 checksum file next to the disk image.

## [1.5.3] - 2026-12-12

### Security
- **AI agents get no log text while Allow reading logs is off.** `start_app` and
  `restart_app` returned the end of the log when the app stopped during the wait, even
  with the setting off; they now return the exit code and say how to allow logs. A URL
  found in the log is also returned without its user name, password, query, and
  fragment while the setting is off.

### Fixed
- **A very large number in an agent request no longer quits AppPlanter.** For example,
  `appplanter-agent logs <app> --tail 9223372036854775807` crashed the app; numbers
  out of range are now refused.

## [1.5.2] - 2026-12-09

### Fixed
- **Running apps in the menu bar's app list show their green dot again.** The dot after
  a running app's name in the list was never drawn in the menu; it is now shown as a
  green ● after the name.

## [1.5.1] - 2026-12-09

### Changed
- **Running apps in the menu bar open a submenu.** Hovering over a running app at the
  top of the menu bar menu now opens the same submenu as the app list (open URL, stop,
  open in editor or terminal, reveal in Finder, show logs); clicking it still opens its
  URL. Running apps without a detected URL are listed there too.

## [1.5.0] - 2026-12-02

### Added
- **Git worktrees for agents.** `find_app_for_path` recognizes a git worktree of a
  registered app (by reading its `.git` file, without running git) and returns the
  original app, the branch, and a free port to suggest. `request_register_worktree` asks
  you to register the worktree as `<app> (<branch>)` in the usual Review App Request form,
  optionally with `PORT=<port>` in front of the command. `appplanter-agent request worktree`.
- **Who started an app.** The Apps tab shows which AI agent started a running app, and
  `get_app` returns it as `startedBy`.
- **Stop apps an agent started when it disconnects** in Settings > AI Agents (off by
  default): when an agent's MCP session ends, AppPlanter stops the apps that session
  started, if they are still the same run. Apps you started or restarted keep running, and
  command-line calls are never affected.
- The terms of use mention stopping an agent's apps when it disconnects.

### Changed
- **Support Development** (the heart) now sits below Help in the main window's sidebar.

## [1.4.0] - 2026-12-02

### Added
- **Copy for AI** and **Export…** in the Logs tab. Both add a header naming the app, its
  folder, command, start time, status, and URL; Copy for AI takes the last 300 lines, and
  Export… saves the whole log (up to 2 MB) to a file readable only by your account.
- **Dev servers AppPlanter did not start** are marked in the Ports tab with the registered
  app whose folder they run in, with a count above the list. They are usually copies an AI
  agent or a terminal left running, holding the port so that new servers move elsewhere.
- Agents gain `export_logs` (writes the log with that header to `~/.appplanter/exports`,
  keeping the 20 newest, and needs **Allow reading logs**) and `list_stray_servers`;
  `list_ports` marks those servers, and `start_app` says when the process holding the port
  looks like an earlier copy of the same app. `appplanter-agent` gains `export` and `strays`.

### Fixed
- The Ports section of Help described a **Kill** button that sends SIGKILL; it is **Stop**,
  which asks for confirmation, sends SIGTERM first, and forces only the same process.

## [1.3.0] - 2026-12-02

### Added
- **AI agents can send requests you review.** With the new **Accept requests from agents**
  switch in Settings > AI Agents (off by default), agents can ask you to register a project,
  give a registered app a development domain such as `myapp.test`, or stop a process that
  AppPlanter did not start. Registration uses the same **Review App Request** form as
  `plant add`, marked with the agent's name; domains and stops get a dialog with exactly what
  will change, with **Cancel** as the default. A request returns at once with an id, and the
  agent checks the outcome with `get_request`. Only one request is reviewed at a time, and
  each dialog can ignore that agent until AppPlanter quits. Agents can only ask for
  development names; real names are still yours to add.
- `appplanter-agent request register | domain | stop-port | status`.

### Fixed
- **Launch at Login** no longer turns itself back off without a word. When macOS registers
  the login item but waits for your approval (AppPlanter is off under Allow in the
  Background), the switch stays on, explains why AppPlanter will not open at login yet, and
  offers **Open System Settings**. Coming back to AppPlanter after allowing it updates the
  setting.

## [1.2.0] - 2026-12-02

### Added
- **AI agents can operate your apps.** With the new **Allow agents to start and stop apps**
  switch in Settings > AI Agents (off by default), agents can start, stop, and restart
  registered apps — `start_app` waits until the server answers and returns its URL, or the
  exit code and the end of the log if it stopped — open them in an editor, terminal, or
  browser, and turn existing local domains and hosts profiles on or off. AppPlanter asks you
  the first time each agent tries, lists the agents you allowed so you can remove them, and
  lets you list apps agents cannot operate. Agents still cannot register apps, change
  commands, or run any other command.
- Before an agent starts an app, AppPlanter checks that no other process holds the app's
  port, and names that process instead of letting the server move to another port.
- `appplanter-agent` gains `start`, `stop`, `restart`, `open`, `terminal`, `browser`,
  `domain`, and `profile` commands. The skill and the MCP instructions now tell agents to
  use them, and to stop only the apps they started.

### Changed
- The terms of use describe what agents can do once you allow them to operate apps.

## [1.1.0] - 2026-12-01

### Added
- **AI agents.** Coding agents such as Claude Code or Codex can ask AppPlanter which dev
  server belongs to a project, its status and URL, the listening ports, the local domains,
  and — if you allow it — its log, instead of starting another copy of the server. The
  bundled `appplanter-agent` tool is an MCP server and a command-line tool; register it from
  **Settings > AI Agents**, which is off by default and has a separate switch for logs.
  Agents can only read in this version. They reach AppPlanter only through a socket in
  `~/.appplanter/agent` that only your account can open, and only the signed tool is
  answered; nothing listens on the network. `npx skills add elephantnode/AppPlanter`
  installs a skill that tells agents when to ask AppPlanter. See `docs/AI_AGENTS.md`.
- The terms of use describe what AI agents can read once you allow them.

## [1.0.1] - 2026-12-01

### Changed
- Help and the editor form call Cursor by its new name, Grok Build. The `cursor .`
  example still works.

### Fixed
- Only one copy of AppPlanter runs at a time. Two copies running together — another
  build, or an older version left running — wrote back each other's stale settings:
  apps added in one could disappear, and the Hosts tab refused every change until
  **Turn All Off**. A second copy now shows which copy is already running and quits,
  and an `appplanter://` request sent to it goes to the running one.

## [1.0.0] - 2026-12-01

First public release. AppPlanter is free, open-source software under the MIT License.
The AppPlanter name and app icon, and the elephantnode logo, are not covered by the
license; a modified version must use its own name and icon and leave out the logo.
The source, releases, and Issues live in `elephantnode/AppPlanter`, and the About window
links to GitHub Sponsors for anyone who wants to support development, as does the
**Support Development** screen in the main window, which **Support Development…** in
the app menu, the Help menu, and the menu bar opens.

### Apps
- Register a dev server with a name, working directory, and shell command, and start or
  stop it from the main window or the menu bar. Commands run through zsh with your login
  shell environment; **Stop** ends the whole process group.
- The **New App** form suggests a start command from the files in the folder.
- Two apps cannot share a name, since each app's log file is named after it. Names that
  differ only in case, or in a space versus `_`, count as the same.
- An app cannot be added or saved with a working directory that does not exist, is a
  file, or is a relative path. Editing an app without changing its folder still saves,
  for example while an external disk is disconnected.
- Each app can have a fixed local URL; otherwise it is detected from the log output.
- Groups split the registered apps into separate lists. The Apps tab is two columns:
  groups on the left, the selected group's apps on the right. Each app belongs to at most
  one group, set by dragging it onto the left column, from its right-click
  **Move to Group** menu, or from the **Group** menu in the app editor.
- Apps are reordered by their handle (≡); the right-click menu also has **Move Up** and
  **Move Down**. Searching always looks through every group.
- Choose a color for each group and app, or leave it on Automatic.
- Notifications when an app starts or crashes. A non-zero exit counts as a crash only
  when AppPlanter did not ask the process to stop.
- macOS privacy prompts for protected folders say why AppPlanter needs access, and
  AppPlanter explains what to do when macOS blocks an app's working directory.

### Menu bar and Quick Switcher
- The menu bar starts, stops, and opens apps, opens them in a terminal or editor, and
  shows their logs without opening the main window. It is divided by group, and an app
  or a whole group can be hidden from it.
- The Quick Switcher, a Dock-like shelf, opens an app in an editor, starts it, starts it
  and opens it in the default browser once it responds, or stops it. It stays still when
  **Reduce motion** is on.

### Editors, logs, and ports
- Register editors (VS Code, Cursor, Zed, and others) and open a project folder in them.
  An editor can also be a command only, without an app — for example `cursor .`. Icons
  can be the app's own icon or an SF Symbol with a preset color. Editors are reordered by
  their handle (≡), like apps.
- Logs tab: live output of each process, capped at about 200 KB, also saved to
  `~/.appplanter/logs/`. A log file past 50 MB moves to `<app-name>.log.1`, and only that
  one earlier file is kept. Logs and settings backups in `~/.appplanter` can be read only
  by your own account.
- Ports tab: listening TCP ports with their process and the registered app using them.
  A process can be stopped after confirmation.

### Hosts and HTTPS
- **Hosts** tab: give an app a local domain such as `myapp.test` and turn it on or off;
  while it is on, **Open URL** uses the domain and keeps the port. Sets of `/etc/hosts`
  entries can be grouped into profiles and switched from the Hosts tab or the menu bar;
  any number of profiles can be on at once. A profile's entries are entered as a list, an
  address and a hostname on each row, or as **RAW** text written as in `/etc/hosts`.
  **Turn All Off** removes every entry AppPlanter wrote, and **Turn On Previous** brings
  them back. AppPlanter edits only its own marked section of `/etc/hosts`, through a
  helper you approve once in System Settings. Users who are not administrators can only
  point names reserved for development (such as `myapp.test`) to this Mac and the local
  network, and any other new line is shown for confirmation before it is written. The helper exits when it is not in use,
  and AppPlanter offers **Update Helper** if one from another version is still running.
- **HTTPS** for app domains: `https://myapp.test` opens without a browser warning. A
  local certificate authority, limited to local names and the domains that use HTTPS (the
  approval sheet lists the whole scope), is created on your Mac and trusted for your user
  account after you approve it. Names without a dot cannot use HTTPS. The proxy
  listens only on `::1` and leaves proxies on `127.0.0.1` (such as Caddy in Docker)
  working on the same port.

### Command line
- `plant add --cmd "npm run dev"` registers the current folder. It opens the pre-filled
  **Review App Request** form through the `appplanter://` URL scheme, and nothing is
  registered until you click **Add**. The form says the request came from outside, shows
  the whole command, warns about line breaks, invisible or blank-looking characters, a
  long command, risky commands, and duplicates, and does not add on Return. Install it from **Settings > Command Line**,
  which also lists its options, or from **Install Command Line Tool…** in the app menu.

### Settings
- Settings are a tab of the main window (`⌘,`): launch at login, the window at launch,
  notifications, the HTTPS port and certificate, and the app language (English,
  Japanese, or the system setting).
- AppPlanter checks GitHub for a new version once a day and shows it in the menu bar;
  it never downloads or installs anything. Turn it off in **Settings > General**.
- **Settings > Backup** exports every setting to a JSON file and imports it back,
  merged or replacing the current settings. Hosts items are imported turned off.
- **Settings > General > Undo All Changes…** removes what AppPlanter added to your Mac —
  the hosts entries, the local certificate, the hosts helper, Launch at Login, and the
  `plant` command — after saving a backup of your settings. Help and the User Guide describe
  how to remove them by hand if AppPlanter is already deleted.
- Backups remember which hosts items were on; after importing, **Turn On Previous**
  turns them back on. Launch at Login is included and applied by a Replace import.
- Nothing but the terms of use, Help, About, and Quit is available until the terms
  are accepted.
- The only network request is the update check against the latest GitHub release.
