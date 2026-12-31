import Foundation
import Command
import Path
import SystemPackage
import Dispatch
import Synchronization

/// Protocol for binary runners
public protocol BinaryRunnable: BinaryInterfaceable {
    var showOutput: Bool { get }
}

extension BinaryRunnable {
    /// The image of a daemon has the binary as its entrypoint, so it takes only the arguments.
    public var containerCommandPrefix: [String] { [] }

    /// Start the binary process with the given arguments.
    ///
    /// Returns when the process has ended. `SIGINT` and `SIGTERM` are passed on to the process, and
    /// a cancelled task sends it `SIGINT`. `start` then still waits for the end of the shutdown,
    /// so that the app does not leave a process behind.
    ///
    /// The process gets only the first stop. A second `SIGINT` can end cardano-node before it has
    /// closed its database, so while the process shuts down, further stops are ignored.
    ///
    /// In container mode the process is the runtime (`docker run`), which passes the signal on to
    /// PID 1 of the container (`--sig-proxy=true`), and ends after the container.
    ///
    /// The signal handlers of the host app are put back when the last running process has ended.
    ///
    /// - Note: A custom `commandRunner` starts the process itself. A stop then only cancels the
    ///   stream of the runner, and `start` returns without waiting for the process.
    ///
    /// - Parameter arguments: Array of command line arguments
    /// - Throws: SwiftCardanoUtilsError if the command fails, which includes a process that
    ///   ends with a non-zero exit code without being asked to stop
    public func start(_ arguments: [String] = []) async throws -> Void {

        if let container {
            // ── Container mode ──────────────────────────────────────────────────────
            // Build a foreground (non-detached) ContainerizedCommandRunner just to
            // get the fully assembled argument array, then hand it to
            // startProcess, which holds the process identifier.
            var foregroundConfig = container
            foregroundConfig.detach = false

            let containerRunner = ContainerizedCommandRunner(
                config: foregroundConfig,
                mode: .run,
                logger: self.logger
            )

            try await startProcess(
                containerRunner.runArguments(for: containerCommandPrefix + arguments),
                environment: containerRunner.runtimeEnvironment(adding: commandEnvironment)
            )

        } else if HostCommandRunner.isHostRunner(commandRunner) {
            // ── Binary mode ──────────────────────────────────────────────────────────
            try await startProcess(
                [binaryPath.string] + arguments,
                environment: commandEnvironment,
                workingDirectory: workingDirectory.string,
                collectsErrors: true
            )

        } else {
            // ── Custom runner ────────────────────────────────────────────────────────
            let fullCommand = [binaryPath.string] + arguments
            let output = commandRunner.run(
                arguments: fullCommand,
                environment: commandEnvironment,
                workingDirectory: try AbsolutePath(validating: self.workingDirectory.string)
            )

            do {
                let showOutput = self.showOutput
                try await runWithSignalForwarding {
                    // Not `pipedStream()`, which does not cancel the stream that it reads.
                    for try await event in output where showOutput {
                        switch event {
                        case .standardOutput(let bytes): FileHandle.standardOutput.write(Data(bytes))
                        case .standardError(let bytes): FileHandle.standardError.write(Data(bytes))
                        }
                    }
                }
            } catch {
                logger.error("Process failed: \(error)")
                throw SwiftCardanoUtilsError.commandFailed(fullCommand, error.localizedDescription)
            }
        }
    }

    // MARK: - Process runner

    /// Runs a program, or a container runtime (`docker run` / `container run`), to its end.
    ///
    /// Uses `Foundation.Process` and not the runner of the `Command` library, whose stream ends at
    /// once when it is cancelled, while the process still runs.
    ///
    /// The output goes directly to the terminal, or to `/dev/null` when `showOutput` is `false`, so
    /// that a container runtime sees the file-descriptor types that it needs to proxy signals.
    ///
    /// - Parameter collectsErrors: Whether to read the standard error for the message of a failure.
    private func startProcess(
        _ command: [String],
        environment: [String: String],
        workingDirectory: String? = nil,
        collectsErrors: Bool = false
    ) async throws {
        guard let executableName = command.first else {
            throw SwiftCardanoUtilsError.commandFailed(command, "The command is empty")
        }
        try Task.checkCancellation()

        let execURL = try resolveExecutableURL(executableName)

        let process = Process()
        process.executableURL = execURL
        process.arguments    = Array(command.dropFirst())
        process.standardInput  = FileHandle.standardInput
        process.standardOutput = showOutput ? FileHandle.standardOutput : FileHandle.nullDevice
        process.environment    = environment
        if let workingDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
        }
        let errors = collectsErrors ? ErrorOutput(isShown: showOutput) : nil
        if let errors {
            process.standardError = errors.pipe
        } else {
            process.standardError = showOutput ? FileHandle.standardError : FileHandle.nullDevice
        }

