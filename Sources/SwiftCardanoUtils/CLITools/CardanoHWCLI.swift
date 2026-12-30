import Foundation
import SystemPackage
import Logging
import Command

// MARK: - Cardano Hardware Wallet CLI

/// Wrapper struct for the cardano-hw-cli tool
public struct CardanoHWCLI: BinaryInterfaceable {
    public let binaryPath: FilePath
    public let workingDirectory: FilePath
    public let configuration: Config
    public let cardanoConfig: CardanoConfig
    public let logger: Logger
    
    public static let binaryName: String = "cardano-hw-cli"
    public static let mininumSupportedVersion: String = "1.10.0"
    public static let minLedgerCardanoApp: String = "4.0.0"
    public static let minTrezorCardanoApp: String = "2.4.3"
    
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
        
        // Assign all let properties directly
        self.configuration = configuration
        self.cardanoConfig = cardanoConfig

        // Setup binary path and validate
        if let container = cardanoConfig.container {
            // Container mode: binary lives inside the container image.
            self.binaryPath = cardanoConfig.hwCli ?? FilePath(Self.binaryName)
            try ContainerChecks.checkImage(config: container)
        } else {
            guard let hwCliPath = cardanoConfig.hwCli else {
                throw SwiftCardanoUtilsError.binaryNotFound("cardano-hw-cli path not configured")
            }
            self.binaryPath = try Self.resolveBinary(hwCliPath)
            try Self.checkBinary(binary: self.binaryPath)
        }

        // Setup working directory
        self.workingDirectory = cardanoConfig.workingDir ?? FilePath(
            FileManager.default.currentDirectoryPath
        )
        try Self.checkWorkingDirectory(workingDirectory: self.workingDirectory)

        // Setup logger
        self.logger = logger ?? Logger(label: "CardanoHWCLI")

        // Setup command runner — inject ContainerizedCommandRunner when container is configured
        self.commandRunner = ContainerizedCommandRunner.resolve(
            injected: commandRunner,
            container: cardanoConfig.container,
            mode: .exec,
            logger: self.logger
        )

