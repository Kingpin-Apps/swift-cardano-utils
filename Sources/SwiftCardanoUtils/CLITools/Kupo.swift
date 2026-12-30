import Foundation
import SystemPackage
import Logging
import Command

/// Kupo binary runner
public struct Kupo: BinaryRunnable {
    public let binaryPath: FilePath
    public let workingDirectory: FilePath
    public let configuration: Config
    public let cardanoConfig: CardanoConfig
    public let logger: Logging.Logger
    public static let binaryName: String = "kupo"
    public static let mininumSupportedVersion: String = "2.3.4"
    
    public let showOutput: Bool
    public let kupoConfig: KupoConfig
    
    public let commandRunner: any CommandRunning

    /// The container of this tool's own configuration section, not that of the node.
    public var container: ContainerConfig? { kupoConfig.container }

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
        
        // Assign all let properties directly
        self.configuration = configuration
        self.cardanoConfig = cardanoConfig
        self.showOutput = configuration.kupo?.showOutput ?? true
        
        guard let kupoConfig = configuration.kupo else {
            throw SwiftCardanoUtilsError.configurationMissing(
                "Kupo configuration missing"
            )
        }
        self.kupoConfig = kupoConfig

        // Setup binary path and validate
        if let container = kupoConfig.container {
            // Container mode: binary lives inside the container image.
            self.binaryPath = kupoConfig.binary ?? FilePath(Self.binaryName)
            try ContainerChecks.checkImage(config: container)
        } else {
            guard let binaryPath = kupoConfig.binary else {
                throw SwiftCardanoUtilsError.valueError("Kupo binary path is required")
            }
            self.binaryPath = try Self.resolveBinary(binaryPath)
            try Self.checkBinary(binary: self.binaryPath)
        }

        // Setup working directory
        if kupoConfig.workingDir == nil {
            self.workingDirectory = .init(FileManager.default.currentDirectoryPath)
        } else {
            self.workingDirectory = kupoConfig.workingDir!
            try Self.checkWorkingDirectory(workingDirectory: self.workingDirectory)
        }

        // Setup logger
        self.logger = logger ?? Logger(label: Self.binaryName)

        // Setup command runner — inject ContainerizedCommandRunner when container is configured
        self.commandRunner = ContainerizedCommandRunner.resolve(
            injected: commandRunner,
            container: kupoConfig.container,
            mode: .run,
            logger: self.logger
        )

        // Version check is skipped in container run-mode because the container
        // has not been launched yet — call start() first.
        if kupoConfig.container == nil {
            try await checkVersion()
        } else {
            self.logger.info("\(Self.binaryName): skipping version check in container run-mode")
        }
    }
    
    /// Start the kupo process
    public func start() async throws -> Void {
        var arguments: [String] = []
        
        // Connection arguments - prefer Ogmios if available, otherwise use direct node connection
        if let ogmiosConfig = configuration.ogmios {
            // Use Ogmios connection
            let ogmiosHost = ogmiosConfig.host ?? "127.0.0.1"
            let ogmiosPort = ogmiosConfig.port ?? 1337
            arguments.append(contentsOf: ["--ogmios-host", ogmiosHost])
            arguments.append(contentsOf: ["--ogmios-port", String(ogmiosPort)])
        } else {
            // Use direct node connection
            guard let socket = cardanoConfig.socket else {
                throw SwiftCardanoUtilsError.valueError("Cardano node socket path is required for kupo when Ogmios is not configured")
            }
            guard let config = cardanoConfig.config else {
                throw SwiftCardanoUtilsError.valueError("Cardano node config path is required for kupo when Ogmios is not configured")
            }
            arguments.append(contentsOf: ["--node-socket", socket.string])
            arguments.append(contentsOf: ["--node-config", config.string])
        }
        
        // In-memory mode or work directory
        if let inMemory = kupoConfig.inMemory, inMemory {
            arguments.append("--in-memory")
        } else if let workDir = kupoConfig.workingDir {
            arguments.append(contentsOf: ["--workdir", workDir.string])
        }
        
        // Host and port
        arguments.append(contentsOf: ["--host", kupoConfig.host ?? "127.0.0.1"])
        arguments.append(contentsOf: ["--port", String(kupoConfig.port ?? 1442)])
        
        // Since parameter (start from specific point)
        if let since = kupoConfig.since {
            arguments.append(contentsOf: ["--since", since])
        }
        
        // Match patterns (can be provided multiple times)
        if let matches = kupoConfig.matches {
            for pattern in matches {
                arguments.append(contentsOf: ["--match", pattern])
            }
        }
        
        // Boolean flags
        if let deferDbIndexes = kupoConfig.deferDbIndexes, deferDbIndexes {
            arguments.append("--defer-db-indexes")
        }
        
        if let pruneUTxO = kupoConfig.pruneUTxO, pruneUTxO {
            arguments.append("--prune-utxo")
        }
        
        // Numeric options
        if let gcInterval = kupoConfig.gcInterval {
            arguments.append(contentsOf: ["--gc-interval", String(gcInterval)])
        }
        
        if let maxConcurrency = kupoConfig.maxConcurrency {
            arguments.append(contentsOf: ["--max-concurrency", String(maxConcurrency)])
        }
        
        // Log level options - use global log level if provided, otherwise use specific ones
        if let logLevel = kupoConfig.logLevel {
            arguments.append(contentsOf: ["--log-level", logLevel])
        } else {
            // Individual log levels (only if global log level is not set)
            if let logLevelHttpServer = kupoConfig.logLevelHttpServer {
                arguments.append(contentsOf: ["--log-level-http-server", logLevelHttpServer])
            }
            
            if let logLevelDatabase = kupoConfig.logLevelDatabase {
                arguments.append(contentsOf: ["--log-level-database", logLevelDatabase])
            }
            
            if let logLevelConsumer = kupoConfig.logLevelConsumer {
                arguments.append(contentsOf: ["--log-level-consumer", logLevelConsumer])
            }
            
            if let logLevelGarbageCollector = kupoConfig.logLevelGarbageCollector {
                arguments.append(contentsOf: ["--log-level-garbage-collector", logLevelGarbageCollector])
            }
            
            if let logLevelConfiguration = kupoConfig.logLevelConfiguration {
                arguments.append(contentsOf: ["--log-level-configuration", logLevelConfiguration])
            }
        }
        
        return try await self.start(arguments)
    }
    
    public func version() async throws -> String {
        let output = try await runCommand(["--version"])
        // Handle output like v2.3.4
        let versionString = output.split(separator: "v").last ?? ""
        return versionString.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