        // Suppress default signal disposition so Swift doesn't die on Ctrl+C.
        let child = ChildProcess()
        let run = TerminationSignals.shared.begin { child.stop(with: $0) }
        defer { TerminationSignals.shared.end(run) }

        let exitCode: Int32
        do {
            exitCode = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Int32, any Error>) in
                    // Set terminationHandler before process.run() to avoid a race where the
                    // process exits before the handler is registered.
                    process.terminationHandler = { process in
                        child.ended()
                        continuation.resume(returning: process.terminationStatus)
                    }
                    do {
                        try process.runWithSignals()
                        child.started(process.processIdentifier)
                        errors?.startReading()
                        logger.info(
                            "\(Self.binaryName): process started (pid \(process.processIdentifier))"
                        )
                    } catch {
                        // The process did not start, so terminationHandler never fires.
                        process.terminationHandler = nil
                        continuation.resume(throwing: error)
                    }
                }
            } onCancel: {
                child.stop(with: SIGINT)
            }
        } catch {
            throw SwiftCardanoUtilsError.commandFailed(
                command, "Failed to start the process: \(error.localizedDescription)"
            )
        }

        // A process that was asked to stop may report the signal as its exit code.
        guard exitCode == 0 || child.isStopRequested else {
            let reason = process.terminationReason == .uncaughtSignal
                ? "The process was ended by the signal \(exitCode)."
                : "The process ended with the code \(exitCode)."
            let message = errors?.text() ?? ""
            logger.error("\(Self.binaryName): \(reason)")
            throw SwiftCardanoUtilsError.commandFailed(
                command, message.isEmpty ? reason : "\(reason)\n\(message)"
            )
        }
        logger.info(
            "\(Self.binaryName): process exited\(child.isStopRequested ? " (signal forwarded)" : "")"
        )
    }

    /// Resolves a bare executable name (e.g. `"docker"`) to its full path using
    /// `/usr/bin/which`, mirroring the lookup performed by the `Command` library.
    /// Absolute paths are returned as-is.
    private func resolveExecutableURL(_ name: String) throws -> URL {
        if name.hasPrefix("/") {
            return URL(fileURLWithPath: name)
        }
        guard let path = try ExecutableLookup.path(of: name) else {
            throw SwiftCardanoUtilsError.binaryNotFound(name)
        }
        return URL(fileURLWithPath: path)
    }

    // MARK: - Signal forwarding for a custom runner

    /// Runs an async throwing closure while intercepting SIGINT and SIGTERM.
    ///
    /// When either signal arrives the inner task is cancelled, and with it the stream of the runner,
    /// which should then stop its process.
    private func runWithSignalForwarding(
        _ body: @escaping @Sendable () async throws -> Void
    ) async throws {
        // Unstructured task so we can cancel it from a DispatchSource handler.
        let task = Task(operation: body)

        // Suppress the default signal disposition so the Swift process is not
        // killed outright before the child has a chance to shut down.
        let run = TerminationSignals.shared.begin { _ in task.cancel() }

        try await withTaskCancellationHandler {
            defer {
                TerminationSignals.shared.end(run)
            }
            do {
                try await task.value
            } catch is CancellationError {
                logger.info("\(Self.binaryName): shutdown signal received, asked the runner to stop the process")
            }
        } onCancel: {
            // Also forward structured cancellation (e.g. parent task cancelled).
            task.cancel()
        }
    }
}

// MARK: - Child Process

/// The identifier of a running child and whether it was asked to stop, for use from signal and
/// cancellation handlers.
private final class ChildProcess: Sendable {
    private struct State {
        var pid: pid_t?
        var stopSignal: Int32?
        var hasEnded = false
    }

    private let state = Mutex(State())

    var isStopRequested: Bool { state.withLock { $0.stopSignal != nil } }

