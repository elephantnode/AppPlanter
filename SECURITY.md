# Security Policy

[日本語](SECURITY.ja.md)

## Reporting a vulnerability

Please report security problems **privately**, not in a public issue:

1. Open <https://github.com/elephantnode/AppPlanter/security/advisories/new>
   (the **Report a vulnerability** button on the repository's **Security** tab).
2. Describe the problem, the AppPlanter version, your macOS version, and the steps
   to reproduce it. A proof of concept helps, but is not required.

AppPlanter is maintained by one person, so replies may take a few days. You will
get an acknowledgement, and you can follow the fix in the advisory. Please give us
a reasonable time to release a fix before you disclose the problem. With your
permission, you will be credited in the advisory and in `CHANGELOG.md`.

Reports in English or Japanese are both welcome.

Bugs that are not security problems belong in
[Issues](https://github.com/elephantnode/AppPlanter/issues).

## Supported versions

Only the latest release receives security fixes. There are no fixes for older
versions: updating means installing the newest DMG from
[Releases](https://github.com/elephantnode/AppPlanter/releases).

## Scope

AppPlanter runs the shell commands you register, on purpose, with your own
privileges, and it is not sandboxed (see the
[Guide](docs/GUIDE.md) and the terms of use). Running a command you registered
yourself is therefore not a vulnerability. What we want to hear about is anything
that lets someone go beyond what you approved, for example:

- **The root hosts helper** (`AppPlanterHostsHelper`): writing anything other than
  the managed block of `/etc/hosts`, writing names or addresses the caller's account
  is not allowed to, or a process other than a genuine AppPlanter getting it to act.
- **The `appplanter://` URL scheme and the `plant` command**: registering an app, or
  hiding part of a command, without the user clicking **Add** in the Review App
  Request sheet; or getting around the terms-of-use gate.
- **AI agents** (`appplanter-agent` and its socket): an agent reading, operating, or
  requesting more than the settings and confirmations described in
  [AI Agents](docs/AI_AGENTS.md#security-design) allow, or a process other than the
  signed tool connecting at all.
- **Hosts entries**: a line that is not a development name pointing to a local
  address reaching `/etc/hosts` without being shown to and confirmed by the user.
- **The local HTTPS certificate authority and proxy**: the CA signing names outside
  the scope shown in the HTTPS setup sheet, the proxy accepting connections from
  outside this Mac, or one app's traffic reaching another app's server.
- **Process control**: AppPlanter stopping or signalling a process the user did not
  confirm.
- **Network**: AppPlanter contacting anything other than the GitHub releases API
  described in the guide.

Usually out of scope:

- Commands, editor open scripts, or backup files the user wrote or chose to import
  themselves.
- `ShellCommandValidator` not warning about a dangerous command: its warnings are a
  convenience, not a security boundary.
- Attacks that already require root, or physical access to an unlocked Mac.
- Vulnerabilities in the dev servers that AppPlanter starts.

If you are unsure whether something is in scope, report it privately anyway.
