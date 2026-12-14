<p align="center">
  <img src="AppPlanter/Assets.xcassets/AppIcon.appiconset/256-mac.png" width="128" height="128" alt="AppPlanter">
</p>

<h1 align="center">AppPlanter</h1>

<p align="center"><b>Your local dev servers, one click away in the macOS menu bar.</b></p>

<p align="center">
  <a href="https://github.com/elephantnode/AppPlanter/releases/latest"><img src="https://img.shields.io/github/v/release/elephantnode/AppPlanter?label=download" alt="Download"></a>
  <img src="https://img.shields.io/badge/macOS-26.1%2B-blue" alt="macOS 26.1+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/dependencies-none-brightgreen" alt="No dependencies">
</p>

<p align="center">
  <a href="https://github.com/elephantnode/AppPlanter/releases/latest">Download</a> ·
  <a href="docs/GUIDE.md">User Guide</a> ·
  <a href="https://elephantnode.com/app/appplanter/">Website</a> ·
  <a href="README.ja.md">日本語</a>
</p>

<p align="center">
  <img src="docs/images/apps.gif" width="800" alt="Starting an app and watching its logs in AppPlanter">
</p>

AppPlanter is a macOS menu bar app for local development, written in Swift with no third-party libraries.

Open any project folder in the IDE or editor you like with one click. Register a dev server once — a name, a folder, and a command — then start and stop it from the menu bar. AppPlanter keeps the logs, finds the local URL, and can give each app its own `myapp.test` domain with HTTPS.

## Features

- **Start and stop from the menu bar** — `npm run dev`, `rails s`, `uvicorn`, anything you run in Terminal. **Stop** ends everything the command started.
- **Your editors and terminal** — register as many editors as you like — VS Code, Grok Build (formerly Cursor), Zed, Xcode…, or a command such as `cursor .` — and your favorite terminal, then open any project in the one you want with a click.
- **Logs and URLs** — live output for every app, the `localhost` URL picked up from the log, and **Copy for AI** to paste a log with its context into an AI chat.
- **Groups** — keep a project's frontend, backend, and worker together, each with its own color.
- **Quick Switcher** — press **Option-Tab**, pick a project, and open it in your editor, start it, or open it in the browser.
- **Local domains and HTTPS** — give an app `myapp.test` and open `https://myapp.test` with no browser warning.
- **Ports** — see what is listening on which port, and stop it.
- **`plant` command** — `plant add --cmd "npm run dev"` registers the folder you are in.
- **AI agents** — Claude Code, Codex, and other agents can ask AppPlanter for a project's server, URL, ports, and logs instead of starting another copy, and — if you allow it — start and stop your registered apps or ask you to register new ones (off until you turn it on). See [AI Agents](docs/AI_AGENTS.md).
- **Nothing leaves your Mac** — no account and no analytics. The only network request is the update check against GitHub Releases.

Every app is also in the menu bar:

<p align="center">
  <img src="docs/images/menubar.gif" width="640" alt="The menu bar menu: an app, then Open in Editor">
</p>

Press **Option-Tab** to pick a group, a project, and an editor:

<p align="center">
  <img src="docs/images/quick-switcher.gif" width="640" alt="The Quick Switcher: group, project, then editor">
</p>

Every feature is described in the [User Guide](docs/GUIDE.md).

## Installation

