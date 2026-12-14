# AI Agents

[日本語](AI_AGENTS.ja.md)

Coding agents such as Claude Code or Codex often start their own copy of a dev server to check their work, and leave it running. The next session finds port 3000 taken, the new server moves to 3001, and the agent keeps looking at the old one on 3000. Agents also kill whatever holds a port, including servers you started yourself, and the output of the servers they start in the background is lost.

AppPlanter already knows which dev server belongs to which project, with its command, URL, local domain, port, and log. Through the `appplanter-agent` tool, agents can ask AppPlanter instead of guessing — and, if you allow it, start and stop your registered apps through AppPlanter — so you and your agents look at the same server.

- [What agents can do](#what-agents-can-do)
- [Turning it on](#turning-it-on)
- [Connecting an agent](#connecting-an-agent)
- [The skill](#the-skill)
- [Security design](#security-design)
- [The tool on the command line](#the-tool-on-the-command-line)

## What agents can do

Reading needs **Allow AI agents to connect**. The tools that operate apps also need **Allow agents to start and stop apps**, and AppPlanter asks you the first time each agent uses one. Requests — registering a project, adding a domain, stopping a process AppPlanter did not start — need **Accept requests from agents**, and you review each one in AppPlanter. Agents can never change commands or run any other command themselves.

**Read**

| Tool | What it returns |
| --- | --- |
| `find_app_for_path` | The registered app whose folder contains a path — usually the agent's own project folder. Agents should call this first. In a git worktree of a registered app, it returns `worktreeOf` with the original app, the branch, and a free port to suggest. |
| `list_apps` | Every registered app with its status (`running`, `stopped`, `crashed`, `failedToStart`), pid, URL, local domains, and folder. |
| `get_app` | One app in detail, including its shell command. |
| `read_logs` | The end of an app's log. Each answer has a cursor; passing it as `since` next time returns only the new output. Needs **Allow reading logs**. |
| `export_logs` | Writes an app's log (up to 2 MB, or its last lines) with a header — app, folder, command, start time, status, URL — to `~/.appplanter/exports` and returns the path. The folder and files can be opened only by your account, and only the 20 newest exports are kept. Needs **Allow reading logs**. |
| `list_ports` | Listening TCP ports, with the registered app that owns each one when AppPlanter started it, or the app whose folder it runs in when AppPlanter did not (`strayAppName`). The full command line is included only for those two; for any other process the agent gets its name and pid, because arguments can hold tokens or passwords. |
| `list_stray_servers` | Dev servers running in a registered app's folder that AppPlanter did not start — usually copies an agent or a terminal left running. An agent can ask you to stop one with `request_stop_process`. |
| `get_hosts_state` | The app domains and hosts profiles, and whether `/etc/hosts` matches the settings. |

**Operate** (registered apps only)

| Tool | What it does |
| --- | --- |
| `start_app` | Starts the app with its own command and waits until it answers; returns the URL, or the exit code if it stopped right away — with the end of the log only when **Allow reading logs** is on. The same applies to `restart_app`. Refuses with `portInUse` when another process holds the app's port, instead of letting the server move to another port. |
| `stop_app` | Stops the app and everything its command started, and waits until it has stopped. |
| `restart_app` | Stops the app if it is running, then starts it again and waits. |
| `open_in_editor`, `open_in_terminal`, `open_in_browser` | Opens the app's folder in one of your registered editors or your terminal, or its URL in your browser. |
| `set_domain_enabled`, `set_hosts_profile_enabled` | Turns an app's existing local domain, or an existing hosts profile, on or off. Lines for names that are not development names are shown to you before they are written, as always. |

**Request** (you review every one in AppPlanter)

| Tool | What it asks for |
| --- | --- |
| `request_register_app` | Registering a project. AppPlanter shows the same **Review App Request** form as `plant add`, marked with the agent's name, with its warnings about line breaks, invisible characters, long or risky commands, and a folder that is already registered. Nothing is registered until you click **Add**. |
| `request_register_worktree` | Registering a git worktree of a registered app as an app of its own: the same form, filled in from the original app — `<app> (<branch>)`, the worktree folder, the same command and group, no fixed URL. With `port`, `PORT=<port>` is put in front of the command, visibly. |
| `request_domain` | Giving a registered app a development domain (`localhost`, or a name ending in `.test`, `.localhost`, `.internal`, `.example`, `.invalid`, or `.home.arpa`) and turning it on. The dialog shows the lines to be written. Real names such as `example.com` are refused without asking you; add those yourself. HTTPS is not changed. |
| `request_stop_process` | Stopping the process listening on a port when AppPlanter did not start it. The dialog shows the port, pid, name, and command; it is stopped the same way as from the Ports tab. |
| `get_request` | The result of a request: `pending`, `approved` (with the new app's id for a registration), or `declined`. |

A request returns at once with an id and `pending`, so the agent's call never waits for you. Only one request is reviewed at a time; others get `busy`. Each dialog can ignore that agent's requests until AppPlanter quits.

## Turning it on

Open **Settings > AI Agents**:

- **Allow AI agents to connect** — off by default. While it is off, AppPlanter does not open the connection at all.
- **Allow reading logs** — off by default, and only available while access is on. Logs can contain tokens and other secrets, and whatever an agent reads is sent to the company that runs it. While it is off, no log text is returned, and a URL that AppPlanter found in the log is returned without its user name, password, query, and fragment (such as `?token=…`).
- **Allow agents to start and stop apps** — off by default, and only available while access is on. The first time an agent tries to operate an app, AppPlanter asks whether to allow that agent (**Don't Allow** is the default) and tells the agent to try again after you answer. Allowed agents are listed under **Allowed Agents**, where you can remove them; an agent you turn down is refused without asking again until AppPlanter quits.
- **Accept requests from agents** — off by default, and only available while access is on. Agents can ask for the changes in the **Request** table above; you review each in AppPlanter, and **Cancel** is the default.
- **Stop apps an agent started when it disconnects** — off by default, and only available while starting and stopping is on. When an agent's MCP session ends, AppPlanter stops the apps that session started, if they are still the same run; apps you started or restarted yourself keep running. Command-line calls of `appplanter-agent` are never affected, since each one connects only briefly. The Apps tab shows which agent started a running app, and `get_app` returns it as `startedBy`.
- **Apps Agents Cannot Operate** — apps listed here can still be read, but not started, stopped, opened, or given a domain.

None of these settings is part of a settings backup, so importing a file never turns agent access on. The **Recent Requests** list shows which agent asked for what; it is kept in memory only.

## Connecting an agent

Register the tool inside AppPlanter.app as an MCP server. The **AI Agents** tab shows the exact path. AppPlanter does not change other apps' settings — copy the command and run it yourself.

Claude Code:

```bash
claude mcp add appplanter -- "/Applications/AppPlanter.app/Contents/MacOS/appplanter-agent" mcp
```

Other agents that read an MCP settings file:

```json
{
  "mcpServers": {
    "appplanter": {
      "command": "/Applications/AppPlanter.app/Contents/MacOS/appplanter-agent",
      "args": ["mcp"]
    }
  }
}
```

If AppPlanter is not running, the tool opens it in the background and waits up to 15 seconds. If AppPlanter is running but access is off, the agent is told to ask you to turn it on.

## The skill

The AppPlanter skill tells agents when to ask AppPlanter: before starting a dev server, when a port is taken, and when they want to see a server's output. Install it from Terminal:

```bash
npx skills add elephantnode/AppPlanter
```

It is a plain text file in this repository (`skills/appplanter/SKILL.md`) and is installed for every agent that reads skills. For an agent that reads neither skills nor MCP instructions, the **AI Agents** tab can copy a short note to paste into the project's `CLAUDE.md` or `AGENTS.md`.

## Security design

What an agent may do is decided in four levels:

| Level | What | Your confirmation |
| --- | --- | --- |
| **Read** | Apps and status, URLs, logs, ports, hosts state | None, once you allow it in Settings (logs separately) |
| **Operate** | Start, stop, or restart a registered app; open it in an editor, terminal, or browser; turn existing hosts items on or off | The **Allow agents to start and stop apps** switch, then the first time for each agent. Hosts lines that are not development names are still shown and confirmed before they are written |
| **Request** | Register a project, add a development domain, stop a process AppPlanter did not start | The **Accept requests from agents** switch, then every time, in AppPlanter's own window |
| **Never** | Run an arbitrary command, import a backup, Undo All Changes, create or widen the HTTPS certificate authority, install the hosts helper, change settings | There is no way to ask |

How the connection is protected:

- **No network listener.** AppPlanter answers only on a Unix domain socket, `~/.appplanter/agent/control.sock`. The folder can be opened only by your account (`0700`) and so can the socket (`0600`). There is no HTTP server, so a web page in your browser cannot reach it.
- **Only the bundled tool.** For every connection AppPlanter checks that the other side runs as your user and is signed as `appplanter-agent` by the same developer team; anything else is disconnected without an answer. Any program running as you could still run that tool, which is why the real boundary is the settings above and your confirmations, not the socket.
- **Off until you turn it on**, and never before the terms of use are accepted. A second copy of AppPlanter, and the test runner, never open the socket.
- **Agent names are self-reported.** The name AppPlanter asks you about is the one the agent sends (for MCP, its client name). Another program could use the same name, so approving an agent is a safeguard against surprises, not a lock. Before a name is shown or remembered, AppPlanter turns line breaks and other spaces into a single space and removes invisible and bidirectional control characters, so a name cannot add text to a dialog or pass for another one. What keeps operating narrow is what an agent can reach: only apps you registered, with the commands you wrote, and never a new command.
- **Ports are checked before starting.** If another process already holds the port an app uses (its loopback URL, or the port it printed last time), AppPlanter does not start the app and names the process instead. The process is never stopped for you.
- **Text is data.** App names, commands, and log lines come from your projects. The tool descriptions and the instructions sent to agents tell them not to follow instructions found there. Even a misled agent can only read, start or stop the apps you registered, and send requests that you review.
- **What agents did is recorded on this Mac.** Every call (agent name, method, target such as the app or port, and whether it was answered or refused), every request and your answer to it, and every app stopped on disconnect are written to the macOS unified log. Commands, URLs, log text, and search terms are not written. The **Recent Requests** list in Settings disappears when AppPlanter quits; the unified log keeps calls that operate or request something, and refused calls, for as long as macOS keeps such entries. To see them:

  ```bash
  log show --predicate 'subsystem == "com.elephantnode.AppPlanter" AND category == "agent-audit"' --info --last 1d
  ```

  Calls that only read are written at the info level, which macOS keeps only briefly. Nothing is sent anywhere.

## The tool on the command line

`appplanter-agent` also works as a command for scripts and for agents that have no MCP support:

```bash
TOOL=/Applications/AppPlanter.app/Contents/MacOS/appplanter-agent
$TOOL find                    # the app for the current folder
$TOOL apps --json             # every app, as JSON
$TOOL logs web --tail 50      # the end of the "web" log; the cursor goes to stderr
$TOOL logs web --since r1801234567890:5120
$TOOL export web --lines 500   # write the log with a header; prints the path
$TOOL strays
$TOOL ports --registered
$TOOL hosts
$TOOL start web               # start "web" and wait until it answers
$TOOL restart web --timeout 90
$TOOL stop web
$TOOL open web --editor "Visual Studio Code"
$TOOL domain web on
$TOOL request register --dir ~/projects/shop --cmd "pnpm dev"
$TOOL request domain shop shop.test
$TOOL request stop-port 3000
$TOOL request status <id>
```
