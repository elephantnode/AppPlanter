# AI Agents

[日本語](AI_AGENTS.ja.md)

Coding agents such as Claude Code or Codex often start their own copy of a dev server to check their work, and leave it running. The next session finds port 3000 taken, the new server moves to 3001, and the agent keeps looking at the old one on 3000. Agents also kill whatever holds a port, including servers you started yourself, and the output of the servers they start in the background is lost.

AppPlanter already knows which dev server belongs to which project, with its command, URL, local domain, port, and log. Through the `appplanter-agent` tool, agents can ask AppPlanter instead of guessing, so you and your agents look at the same server.

- [What agents can do](#what-agents-can-do)
- [Turning it on](#turning-it-on)
- [Connecting an agent](#connecting-an-agent)
- [The skill](#the-skill)
- [Security design](#security-design)
- [The tool on the command line](#the-tool-on-the-command-line)

## What agents can do

In this version agents can **only read**. They cannot start, stop, register, or change anything.

| Tool | What it returns |
| --- | --- |
| `find_app_for_path` | The registered app whose folder contains a path — usually the agent's own project folder. Agents should call this first. |
| `list_apps` | Every registered app with its status (`running`, `stopped`, `crashed`, `failedToStart`), pid, URL, local domains, and folder. |
| `get_app` | One app in detail, including its shell command. |
| `read_logs` | The end of an app's log. Each answer has a cursor; passing it as `since` next time returns only the new output. Needs **Allow reading logs**. |
| `list_ports` | Listening TCP ports, with the registered app that owns each one when AppPlanter started it. |
| `get_hosts_state` | The app domains and hosts profiles, and whether `/etc/hosts` matches the settings. |

Starting and stopping registered apps, and requests that you confirm in AppPlanter (registering a project, adding a domain, stopping a process AppPlanter did not start), are planned for later versions.

## Turning it on

Open **Settings > AI Agents**:

- **Allow AI agents to connect** — off by default. While it is off, AppPlanter does not open the connection at all.
- **Allow reading logs** — off by default, and only available while access is on. Logs can contain tokens and other secrets, and whatever an agent reads is sent to the company that runs it.

Neither setting is part of a settings backup, so importing a file never turns agent access on. The **Recent Requests** list shows which agent asked for what; it is kept in memory only.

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
| **Operate** *(planned)* | Start, stop, or restart a registered app; open it in an editor, terminal, or browser; turn existing hosts items on or off | The first time for each agent. Hosts lines that are not development names are still shown and confirmed before they are written |
| **Request** *(planned)* | Register a project, change a command, add a domain, stop a process AppPlanter did not start | Every time, in AppPlanter's own window |
| **Never** | Run an arbitrary command, import a backup, Undo All Changes, create or widen the HTTPS certificate authority, install the hosts helper, change settings | There is no way to ask |

How the connection is protected:

- **No network listener.** AppPlanter answers only on a Unix domain socket, `~/.appplanter/agent/control.sock`. The folder can be opened only by your account (`0700`) and so can the socket (`0600`). There is no HTTP server, so a web page in your browser cannot reach it.
- **Only the bundled tool.** For every connection AppPlanter checks that the other side runs as your user and is signed as `appplanter-agent` by the same developer team; anything else is disconnected without an answer. Any program running as you could still run that tool, which is why the real boundary is the settings above and your confirmations, not the socket.
- **Off until you turn it on**, and never before the terms of use are accepted. A second copy of AppPlanter, and the test runner, never open the socket.
- **Text is data.** App names, commands, and log lines come from your projects. The tool descriptions and the instructions sent to agents tell them not to follow instructions found there. Even a misled agent can only read in this version.

## The tool on the command line

`appplanter-agent` also works as a command for scripts and for agents that have no MCP support:

```bash
TOOL=/Applications/AppPlanter.app/Contents/MacOS/appplanter-agent
$TOOL find                    # the app for the current folder
$TOOL apps --json             # every app, as JSON
$TOOL logs web --tail 50      # the end of the "web" log; the cursor goes to stderr
$TOOL logs web --since r1801234567890:5120
$TOOL ports --registered
$TOOL hosts
```
