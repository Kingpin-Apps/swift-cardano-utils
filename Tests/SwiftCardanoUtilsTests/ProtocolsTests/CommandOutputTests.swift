import Command
import Foundation
import Testing
@testable import SwiftCardanoUtils

@Suite("Command Output Tests")
struct CommandOutputTests {

    @Test("A cancelled command throws instead of returning partial output")
    func cancelledCommandThrows() async throws {
        let tools = try ScriptedTools()
        let cli = try await tools.cardanoCLI("echo partial; touch '\(tools.path("started"))'; sleep 5")

        for operation in [
            { @Sendable in try await cli.runCommand(["x"]) },
            { @Sendable in try await cli.submitTransaction(signedTxFile: "/tmp/tx") },
            { @Sendable in try await cli.signTransaction(txFile: "/tmp/tx", signingKeys: []).string },
            { @Sendable in "\(try await cli.getSyncProgress())" },
            { @Sendable in "\(String(describing: try await cli.getEra()))" },
            { @Sendable in "\(try await cli.getEpoch())" },
        ] {
            try? FileManager.default.removeItem(atPath: tools.path("started"))
            let task = Task { try await operation() }
            try await tools.waitForFile("started")
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test("A warning on standard error does not become part of the result")
    func standardErrorIsSeparate() async throws {
        let tools = try ScriptedTools()
        let id = String(repeating: "ab", count: 32)
        let cli = try await tools.cardanoCLI("""
            echo 'Warning: deprecated' >&2
            case "$*" in
              *txid*) echo \(id);;
              *tip*) echo '{"block":1,"epoch":1,"era":"Conway","hash":"\(id)","slot":5,"slotInEpoch":1,"slotsToEpochEnd":1,"syncProgress":"100.00"}';;
            esac
            """)
        #expect(try await cli.submitTransaction(signedTxFile: "/tmp/tx") == id)
        #expect(try await cli.getSyncProgress() == 100)
    }

    @Test("A character split between two reads is kept")
    func splitCharacterIsKept() async throws {
        let tools = try ScriptedTools()
        let cli = try await tools.cardanoCLI(
            #"printf 'AAAA\xc3'; sleep 0.2; printf '\xa9BBBB'; sleep 0.2; printf CCCC"#)
        #expect(try await cli.runCommand(["x"]) == "AAAAéBBBBCCCC")
    }

    @Test("Output that is not UTF-8 throws")
    func invalidOutputThrows() async throws {
        let tools = try ScriptedTools()
        let cli = try await tools.cardanoCLI(#"printf 'AA\xff'"#)
        let error = await #expect(throws: SwiftCardanoUtilsError.self) { try await cli.runCommand(["x"]) }
        guard case .invalidOutput = error else { Issue.record("Unexpected error: \(String(describing: error))"); return }
    }

    @Test("Two clients each use the node socket of their own configuration")
    func socketBelongsToTheClient() async throws {
        let first = try ScriptedTools(), second = try ScriptedTools()
        let before = Environment.get(.cardanoNodeSocketPath)
        let a = try await first.cardanoCLI("echo $CARDANO_NODE_SOCKET_PATH", socket: "/a.sock")
        let b = try await second.cardanoCLI("echo $CARDANO_NODE_SOCKET_PATH", socket: "/b.sock")
        #expect(try await a.runCommand(["x"]) == "/a.sock\n")
        #expect(try await b.runCommand(["x"]) == "/b.sock\n")
        #expect(Environment.get(.cardanoNodeSocketPath) == before)
    }

    @Test("Secret option values are hidden, key file paths are not", arguments: [
        (["keygen", "--mnemonics=a b c", "--path=x"], ["keygen", "--mnemonics=<redacted>", "--path=x"]),
        (["--mnemonics", "a b c", "--passphrase", "p"], ["--mnemonics", "<redacted>", "--passphrase", "<redacted>"]),
        (["--secret-key=abcd"], ["--secret-key=<redacted>"]),
        (["--secret-key=keys/pool.skey"], ["--secret-key=keys/pool.skey"]),
        (["--data=--passphrase=x"], ["--data=--passphrase=x"]),
    ])
    func secretsAreHidden(command: [String], expected: [String]) {
        #expect(SecretArguments.redacted(command) == expected)
        #expect(SwiftCardanoUtilsError.commandFailed(command, "").localizedDescription
            .contains(expected.joined(separator: " ")))
    }

    @Test("Versions are compared number by number", arguments: [
        ("10.8.0.0", "10.0.0", true), ("9.9.9", "10.0.0", false), ("1.17", "1.17.0", true),
        ("2.11.0-rc1", "2.3.4", true),
    ])
    func versionComparison(version: String, minimum: String, isSupported: Bool) throws {
        let version = try #require(ToolVersion(version)), minimum = try #require(ToolVersion(minimum))
        #expect((version >= minimum) == isSupported)
    }

    @Test("Text without a version is not a version", arguments: ["", "unknown", "not-available", "5", "v1.2"])
    func unreadableVersion(text: String) {
        #expect(ToolVersion(text) == nil)
    }

    @Test("A bare binary name is looked up in PATH and stored as an absolute path")
    func bareNameIsResolved() throws {
        #expect(try CardanoCLI.resolveBinary("ls") .string.hasSuffix("/ls"))
        #expect(try CardanoCLI.resolveBinary("/x/cardano-cli") == "/x/cardano-cli")
        #expect(try CardanoCLI.resolveBinary("./x").string == FileManager.default.currentDirectoryPath + "/x")
        #expect(throws: SwiftCardanoUtilsError.self) { try CardanoCLI.resolveBinary("no-such-tool-here") }
    }

    @Test("The threaded runner returns every byte and every error")
    func threadedRunner() async throws {
        let runner = ThreadedCommandRunner()
        func bash(_ script: String) async throws -> CommandOutput {
            try await runner.output(of: ["/bin/bash", "-c", script], environment: [:], workingDirectory: nil)
        }
        for _ in 0..<100 {
            let output = try await bash("echo out; echo err >&2")
            #expect(output.standardOutput == "out\n")
            #expect(output.standardError == "err\n")
        }
        let long = try await bash("printf '%0300000d' 1; printf '%0300000d' 1 >&2; exit 3")
        #expect(long.standardOutput.count == 300_000)
        #expect(long.standardError.count == 300_000)
        #expect(long.exitCode == 3)
        #expect(long.failure != nil)
        #expect(try await bash("kill -9 $$").exitCode == nil)
        await #expect(throws: SwiftCardanoUtilsError.self) {
            _ = try await runner.output(of: ["no-such-tool-here"], environment: [:], workingDirectory: nil)
        }

        #if os(Linux)
        // A stop must reach the child, whatever the thread that starts it blocks
        let status = try await bash("grep SigBlk /proc/self/status")
        #expect(status.standardOutput == "SigBlk:\t0000000000000000\n")
        #endif

        let task = Task { try await bash("exec sleep 20") }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
