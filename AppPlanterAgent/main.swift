import Foundation

// AI エージェント用のツール。MCP サーバー（stdio）と、--json で読める CLI を兼ねる。
// AppPlanter.app の Contents/MacOS/ に同梱され、アプリとは Unix ドメインソケットでやり取りする。
// 第 1 段階は読み取りだけ。アプリを変える要求は送らない。

let toolName = AgentConstants.toolExecutableName
let usage = """
usage: \(toolName) <command> [options]

  mcp                         Run as an MCP server on stdin/stdout
  apps                        List registered apps and their status
  app <name|id>               Show one app, including its command
  find [path]                 Find the app whose folder contains path (default: current folder)
  logs <app> [--tail N] [--since CURSOR] [--grep REGEX]
                              Print the end of an app's log; the next cursor goes to stderr
  export <app> [--lines N]    Write the app's log, with a header, to a file and print its path
  ports [--registered]        List listening TCP ports and their owners
  strays                      List dev servers in registered apps' folders that AppPlanter did not start
  hosts                       Show the local domains and hosts profiles

  start <app> [--no-wait] [--timeout N]
                              Start a registered app and wait until it answers
  stop <app>                  Stop a registered app that AppPlanter started
  restart <app> [--no-wait] [--timeout N]
                              Stop the app if it is running, then start it again
  open <app> [--editor NAME]  Open the app's folder in a registered editor
  terminal <app>              Open the app's folder in the preferred terminal
  browser <app>               Open the app's URL in the browser
  domain <app> on|off         Turn the app's existing local domain on or off
  profile <name|id> on|off    Turn an existing hosts profile on or off

  request register [--dir PATH] [--name NAME] [--cmd CMD] [--url URL] [--group NAME]
                              Ask to register a project (default: the current folder)
  request worktree [path] [--port N]
                              Ask to register a git worktree of a registered app (default: the current folder)
  request domain <app> <hostname>
                              Ask to give an app a development domain such as myapp.test
  request stop-port <port>    Ask to stop a process AppPlanter did not start
  request status <id>         See whether a request was approved or declined

  version                     Print the tool and protocol version

  --json                      Print the raw JSON answer (all commands except mcp)

AI agent access must be on in AppPlanter: Settings > AI Agents. Starting, stopping,
opening, and turning hosts items on or off also need "Allow agents to start and stop apps",
and AppPlanter asks you once before this tool may operate apps. Requests need
"Accept requests from agents", and you review each one in AppPlanter.
"""

var arguments = Array(CommandLine.arguments.dropFirst())
let wantsJSON = arguments.contains("--json")
arguments.removeAll { $0 == "--json" }

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func toolVersion() -> String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
}

/// `--name value` 形式のオプションを取り出す。
func option(_ name: String, in args: inout [String]) -> String? {
    guard let index = args.firstIndex(of: name) else { return nil }
    guard index + 1 < args.count else { fail("\(name) needs a value.\n\n\(usage)", code: 2) }
    let value = args[index + 1]
    args.removeSubrange(index...(index + 1))
    return value
}

guard let command = arguments.first else { fail(usage, code: 2) }
arguments.removeFirst()

switch command {
case "mcp":
    runMCPServer()
case "version", "--version":
    print("\(toolName) \(toolVersion()) (agent protocol \(AgentConstants.protocolVersion))")
case "help", "-h", "--help":
    print(usage)
default:
    runCLI(command, arguments: arguments)
}

// MARK: - CLI

