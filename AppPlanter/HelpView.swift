import SwiftUI

struct HelpView: View {
    @State private var selectedSection: HelpSection = .gettingStarted

    var body: some View {
        NavigationSplitView {
            List(HelpSection.allCases, id: \.self, selection: $selectedSection) { section in
                Label(section.title, systemImage: section.icon)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            ScrollView {
                selectedSection.content
                    .padding(28)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .navigationTitle("AppPlanter Help")
        .frame(minWidth: 640, minHeight: 480)
    }
}

// MARK: - Sections

enum HelpSection: CaseIterable {
    case gettingStarted
    case apps
    case groups
    case editors
    case quickSwitcher
    case logs
    case ports
    case hosts
    case menuBar
    case commandLine
    case aiAgents
    case shortcuts
    case backup
    case uninstall
    case contact

    var title: LocalizedStringKey {
        switch self {
        case .gettingStarted: "Getting Started"
        case .apps:           "Apps"
        case .groups:         "Groups"
        case .quickSwitcher:  "Quick Switcher"
        case .editors:        "Editors"
        case .logs:           "Logs"
        case .ports:          "Ports"
        case .hosts:          "Hosts"
        case .menuBar:        "Menu Bar"
        case .commandLine:    "Command Line"
        case .aiAgents:       "AI Agents"
        case .shortcuts:      "Shortcuts"
        case .backup:         "Backup & Restore"
        case .uninstall:      "Uninstalling"
        case .contact:        "Support & Contact"
        }
    }

    var icon: String {
        switch self {
        case .gettingStarted: "star"
        case .apps:           "square.grid.2x2"
        case .groups:         "rectangle.3.group"
        case .quickSwitcher:  "rectangle.stack"
        case .editors:        "pencil.and.outline"
        case .logs:           "terminal"
        case .ports:          "network"
        case .hosts:          "list.bullet.rectangle"
        case .menuBar:        "menubar.rectangle"
        case .commandLine:    "chevron.left.forwardslash.chevron.right"
        case .aiAgents:       "sparkles"
        case .shortcuts:      "square.on.square"
        case .backup:         "externaldrive"
        case .uninstall:      "trash"
        case .contact:        "envelope"
        }
    }

    @ViewBuilder
    var content: some View {
        switch self {
        case .gettingStarted: GettingStartedHelp()
        case .apps:           AppsHelp()
        case .groups:         GroupsHelp()
        case .quickSwitcher:  QuickSwitcherHelp()
        case .editors:        EditorsHelp()
        case .logs:           LogsHelp()
        case .ports:          PortsHelp()
        case .hosts:          HostsHelp()
        case .menuBar:        MenuBarHelp()
        case .commandLine:    CommandLineHelp()
        case .aiAgents:       AIAgentsHelp()
        case .shortcuts:      ShortcutsHelp()
        case .backup:         BackupHelp()
        case .uninstall:      UninstallHelp()
        case .contact:        ContactHelp()
        }
    }
}

// MARK: - Content views

private struct GettingStartedHelp: View {
    var body: some View {
        HelpArticle(title: "Getting Started") {
            HelpStep(number: 1, text: "Open the **Apps** tab and click **New App**.")
            HelpStep(number: 2, text: "Enter a **name**, the **working directory** of your project, and the **shell command** to start it (e.g. `npm run dev`).")
            HelpStep(number: 3, text: "Click **Start**. AppPlanter runs the command using your login shell (`zsh`), so environment variables from `.zshrc` are available automatically.")
            HelpStep(number: 4, text: "AppPlanter lives in the **menu bar**. You can start, stop, and open your apps without keeping the main window open.")

            HelpNote("App configurations are stored in UserDefaults and persist across restarts.")
        }
    }
}

private struct AppsHelp: View {
    var body: some View {
        HelpArticle(title: "Apps") {
            HelpParagraph("The Apps tab is the main list of your registered development servers. It has two columns: groups on the left, the apps of the selected group on the right.")

            HelpHeading("Fields")
            HelpField(name: "Name", description: "A label shown in the UI and menu bar.")
            HelpField(name: "Working Directory", description: "The directory AppPlanter will `cd` into before running the shell command.")
            HelpField(name: "Shell Command", description: "The command to execute, e.g. `npm run dev`, `bundle exec rails s`, or `python manage.py runserver`.")
            HelpField(name: "Local URL", description: "Optional. The URL to open in the browser. If left blank, AppPlanter will detect it automatically from the log output.")
            HelpField(name: "Show in Menu Bar", description: "Whether the app appears in the menu bar list. Turn it off for apps you rarely start, to keep the menu short.")

            HelpHeading("Hiding an app from the menu bar")
            HelpParagraph("Right-click an app and choose **Hide from Menu Bar**, or turn off **Show in Menu Bar** when you add or edit it. Hidden apps stay in this list with an eye icon next to the name, and can still be started, stopped, and inspected here.")

            HelpHeading("Access to protected folders")
            HelpParagraph("If a project is in your Desktop, Documents, or Downloads folder, in cloud storage, or on a network or removable volume, macOS asks whether AppPlanter may access it the first time a command reads it. The commands you start count as AppPlanter. You can change the answer in System Settings > Privacy & Security > Files and Folders. Full Disk Access is not needed.")

            HelpHeading("URL Auto-detection")
            HelpParagraph("AppPlanter scans log output for `localhost` and `127.0.0.1` URLs. When found, an **Open** button appears automatically — no manual URL entry needed for most tools.")
        }
    }
}

private struct GroupsHelp: View {
    var body: some View {
        HelpArticle(title: "Groups") {
            HelpParagraph("Groups split your registered apps into separate lists. They are managed in the left column of the Apps tab, and the menu bar is divided by group too, so a long list stays readable.")

            HelpHeading("Example use case")
            HelpParagraph("Create groups called \"Frontend\" and \"Backend\" so each project's apps sit together instead of in one long list.")

            HelpHeading("The left column")
            HelpField(name: "All", description: "Every registered app, divided by group heading.")
            HelpField(name: "Ungrouped", description: "Apps that do not belong to any group.")
            HelpParagraph("Click **New Group** at the bottom to add one. Drag a group up or down to reorder it — the menu bar follows the same order. Right-click a group, or use the **⋯** button that appears when you point at it, to edit or delete it.")
            HelpParagraph("Choose a **Color** for a group or an app from the same menu, or in its editor. **Automatic** picks one for you. The color appears on icons in the Apps and Hosts tabs and in the Quick Switcher.")

            HelpHeading("Assigning an app")
            HelpParagraph("Each app belongs to at most one group. Drag an app from the right column onto a group on the left, right-click the app and choose **Move to Group**, or set the **Group** menu when you add or edit an app.")

            HelpNote("Searching always looks through every group, whatever is selected on the left.")

            HelpHeading("Status indicators")
            HelpField(name: "Green — Running", description: "All apps in the group are running.")
            HelpField(name: "Orange — Partial", description: "Some apps are running, some are not.")
            HelpField(name: "No indicator", description: "No apps are running.")

            HelpNote("Deleting a group does not delete the apps inside it — they move to Ungrouped.")
        }
    }
}

private struct EditorsHelp: View {
    var body: some View {
        HelpArticle(title: "Editors") {
            HelpParagraph("Register editor apps so you can open project directories directly from AppPlanter.")

            HelpHeading("Registering an editor")
            HelpParagraph("Click **New Editor**, then **Browse...** to select the editor's `.app` bundle (e.g. `/Applications/Zed.app`). AppPlanter fills in the name and a short label from the app name.")

            HelpHeading("Opening a project")
            HelpParagraph("In the Apps tab, use the editor icon buttons on each app row to open the working directory in the registered editor. The same options appear in the menu bar.")

            HelpHeading("Tools that cannot open folders")
            HelpParagraph("Some tools, such as Orca, do not accept a folder from macOS and need their own command instead. Click **Edit...** on the editor, choose **Run a script**, and write the command. `$1` is the project folder and `$2` is the path to the app. For known tools, AppPlanter fills in a preset when you register them.")

            HelpHeading("Command-line editors")
            HelpParagraph("To open projects with a command instead of an app, choose **Command line only** and write the command, such as `cursor .` to open Grok Build (formerly Cursor) in IDE mode. It runs in the project folder with your login shell environment, so any command on your `PATH` works.")

            HelpHeading("Icons")
            HelpParagraph("Click **Choose…** next to **Icon** in the editor form to use the app's own icon, or an SF Symbol in a color of your choice. Command-only editors show their short label unless you pick a symbol.")

            HelpNote("If an editor appears greyed out, its `.app` is no longer at the registered path.")
        }
    }
}

private struct LogsHelp: View {
    var body: some View {
        HelpArticle(title: "Logs") {
            HelpParagraph("The Logs tab shows live stdout and stderr output from running processes.")

            HelpHeading("Features")
            HelpField(name: "Per-app selection", description: "Click any app name in the sidebar to view its log.")
            HelpField(name: "In-memory limit", description: "The viewer shows the most recent ~200 KB of output. Older lines are trimmed automatically.")
            HelpField(name: "Log files", description: "Full logs are written to `~/.appplanter/logs/<app-name>.log`, starting over at each launch. Past 50 MB, the earlier output moves to `<app-name>.log.1`, and only that one earlier file is kept. Use **Reveal in Finder** to access them.")
            HelpField(name: "Copy for AI", description: "Copies the last 300 lines with the app's name, folder, command, status, and URL, ready to paste into an AI chat.")
            HelpField(name: "Export…", description: "Saves the same header with the whole log (up to 2 MB) to a file you choose. The file can be read only by your account.")
            HelpField(name: "Clear", description: "The Clear button wipes the current in-memory log without deleting the log file.")
        }
    }
}

private struct PortsHelp: View {
    var body: some View {
        HelpArticle(title: "Ports") {
            HelpParagraph("The Ports tab lists all TCP ports currently in LISTEN state on your Mac.")

            HelpHeading("Columns")
            HelpField(name: "Port", description: "The port number.")
            HelpField(name: "Process", description: "The name of the process holding the port.")
            HelpField(name: "PID", description: "The process ID.")

            HelpHeading("Stopping a process")
            HelpParagraph("Click **Stop** next to a port and confirm to stop that process. AppPlanter asks it to quit first (SIGTERM) and forces it (SIGKILL) only if the same process still holds the port a few seconds later.")

            HelpHeading("Dev servers AppPlanter did not start")
            HelpParagraph("A process that runs in a registered app's folder but was not started by AppPlanter is marked with that app's name in orange. It is usually a copy of a dev server that an AI agent or a terminal left running; it holds the port, so a new server moves to another one. Stop it here, or let an agent ask you to stop it.")

            HelpNote("The Ports list is a snapshot. Click **Refresh** to update it.")
        }
    }
}

private struct HostsHelp: View {
    var body: some View {
        HelpArticle(title: "Hosts") {
            HelpParagraph("The Hosts tab gives your apps local domains such as `myapp.test`, and switches sets of `/etc/hosts` entries on and off.")

            HelpHeading("Installing the helper")
            HelpParagraph("Changing `/etc/hosts` needs administrator rights. Click **Install Helper…**, then turn on AppPlanter in System Settings > General > Login Items & Extensions. You only do this once; after that, switching needs no password.")

            HelpHeading("App domains")
            HelpParagraph("Click **Add Domain…** next to an app, or fill in **Local Domain** when you edit the app. Turn the switch on and the domain points to this Mac. While it is on, **Open URL** opens the domain with the app's port, for example `http://myapp.test:3000`.")

            HelpHeading("Groups and profiles")
            HelpParagraph("A profile is a set of entries written as in `/etc/hosts`. Profiles belong to a group, and any number of them can be on at the same time.")
            HelpParagraph("When you add or edit a profile, **List** lets you enter an address and a hostname on each row, adding and removing rows with **+** and **−**. Switch to **RAW** to write the entries as text, as in `/etc/hosts`.")

            HelpHeading("Turning everything off")
            HelpParagraph("**Turn All Off** removes everything AppPlanter wrote to `/etc/hosts`. **Turn On Previous** turns the same entries back on.")

            HelpParagraph("**HTTPS** opens an app's domain as `https://` without a browser warning. The first time, AppPlanter creates a local certificate and macOS asks for your password to trust it. HTTPS works while the app's domain is on; until it is ready, the app opens with `http://`. Remove the certificate or change the port in Settings > General.")

            HelpNote("AppPlanter only changes its own marked section of `/etc/hosts`. If that section was edited outside AppPlanter, nothing is written until you choose **Reapply** or **Turn All Off**.")
            HelpNote("Use `.test` domains. `.local` is slow to resolve, and browsers force HTTPS for `.dev` and `.app`. Some dev servers, such as Vite, also need the domain in their allowed hosts.")
        }
    }
}

private struct MenuBarHelp: View {
    var body: some View {
        HelpArticle(title: "Menu Bar") {
            HelpParagraph("AppPlanter runs as a menu bar app. The main window is optional — you can do everything from the menu bar.")

            HelpHeading("Running apps")
            HelpParagraph("Apps that are currently running are listed at the top of the menu, each with the local URL detected from its log output — or the one you configured. Click that line to open the URL in the browser.")

            HelpHeading("Grouping")
            HelpParagraph("Once you create groups, the menu is divided by group heading. Apps stay at the top level of the menu, so reaching an action still takes the same number of steps. Empty groups are left out of the menu.")

            HelpHeading("Keeping the menu short")
            HelpParagraph("Apps with **Show in Menu Bar** turned off are left out of this menu. Hide the ones you rarely start — they remain in the Apps tab and can be started from there. A group whose apps are all hidden drops out of the menu along with its heading.")

            HelpHeading("Per-app actions")
            HelpField(name: "Start / Stop", description: "Start or stop the process.")
            HelpField(name: "Open URL", description: "Open the detected or configured local URL in the browser.")
            HelpField(name: "Open in Editor", description: "Open the working directory in a registered editor.")
            HelpField(name: "Open in Terminal", description: "Open the working directory in Terminal (or your registered terminal app).")
            HelpField(name: "Reveal in Finder", description: "Show the working directory in Finder.")
            HelpField(name: "Show Logs", description: "Switch to the Logs tab and bring the main window to front.")

            HelpNote("Clicking **Open Window** at the top of the menu bar brings the main window to the foreground.")
        }
    }
}

private struct CommandLineHelp: View {
    var body: some View {
        HelpArticle(title: "Command Line") {
            HelpParagraph("The `plant` command registers the directory you are working in, so you do not have to pick it in a file dialog. It ships inside the app and has to be copied onto your `PATH` once.")

            HelpHeading("Installing")
            HelpParagraph("Open **Settings > Command Line** and click **Install**. The script is copied into `~/.local/bin`, and the tab tells you if that folder is not on your `PATH` yet.")
            HelpParagraph("Reinstall it from the same place after updating AppPlanter — the tab shows **Update** when the bundled script has changed.")

            HelpHeading("Registering an app")
            HelpParagraph("`cd ~/projects/my-site`\n`plant add --cmd \"npm run dev\"`")
            HelpParagraph("AppPlanter comes to the front and opens the **Review App Request** form filled in with those values. It is marked as a request from outside, and **Return** does not add it. Nothing is registered until you click **Add**, so you can correct anything first.")

            HelpHeading("Options")
            HelpField(name: "--name", description: "App name. Defaults to the name of the directory.")
            HelpField(name: "--dir", description: "Working directory. Defaults to the current directory.")
            HelpField(name: "--cmd", description: "Shell command to run. If omitted, AppPlanter guesses one from the files in the directory.")
            HelpField(name: "--url", description: "Local URL. Only `http://` and `https://` are accepted.")
            HelpField(name: "--group", description: "Name of an existing group to put the app in.")
            HelpField(name: "--no-menu", description: "Register the app without showing it in the menu bar.")

            HelpNote("The command asks AppPlanter to open the form; it never writes to your settings directly. That confirmation step matters because any app or web page on your Mac can open an `appplanter://` link.")
        }
    }
}

private struct AIAgentsHelp: View {
    var body: some View {
        HelpArticle(title: "AI Agents") {
            HelpParagraph("Coding agents such as Claude Code or Codex often start their own copy of a dev server and leave it running. AppPlanter can tell them which server belongs to a project, its URL, and its recent output, so they use the one you already run.")

            HelpHeading("Turning it on")
            HelpParagraph("Open **Settings > AI Agents** and turn on **Allow AI agents to connect**. Turn on **Allow reading logs** too if agents should see your apps' output. Both are off until you turn them on.")

            HelpHeading("Connecting an agent")
            HelpParagraph("Register the `appplanter-agent` tool inside AppPlanter.app as an MCP server. The tab shows the command for Claude Code and a JSON snippet for other agents; copy it and run it yourself. `npx skills add elephantnode/AppPlanter` installs a skill that tells agents when to ask AppPlanter.")

            HelpHeading("What agents can do")
            HelpParagraph("Agents can read your registered apps and their status, URLs, local domains, listening ports, and — if you allow it — logs. If you also turn on **Allow agents to start and stop apps**, they can start, stop, and restart registered apps, open them in an editor, terminal, or browser, and turn existing local domains and hosts profiles on or off. AppPlanter asks you the first time each agent tries. With **Accept requests from agents** on, agents can also ask you to register a project, give an app a development domain, or stop a process AppPlanter did not start; you review each request in AppPlanter. Agents can never change commands or run any other command themselves.")

            HelpParagraph("When an agent works in a git worktree of a registered app, it can ask you to register that worktree as an app of its own, named after its branch. If you turn on **Stop apps an agent started when it disconnects**, AppPlanter stops the apps an agent started when that agent's session ends, unless you started or restarted them yourself. The Apps tab shows which agent started a running app.")

            HelpNote("Logs can contain tokens and other secrets, and whatever an agent reads is sent to the company that runs it. Only `appplanter-agent` inside this app can connect, through a socket that only your account can open; nothing listens on the network.")
        }
    }
}

private struct ShortcutsHelp: View {
    var body: some View {
        HelpArticle(title: "Shortcuts") {
            HelpParagraph("AppPlanter adds four actions to the Shortcuts app, Spotlight, and Siri: **Start App**, **Start and Open App**, **Stop App**, and **Open App in Browser**. Each asks which registered app to use and does the same as the matching menu bar item, without bringing AppPlanter to the front. Opening waits until the app answers, so a page is never opened before the server is ready.")
            HelpParagraph("Try saying “Start web in AppPlanter”, or add the actions to your own shortcuts. They work only after you accept the terms of use, and they are separate from the AI agent settings.")
        }
    }
}

private struct BackupHelp: View {
    var body: some View {
        HelpArticle(title: "Backup & Restore") {
            HelpParagraph("Your apps, groups, and editors live only in this Mac's user preferences. **Settings > Backup** writes them to a JSON file you can keep, move to another Mac, or restore from.")

            HelpHeading("Exporting")
            HelpParagraph("Click **Export…** and choose where to save the file. It contains your apps, groups, editors, the preferred terminal, and the general settings — but never your acceptance of the terms of use.")

            HelpHeading("Importing")
            HelpField(name: "Merge", description: "Adds only the entries that are not registered yet. Existing entries and general settings are left as they are.")
            HelpField(name: "Replace", description: "Discards the current settings and uses the contents of the file, general settings included.")

            HelpParagraph("An app already counts as registered when it has the same name and working directory, even if it was added by hand later, so importing the same file twice does not create duplicates.")

            HelpParagraph("Hosts items are imported turned off, so reading a file never changes /etc/hosts. The ones that were on in the file can be turned back on with **Turn On Previous** in the Hosts tab. **Launch at Login** is applied only by **Replace**. The hosts helper, the local HTTPS certificate, and the `plant` command belong to this Mac and are not in the file.")

            HelpNote("A copy of your current settings is written to `~/.appplanter/backups` before an import is applied, so an unwanted import can be undone.")
        }
    }
}

private struct UninstallHelp: View {
    var body: some View {
        HelpArticle(title: "Uninstalling") {
            HelpParagraph("Moving AppPlanter to the Trash leaves behind what it added to your Mac: its section of `/etc/hosts`, the hosts helper, the local HTTPS certificate, the login item, and the `plant` command. Remove them first with **Settings > General > Undo All Changes…**, then move AppPlanter to the Trash.")
            HelpParagraph("**Undo All Changes…** saves a backup of your settings first. Import it later in **Settings > Backup** to set everything up again.")

            HelpHeading("If AppPlanter is already deleted")
            HelpParagraph("The easiest way is to download AppPlanter again and use **Undo All Changes…**. To remove things by hand instead:")
            HelpField(name: "/etc/hosts", description: "Run `sudo nano /etc/hosts` and delete the lines from `# >>> AppPlanter managed block` to `# <<< AppPlanter managed block <<<`. Lines outside them are yours.")
            HelpField(name: "Hosts Helper", description: "Turn off AppPlanter in System Settings > General > Login Items & Extensions. If it is still running, run `sudo launchctl bootout system/com.elephantnode.AppPlanter.HostsHelper`.")
            HelpField(name: "Local certificate", description: "In Keychain Access, open the login keychain and delete the certificate and the key named “AppPlanter Local CA”.")
            HelpField(name: "plant", description: "Delete it from the folder you installed it into, usually `~/.local/bin/plant`.")
            HelpField(name: "Settings and logs", description: "Run `rm -rf ~/.appplanter` and `defaults delete com.elephantnode.AppPlanter`. Export a backup first if you might use AppPlanter again.")
        }
    }
}

// MARK: - Reusable components

private struct HelpArticle<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2)
                .fontWeight(.bold)
            content
        }
    }
}

