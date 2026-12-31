import Command
import Foundation
import Logging
import Path

/// The runner for commands on this machine.
///
/// `CommandRunner` waits for a `FileHandle.readabilityHandler` to report the end of the output.
/// On Linux that report is sometimes lost, and the command then never returns. So there each pipe
/// is read by a thread of its own instead.
enum HostCommandRunner {
    static func make(logger: Logger? = nil) -> any CommandRunning {
        #if canImport(Darwin) || os(Windows)
        CommandRunner(logger: logger)
        #else
        ThreadedCommandRunner()
        #endif
    }

    /// Whether commands simply run on this machine, and not through a custom runner.
    static func isHostRunner(_ runner: any CommandRunning) -> Bool {
        #if !os(Windows)
        if runner is ThreadedCommandRunner { return true }
        #endif
        return runner is CommandRunner
    }
}

#if !os(Windows)
/// Runs a command and reads its output with blocking reads on separate threads.
///
/// It gives the same events and errors as `CommandRunner`.
struct ThreadedCommandRunner: CommandRunning {
    func run(
        arguments: [String],
        environment: [String: String],
        workingDirectory: Path.AbsolutePath?
    ) -> AsyncThrowingStream<CommandEvent, any Error> {
        AsyncThrowingStream(CommandEvent.self, bufferingPolicy: .unbounded) { continuation in
            let child = Child()
            continuation.onTermination = { termination in
                if case .cancelled = termination { child.stop() }
            }
            Thread.detachNewThread {
                do {
                    try child.run(
                        arguments, environment: environment,
                        workingDirectory: workingDirectory?.pathString
                    ) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private final class Child: @unchecked Sendable {
        private let lock = NSLock()
        private let process = Process()
        private var isRunning = false
        private var isStopped = false

        func stop() {
            lock.withLock {
                isStopped = true
                if isRunning { process.terminate() }
            }
        }

        func run(
            _ arguments: [String],
            environment: [String: String],
            workingDirectory: String?,
            onEvent: @escaping @Sendable (CommandEvent) -> Void
        ) throws {
            guard let name = arguments.first else { throw CommandError.missingExecutableName }
            guard let path = name.hasPrefix("/") ? name : try ExecutableLookup.path(of: name) else {
                throw CommandError.executableNotFound(name)
            }
            let output = Pipe()
            let error = Pipe()
            let ended = DispatchSemaphore(value: 0)
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = Array(arguments.dropFirst())
            process.environment = environment
            if let workingDirectory {
                process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
            }
            process.standardInput = FileHandle.standardInput
            process.standardOutput = output
            process.standardError = error
            process.terminationHandler = { _ in ended.signal() }

            try lock.withLock {
                guard !isStopped else { throw CancellationError() }
                try process.runWithSignals()
                isRunning = true
            }

            let message = Collected()
            let errorRead = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                Self.read(error) {
                    message.bytes += $0
                    onEvent(.standardError($0))
                }
                errorRead.signal()
            }
            Self.read(output) { onEvent(.standardOutput($0)) }
            errorRead.wait()
            ended.wait()
            lock.withLock { isRunning = false }

            let status = process.terminationStatus
            guard status != 0 else { return }
            if process.terminationReason == .uncaughtSignal {
                throw CommandError.signalled(status, command: arguments)
            }
            throw CommandError.terminated(
                status, stderr: String(decoding: message.bytes, as: UTF8.self), command: arguments
            )
        }

        /// Only the thread that reads standard error writes it, before it signals its end.
        private final class Collected: @unchecked Sendable {
            var bytes: [UInt8] = []
        }

        private static func read(_ pipe: Pipe, _ onBytes: ([UInt8]) -> Void) {
            let handle = pipe.fileHandleForReading
            while case let data = handle.availableData, !data.isEmpty {
                onBytes([UInt8](data))
            }
            try? handle.close()
        }
    }
}
#endif

extension Process {
    /// Starts the process with no signal blocked.
    ///
    /// On Linux a child inherits the blocked signals of the thread that starts it, and the threads
    /// of Dispatch and of Swift concurrency block nearly all. The child would then never see an
    /// interrupt or a request to stop.
    func runWithSignals() throws {
        #if os(Linux)
        var all = sigset_t()
        var blocked = sigset_t()
        sigfillset(&all)
        pthread_sigmask(SIG_UNBLOCK, &all, &blocked)
        defer { pthread_sigmask(SIG_SETMASK, &blocked, nil) }
        #endif
        try run()
    }
}
