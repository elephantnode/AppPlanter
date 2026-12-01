import Foundation

// AI エージェント用のツール。MCP サーバー（stdio）と、--json で読める CLI を兼ねる。
// AppPlanter.app の Contents/MacOS/ に同梱され、アプリとは Unix ドメインソケットでやり取りする。

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "version" || arguments.first == "--version" {
    print("\(AgentConstants.toolExecutableName) protocol \(AgentConstants.protocolVersion)")
    exit(0)
}

FileHandle.standardError.write(Data("usage: \(AgentConstants.toolExecutableName) version\n".utf8))
exit(2)