private struct ContactHelp: View {
    var body: some View {
        HelpArticle(title: "Support & Contact") {
            HelpParagraph("To report a problem or request a feature, open an issue on GitHub. Please include your macOS version, the AppPlanter version shown in About, and the steps that led to the problem. If a command failed, the last lines of its log in the Logs tab help too.")
            HelpNote("Issues on GitHub are public. Before you paste a log or a command, check that it does not contain passwords, tokens, or other private information.")

            HelpHeading("Links")
            HelpLink(title: "Report a Problem", detail: "GitHub Issues", destination: AppLinks.feedback)
            HelpLink(title: "AppPlanter Website", detail: "elephantnode.com", destination: AppLinks.website)
            HelpLink(title: "Source Code", detail: "GitHub", destination: AppLinks.repository)
            HelpLink(title: "elephantnode solutions", detail: "elephantnode.com", destination: AppLinks.developer)

            HelpParagraph("AppPlanter is developed by elephantnode solutions. If AppPlanter is useful to you, you can support its development from **Support Development** in the main window.")
        }
    }
}

/// 外部のページへのリンク。押すとブラウザで開くだけで、アプリは通信しない。
private struct HelpLink: View {
    let title: LocalizedStringKey
    /// リンク先を示す短い表記（サービス名やドメイン）。訳さない。
    let detail: String
    let destination: URL

