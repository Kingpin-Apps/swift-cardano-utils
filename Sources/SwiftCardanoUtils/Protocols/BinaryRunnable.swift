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
    /// **Non-container mode** uses the `Command` library runner with `runWithSignalForwarding`,
    /// which cancels the child via `SIGTERM` on Ctrl+C.
    ///
    /// **Container mode** uses `Foundation.Process` directly so that we hold the
    /// `processIdentifier` and can forward `SIGINT` (not `SIGTERM`) to the runtime.
    /// The runtime then proxies `SIGINT` to the container's PID 1 via `--sig-proxy=true`
    /// and waits for the container to exit before terminating itself.  Swift waits for
    /// the `terminationHandler` to fire, so the app only exits after the container has
    /// fully shut down.
    ///
    /// In both modes a cancelled task stops the process and `start` then returns. The signal
    /// handlers of the host app are put back when the last running process has ended.
    ///
    /// - Parameter arguments: Array of command line arguments
    /// - Throws: SwiftCardanoUtilsError if the command fails, which includes a container that
    ///   ends with a non-zero exit code without being asked to stop
    public func start(_ arguments: [String] = []) async throws -> Void {

        if let container {
            // ── Container mode ──────────────────────────────────────────────────────
            // Build a foreground (non-detached) ContainerizedCommandRunner just to
            // get the fully assembled argument array, then hand it to
            // startContainerProcess which uses Foundation.Process directly.
            var foregroundConfig = container
            foregroundConfig.detach = false

            let containerRunner = ContainerizedCommandRunner(
                config: foregroundConfig,
                mode: .run,
                logger: self.logger
            )

            try await startContainerProcess(
                runtimeArgs: containerRunner.runArguments(for: containerCommandPrefix + arguments),
                environment: containerRunner.runtimeEnvironment(adding: commandEnvironment)
            )

        } else {
            // ── Binary mode ──────────────────────────────────────────────────────────
            let fullCommand = [binaryPath.string] + arguments
            let output = commandRunner.run(
                arguments: fullCommand,
                environment: commandEnvironment,
                workingDirectory: try AbsolutePath(validating: self.workingDirectory.string)
            )

            do {
                if showOutput {
                    logger.info("Starting process with output shown...")
                    try await runWithSignalForwarding { try await output.pipedStream().awaitCompletion() }
                } else {
                    logger.info("Starting process with output hidden...")
                    try await runWithSignalForwarding { try await output.awaitCompletion() }
                }
            } catch {
                logger.error("Process failed: \(error)")
                throw SwiftCardanoUtilsError.commandFailed(fullCommand, error.localizedDescription)
            }
        }
    }

    // MARK: - Container mode process runner

    /// Spawns the container runtime (`docker run` / `container run`) via
    /// `Foundation.Process`, then:
    ///
    /// - Intercepts `SIGINT` and forwards it as `kill(pid, SIGINT)` so the runtime's
    ///   `--sig-proxy=true` can pass it to the container's PID 1 for a graceful shutdown.
    /// - Intercepts `SIGTERM` and forwards it as `kill(pid, SIGTERM)`.
    /// - Connects stdout/stderr directly to the terminal (or `/dev/null` when
    ///   `showOutput` is `false`) so that the runtime sees the correct file-descriptor
    ///   types and can proxy signals properly.
    /// - Waits via `terminationHandler` (without blocking the cooperative thread pool)
    ///   until the runtime process exits — which happens only after the container has
    ///   stopped — so the Swift process does not exit while the container is still running.
    private func startContainerProcess(
        runtimeArgs: [String],
        environment: [String: String]
    ) async throws {
        guard let executableName = runtimeArgs.first else {
            throw SwiftCardanoUtilsError.commandFailed(
                runtimeArgs, "Empty container runtime argument list"
            )
        }
        try Task.checkCancellation()

        // Resolve the runtime executable (e.g. /usr/local/bin/docker).
        let execURL = try resolveExecutableURL(executableName)

        let process = Process()
        process.executableURL = execURL
        process.arguments    = Array(runtimeArgs.dropFirst())
        process.standardInput  = FileHandle.standardInput
        process.standardOutput = showOutput ? FileHandle.standardOutput : FileHandle.nullDevice
        process.standardError  = showOutput ? FileHandle.standardError  : FileHandle.nullDevice
        process.environment    = environment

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
                        logger.info(
                            "\(Self.binaryName): container process started (pid \(process.processIdentifier))"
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
                runtimeArgs, "Failed to start container process: \(error.localizedDescription)"
            )
        }

        // A process that was asked to stop may report the signal as its exit code.
        guard exitCode == 0 || child.isStopRequested else {
            throw SwiftCardanoUtilsError.commandFailed(
                runtimeArgs, "The container process ended with the code \(exitCode)."
            )
        }
        logger.info(
            "\(Self.binaryName): container process exited\(child.isStopRequested ? " (signal forwarded)" : "")"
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

    // MARK: - Non-container signal forwarding

    /// Runs an async throwing closure while intercepting SIGINT and SIGTERM.
    ///
    /// When either signal arrives the inner Task is cancelled.  The `Command`
    /// runner's `onTermination(.cancelled)` handler then calls
    /// `process.terminate()`, sending SIGTERM to the child process so it can
    /// perform a graceful shutdown rather than being orphaned.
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
                logger.info("\(Self.binaryName): shutdown signal received, child process terminating gracefully")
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

    func stop(with signal: Int32) {
        state.withLock {
            $0.stopSignal = signal
            if let pid = $0.pid { _ = kill(pid, signal) }
        }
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
