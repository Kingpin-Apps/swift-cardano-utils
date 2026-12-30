import Foundation
import SwiftCardanoCore
import Logging

// MARK: - Mithril Command Base Infrastructure

/// Protocol for Mithril command implementations
protocol MithrilCommandProtocol {
    var baseCLI: any BinaryInterfaceable { get }
    var mithrilConfig: MithrilConfig { get }
    var baseCommand: [String] { get }
    func executeCommand(_ subcommand: String, arguments: [String]) async throws -> String
}

/// Base implementation for Mithril command protocol
extension MithrilCommandProtocol {    
    /// Get the aggregator endpoint arguments if configured
    var aggregatorArgs: [String] {
        if let endpoint = mithrilConfig.aggregatorEndpoint {
            return ["--aggregator-endpoint", endpoint]
        } else if let endpoint = Environment.get(.aggregatorEndpoint) {
            return ["--aggregator-endpoint", endpoint]
        } else {
            switch baseCLI.cardanoConfig.network {
                case .mainnet:
                    return ["--aggregator-endpoint", "https://aggregator.release-mainnet.api.mithril.network/aggregator"]
                case .preprod:
                    return ["--aggregator-endpoint", "https://aggregator.release-preprod.api.mithril.network/aggregator"]
                case .preview:
                    return ["--aggregator-endpoint", "https://aggregator.pre-release-preview.api.mithril.network/aggregator"]
                default:
                        return []
            }
        }
    }
    
    /// The option for the configured genesis verification key, for the commands that check a
    /// certificate chain. The key of the configuration comes before `GENESIS_VERIFICATION_KEY`.
    var genesisVerificationKeyArgs: [String] {
        guard let key = mithrilConfig.genesisVerificationKey ?? Environment.get(.genesisVerificationKey) else {
            return []
        }
        return ["--genesis-verification-key", key]
    }
    
    /// Returns `value` if it can be passed as an argument of its own.
    ///
    /// - Throws: ``SwiftCardanoUtilsError/invalidParameters(_:)`` if the client would read it as an
    ///   option
    func positional(_ value: String, _ name: String) throws -> String {
        guard !value.isEmpty, !value.hasPrefix("-") else {
            throw SwiftCardanoUtilsError.invalidParameters("Invalid \(name): \"\(value)\"")
        }
        return value
    }
    
    /// Execute a command with aggregator endpoint included
    func executeCommand(_ subcommand: String, arguments: [String] = []) async throws -> String {
        let fullCommand = baseCommand + [subcommand] + aggregatorArgs + arguments
        return try await baseCLI.runCommand(fullCommand)
    }
    
    /// Execute a command without additional processing
    func executeRawCommand(_ subcommand: String, arguments: [String] = []) async throws -> String {
        let fullCommand = baseCommand + [subcommand] + arguments
        return try await baseCLI.runCommand(fullCommand)
    }
}