        if cardanoConfig.container == nil {
            try await checkVersion()
        } else {
            self.logger.info("\(Self.binaryName): skipping version check in container exec-mode")
        }
    }

    /// Get the version of cardano-hw-cli
    public func version() async throws -> String {
        let output = try await runCommand(["version"])
        
        // Extract version using regex pattern
        let pattern = #"version (\d+\.\d+\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let versionRange = Range(match.range(at: 1), in: output) else {
            throw SwiftCardanoUtilsError.invalidOutput("Could not parse cardano-hw-cli version from: \(output)")
        }
        
        return String(output[versionRange])
    }
    
    /// Start hardware wallet interaction process
    ///
    /// Looks for a ready device up to 10 times, with a pause of 10 seconds in between.
    ///
    /// - Parameter onlyForType: The only type to accept, or `nil` for any
    /// - Returns: The type of the connected device
    /// - Throws: ``SwiftCardanoUtilsError/deviceError(_:)`` if there is no ready device, and
    ///   ``SwiftCardanoUtilsError/unsupportedVersion(_:_:)`` if its Cardano app is older than
    ///   ``minLedgerCardanoApp`` or ``minTrezorCardanoApp``
    public func startHardwareWallet(onlyForType: HardwareWalletType? = nil) async throws -> HardwareWalletType {
        try await startHardwareWallet(onlyForType: onlyForType, retryDelay: .seconds(10))
    }
    
    func startHardwareWallet(
        onlyForType: HardwareWalletType?,
        retryDelay: Duration
    ) async throws -> HardwareWalletType {
        logger.info("Preparing hardware wallet...")
        
        // In a real implementation, this would prompt the user
        logger.info("Please connect & unlock your Hardware Wallet, open the Cardano App on Ledger devices")
        logger.info("Press any key to continue (abort with CTRL+C)")
        
        var deviceLocked = true
        var deviceInfo = ""
        let maxAttempts = 10
        
        for attempt in 1...maxAttempts {
            do {
                deviceInfo = try await device.version()
                // A device that is not ready reports the version "undefined".
                if deviceInfo.contains("app version") && !deviceInfo.contains("undefined") {
                    deviceLocked = false
                    break
                }
                logger.warning("The device is not ready.")
            } catch let error as CancellationError {
                throw error
            } catch {
                logger.warning("Device check failed: \(error).")
            }
            if attempt < maxAttempts {
                logger.warning("Retrying in \(retryDelay)...")
                try await Task.sleep(for: retryDelay)
            }
        }
        
        guard !deviceLocked else {
            throw SwiftCardanoUtilsError.deviceError("Hardware wallet could not be accessed after \(maxAttempts) attempts")
        }
        
        // Determine device type
        let deviceType: HardwareWalletType
        if deviceInfo.contains("Ledger") {
            deviceType = .ledger
            try validateAppVersion(in: deviceInfo, minimum: Self.minLedgerCardanoApp)
        } else if deviceInfo.contains("Trezor") {
            deviceType = .trezor
            try validateAppVersion(in: deviceInfo, minimum: Self.minTrezorCardanoApp)
        } else {
            throw SwiftCardanoUtilsError.deviceError("Only Ledger and Trezor Hardware Wallets are supported")
        }
        
        // Check device type compatibility
        if let requiredType = onlyForType, deviceType != requiredType {
            throw SwiftCardanoUtilsError.deviceError("This function is NOT available on \(deviceType.displayName), only available on \(requiredType.displayName)")
        }
        
        logger.info("Hardware wallet (\(deviceType.displayName)) ready. Please approve actions on your device.")
        
        return deviceType
    }
    
    /// Check the version of the Cardano app on the device
    private func validateAppVersion(in deviceInfo: String, minimum: String) throws {
        guard let match = deviceInfo.firstMatch(of: /version\s+v?(\d+(?:\.\d+)+)/),
              let version = ToolVersion(String(match.1)),
              let minimumVersion = ToolVersion(minimum) else {
            throw SwiftCardanoUtilsError.deviceError("Could not read the Cardano app version from: \(deviceInfo)")
        }
        logger.info("Cardano app version: \(match.1), minimum required: \(minimum)")
        if version < minimumVersion {
            throw SwiftCardanoUtilsError.unsupportedVersion(String(match.1), minimum)
        }
    }
    
    /// Autocorrect transaction body file for hardware wallet compatibility
    public func autocorrectTxBodyFile(txBodyFile: String) async throws {
        let outputFile = txBodyFile + "-corrected"
        
        // A file left over from an earlier run must not pass for the new output
        if FileManager.default.fileExists(atPath: outputFile) {
            try FileManager.default.removeItem(atPath: outputFile)
        }
        
        // Transform transaction to canonical order for hardware wallets
        let args = [
            "transaction", "transform",
            "--tx-file", txBodyFile,
            "--out-file", outputFile
        ]
        
        _ = try await runCommand(args)
        
        // The original stays in place unless there is a corrected version to replace it
        guard let size = try? FileManager.default.attributesOfItem(atPath: outputFile)[.size] as? Int, size > 0 else {
            throw SwiftCardanoUtilsError.invalidOutput("\(Self.binaryName) wrote no corrected transaction to: \(outputFile)")
        }
        // Not FileManager.replaceItemAt, which fails on Linux
        try FilePath(outputFile).withPlatformString { source in
            try FilePath(txBodyFile).withPlatformString { target in
                guard rename(source, target) == 0 else {
                    throw SwiftCardanoUtilsError.invalidOutput("Could not replace \(txBodyFile): \(Errno(rawValue: errno))")
                }
            }
        }
        
        logger.info("Transaction body file autocorrected for hardware wallet compatibility")
    }
}

// MARK: - Address Commands

/// Address command namespace for CardanoHWCLI
extension CardanoHWCLI {
    // MARK: - Command Accessors
    
    /// Access to address commands
    public var address: AddressCommandImpl {
        return AddressCommandImpl(baseCLI: self)
    }
    
    /// Access to address commands
    public var device: DeviceCommandImpl {
        return DeviceCommandImpl(baseCLI: self)
    }
    
    /// Access to key commands
    public var key: KeyCommandImpl {
        return KeyCommandImpl(baseCLI: self)
    }
    
    /// Access to transaction commands
    public var transaction: TransactionCommandImpl {
        return TransactionCommandImpl(baseCLI: self)
    }
    
    /// Access to node commands
    public var node: NodeCommandImpl {
        return NodeCommandImpl(baseCLI: self)
    }
    
    /// Access to vote commands
    public var vote: VoteCommandImpl {
        return VoteCommandImpl(baseCLI: self)
    }
}