func runCLI(_ command: String, arguments: [String]) {
    var args = arguments
    let method: AgentMethod
    var params: [String: JSONValue] = [:]

    switch command {
    case "apps":
        method = .listApps
    case "app":
        guard let name = args.first else { fail("app needs a name.\n\n\(usage)", code: 2) }
        method = .getApp
        params["app"] = .string(name)
    case "find":
        method = .findAppForPath
        params["path"] = .string(args.first ?? FileManager.default.currentDirectoryPath)
    case "logs":
        let tail = option("--tail", in: &args)
        let since = option("--since", in: &args)
        let grep = option("--grep", in: &args)
        guard let name = args.first else { fail("logs needs an app name.\n\n\(usage)", code: 2) }
        method = .readLogs
        params["app"] = .string(name)
        if let tail {
            guard let lines = Int(tail), lines > 0 else { fail("--tail needs a positive number.", code: 2) }
            params["tail"] = .number(Double(lines))
        }
        if let since { params["since"] = .string(since) }
        if let grep { params["grep"] = .string(grep) }
    case "export":
        let lines = option("--lines", in: &args)
        guard let name = args.first else { fail("export needs an app name.\n\n\(usage)", code: 2) }
        method = .exportLogs
        params["app"] = .string(name)
        if let lines {
            guard let count = Int(lines), count > 0 else { fail("--lines needs a positive number.", code: 2) }
            params["lines"] = .number(Double(count))
        }
    case "strays":
        method = .listStrayServers
    case "ports":
        method = .listPorts
        if args.contains("--registered") { params["registered_only"] = .bool(true) }
    case "hosts":
        method = .getHostsState
    case "start", "restart":
        let timeout = option("--timeout", in: &args)
        guard let name = args.first else { fail("\(command) needs an app name.\n\n\(usage)", code: 2) }
        method = command == "start" ? .startApp : .restartApp
        params["app"] = .string(name)
        if args.contains("--no-wait") { params["wait"] = .bool(false) }
        if let timeout {
            guard let seconds = Int(timeout), seconds > 0 else { fail("--timeout needs a positive number.", code: 2) }
            params["timeout"] = .number(Double(seconds))
        }
    case "stop", "terminal", "browser":
        guard let name = args.first else { fail("\(command) needs an app name.\n\n\(usage)", code: 2) }
        method = command == "stop" ? .stopApp : command == "terminal" ? .openInTerminal : .openInBrowser
        params["app"] = .string(name)
    case "open":
        let editor = option("--editor", in: &args)
        guard let name = args.first else { fail("open needs an app name.\n\n\(usage)", code: 2) }
        method = .openInEditor
        params["app"] = .string(name)
        if let editor { params["editor"] = .string(editor) }
    case "request":
        guard let sub = args.first else { fail("request needs register, domain, stop-port, or status.\n\n\(usage)", code: 2) }
        args.removeFirst()
        switch sub {
        case "register":
            method = .requestRegisterApp
            params["dir"] = .string(option("--dir", in: &args) ?? FileManager.default.currentDirectoryPath)
            for (flag, key) in [("--name", "name"), ("--cmd", "cmd"), ("--url", "url"), ("--group", "group")] {
                if let value = option(flag, in: &args) { params[key] = .string(value) }
            }
        case "worktree":
            let port = option("--port", in: &args)
            method = .requestRegisterWorktree
            params["path"] = .string(args.first ?? FileManager.default.currentDirectoryPath)
            if let port {
                guard let number = Int(port), number > 0 else { fail("--port needs a positive number.", code: 2) }
                params["port"] = .number(Double(number))
            }
        case "domain":
            guard args.count >= 2 else { fail("request domain needs an app and a host name.\n\n\(usage)", code: 2) }
            method = .requestDomain
            params["app"] = .string(args[0])
            params["hostname"] = .string(args[1])
        case "stop-port":
            guard let text = args.first, let port = Int(text), port > 0 else {
                fail("request stop-port needs a port number.\n\n\(usage)", code: 2)
            }
            method = .requestStopProcess
            params["port"] = .number(Double(port))
        case "status":
            guard let id = args.first else { fail("request status needs a request id.\n\n\(usage)", code: 2) }
            method = .getRequest
            params["id"] = .string(id)
        default:
            fail("Unknown request: \(sub)\n\n\(usage)", code: 2)
        }
    case "domain", "profile":
        guard args.count >= 2, ["on", "off"].contains(args[1]) else {
            fail("\(command) needs a name and on or off.\n\n\(usage)", code: 2)
        }
        method = command == "domain" ? .setDomainEnabled : .setHostsProfileEnabled
        params[command == "domain" ? "app" : "profile"] = .string(args[0])
        params["enabled"] = .bool(args[1] == "on")
    default:
        fail("Unknown command: \(command)\n\n\(usage)", code: 2)
    }

    let connection = AgentConnection()
    let response = connection.send(AgentRequest(
        id: 1, method: method, params: params,
        client: AgentClientInfo(name: "\(toolName) CLI", version: toolVersion(), mode: AgentClientInfo.cliMode)
    ))
    if let error = response.error {
        if error.code == .approvalRequired {
            fail(error.message + "\nAllow it in the AppPlanter window, then run the command again.")
        }
        fail(error.message)
    }
    let result = response.result ?? .null
    if wantsJSON {
        print(result.prettyPrinted())
        return
    }
    printHuman(method, result)
}

