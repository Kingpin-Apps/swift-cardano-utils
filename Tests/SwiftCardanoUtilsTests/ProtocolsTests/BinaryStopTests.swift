import Command
import Foundation
import Logging
import Path
import SystemPackage
import Testing
@testable import SwiftCardanoUtils

/// What `start` does with a real program that is asked to stop.
///
/// Part of a serialized suite, because tests in both send a signal to the whole test process.
extension ContainerizedToolTests {
@Suite("Stopping a program", .serialized)
struct BinaryStopTests {

    struct Shell: BinaryRunnable {
        static let binaryName = "sh"
        static let mininumSupportedVersion = "1.0.0"
        let binaryPath: FilePath = "/bin/sh"
        let workingDirectory: FilePath
        let configuration: Config
        let cardanoConfig: CardanoConfig
        let logger = Logger(label: "sh")
        let showOutput: Bool
        let commandRunner: any CommandRunning

        init(configuration: Config, logger: Logger?) async throws {
            try self.init(showOutput: false)
        }

        init(showOutput: Bool, commandRunner: (any CommandRunning)? = nil) throws {
            self.configuration = createTestConfiguration()
            self.cardanoConfig = configuration.cardano!
            self.workingDirectory = FilePath(FileManager.default.temporaryDirectory.path)
            self.showOutput = showOutput
            self.commandRunner = commandRunner ?? HostCommandRunner.make()
        }

        func version() async throws -> String { "1.0.0" }
    }

    /// A program that takes a second to shut down. It ends by itself after ten.
    final class Service: Sendable {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stop-\(UUID().uuidString)")

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: folder) }

        var script: String {
            """
            got= ; left=100
            stop() { [ -n "$got" ] || left=12; got="$got$1 "; }
            trap 'stop INT' INT
            trap 'stop TERM' TERM
            touch '\(folder.path)/ready'
            while [ $left -gt 0 ]; do sleep 0.1; left=$((left - 1)); done
            [ -z "$got" ] || { echo $got > '\(folder.path)/stopped'; exit 7; }
            """
        }

        /// The signals that the program got, once it has shut down.
        var stopped: String? {
            try? String(contentsOf: folder.appendingPathComponent("stopped"), encoding: .utf8)
        }

        func waitUntilReady() async throws {
            for _ in 0..<100 {
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent("ready").path) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("The program did not start")
        }
    }

    @Test("a cancelled task stops the program and waits for its end", arguments: [true, false])
    func cancellation(showOutput: Bool) async throws {
        let service = try Service()
        let shell = try Shell(showOutput: showOutput)
        let task = Task { try await shell.start(["-c", service.script]) }
        try await service.waitUntilReady()
        task.cancel()
        try await task.value
        #expect(service.stopped == "INT\n")
    }

    @Test("a signal is passed on, and start waits for the end of the program", arguments: [
        (SIGINT, "INT\n"), (SIGTERM, "TERM\n"),
    ])
    func signal(number: Int32, name: String) async throws {
        let service = try Service()
        let shell = try Shell(showOutput: true)
        let task = Task { try await shell.start(["-c", service.script]) }
        try await service.waitUntilReady()
        kill(getpid(), number)
        try await task.value
        #expect(service.stopped == name)
    }

    @Test("only the first stop is passed on, and later ones do not end the wait", arguments: [
        ([SIGINT, SIGINT], "INT\n"), ([SIGTERM, SIGINT], "TERM\n"), ([SIGINT, SIGTERM, SIGINT], "INT\n"),
    ])
    func repeatedSignals(numbers: [Int32], name: String) async throws {
        let service = try Service()
        let shell = try Shell(showOutput: true)
        let task = Task { try await shell.start(["-c", service.script]) }
        try await service.waitUntilReady()
        for number in numbers {
            kill(getpid(), number)
            try await Task.sleep(for: .milliseconds(300))
        }
        task.cancel()
        try await task.value
        #expect(service.stopped == name)
    }

    @Test("a failure carries the exit code and the errors of the program", arguments: [true, false])
    func failure(showOutput: Bool) async throws {
        let shell = try Shell(showOutput: showOutput)
        await #expect {
            try await shell.start(["-c", "echo 'broken config' >&2; exit 3"])
        } throws: { error in
            guard case SwiftCardanoUtilsError.commandFailed(_, let message) = error else { return false }
            return message.contains("code 3") && message.contains("broken config")
        }
    }

    @Test("the program runs in the working directory")
    func workingDirectory() async throws {
        let name = "cwd-\(UUID().uuidString)"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: file) }
        try await Shell(showOutput: false).start(["-c", "touch \(name)"])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Records how its stream ended.
    final class CustomRunner: CommandRunning, @unchecked Sendable {
        let cancelled = AsyncStream<Bool>.makeStream()

        func run(
            arguments: [String], environment: [String: String], workingDirectory: AbsolutePath?
        ) -> AsyncThrowingStream<CommandEvent, any Error> {
            AsyncThrowingStream { continuation in
                continuation.onTermination = { [cancelled] reason in
                    if case .cancelled = reason { cancelled.continuation.yield(true) }
                    cancelled.continuation.finish()
                }
            }
        }
    }

    @Test("a cancelled task reaches a custom runner", .timeLimit(.minutes(1)), arguments: [true, false])
    func customRunner(showOutput: Bool) async throws {
        let runner = CustomRunner()
        let shell = try Shell(showOutput: showOutput, commandRunner: runner)
        let task = Task { try await shell.start([]) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        try await task.value
        // A stream that was lost never ends, so do not wait for it forever.
        Task {
            try? await Task.sleep(for: .seconds(3))
            runner.cancelled.continuation.finish()
        }
        var wasCancelled = false
        for await value in runner.cancelled.stream { wasCancelled = value }
        #expect(wasCancelled)
    }
}
}
