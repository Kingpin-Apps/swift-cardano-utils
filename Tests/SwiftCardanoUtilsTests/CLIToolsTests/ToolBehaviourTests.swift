import Foundation
import SwiftCardanoCore
import SystemPackage
import Testing
@testable import SwiftCardanoUtils

@Suite("Tool Behaviour Tests")
struct ToolBehaviourTests {

    // MARK: - cardano-cli

    @Test("Lovelace amounts are read from every known form", arguments: [
        ("Estimated transaction fee: 168845 Lovelace\n", 168_845),
        ("Estimated transaction fee: Coin 168845\n", 168_845),
        ("171045 Lovelace\n", 171_045), ("Lovelace 1051640\n", 1_051_640), ("Coin 1051640", 1_051_640),
        ("{\"fee\": 171045}\n", 171_045), ("0 Lovelace", 0),
    ])
    func lovelaceAmounts(output: String, expected: Int) async throws {
        let transaction = try await ScriptedTools().cardanoCLI("printf '%s' '\(output)'").transaction
        #expect(try await transaction.build(arguments: []) == expected)
        #expect(try await transaction.calculateMinFee(arguments: []) == expected)
        #expect(try await transaction.calculateMinRequiredUtxo(arguments: []) == expected)
    }

    @Test("An unreadable amount throws instead of being 0", arguments: [
        "", "garbage", "-5 Lovelace", "{\"size\": 5}", "99999999999999999999 Lovelace", "1 Lovelace\n2 Lovelace",
    ])
    func unreadableAmountThrows(output: String) {
        #expect(throws: SwiftCardanoUtilsError.self) { try TransactionCommandImpl.lovelace(in: output) }
    }

    @Test("Signing passes the network once")
    func signingPassesNetworkOnce() async throws {
        let tools = try ScriptedTools()
        let cli = try await tools.cardanoCLI("echo \"$@\" > '\(tools.path("arguments"))'")
        _ = try await cli.signTransaction(txFile: "/tmp/tx.raw", signingKeys: ["/tmp/k.skey"])
        #expect(try tools.contents("arguments").components(separatedBy: "--testnet-magic").count == 2)
    }

    private func tip(slot: String = "5", progress: String = "100.00") -> String {
        """
        echo '{"block":1,"epoch":1,"era":"Conway","hash":"ab","slot":\(slot),"slotInEpoch":1,"slotsToEpochEnd":1,"syncProgress":"\(progress)"}'
        """
    }

    @Test("Sync progress that is not a number does not pass as synced", arguments: ["nan", "inf", "x"])
    func unreadableSyncProgress(progress: String) async throws {
        let cli = try await ScriptedTools().cardanoCLI(tip(progress: progress))
        await #expect(throws: SwiftCardanoUtilsError.self) { try await cli.checkOnline() }
        await #expect(throws: SwiftCardanoUtilsError.self) { try await cli.getTip() }
    }

    @Test("A TTL that is not a slot number throws")
    func invalidTTL() async throws {
        let huge = try await ScriptedTools().cardanoCLI(tip(slot: "18446744073709551615"))
        await #expect(throws: SwiftCardanoUtilsError.self) { try await huge.getCurrentTTL() }
        let negative = try await ScriptedTools().cardanoCLI(tip(), ttlBuffer: -1)
        await #expect(throws: SwiftCardanoUtilsError.self) { try await negative.getCurrentTTL() }
        #expect(try await ScriptedTools().cardanoCLI(tip()).getCurrentTTL() == 1005)
    }

