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
  ports [--registered]        List listening TCP ports and their owners
  hosts                       Show the local domains and hosts profiles
  version                     Print the tool and protocol version

  --json                      Print the raw JSON answer (all commands except mcp)

AI agent access must be on in AppPlanter: Settings > AI Agents.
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
    case "ports":
        method = .listPorts
        if args.contains("--registered") { params["registered_only"] = .bool(true) }
    case "hosts":
        method = .getHostsState
    default:
        fail("Unknown command: \(command)\n\n\(usage)", code: 2)
    }

    let connection = AgentConnection()
    let response = connection.send(AgentRequest(
        id: 1, method: method, params: params,
        client: AgentClientInfo(name: "\(toolName) CLI", version: toolVersion())
    ))
    if let error = response.error { fail(error.message) }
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
    case .listPorts:
        let ports = (try? result.decoded(as: [AgentPort].self)) ?? []
        for port in ports {
            print("\(port.port)  \(port.processName) (pid \(port.pid))  \(port.appName ?? "-")")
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
