import Foundation
import Synchronization
import SystemPackage

/// Environment variables
public enum Environment: String, CaseIterable {
    case debug = "DEBUG"
    case network = "NETWORK"
    case cardanoBindAddr = "CARDANO_BIND_ADDR"
    case cardanoBlockProducer = "CARDANO_BLOCK_PRODUCER"
    case cardanoConfig = "CARDANO_CONFIG"
    case cardanoConfigBase = "CARDANO_CONFIG_BASE"
    case cardanoDatabasePath = "CARDANO_DATABASE_PATH"
    case cardanoLogDir = "CARDANO_LOG_DIR"
    case cardanoPort = "CARDANO_PORT"
    case cardanoSocketPath = "CARDANO_SOCKET_PATH"
    case cardanoNodeSocketPath = "CARDANO_NODE_SOCKET_PATH"
    case cardanoTopology = "CARDANO_TOPOLOGY"
    case cardanoShelleyKESKey = "CARDANO_SHELLEY_KES_KEY"
    case cardanoShelleyVRFKey = "CARDANO_SHELLEY_VRF_KEY"
    case cardanoShelleyOperationalCertificate = "CARDANO_SHELLEY_OPERATIONAL_CERTIFICATE"
    
    // Mithril environment variables
    case aggregatorEndpoint = "AGGREGATOR_ENDPOINT"
    case genesisVerificationKey = "GENESIS_VERIFICATION_KEY"
    case ancillaryVerificationKey = "ANCILLARY_VERIFICATION_KEY"
    
    static func get(_ name: Environment) -> String? {
        withLock { getenv(name.rawValue).map { String(cString: $0) } }
    }
    
    static func getFilePath(_ name: Environment) -> FilePath? {
        if let path = get(name) {
            return FilePath(path)
        }
        return nil
    }
    
    /// Sets a variable of this process, or removes it when `value` is `nil`.
    ///
    /// This package never reads the environment at the same time. Other code might, and on Linux
    /// that can crash, so set variables before you start other work.
    static func set(_ name: Environment, value: String?) {
        withLock {
            if let value {
                _ = setenv(name.rawValue, value, 1)
            } else {
                _ = unsetenv(name.rawValue)
            }
        }
    }

    /// All variables of this process.
    static func all() -> [String: String] {
        withLock { ProcessInfo.processInfo.environment }
    }

    private static let lock = Mutex(())

    /// Keeps a change of the environment apart from every read in this package.
    static func withLock<T>(_ body: () -> T) -> T {
        lock.withLock { _ in body() }
    }
    
    static func getEnv() -> [String: String] {
        var env: [String: String] = [:]
        for variable in Environment.allCases {
            if let value = get(variable) {
                env[variable.rawValue] = value
            }
        }
        return env
    }
}
