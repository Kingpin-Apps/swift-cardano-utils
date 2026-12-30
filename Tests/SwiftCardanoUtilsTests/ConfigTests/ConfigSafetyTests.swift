import Foundation
import SwiftCardanoCore
import SystemPackage
import Testing
@testable import SwiftCardanoUtils

@Suite("Config Safety Tests")
struct ConfigSafetyTests {
    private let tools: ScriptedTools

    init() throws { tools = try ScriptedTools() }

    private func load(_ toml: String) async throws -> CardanoConfig? {
        try await Config.load(path: tools.write(toml, to: "config.toml")).cardano
    }

    @Test("An unknown or unreadable network throws", arguments: [
        "\"testnet\"", "\"pre-prod\"", "\"preprod \"", "\"\"", "true", "1.5", "-1", "[\"preprod\"]",
    ])
    func unknownNetworkThrows(value: String) async throws {
        let error = await #expect(throws: SwiftCardanoUtilsError.self) {
            try await load("[cardano]\nnetwork = \(value)\n")
        }
        guard case .unsupportedNetwork = error else { Issue.record("Unexpected: \(String(describing: error))"); return }
    }

    @Test("A known network is read by name and by magic", arguments: [
        ("\"PreProd\"", Network.preprod), ("764824073", .mainnet), ("\"764824073\"", .mainnet), ("1", .preprod),
        ("2", .preview), ("4", .sanchonet), ("141", .guildnet), ("42", .custom(42)),
    ])
    func knownNetworks(value: String, network: Network) async throws {
        #expect(try await load("[cardano]\nnetwork = \(value)\n")?.network == network)
    }

    @Test("A misspelt network key throws", arguments: ["netwrk", "netowrk", "nettwork", "networks", "Network"])
    func misspeltNetworkKeyThrows(key: String) async throws {
        await #expect(throws: SwiftCardanoUtilsError.self) { try await load("[cardano]\n\(key) = \"preprod\"\n") }
    }

    @Test("No network at all is still mainnet")
    func absentNetworkIsMainnet() async throws {
        #expect(try await load("[cardano]\nport = 3001\n")?.network == .mainnet)
    }

    @Test("A container section without an image name throws")
    func containerWithoutImageNameThrows() async throws {
        for section in ["runtime = \"docker\"\nimage = \"x:1\"", "image = \"x:1\"", "volumes = [\"/a:/a\"]", "detach = true"] {
            await #expect(throws: SwiftCardanoUtilsError.self) {
                try await load("[cardano]\nnetwork = \"preprod\"\n[cardano.container]\n\(section)\n")
            }
        }
    }

    @Test("The shutdown slot is read, and a negative one throws")
    func shutdownSlot() async throws {
        #expect(try await load("[cardano]\nshutdown_on_slot_synced = 1000\n")?.shutdownOnSlotSynced == 1000)
        await #expect(throws: SwiftCardanoUtilsError.self) {
            try await load("[cardano]\nshutdown_on_slot_synced = -1\n")
        }
    }

    @Test("A saved config is readable only by its owner and never replaces a file")
    func savedConfigIsPrivate() throws {
        let config = Config(kupo: KupoConfig(
            container: ContainerConfig(imageName: "k", environment: ["DB_PASSWORD=hunter2"])))
        let path = FilePath(tools.path("saved.json"))
        try config.save(to: path)
        let permissions = try FileManager.default.attributesOfItem(atPath: path.string)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        #expect(try JSONDecoder().decode(Config.self, from: Data(contentsOf: URL(fileURLWithPath: path.string)))
            .kupo?.container?.environment == ["DB_PASSWORD=hunter2"])
        #expect(throws: SwiftCardanoUtilsError.self) { try config.save(to: path) }
    }

    @Test("A missing section error does not contain the rest of the config")
    func missingSectionErrorHidesConfig() async {
        let config = Config(kupo: KupoConfig(
            container: ContainerConfig(imageName: "k", environment: ["DB_PASSWORD=hunter2"])))
        let error = await #expect(throws: SwiftCardanoUtilsError.self) { try await Kupo(configuration: config) }
        #expect(error?.localizedDescription.contains("hunter2") == false)
    }

    @Test("The default daemons listen on this machine only")
    func defaultHostsAreLoopback() throws {
        #expect(try KupoConfig.default().host == "127.0.0.1")
        #expect(try OgmiosConfig.default().host == "127.0.0.1")
    }
}
