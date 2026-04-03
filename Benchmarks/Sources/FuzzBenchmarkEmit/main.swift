import Foundation
import FuzzBenchmarkCodegen

private struct Options {
    var seedHex: String?
    var count: Int = 1000
    var size: Int = 4096
    var depth: Int = 3
    var outPath: String?
    var configArg: String?
    var verbose: Bool = false
    var showHelp: Bool = false
}

private enum EmitCLIError: Error, CustomStringConvertible {
    case invalidFlagValue(String)
    case invalidConfigValue(String)
    case configMismatch(requested: String, actual: String)
    case defaultRequiresRelease(actual: String)
    case fileWriteFailed(String)

    var description: String {
        switch self {
        case .invalidFlagValue(let message):
            return message
        case .invalidConfigValue(let value):
            return "invalid --config \(value) (expected 'debug' or 'release')"
        case .configMismatch(let requested, let actual):
            return "requested --config \(requested) but binary built in \(actual). Re-run with `swift run -c \(requested) --package-path Benchmarks FuzzBenchmarkEmit ...`"
        case .defaultRequiresRelease(let actual):
            return "defaulting to release mode; current binary is \(actual). Re-run with `swift run -c release --package-path Benchmarks FuzzBenchmarkEmit ...` or pass --config debug to override."
        case .fileWriteFailed(let message):
            return message
        }
    }
}

private func usage() -> String {
    return """
    Usage:
      swift run -c release --package-path Benchmarks FuzzBenchmarkEmit [options]

    Options:
      --emit                  Compatibility flag; generation is always performed.
      --seed <64-hex>         Optional deterministic seed.
      --count <int>           Number of generated tests (default: 1000).
      --size <int>            Collection size for generated tests (default: 4096).
      --depth <int>           Max expression depth (default: 3).
      --out <path>            Optional extra output copy path.
      --config <debug|release>
                              Optional build-config consistency check.
      -v, --verbose           Verbose logging.
      -h, --help              Show this help.
    """
}

private func consumeValue(_ args: [String], _ index: Int) -> (value: String?, next: Int) {
    let next = index + 1
    guard next < args.count else { return (nil, index + 1) }
    let candidate = args[next]
    if candidate.hasPrefix("--") { return (nil, index + 1) }
    return (candidate, index + 2)
}

private func parseOptions(arguments: [String]) throws -> Options {
    var options = Options()

    var i = 1 // skip executable path
    while i < arguments.count {
        let arg = arguments[i]
        switch arg {
        case "--emit":
            i += 1
        case "--seed":
            let consumed = consumeValue(arguments, i)
            options.seedHex = consumed.value
            i = consumed.next
        case "--count":
            let consumed = consumeValue(arguments, i)
            guard
                let raw = consumed.value,
                let value = Int(raw)
            else {
                throw EmitCLIError.invalidFlagValue("invalid --count (expected integer)")
            }
            options.count = value
            i = consumed.next
        case "--size":
            let consumed = consumeValue(arguments, i)
            guard
                let raw = consumed.value,
                let value = Int(raw)
            else {
                throw EmitCLIError.invalidFlagValue("invalid --size (expected integer)")
            }
            options.size = value
            i = consumed.next
        case "--depth":
            let consumed = consumeValue(arguments, i)
            guard
                let raw = consumed.value,
                let value = Int(raw)
            else {
                throw EmitCLIError.invalidFlagValue("invalid --depth (expected integer)")
            }
            options.depth = value
            i = consumed.next
        case "--out":
            let consumed = consumeValue(arguments, i)
            options.outPath = consumed.value
            i = consumed.next
        case "--config":
            let consumed = consumeValue(arguments, i)
            options.configArg = consumed.value
            i = consumed.next
        case "-v", "--verbose":
            options.verbose = true
            i += 1
        case "-h", "--help":
            options.showHelp = true
            i += 1
        default:
            throw EmitCLIError.invalidFlagValue("unknown argument: \(arg)")
        }
    }

    return options
}

private func currentBuildConfiguration() -> String {
#if DEBUG
    return "debug"
#else
    return "release"
#endif
}

private func validateBuildConfig(_ configArg: String?) throws {
    let actual = currentBuildConfiguration()
    if let configArg {
        let normalized = configArg.lowercased()
        guard normalized == "debug" || normalized == "release" else {
            throw EmitCLIError.invalidConfigValue(configArg)
        }
        if normalized != actual {
            throw EmitCLIError.configMismatch(requested: normalized, actual: actual)
        }
        return
    }

    if actual != "release" {
        throw EmitCLIError.defaultRequiresRelease(actual: actual)
    }
}

private func writeSource(_ source: String, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    let directory = url.deletingLastPathComponent().path
    do {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try source.write(to: url, atomically: true, encoding: .utf8)
    } catch {
        throw EmitCLIError.fileWriteFailed("failed to write generated swift file at \(path): \(error)")
    }
}

private func run() throws {
    let options = try parseOptions(arguments: CommandLine.arguments)

    if options.showHelp {
        print(usage())
        return
    }

    try validateBuildConfig(options.configArg)

    let generated = try FuzzBenchmarkCodegen.generate(
        seedHex: options.seedHex,
        count: options.count,
        size: options.size,
        depth: options.depth
    )

    let projectPath = FuzzBenchmarkCodegen.projectOutputPath
    try writeSource(generated.source, to: projectPath)

    if let outPath = options.outPath {
        try writeSource(generated.source, to: outPath)
    }

    if options.verbose {
        let config = currentBuildConfiguration()
        print("codegen: seed=\(generated.seedHex) count=\(options.count) size=\(options.size) depth=\(options.depth) config=\(config)")
        print("updated \(projectPath)")
        if let outPath = options.outPath {
            print("wrote extra copy to \(outPath)")
        }
    }
}

@main
struct FuzzBenchmarkEmitMain {
    static func main() {
        do {
            try run()
        } catch {
            let message = String(describing: error)
            fputs(message + "\n", stderr)
            exit(1)
        }
    }
}
