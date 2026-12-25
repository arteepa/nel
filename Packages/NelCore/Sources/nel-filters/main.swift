#if os(macOS)
import Foundation

let tool = Tool(
    keys: KeychainKeyStore(),
    input: { readLine() },
    out: { print($0) },
    err: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
exit(tool.run(arguments: Array(CommandLine.arguments.dropFirst())))
#endif
