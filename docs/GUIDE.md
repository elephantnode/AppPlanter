# AppPlanter User Guide

Everything AppPlanter does, in detail. For a short overview, see the [README](../README.md). For everyday use, **Help** in the app is a shorter guide.

[日本語](GUIDE.ja.md)

- [Features](#features)
- [Uninstalling](#uninstalling)
- [Command Line](#command-line-1)
- [Data Storage](#data-storage)
- [Safety Notes](#safety-notes)
- [Known Limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)
- [Building from Source](#building-from-source)
- [Tests](#tests)

---

## Features

### Apps
- Register any dev server (Next.js, Rails, FastAPI, etc.) with a name, working directory, and shell command
- Start and stop processes with one click
- Auto-detects `localhost` URLs from log output and adds an Open button
- Optionally set a fixed local URL per app
- Reorder apps by dragging their handle (≡) or with **Move Up** / **Move Down**, and open each one's folder in Finder, a terminal, or an editor

### Groups
- Split registered apps into separate lists; each app belongs to at most one group
- Managed in the left column of the Apps tab — create, reorder, edit, and delete groups there
- Choose a color for each group and app; it appears in the Apps and Hosts tabs and in the Quick Switcher
- Assign an app by dragging it onto a group, from its right-click menu, or in the app editor
- The menu bar is divided by group too, so a long list stays readable
- Useful for keeping each project's services together (e.g. frontend + backend + worker)

### Editors
- Register editors like VS Code, Grok Build (formerly Cursor), or Zed, and pick one terminal app as your preferred terminal
- Open any app's working directory in your preferred editor — or in that terminal — from the main window or the menu bar
- For tools that cannot take a folder from macOS (such as Orca), set an open script per editor; known tools get a preset when you register them
- Register an editor as a command only, with no app — for example `cursor .` to open Grok Build (formerly Cursor) in IDE mode. It runs in the project folder with your login shell environment
- Give each editor its app's own icon, or pick an SF Symbol and a color — handy for telling command-only editors apart

### Quick Switcher
- Use **Option-Tab** or **Quick Switcher…** in the File menu to choose **group → registered project → editor**. Menu-hidden projects are included.
- In the editor step, move left to start the app, or to start it and open it in your default browser once it responds. A running app can be stopped or opened in the browser.
- Tab / Shift-Tab and Left / Right cycle candidates; Down / Return advances, Up goes back, Escape cancels. Return at the editor step opens the folder through the existing editor action.
- **Toggle** is the default. **Hold** opens on modifier release only at the editor step; release in earlier steps cancels. Menu invocation always uses Toggle.
- Configure, clear, or reset the shortcut in **Settings > General**. Control-Tab or F6 moves between candidates and controls. Reserved assignments are rejected; registration failures keep the previous assignment. OS shortcuts or VoiceOver may intercept Hold keys, so use Toggle or another assignment when needed.
- Settings are included in backups. Merge keeps current settings; Replace applies supplied valid settings and preserves them when an old archive has no Quick Switcher entry.
- An app is started, stopped, or opened in the browser only when you choose that action; the selection never lands on one by itself. Opening an editor uses its configured script, if any. Quick Switcher does not change Hosts/HTTPS or launch a terminal on its own. No new OS permissions are requested.

### Logs
- **Copy for AI** copies the last 300 lines with the app's name, folder, command, status, and URL, ready to paste into an AI chat; **Export…** saves the same header with the whole log (up to 2 MB) to a file
- View live stdout/stderr output per process in the Logs tab
- Logs are also saved to `~/.appplanter/logs/<app-name>.log`, starting over at each launch. Past 50 MB, the earlier output moves to `<app-name>.log.1`; only that one earlier file is kept
- Log viewer is capped at ~200 KB to keep memory usage low

### Ports
- Dev servers that run in a registered app's folder but were not started by AppPlanter are marked with that app's name in orange, with a count above the list — usually copies an AI agent or a terminal left running
- See all TCP ports currently in LISTEN state
- Shows PID and process name
- Terminate a process directly from the Ports tab, after a confirmation dialog. SIGTERM is sent first, and SIGKILL only if the same process is still holding the same port after a grace period

### Hosts
- Give an app its own local domain, such as `myapp.test`, and turn it on or off. While it is on, **Open URL** uses the domain instead of `localhost` and keeps the port
- Group sets of `/etc/hosts` entries into profiles, and turn any number of them on at once
- **Turn All Off** removes every entry AppPlanter wrote; **Turn On Previous** brings back what was on before
- AppPlanter only edits its own marked section of `/etc/hosts`; lines outside it are never changed. If that section was edited by hand, AppPlanter stops and asks before writing
- Changing `/etc/hosts` needs administrator rights, so AppPlanter installs a small helper the first time. You approve it once in System Settings > General > Login Items & Extensions
- **HTTPS** for app domains: turn it on per app and open `https://myapp.test` without a browser warning. AppPlanter listens only on the IPv6 loopback address (`::1`) and forwards to your `http://` dev server, including WebSockets. Names it does not handle are passed unchanged to `127.0.0.1`, so a proxy there (for example Caddy in Docker) keeps working on the same port
- Prefer the `.test` domain. `.local` is slow to resolve (Bonjour) and `.dev` / `.app` force HTTPS in browsers

### Menu Bar
- All apps are accessible from the menu bar without opening the main window
- Running apps are listed at the top, each with its detected or configured local URL — click the line to open it in the browser
- Once you create groups, the menu is divided by group heading; apps stay at the top level
- Hide the apps you rarely start so the menu stays short — right-click an app in the Apps tab and choose **Hide from Menu Bar**, or turn off **Show in Menu Bar** when you add or edit it. Hidden apps remain fully usable from the main window
- Hide a whole group at once — right-click the group in the Apps tab's left column and choose **Hide Group from Menu Bar**. Each app keeps its own setting, so showing the group again brings back exactly the apps that were shown before
- Per app: start, stop, open URL, open in editor, open in terminal, reveal in Finder, and show logs
- A **Hosts** submenu turns app domains and profiles on and off

### Command Line
- Register the directory you are working in without picking it in a file dialog: `cd ~/projects/my-site && plant add --cmd "npm run dev"`
- The `plant` script ships inside the app bundle; copy it onto your `PATH` once (see [Command Line](#command-line-1) below)
- It opens the pre-filled **Review App Request** form rather than writing to your settings — nothing is registered until you click **Add**

### AI Agents
- Coding agents such as Claude Code or Codex can ask AppPlanter which dev server belongs to a project, its status and URL, the listening ports, the local domains, and — if you allow it — its log, instead of starting another copy of the server
- Off by default: turn it on in **Settings > AI Agents**, which also shows the command that registers the bundled `appplanter-agent` tool as an MCP server
- `npx skills add elephantnode/AppPlanter` installs a skill that tells agents when to ask AppPlanter
- With **Allow agents to start and stop apps** on, agents can also start, stop, and restart registered apps (waiting until they answer), open them in an editor, terminal, or browser, and turn existing local domains on or off. AppPlanter asks you the first time each agent tries, and refuses to start an app whose port another process holds
- With **Accept requests from agents** on, agents can ask you to register a project (in the same **Review App Request** form as `plant add`), give an app a development domain such as `myapp.test`, or stop a process AppPlanter did not start. You review each request in AppPlanter
- In a git worktree of a registered app, agents can ask you to register the worktree as an app of its own. The Apps tab shows which agent started a running app, and **Stop apps an agent started when it disconnects** stops them when the agent's session ends
- Agents can never change commands or run any other command themselves. The security design and every tool are described in [AI Agents](AI_AGENTS.md)

### Shortcuts
- AppPlanter adds **Start App**, **Start and Open App**, **Stop App**, and **Open App in Browser** to the Shortcuts app, Spotlight, and Siri. Each asks which registered app to use and does the same as the matching menu bar item, without bringing AppPlanter to the front. Opening waits until the app answers
- Say “Start web in AppPlanter”, or use the actions in your own shortcuts. They work only after you accept the terms of use, and are separate from the AI agent settings

### Notifications
- Get notified when a process starts or crashes; each is a separate toggle in Settings

### Settings
- Open the gear at the bottom of the main window's icon column, or press `⌘,`
- **General** — choose the language (English or Japanese; it changes after a relaunch), launch AppPlanter at login, and open the main window automatically at launch
- **Notifications** — start and crash notifications, with a warning if macOS has notifications turned off for AppPlanter
- **Backup** — export and import your settings (below)
- **Undo All Changes…** (in General) — removes what AppPlanter added to your Mac before you delete it (see [Uninstalling](#uninstalling))

### Backup & Restore
- Export your apps, groups, editors, preferred terminal, and general settings to a single JSON file (Settings > Backup)
- Import it back in **Merge** mode (add only what is missing) or **Replace** mode (use the file as-is)
- The current settings are copied to `~/.appplanter/backups` before an import is applied
- Hosts items are imported turned off, so reading a file never changes `/etc/hosts`. The items that were on in the file are remembered: **Turn On Previous** in the Hosts tab turns them all back on
- **Launch at Login** is included, and is applied only by a **Replace** import
- Not included, because they belong to this Mac rather than to your settings: the hosts helper's approval, the local HTTPS certificate (its key cannot leave the keychain), and the `plant` command. Set them up again after restoring on another Mac
- Terms-of-use acceptance is deliberately excluded from the archive, so an imported file can never bypass the terms screen

### Help & Updates
- A built-in Help window covers each tab, groups, the menu bar, and backup
- The About window shows the installed version and checks GitHub Releases for a newer one. AppPlanter also checks once a day by itself and shows **AppPlanter x.y.z Is Available…** in the menu bar when there is one; turn this off in **Settings > General**. Nothing is downloaded or installed automatically: download the new DMG and replace the app. This check is the only network request the app makes
- The About window links to the [AppPlanter website](https://elephantnode.com/app/appplanter/), the source code, the feedback page (GitHub Issues), and [elephantnode solutions](https://elephantnode.com/); Help > **Support & Contact** lists the same links and what to include in a problem report. It also links to [GitHub Sponsors](https://github.com/sponsors/elephantnode), where you can support development. **Support Development** (the heart above the gear in the main window's icon column) shows the same button inside the window, and **Support Development…** in the app menu, the Help menu, and the menu bar opens that screen

---

## Uninstalling

Moving AppPlanter to the Trash leaves behind what it added to your Mac. Remove those first with **Settings > General > Undo All Changes…**, then move AppPlanter to the Trash. It shows the list of steps before it starts, and does them in this order:

1. Saves a backup of your settings to `~/.appplanter/backups/` (import it later in Settings > Backup to set everything up again)
2. Turns off every hosts entry and removes AppPlanter's section from `/etc/hosts`
3. Removes the local HTTPS certificate, its key, and its trust setting
4. Uninstalls the hosts helper
5. Turns off Launch at Login
6. Removes the `plant` command, if AppPlanter installed it

It stops at the first step that fails and shows what is still on your Mac. If AppPlanter's section is still in `/etc/hosts` but the helper is not installed or approved, it does not start, because removing the helper first would leave no way to remove the section.

Your registered apps and settings, logs, and backups are kept. To remove them after deleting AppPlanter:

```bash
rm -rf ~/.appplanter
defaults delete com.elephantnode.AppPlanter
```

If AppPlanter is already deleted, the easiest way is to download it again and use **Undo All Changes…**. To remove things by hand instead:

- `/etc/hosts`: run `sudo nano /etc/hosts` and delete the lines from `# >>> AppPlanter managed block` to `# <<< AppPlanter managed block <<<`. Lines outside them are yours.
- Hosts helper: turn off AppPlanter in System Settings > General > Login Items & Extensions. If it is still running, run `sudo launchctl bootout system/com.elephantnode.AppPlanter.HostsHelper`.
- Local certificate: in Keychain Access, open the login keychain and delete the certificate and the key named "AppPlanter Local CA".
- `plant`: delete it from the folder you installed it into, usually `~/.local/bin/plant`.

---

## Command Line

`plant` registers the directory you are working in, so you never have to browse to it.

### Install

Open **Settings > Command Line** and click **Install**. The script is copied out of the app bundle into `~/.local/bin` (choose another folder with **Choose Folder…**). The tab shows whether the command is installed, warns if the folder is not on your `PATH`, and offers **Update** after an app update changes the script.

To do it by hand instead:

```bash
mkdir -p ~/.local/bin
install -m 755 /Applications/AppPlanter.app/Contents/Resources/plant.sh ~/.local/bin/plant
```

If `~/.local/bin` is not on your `PATH`, add `export PATH="$HOME/.local/bin:$PATH"` to your `.zshrc`.

Copy the file rather than symlinking it — `chmod` through a symlink into the bundle would change the signed original.

### Usage

```bash
cd ~/projects/my-site
plant add --cmd "npm run dev"
```

| Option | Meaning |
| --- | --- |
| `--name NAME` | App name. Defaults to the directory name. |
| `--dir PATH` | Working directory. Defaults to the current directory. |
| `--cmd CMD` | Shell command. If omitted, AppPlanter guesses one from the files in the directory. |
| `--url URL` | Local URL. `http://` and `https://` only. |
| `--group NAME` | Existing group to put the app in. |
| `--no-menu` | Register without showing the app in the menu bar. |

`plant` builds an `appplanter://add?…` URL and hands it to `open`. AppPlanter comes to the front and shows the **Review App Request** form filled in with those values; nothing is registered until you click **Add**. That confirmation is deliberate — any app or web page on your Mac can open an `appplanter://` link, so the form is what keeps a URL from registering a command behind your back. It says the request came from outside, shows the whole command over several lines, points out line breaks, invisible or blank-looking characters, a long command, risky commands, and an app that already uses the same folder, and does not add on **Return**. A name that is already registered cannot be added at all, from any form, since each app's log file is named after it.

---

## Data Storage

Apps, groups, editors, and preferences are stored in `UserDefaults`, keyed by the bundle identifier `com.elephantnode.AppPlanter`. Log files are written to `~/.appplanter/logs/`. Hosts settings are kept in `UserDefaults` as well; the entries that are on are written to `/etc/hosts` between `# >>> AppPlanter managed block` markers.

`UserDefaults` is the only copy of your settings, so use Settings > Backup to export them somewhere durable. Unreadable data and pre-import snapshots are kept in `~/.appplanter/backups/`.

---

## Safety Notes

- AppPlanter executes the shell command you register. Treat each command as code execution.
- `ShellCommandValidator` detects common dangerous patterns and warns you before saving, but it is not a block list and not a security sandbox.
- The App Sandbox is intentionally disabled: the app spawns arbitrary shell commands, signals processes by PID, and writes outside a container. Hardened Runtime is enabled, and releases are distributed with Developer ID signing and notarization.
- `/etc/hosts` is changed only by the bundled helper (`AppPlanterHostsHelper`), which runs as root. It accepts nothing but hostname/address pairs from a correctly signed AppPlanter — a released helper accepts only a Developer ID–signed AppPlanter — validates them again, and never edits lines outside AppPlanter's section. Once an administrator approves it, every user of the Mac can use it, so a user who is not an administrator can only add names reserved for development — `localhost` and names ending in `.test`, `.localhost`, `.internal`, `.example`, `.invalid`, or `.home.arpa` — and only point them to this Mac (`127.0.0.1`, `::1`) and the local network (`10.x`, `172.16–31.x`, `192.168.x`, `169.254.x`, `fc00::/7`, `fe80::/10`). That keeps them from redirecting or blocking a real name such as `apple.com` for everyone on the Mac. Administrators, who could edit `/etc/hosts` with `sudo` anyway, can use any name and address. It exits after a minute without requests, so after an update the next request starts the new copy; AppPlanter checks the helper's version before every write and offers **Update Helper** if an older one is still running. To remove the helper together with its entries, use **Undo All Changes…** in Settings > General.
- The HTTPS certificate authority is created on your Mac and never leaves it. Its key is stored as non-extractable in the login keychain, trust is limited to SSL for your user account, and the certificate itself forbids signing for IP addresses or any name other than `.test`, `.localhost`, `.internal`, and the domains that use HTTPS when you approve it (together with the names under them, which is how certificate name constraints work). The approval sheet lists that whole scope. Names without a dot, such as `myapp`, cannot use HTTPS, because allowing one would allow its whole top-level domain. The proxy forwards only to this Mac.
- Commands you start count as AppPlanter for macOS privacy settings. If a project is in your Desktop, Documents, or Downloads folder, in cloud storage, or on a network or removable volume, macOS asks whether AppPlanter may access it. Full Disk Access is not needed.
- AI agent access is off until you turn it on in Settings > AI Agents, and reading logs is a separate switch. AppPlanter answers agents only on a Unix domain socket in `~/.appplanter/agent` that only your account can open, and only to the `appplanter-agent` tool signed by the same team; nothing listens on the network. Starting and stopping apps is a third switch, and AppPlanter asks you the first time each agent tries; agent names are self-reported, so that question guards against surprises rather than locking anyone out. Agents can operate only the apps you registered, with their own commands. Requests are a fourth switch, and each one is shown to you in AppPlanter before anything changes. See [AI Agents](AI_AGENTS.md).
- Prefer project-local commands such as `npm run dev`, `pnpm dev`, `bundle exec rails s`, and avoid privileged commands.

---

## Known Limitations

- Environment variable resolution depends on login shell behavior (`zsh -l -c env`), resolved once per launch.
- Process and port tooling (`kill`, `lsof`, shell commands) can vary across machine setup and permissions.
- Settings live only in `UserDefaults`, so a bundle identifier change or a stray write to that domain loses them. Export a backup before making such changes.
- AppPlanter's section of `/etc/hosts` is one for the whole Mac. If several users of the same Mac turn hosts entries on and off, each change replaces the section with that user's entries.

---

## Troubleshooting

- Start failure:
  - Verify working directory exists.
  - Verify command runs manually in Terminal.
  - If the log says `Operation not permitted`, macOS may be blocking the folder. Allow AppPlanter in System Settings > Privacy & Security > Files and Folders.
- URL not detected:
  - Set fixed Local URL in app settings for that entry.
- Notifications not shown:
  - Enable notifications for AppPlanter in macOS Settings.
- A shortcut or Siri does nothing, or says another copy of AppPlanter is running:
  - macOS chose a different copy of AppPlanter with the same version — a build in Xcode's DerivedData, or the app on a disk image that is still mounted. Eject the disk image and delete or move the other copies, so that only the one in Applications is left. Developers can unregister a build with `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u <path to the copy>`.
- Launch at Login says "macOS needs your approval":
  - The login item is registered, but macOS will not run it until you allow it. Click **Open System Settings** (or go to System Settings > General > Login Items & Extensions) and turn on AppPlanter under **Allow in the Background**. The warning goes away when you come back to AppPlanter.
- Backup file reported as damaged:
  - A file written by a newer AppPlanter cannot be read by an older one. Update AppPlanter and import again.
- Local domain does not open:
  - Check `dscacheutil -q host -a name myapp.test` returns `127.0.0.1`.
  - Some dev servers reject unknown host names. For Vite, add the domain to `server.allowedHosts`.
- HTTPS does not open:
  - Turn the app's domain on as well; HTTPS works only while the domain is on.
  - If AppPlanter reports that the port is in use, another program holds it on IPv6 (for example a container published as `443:443`). Publish it as `127.0.0.1:443:443`, or choose another port in Settings > General.
  - Next.js dev servers may need the domain in `allowedDevOrigins`.
  - Node.js does not use the macOS trust settings by default. Set `NODE_EXTRA_CA_CERTS=~/.appplanter/https/ca.pem` for Node clients.
- The Hosts tab keeps asking to approve the helper:
  - Turn on AppPlanter in System Settings > General > Login Items & Extensions, then click **Check Again**.
- The helper is approved, but the Hosts tab still shows **Update Helper** or cannot change `/etc/hosts`:
  - Click **Update Helper** once and approve the helper again if macOS asks.
  - If that does not help, macOS's record of background items may be out of date. Quit AppPlanter, run `sudo sfltool resetbtm` in Terminal, and restart your Mac. Then open AppPlanter, install the helper from the Hosts tab, and approve it. Note that this resets the approval of **every** app's login items and background items, so other apps may ask again.

---

## Building from Source

Pure Xcode project, SwiftUI + AppKit, zero third-party dependencies. `AppPlanter` is the only scheme.

```bash
xcodebuild -scheme AppPlanter -configuration Debug build
```

To build with your own Apple developer account, set `DEVELOPMENT_TEAM` in the project to your team. The hosts helper accepts only an app signed by the team in `HostsHelperConstants.teamIdentifier` (`Shared/HostsHelperProtocol.swift`), so change that too, or the Hosts tab cannot write `/etc/hosts`.

Official releases are signed with Developer ID and notarized by the maintainer; the steps are in `docs/RELEASE_CHECKLIST.md`. `docs/ARCHITECTURE_MAP.md` holds the responsibility matrix for the stores and helper types.

User-facing text is localized in `AppPlanter/Localizable.xcstrings` (English and Japanese).

---

## Tests

Run the whole suite:

```bash
xcodebuild test -scheme AppPlanter -destination 'platform=macOS'
```

Or a single test class:

```bash
xcodebuild test -scheme AppPlanter -destination 'platform=macOS' \
  -only-testing:AppPlanterTests/ShellCommandValidatorTests
```

The `AppPlanterTests` target covers the pure helper types and the stores, in test classes named after the type they check (for example `ShellCommandValidatorTests` or `HostsStoreTests`). The tests never touch the real `/etc/hosts`, keychain, trust settings, or port 443: stores take their backends by injection.

Tests are hosted by the app, so they must never touch `UserDefaults.standard` — that domain holds the developer's real data. Use `TestDefaults.make(_:)` and inject the result into the store under test.

---

Quick Switcher has an additional GUI-session check:

```bash
bash tools/check_quick_switcher_native.sh
```

It uses real NSPanel windows with memory-only data and fake editor opening, and checks temporary native hotkey registration cleanup. Physical held keys, Spaces, and real editor activation still need manual verification.
