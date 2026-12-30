import Foundation
import Logging
import SwiftCardanoCore
import SystemPackage
@testable import SwiftCardanoUtils

/// A temporary folder with shell scripts that stand in for the command line tools.
///
/// The folders of all tests are removed when the test process exits.
struct ScriptedTools: Sendable {
    private static let root: String = {
        atexit { try? FileManager.default.removeItem(atPath: ScriptedTools.root) }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("scripted-tools-\(UUID().uuidString)").path
    }()

    let folder: String

    init() throws {
        folder = "\(Self.root)/\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    func path(_ name: String) -> String { "\(folder)/\(name)" }

    func contents(_ name: String) throws -> String {
        try String(contentsOfFile: path(name), encoding: .utf8)
    }

    func waitForFile(_ name: String) async throws {
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: path(name)) {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @discardableResult
    func write(_ text: String, to name: String) throws -> FilePath {
        try text.write(toFile: path(name), atomically: true, encoding: .utf8)
        return FilePath(path(name))
    }

    /// Writes a script. With `version` it answers `--version` before it runs `body`.
    @discardableResult
    func script(_ name: String, version: String? = nil, _ body: String) throws -> FilePath {
        let answer = version.map { "if [ \"$1\" = --version ]; then echo '\($0)'; exit 0; fi\n" } ?? ""
        let text = "#!/bin/bash\n\(answer)\(body)\n"
        #if os(Linux)
        // A process that another test starts can hold a file open that this one is writing, and
        // Linux does not run such a file. So another process writes the script.
        let file = FilePath(path(name))
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/bin/cp")
        copy.arguments = [try write(text, to: name + ".source").string, file.string]
        try copy.run()
        copy.waitUntilExit()
        #else
        let file = try write(text, to: name)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.string)
        return file
    }

    func cardanoConfig(
        cli: FilePath? = nil,
        node: FilePath? = nil,
        hwCli: FilePath? = nil,
        signer: FilePath? = nil,
        socket: String = "/tmp/node.socket",
        ttlBuffer: Int = 1000,
        container: ContainerConfig? = nil
    ) -> CardanoConfig {
        CardanoConfig(
            cli: cli, node: node, hwCli: hwCli, signer: signer,
            socket: FilePath(socket), config: FilePath("/tmp/config.json"),
            network: .preprod, era: .conway, ttlBuffer: ttlBuffer,
            workingDir: FilePath(folder), showOutput: false, container: container
        )
    }

    func cardanoCLI(
        _ body: String, socket: String = "/tmp/node.socket", ttlBuffer: Int = 1000
    ) async throws -> CardanoCLI {
        let cli = try script("cardano-cli", version: "cardano-cli 10.8.0.0 - darwin", body)
        return try await CardanoCLI(
            configuration: Config(cardano: cardanoConfig(cli: cli, socket: socket, ttlBuffer: ttlBuffer)))
    }

    func signer(_ body: String, logger: Logger? = nil) async throws -> CardanoSigner {
        let signer = try script("cardano-signer", version: "cardano-signer 1.17.0", body)
        return try await CardanoSigner(
            configuration: Config(cardano: cardanoConfig(signer: signer)), logger: logger)
    }

    func hardwareCLI(_ body: String) async throws -> CardanoHWCLI {
        let tool = try script(
            "cardano-hw-cli",
            "if [ \"$1\" = version ]; then echo 'Cardano HW CLI Tool version 1.15.0'; exit 0; fi\n\(body)")
        return try await CardanoHWCLI(configuration: Config(cardano: cardanoConfig(hwCli: tool)))
    }

    /// Runs `operation` with a `docker` script first in `PATH`. The image check always passes.
    ///
    /// `PATH` belongs to the process: call this only from a serialized suite.
    func withDocker<T>(_ body: String, _ operation: () async throws -> T) async throws -> T {
        try script("docker", "if [ \"$1\" = images ]; then echo id; exit 0; fi\n\(body)")
        let path = String(cString: getenv("PATH"))
        Environment.withLock { _ = setenv("PATH", "\(folder):\(path)", 1) }
        defer { Environment.withLock { _ = setenv("PATH", path, 1) } }
        return try await operation()
    }
}

/// Keeps the log lines at every level, with their metadata.
final class LogRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    var text: String { lock.withLock { lines.joined(separator: "\n") } }

    var logger: Logger { Logger(label: "recorder", factory: { _ in Handler(recorder: self) }) }

    private struct Handler: LogHandler {
        let recorder: LogRecorder
        var metadata: Logger.Metadata = [:]
        var logLevel: Logger.Level = .trace

        subscript(metadataKey key: String) -> Logger.Metadata.Value? {
            get { metadata[key] }
            set { metadata[key] = newValue }
        }

        func log(event: LogEvent) {
            recorder.lock.withLock { recorder.lines.append("\(event.level) \(event.message) \(event.metadata ?? [:])") }
        }
    }
}