Download the latest `.dmg` from [Releases](https://github.com/elephantnode/AppPlanter/releases/latest), open it, and drag AppPlanter to your Applications folder. AppPlanter needs macOS 26.1 or later. Each release also lists the DMG's SHA-256; see [Safety Notes](docs/GUIDE.md#safety-notes) to check a download.

To uninstall, first run **Settings > General > Undo All Changes…**: it removes the hosts entries, the local certificate, and the helper that AppPlanter added to your Mac. Then move AppPlanter to the Trash. See [Uninstalling](docs/GUIDE.md#uninstalling).

## Getting Started

1. Launch AppPlanter and accept the terms of use
2. Click **New App** in the Apps tab
3. Enter a name, the working directory path, and the shell command (e.g. `npm run dev`)
4. Click **Start**

AppPlanter runs your command using your login shell (`zsh`) so environment variables from `.zshrc` and `.zprofile` are available automatically.

For anything else, open **AppPlanter Help** from the menu bar.

You can also register the folder you are working in from Terminal, once `plant` is installed (Settings > Command Line):

```bash
cd ~/projects/my-site
plant add --cmd "npm run dev"
```

## Documentation

- [User Guide](docs/GUIDE.md) — every feature, the command line, uninstalling, data storage, safety notes, known limitations, troubleshooting, and building from source
- [Changelog](CHANGELOG.md)
- [Security Policy](SECURITY.md) — how to report a vulnerability privately
- [Issues](https://github.com/elephantnode/AppPlanter/issues) — bug reports, requests, and pull requests are welcome

## Terms of Use

<details>
<summary>AppPlanter asks you to accept these terms on first launch. Click to read them.</summary>

By using AppPlanter you agree to the following:

- **Shell command execution** — AppPlanter runs the commands you register using your login shell (`zsh`) with your full user environment. Each command executes with the same privileges as your user account, equivalent to running it directly in Terminal.
- **Your responsibility** — You are solely responsible for the commands you register. AppPlanter performs basic safety checks but does not sandbox or restrict command behavior. Do not register commands that require elevated privileges or that could cause unintended system changes.
- **Process control** — AppPlanter can start, stop, and force-terminate processes, and can terminate any process visible in the Ports tab by PID. Use these features with care.
- **File system access** — AppPlanter reads your working directories and writes log files to `~/.appplanter/logs/`. No data is sent to any external server, apart from the update check against the GitHub Releases API (when the About window opens, and once a day unless turned off in Settings > General).
- **System file changes** — If you turn on hosts entries, AppPlanter installs a helper that runs with administrator rights and changes `/etc/hosts`. It only edits AppPlanter's own marked section; lines outside it are never changed. You can remove the entries with **Turn All Off** and the helper with **Uninstall Helper…** in Settings > General.
- **Certificate trust** — If you turn on HTTPS, AppPlanter creates a local certificate authority, keeps its key in your login keychain, and asks macOS to trust it for your user account. It can only sign local names and the domains you register. You can remove it in Settings > General.
- **AI agents** — If you turn on AI agent access, the coding agents you connect can read your registered apps, their status, URLs, ports, and local domains, and — if you also allow it — your apps' logs. If you allow it as well, they can start, stop, and open your registered apps and turn existing hosts items on or off, and ask you to register projects, add development domains, or stop processes — each request is shown to you in AppPlanter first. You can also have AppPlanter stop the apps an agent started when its connection ends. What they read is sent to the company that runs each agent, under its own terms. All of these settings are off until you turn them on.
- **License** — AppPlanter's source code is open-source software released under the MIT License. You may use, copy, modify, and distribute it under the terms of that license. The AppPlanter name and icon and the elephantnode name and logo are not covered by it: a modified version must use a different name and icon and must not use the elephantnode logo. See [LICENSE](LICENSE).
- **Changes** — Features may change or be removed in future versions.
- **No warranty** — AppPlanter is provided "as is" without warranty of any kind. The developers are not liable for any damage, data loss, or system issues arising from its use.
- **Updates** — These terms may be updated with new versions of the app. Continued use after an update constitutes acceptance of the revised terms.

On first launch, AppPlanter will ask you to accept these terms before proceeding.

</details>

## Support

AppPlanter is free and open source. If it saves you time, you can support its development on [GitHub Sponsors](https://github.com/sponsors/elephantnode) — it is entirely optional and unlocks nothing.

## License

The source code is under the MIT License. The AppPlanter name and app icon, the screenshots and animations in `docs/images`, and the elephantnode name and logo (shown on the Support Development screen and in About), are not covered by it, and elephantnode solutions reserves all rights to them: an unmodified copy may be redistributed free of charge with them, but a modified version or anything sold must use a different name and icon and must not use the elephantnode logo. See [LICENSE](LICENSE).