    var body: some View {
        HStack(spacing: 8) {
            Link(destination: destination) {
                Label(title, systemImage: "arrow.up.right.square")
            }
            Text(verbatim: detail)
                .foregroundStyle(.secondary)
        }
        .help(Text(verbatim: destination.absoluteString))
    }
}

private struct HelpHeading: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .padding(.top, 4)
    }
}

private struct HelpParagraph: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HelpStep: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.accentColor, in: Circle())

            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct HelpField: View {
    let name: LocalizedStringKey
    let description: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(name)
                .fontWeight(.medium)
                .frame(width: 140, alignment: .leading)
            Text(description)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct HelpNote: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}

#Preview {
    HelpView()
}

private struct QuickSwitcherHelp: View {
    var body: some View {
        HelpArticle(title: "Quick Switcher") {
            HelpParagraph("Use Option-Tab, or Quick Switcher in the File menu, to choose a group, a registered project, and an editor. Groups and registration order are shared with Apps and Editors. Projects hidden from the menu bar are included.")
            HelpParagraph("In the editor step, move left to start the app, or to start it and open it in your default browser once it responds. If the app is already running, you can stop it or open it in the browser.")
            HelpParagraph("Tab, Shift-Tab, Left, and Right cycle through candidates. Down or Return moves to the next step; Up goes back. Return at the editor step opens the project. Escape or leaving the panel cancels.")
            HelpParagraph("Toggle stays open after you release the shortcut. In Hold, keep Command, Option, or Control held while choosing; releasing a required modifier opens only at the editor step. Releasing earlier cancels. Menu invocation always uses Toggle.")
            HelpParagraph("Control-Tab or F6 moves between candidates and controls. Tab moves normally in controls.")
            HelpParagraph("Change, clear, or restore the shortcut in Settings > General. Reserved or unavailable shortcuts show an error; the File menu entry remains available. System shortcuts and VoiceOver can take precedence over Hold navigation.")
            HelpNote("Quick Switcher starts, stops, or opens an app in the browser only when you choose that action yourself; it never picks one for you. It does not change Hosts or HTTPS or open a terminal on its own. A registered editor script still performs its configured actions.")
        }
    }
}
