import Foundation
import SystemPackage
import Logging
import Path
import Command

// MARK: - Base CLI Protocol

public protocol BinaryInterfaceable: BinaryExecutable {
    var binaryPath: FilePath { get }
    var workingDirectory: FilePath { get }

    /// The container this tool runs in, or `nil` when it runs on the host.
    ///
    /// Defaults to `cardanoConfig.container`. A tool with its own configuration section returns
    /// the container of that section.
    var container: ContainerConfig? { get }

    /// The words that come before a command's arguments inside ``container``.
    ///
    /// Defaults to ``binaryPath``.
    var containerCommandPrefix: [String] { get }
}

// MARK: - Base CLI Implementation

/// Default implementations for CLI tool protocol
extension BinaryInterfaceable {

    public var container: ContainerConfig? { cardanoConfig.container }

    public var containerCommandPrefix: [String] { [binaryPath.string] }

    /// Run a CLI command with the given arguments
    ///
    /// Calls are independent: several can run at the same time, and none has a time limit.
    /// Cancel the task to stop a command.
    ///
    /// - Parameter arguments: Array of command line arguments
    /// - Returns: The command's standard output. Its standard error goes to the logger.
    /// - Throws: ``SwiftCardanoUtilsError`` if the command fails or its output is not UTF-8, and
    ///   `CancellationError` if the task was cancelled. The values of `--mnemonics`,
    ///   `--passphrase` and `--secret-key` are hidden in the error.
    /// - Note: Every argument is visible to the other users of the machine in the process list
    ///   while the command runs.
    public func runCommand(_ arguments: [String]) async throws -> String {
        let output = try await commandOutput(arguments)
        if let failure = output.failure { throw failure }
        return output.standardOutput
    }

    /// Runs a command and returns its output, also when it ended with an error.
    func commandOutput(_ arguments: [String]) async throws -> CommandOutput {
        let isContainerized = container != nil
        let command = (isContainerized ? containerCommandPrefix : [binaryPath.string]) + arguments

        let output = try await commandRunner.output(
            of: command,
            environment: commandEnvironment,
            // The host directory has no meaning inside a container.
            workingDirectory: isContainerized
                ? nil : try AbsolutePath(validating: self.workingDirectory.string)
        )
        if !output.standardError.isEmpty {
            logger.debug(
                "\(Self.binaryName) stderr: \(SecretArguments.redacted(output.standardError, of: command))"
            )
        }
        return output
    }

    /// The environment of this tool's processes, with the node socket of its own configuration.
    var commandEnvironment: [String: String] {
        var environment = Environment.getEnv()
        if let socket = cardanoConfig.socket {
            environment[Environment.cardanoNodeSocketPath.rawValue] = socket.string
            environment[Environment.cardanoSocketPath.rawValue] = socket.string
        }
        return environment
    }
}
