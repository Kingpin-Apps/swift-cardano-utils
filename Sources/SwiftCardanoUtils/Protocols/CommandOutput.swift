import Foundation
import Command
import Path

// MARK: - Command Output

/// What a finished command wrote, with its two streams kept apart.
struct CommandOutput: Sendable {
    let standardOutput: String
    let standardError: String

    /// The error for a command that ended with a non-zero exit code or a signal.
    let failure: SwiftCardanoUtilsError?

    /// The exit code, or `nil` when a signal ended the command.
    let exitCode: Int32?
}

extension CommandRunning {

    /// Runs a command to its end and returns what it wrote.
    ///
    /// The bytes of each stream are joined before they are decoded, because one character can be
    /// split between two reads.
    ///
    /// - Throws: `CancellationError` if the task was cancelled, as the output is then incomplete;
    ///   ``SwiftCardanoUtilsError/invalidOutput(_:)`` if the standard output is not UTF-8;
    ///   ``SwiftCardanoUtilsError/commandFailed(_:_:)`` if the command could not be started.
    func output(
        of arguments: [String],
        environment: [String: String],
        workingDirectory: Path.AbsolutePath?
    ) async throws -> CommandOutput {
        var stdout = Data()
        var stderr = Data()
        var exitCode: Int32? = 0
        var failure: SwiftCardanoUtilsError?

        do {
            let events = run(
                arguments: arguments,
                environment: environment,
                workingDirectory: workingDirectory
            )
            for try await event in events {
                switch event {
                case .standardOutput(let bytes): stdout.append(contentsOf: bytes)
                case .standardError(let bytes): stderr.append(contentsOf: bytes)
                }
            }
        } catch CommandError.terminated(let status, let message, let command) {
            exitCode = status
            failure = .failure(
                of: command,
                "The command terminated with the code \(status). \n\(message)"
            )
        } catch CommandError.signalled(let signal, let command) {
            exitCode = nil
            failure = .failure(of: command, "The command was ended by the signal \(signal).")
        } catch let error as CancellationError {
            throw error
        } catch let error as SwiftCardanoUtilsError {
            throw error
        } catch {
            throw SwiftCardanoUtilsError.failure(of: arguments, "\(error)")
        }

        // The stream of a cancelled command ends like that of a finished one.
        try Task.checkCancellation()

        let standardError = String(decoding: stderr, as: UTF8.self)
        guard let standardOutput = String(data: stdout, encoding: .utf8) else {
            if failure != nil {
                return CommandOutput(
                    standardOutput: String(decoding: stdout, as: UTF8.self),
                    standardError: standardError,
                    failure: failure,
                    exitCode: exitCode
                )
            }
            throw SwiftCardanoUtilsError.invalidOutput(
                "\(arguments.first ?? "The command") wrote text that is not UTF-8"
            )
        }
        return CommandOutput(
            standardOutput: standardOutput,
            standardError: standardError,
            failure: failure,
            exitCode: exitCode
        )
    }
}

// MARK: - Secret Arguments

/// Hides the secrets that some tools only accept as command line arguments.
enum SecretArguments {
    static let placeholder = "<redacted>"

    /// Options whose value is always a secret.
    private static let secretOptions: Set<String> = ["--mnemonics", "--mnemonic", "--passphrase"]

    /// Options that take a key itself or the path of a key file.
    private static let keyOptions: Set<String> = [
        "--secret-key", "--signing-key", "--cold-signing-key",
    ]

    /// `command` with the value of each secret option replaced.
    static func redacted(_ command: [String]) -> [String] {
        redact(command).command
    }

    /// `text` with every secret value of `command` replaced, such as in the message of a tool
    /// that repeats its arguments.
    static func redacted(_ text: String, of command: [String]) -> String {
        redact(command).secrets
            .sorted { $0.count > $1.count }
            .reduce(text) { text, secret in
                text.replacingOccurrences(of: secret, with: placeholder, options: .caseInsensitive)
            }
    }

    private static func redact(_ command: [String]) -> (command: [String], secrets: [String]) {
        var result: [String] = []
        var secrets: [String] = []
        var pending: String?

        for argument in command {
            if let option = pending {
                pending = nil
                if isSecret(argument, of: option) {
                    secrets.append(argument)
                    result.append(placeholder)
                } else {
                    result.append(argument)
                }
                continue
            }
            let parts = argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let option = String(parts[0])
            guard secretOptions.contains(option) || keyOptions.contains(option) else {
                result.append(argument)
                continue
            }
            guard parts.count == 2 else {
                pending = option
                result.append(argument)
                continue
            }
            let value = String(parts[1])
            if isSecret(value, of: option) {
                secrets.append(value)
                result.append("\(option)=\(placeholder)")
            } else {
                result.append(argument)
            }
        }
        return (result, secrets.filter { !$0.isEmpty })
    }

    /// A key given as hex or bech32 has no `/` or `.`, so a value with one is a path.
    private static func isSecret(_ value: String, of option: String) -> Bool {
        secretOptions.contains(option) || !(value.contains("/") || value.contains("."))
    }
}

extension SwiftCardanoUtilsError {
    /// A ``commandFailed(_:_:)`` error with the secrets of `command` hidden in both parts.
    static func failure(of command: [String], _ message: String) -> SwiftCardanoUtilsError {
        .commandFailed(
            SecretArguments.redacted(command),
            SecretArguments.redacted(message, of: command)
        )
    }
}
