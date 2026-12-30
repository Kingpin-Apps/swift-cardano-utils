import Foundation
import SystemPackage
import Logging
import Command

// MARK: - Cardano Signer CLI

/// Wrapper struct for the cardano-signer tool
///
/// - Important: cardano-signer takes mnemonics, passphrases and keys only as command line
///   arguments, except that a secret key can be the path of a key file. While a command runs, all
///   users of the machine can read its arguments in the process list. This package hides these
///   values in its errors and log messages, but it cannot hide them there. On a shared machine,
///   pass key files and derive keys from mnemonics in process instead.
public struct CardanoSigner: BinaryInterfaceable {
    public let binaryPath: FilePath
    public let workingDirectory: FilePath
    public let configuration: Config
    public let cardanoConfig: CardanoConfig
    public let logger: Logger
    
    public static let binaryName: String = "cardano-signer"
    public static let mininumSupportedVersion: String = "1.17.0"
    
    public let commandRunner: any CommandRunning
    
    /// Initialize with optional configuration
    public init(
        configuration: Config,
        logger: Logging.Logger? = nil,
        commandRunner: (any CommandRunning)? = nil
    ) async throws {
        guard let cardanoConfig = configuration.cardano else {
            throw SwiftCardanoUtilsError.configurationMissing(
                "Cardano configuration missing"
            )
        }
        
        self.configuration = configuration
        self.cardanoConfig = cardanoConfig

        // Setup binary path and validate
        if let container = cardanoConfig.container {
            // Container mode: binary lives inside the container image.
            self.binaryPath = cardanoConfig.signer ?? FilePath(Self.binaryName)
            try ContainerChecks.checkImage(config: container)
        } else {
            guard let signerPath = cardanoConfig.signer else {
                throw SwiftCardanoUtilsError.binaryNotFound("cardano-signer path not configured")
            }
            self.binaryPath = try Self.resolveBinary(signerPath)
            try Self.checkBinary(binary: self.binaryPath)
        }

        // Setup working directory
        self.workingDirectory = cardanoConfig.workingDir ?? FilePath(
            FileManager.default.currentDirectoryPath
        )
        try Self.checkWorkingDirectory(workingDirectory: self.workingDirectory)

        // Setup logger
        self.logger = logger ?? Logger(label: "CardanoSigner")

        // Setup command runner — inject ContainerizedCommandRunner when container is configured.
        // The runner that starts the process gets no logger: it would log each command and its
        // output, and here these can hold mnemonics and secret keys.
        if let commandRunner {
            self.commandRunner = commandRunner
        } else if let container = cardanoConfig.container {
            self.commandRunner = ContainerizedCommandRunner(
                config: container,
                mode: .exec,
                inner: HostCommandRunner.make(),
                logger: self.logger
            )
        } else {
            self.commandRunner = HostCommandRunner.make()
        }

        if cardanoConfig.container == nil {
            try await checkVersion()
        } else {
            self.logger.info("\(Self.binaryName): skipping version check in container exec-mode")
        }
    }

    /// Get the version of cardano-signer
    public func version() async throws -> String {
        let output = try await runCommand(["--version"])
        
        // Extract version using regex pattern
        let pattern = #"cardano-signer (\d+\.\d+\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let versionRange = Range(match.range(at: 1), in: output) else {
            throw SwiftCardanoUtilsError.invalidOutput("Could not parse cardano-signer version from: \(output)")
        }
        
        return String(output[versionRange])
    }
}

extension CardanoSigner {
    // MARK: - Command Accessors
    
    /// Access to canonize commands
    public var canonize: CanonizeCommandImpl {
        return CanonizeCommandImpl(baseCLI: self)
    }
    
    /// Access to keygen commands
    public var keygen: KeyGenCommandImpl {
        return KeyGenCommandImpl(baseCLI: self)
    }
    
    /// Access to sign commands
    public var sign: SignCommandImpl {
        return SignCommandImpl(baseCLI: self)
    }
    
    /// Access to verify commands
    public var verify: VerifyCommandImpl {
        return VerifyCommandImpl(baseCLI: self)
    }
}