    /// Records the child, and passes on a stop that came before it was running.
    func started(_ pid: pid_t) {
        state.withLock {
            guard !$0.hasEnded else { return }
            $0.pid = pid
            if let signal = $0.stopSignal { _ = kill(pid, signal) }
        }
    }

    func ended() {
        state.withLock {
            $0.pid = nil
            $0.hasEnded = true
        }
    }

    /// Asks the child to stop, but only once: a second signal can cut its shutdown short.
    func stop(with signal: Int32) {
        state.withLock {
            guard $0.stopSignal == nil else { return }
            $0.stopSignal = signal
            if let pid = $0.pid { _ = kill(pid, signal) }
        }
    }
}

// MARK: - Error Output

/// Reads the standard error of a process, shows it if asked to, and keeps the end of it.
private final class ErrorOutput: Sendable {
    let pipe = Pipe()
    private let isShown: Bool
    private let bytes = Mutex(Data())
    private let hasEnded = DispatchSemaphore(value: 0)

    init(isShown: Bool) {
        self.isShown = isShown
    }

    /// Reads in a thread of its own, because the reports of a `readabilityHandler` can be lost on Linux.
    func startReading() {
        Thread.detachNewThread { [self] in
            let handle = pipe.fileHandleForReading
            while case let data = handle.availableData, !data.isEmpty {
                if isShown { FileHandle.standardError.write(data) }
                bytes.withLock { $0 = Data(($0 + data).suffix(10_000)) }
            }
            hasEnded.signal()
        }
    }

    /// The last errors of a process that has ended.
    func text() -> String {
        // The pipe stays open when the process has left a child of its own behind.
        _ = hasEnded.wait(timeout: .now() + 1)
        return bytes.withLock { String(decoding: $0, as: UTF8.self) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Termination Signals

/// While at least one process runs, hands SIGINT and SIGTERM to the runs instead of letting them
/// end the host app. Afterwards it puts back the handlers that the host app had.
///
/// Handlers belong to the whole process. The count keeps two overlapping runs from saving each
/// other's setting as the host's.
final class TerminationSignals: Sendable {
    static let shared = TerminationSignals()

    private struct State {
        var runs: [Int: @Sendable (Int32) -> Void] = [:]
        var nextRun = 0
        var interrupt = sigaction()
        var terminate = sigaction()
    }

    private let state = Mutex(State())

    /// The end of a pipe to which the handler writes the number of each signal.
    ///
    /// A signal source of Dispatch would miss a signal on Linux when a thread that does not block
    /// it takes it. A handler gets every signal, but may do little more than write.
    private static let signalPipe: Int32 = {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return -1 }
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        let source = ends[0]
        Thread.detachNewThread {
            var number: UInt8 = 0
            while true {
                let count = read(source, &number, 1)
                if count == 1 {
                    shared.received(Int32(number))
                } else if count == 0 || errno != EINTR {
                    return
                }
            }
        }
        return ends[1]
    }()

    private func received(_ number: Int32) {
        for onSignal in state.withLock({ Array($0.runs.values) }) { onSignal(number) }
    }

    /// - Returns: The run, for ``end(_:)``.
    func begin(_ onSignal: @escaping @Sendable (Int32) -> Void) -> Int {
        // Made here, since a signal handler must not do it
        _ = Self.signalPipe
        return state.withLock {
            if $0.runs.isEmpty {
                sigaction(SIGINT, nil, &$0.interrupt)
                sigaction(SIGTERM, nil, &$0.terminate)
                // Not SIG_IGN: on Linux the child inherits that, and then no stop reaches it.
                // A handler goes back to the default in the child.
                let forward: @convention(c) (Int32) -> Void = { number in
                    let saved = errno
                    var byte = UInt8(truncatingIfNeeded: number)
                    _ = write(TerminationSignals.signalPipe, &byte, 1)
                    errno = saved
                }
                signal(SIGINT, forward)
                signal(SIGTERM, forward)
            }
            $0.nextRun += 1
            $0.runs[$0.nextRun] = onSignal
            return $0.nextRun
        }
    }

    func end(_ run: Int) {
        state.withLock {
            guard $0.runs.removeValue(forKey: run) != nil, $0.runs.isEmpty else { return }
            sigaction(SIGINT, &$0.interrupt, nil)
            sigaction(SIGTERM, &$0.terminate, nil)
        }
    }
}