    @Test("The offline epoch takes the length of a slot into account", arguments: [
        ("1", UInt32(3)), ("0.2", 17), ("2", 1),
    ])
    func offlineEpoch(slotLength: String, expected: UInt32) async throws {
        let tools = try ScriptedTools()
        let cli = try tools.script("cardano-cli", version: "cardano-cli 10.8.0.0", "exit 1")
        let start = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -3500))
        try tools.write("""
            {
              "activeSlotsCoeff": 0.05,
              "epochLength": 1000,
              "genDelegs": {},
              "initialFunds": {},
              "maxKESEvolutions": 62,
              "maxLovelaceSupply": 45000000000000000,
              "networkId": "Testnet",
              "networkMagic": 2,
              "protocolParams": {
                "a0": 0.3,
                "decentralisationParam": 1,
                "eMax": 18,
                "extraEntropy": {
                  "tag": "NeutralNonce"
                },
                "keyDeposit": 2000000,
                "maxBlockBodySize": 65536,
                "maxBlockHeaderSize": 1100,
                "maxTxSize": 16384,
                "minFeeA": 44,
                "minFeeB": 155381,
                "minPoolCost": 340000000,
                "minUTxOValue": 1000000,
                "nOpt": 150,
                "poolDeposit": 500000000,
                "protocolVersion": {
                  "major": 6,
                  "minor": 0
                },
                "rho": 0.003,
                "tau": 0.2
              },
              "securityParam": 432,
              "slotLength": \(slotLength),
              "slotsPerKESPeriod": 129600,
              "systemStart": "\(start)",
              "updateQuorum": 5
            }
            """, to: "shelley.json")
        var cardano = tools.cardanoConfig(cli: cli)
        cardano.config = try tools.write("""
            {"AlonzoGenesisFile":"a.json","ByronGenesisFile":"b.json","ConwayGenesisFile":"c.json","ShelleyGenesisFile":"shelley.json"}
            """, to: "config.json")
        #expect(try await CardanoCLI(configuration: Config(cardano: cardano)).calculateEpochOffline() == expected)
    }

    // MARK: - Versions

    @Test("A tool that does not report a version is refused")
    func unreadableVersionIsRefused() async throws {
        let tools = try ScriptedTools()
        let cli = try tools.script("cli", "echo 'command not-available'")
        await #expect(throws: SwiftCardanoUtilsError.self) {
            try await CardanoCLI(configuration: Config(cardano: tools.cardanoConfig(cli: cli)))
        }
        for output in ["echo unknown", "true", "echo"] {
            let binary = try tools.script("daemon", output)
            await #expect(throws: SwiftCardanoUtilsError.self) {
                try await Kupo(configuration: Config(
                    cardano: tools.cardanoConfig(), kupo: KupoConfig(binary: binary)))
            }
            await #expect(throws: SwiftCardanoUtilsError.self) {
                try await Ogmios(configuration: Config(
                    cardano: tools.cardanoConfig(), ogmios: OgmiosConfig(binary: binary)))
            }
        }
    }

    // MARK: - Hardware wallets

    @Test("Showing an address runs the show command")
    func hardwareAddressShow() async throws {
        let hardware = try await ScriptedTools().hardwareCLI("echo \"$@\"")
        let output = try await hardware.address.show(
            paymentPath: "1852H/1815H/0H/0/0", stakingPath: "1852H/1815H/0H/2/0", addressFile: "/tmp/a.addr")
        #expect(output.hasPrefix("address show "))
    }

    @Test("Vote registration uses the configured network unless another is given")
    func voteRegistrationNetwork() async throws {
        let vote = try await ScriptedTools().hardwareCLI("echo \"$@\"").vote
        let configured = try await vote.registrationMetadata(
            votePublicKeys: [.string("v")], voteWeights: [1], stakeSigningKeyHwsFile: "/s",
            paymentAddress: "a", nonce: 1, metadataCborOutFile: "/o")
        #expect(configured.contains("--testnet-magic 1"))
        let given = try await vote.registrationMetadata(
            votePublicKeys: [.string("v")], voteWeights: [1], stakeSigningKeyHwsFile: "/s",
            paymentAddress: "a", nonce: 1, metadataCborOutFile: "/o", network: .mainnet)
        #expect(given.contains("--mainnet"))
    }

    @Test("An old app on the device is refused", arguments: [
        ("Ledger app version 3.9.0", false), ("Ledger app version 7.1.4", true),
        ("Trezor app version 2.4.2", false), ("Trezor app version 2.8.1", true),
    ])
    func deviceAppVersion(output: String, isAccepted: Bool) async throws {
        let hardware = try await ScriptedTools().hardwareCLI("echo '\(output)'")
        if isAccepted {
            #expect(try await hardware.startHardwareWallet().displayName == String(output.prefix(6)))
        } else {
            await #expect(throws: SwiftCardanoUtilsError.self) { try await hardware.startHardwareWallet() }
        }
    }

    @Test("A device that is not ready is asked 10 times", arguments: [
        "echo hello", "echo 'Ledger app version undefined'", "exit 1",
    ])
    func deviceNotReady(answer: String) async throws {
        let tools = try ScriptedTools()
        let hardware = try await tools.hardwareCLI("echo x >> '\(tools.path("calls"))'; \(answer)")
        await #expect(throws: SwiftCardanoUtilsError.self) {
            try await hardware.startHardwareWallet(onlyForType: nil, retryDelay: .milliseconds(1))
        }
        #expect(try tools.contents("calls") == String(repeating: "x\n", count: 10))
    }

    @Test("Autocorrection keeps the original unless there is a new file")
    func autocorrection() async throws {
        let tools = try ScriptedTools()
        let file = try tools.write("ORIGINAL", to: "tx")
        try tools.write("LEFTOVER", to: "tx-corrected")
        let silent = try await tools.hardwareCLI("exit 0")
        await #expect(throws: SwiftCardanoUtilsError.self) {
            try await silent.autocorrectTxBodyFile(txBodyFile: file.string)
        }
        #expect(try tools.contents("tx") == "ORIGINAL")

        let working = try await tools.hardwareCLI("printf NEW > '\(file.string)-corrected'")
        try await working.autocorrectTxBodyFile(txBodyFile: file.string)
        #expect(try tools.contents("tx") == "NEW")
        #expect(!FileManager.default.fileExists(atPath: tools.path("tx-corrected")))
    }

    // MARK: - Mithril

    private func mithril(_ tools: ScriptedTools) async throws -> MithrilClient {
        let binary = try tools.script("mithril-client", version: "mithril-client 0.12.38+abc", "echo \"$@\"")
        return try await MithrilClient(configuration: Config(
            cardano: tools.cardanoConfig(),
            mithril: MithrilConfig(
                binary: binary, aggregatorEndpoint: "http://localhost", genesisVerificationKey: "PINNED")))
    }

    @Test("The configured genesis key is used wherever a certificate chain is checked")
    func genesisKeyIsUsed() async throws {
        let client = try await mithril(ScriptedTools())
        for output in [
            try await client.cardanoDb.download(),
            try await client.cardanoDb.verify(),
            try await client.mithrilStakeDistribution.download(artifactHash: "ab"),
            try await client.cardanoTransaction.certify(transactionHashes: ["ab"]),
        ] {
            #expect(output.contains("--genesis-verification-key PINNED"))
        }
    }

    @Test("A digest or hash that looks like an option is refused", arguments: ["--help", "-h", ""])
    func optionAsDigestIsRefused(value: String) async throws {
        let client = try await mithril(ScriptedTools())
        for operation in [
            { try await client.cardanoDb.download(digest: value) },
            { try await client.cardanoDb.snapshotShow(digest: value) },
            { try await client.mithrilStakeDistribution.download(artifactHash: value) },
            { try await client.cardanoTransaction.snapshotShow(hash: value) },
            { try await client.certifyTransaction(transactionHash: value) },
        ] {
            await #expect(throws: SwiftCardanoUtilsError.self) { try await operation() }
        }
    }
}