func printHuman(_ method: AgentMethod, _ result: JSONValue) {
    switch method {
    case .listApps:
        let apps = (try? result.decoded(as: [AgentApp].self)) ?? []
        if apps.isEmpty { print("No registered apps.") }
        for app in apps {
            var line = "\(app.name)  [\(app.status.kind.rawValue)]"
            if let code = app.status.exitCode { line += " exit \(code)" }
            if let url = app.url { line += "  \(url)" }
            if let pid = app.pid { line += "  pid \(pid)" }
            print(line)
        }
    case .findAppForPath:
        if let found = try? result.decoded(as: AgentFindResult.self) {
            if let app = found.app {
                print("\(app.name)  [\(app.status.kind.rawValue)]  \(app.workingDirectory)")
                if let url = app.url { print(url) }
            } else {
                print(found.note ?? "No registered app contains \(found.path).")
            }
        }
    case .readLogs:
        if let chunk = try? result.decoded(as: AgentLogChunk.self) {
            if chunk.reset { FileHandle.standardError.write(Data("(the app was restarted; showing the end of the new log)\n".utf8)) }
            print(chunk.text, terminator: "")
            FileHandle.standardError.write(Data("cursor: \(chunk.cursor)\n".utf8))
        }
    case .exportLogs:
        if let export = try? result.decoded(as: AgentLogExport.self) {
            print(export.path)
            if export.truncated { FileHandle.standardError.write(Data("(only the end of the log was included)\n".utf8)) }
        }
    case .listPorts:
        let ports = (try? result.decoded(as: [AgentPort].self)) ?? []
        for port in ports {
            let owner = port.appName ?? port.strayAppName.map { "stray in \($0)'s folder" } ?? "-"
            print("\(port.port)  \(port.processName) (pid \(port.pid))  \(owner)")
        }
    case .listStrayServers:
        let strays = (try? result.decoded(as: [AgentStrayServer].self)) ?? []
        if strays.isEmpty { print("No stray dev servers.") }
        for stray in strays {
            print("\(stray.port)  \(stray.processName) (pid \(stray.pid))  in \(stray.appName): \(stray.workingDirectory)")
            if let command = stray.command { print("    \(command)") }
        }
    case .requestRegisterApp, .requestRegisterWorktree, .requestDomain, .requestStopProcess, .getRequest:
        if let status = try? result.decoded(as: AgentRequestStatus.self) {
            print("request \(status.id): \(status.status.rawValue)")
            if let note = status.note { print(note) }
            if let appID = status.appID, status.status == .approved { print("app: \(appID)") }
            if status.status == .pending {
                print("Review it in AppPlanter, then check with: \(toolName) request status \(status.id)")
            }
        }
    case .startApp, .stopApp, .restartApp, .openInEditor, .openInTerminal, .openInBrowser,
         .setDomainEnabled, .setHostsProfileEnabled:
        if let outcome = try? result.decoded(as: AgentOperationResult.self) {
            if let note = outcome.note { print(note) }
            if let url = outcome.url, outcome.ready != false { print(url) }
            if let tail = outcome.logTail { print("\n--- log ---\n" + tail, terminator: "") }
        }
    default:
        print(result.prettyPrinted())
    }
}

// MARK: - MCP

func runMCPServer() -> Never {
    // stdout には MCP のメッセージだけを書く。それ以外は stderr へ。
    var session = MCPSession(serverVersion: toolVersion())
    let connection = AgentConnection()

    func reply(_ message: JSONValue) {
        guard let data = try? AgentLineCodec.encode(message) else { return }
        FileHandle.standardOutput.write(data)
    }

    while let line = readLine(strippingNewline: true) {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else {
            reply(MCPSession.parseError())
            continue
        }
        if let answer = session.handle(message, call: { connection.send($0) }) {
            reply(answer)
        }
    }
    exit(0)
}
