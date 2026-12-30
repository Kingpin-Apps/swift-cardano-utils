import Foundation
import Configuration
import ConfigurationTOML
import SystemPackage
import SwiftCardanoCore

// MARK: - Configuration Models

/// Main configuration structure for SwiftCardanoUtils
public struct Config: Codable, Sendable {
    public var cardano: CardanoConfig?
    public var mithril: MithrilConfig?
    public var ogmios: OgmiosConfig?
    public var kupo: KupoConfig?
    
    public init(
        cardano: CardanoConfig? = nil,
        ogmios: OgmiosConfig? = nil,
        kupo: KupoConfig? = nil,
        mithril: MithrilConfig? = nil
    ) {
        self.cardano = cardano
        self.ogmios = ogmios
        self.kupo = kupo
        self.mithril = mithril
    }
    
    /// Creates a new Config using values from the provided reader.
    ///
    /// - Parameter config: The config reader to read configuration values from.
    public init(config: ConfigReader) throws {
        self.cardano = try CardanoConfig(config: config)
        self.ogmios = try OgmiosConfig(config: config)
        self.kupo = try KupoConfig(config: config)
        self.mithril = try MithrilConfig(config: config)
    }
    
    /// The configuration found in the environment. A section that cannot be built is `nil`.
    ///
    /// - Throws: ``SwiftCardanoUtilsError/unsupportedNetwork(_:)`` if `NETWORK` is set to an
    ///   unknown network.
    public static func `default`() throws -> Config {
        return Config(
            cardano: try CardanoConfig.default(),
            ogmios: try? OgmiosConfig.default(),
            kupo: try? KupoConfig.default(),
            mithril: try? MithrilConfig.default()
        )
    }
    
    /// Save the JSON representation to a new file that only the current user can read, because
    /// a container's environment can hold secrets.
    /// - Parameter path: The file path.
    public func save(to path: FilePath) throws {
        if FileManager.default.fileExists(atPath: path.string) {
            throw SwiftCardanoUtilsError.fileAlreadyExists("File already exists: \(path)")
        }
        
        let data = try JSONEncoder().encode(self)
        // The permissions are set as the file is created, so it is never readable by others.
        let file = try FileDescriptor.open(
            path,
            .writeOnly,
            options: [.create, .exclusiveCreate],
            permissions: .ownerReadWrite
        )
        do {
            try file.closeAfter { _ = try file.writeAll(data) }
        } catch {
            try? FileManager.default.removeItem(atPath: path.string)
            throw error
        }
    }
    
    public static func load(path: FilePath) async throws -> Config {
        let ext = path.extension?.lowercased()
        var providers: [any ConfigProvider] = [EnvironmentVariablesProvider()]
        if ext == "toml" {
            providers.append(try await FileProvider<TOMLSnapshot>(
                parsingOptions: .default,
                filePath: path
            ))
        } else if ext == "yaml" || ext == "yml" {
            providers.append(try await FileProvider<YAMLSnapshot>(
                filePath: path
            ))
        } else {
            providers.append(try await FileProvider<JSONSnapshot>(
                filePath: path,
                allowMissing: false
            ))
        }
        let config = ConfigReader(providers: providers)
        return try Config(config: config)
    }
}
