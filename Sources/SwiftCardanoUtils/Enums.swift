import Foundation
import Configuration
import SwiftCardanoCore
import SystemPackage


// MARK: - Network Type Enum

/// Supported Cardano networks
// Network's CustomStringConvertible + Codable now live in SwiftCardanoCore (Network.swift).
extension Network: @retroactive CaseIterable, @retroactive ExpressibleByConfigString {
    public static let allCases: [Network] = [
        .mainnet,
        .preprod,
        .preview,
        .guildnet,
        .sanchonet,
        .custom(0) // Placeholder for custom networks
    ]
    
    /// Reads a network name, in any letter case, or a protocol magic.
    ///
    /// Returns `nil` for anything else: a typo must not turn into another network.
    public init?(configString: String) {
        if let magic = Int(configString) {
            self.init(magic: magic)
            return
        }
        switch configString.lowercased() {
            case "mainnet":
                self = .mainnet
            case "preprod":
                self = .preprod
            case "preview":
                self = .preview
            case "guildnet":
                self = .guildnet
            case "sanchonet":
                self = .sanchonet
            default:
                return nil
        }
    }
    
    /// - Throws: ``SwiftCardanoUtilsError/unsupportedNetwork(_:)`` if `name` is not a network.
    init(named name: String) throws {
        guard let network = Network(configString: name) else {
            throw SwiftCardanoUtilsError.unsupportedNetwork(
                "\"\(name)\" is not mainnet, preprod, preview, guildnet, sanchonet or a protocol magic"
            )
        }
        self = network
    }
    
    /// The network with this protocol magic, which is ``custom(_:)`` when it is not a known one.
    /// A magic is 32 bits wide, so any other number gives `nil`.
    private init?(magic: Int) {
        guard UInt32(exactly: magic) != nil else { return nil }
        switch magic {
            case 764_824_073:
                self = .mainnet
            case 1:
                self = .preprod
            case 2:
                self = .preview
            case 4:
                self = .sanchonet
            case 141:
                self = .guildnet
            default:
                self = .custom(magic)
        }
    }
    
    /// The network that `config` has under `key`, or `nil` when it has none.
    ///
    /// - Throws: ``SwiftCardanoUtilsError/unsupportedNetwork(_:)`` if there is a value but it is
    ///   not a network, or if there is none but a key with a small typo is present.
    init?(config: ConfigReader, key: ConfigKey) throws {
        if let name = config.string(forKey: key) {
            try self.init(named: name)
        } else if let magic = config.int(forKey: key) {
            // A custom network is written as its bare magic, which TOML, JSON and YAML read
            // back as an integer.
            try self.init(named: String(magic))
        } else if config.hasValue(forKey: key) {
            throw SwiftCardanoUtilsError.unsupportedNetwork("the value of \(key) is not text or a whole number")
        } else {
            if let typo = Self.misspellings(of: key).first(where: { config.hasValue(forKey: $0) }) {
                throw SwiftCardanoUtilsError.unsupportedNetwork("\(typo) is not a setting. Did you mean \(key)?")
            }
            return nil
        }
    }
    
    /// `key` with one letter of its last word missing, doubled or swapped with the next, and as
    /// a plural or in capitals.
    private static func misspellings(of key: ConfigKey) -> [ConfigKey] {
        guard let word = key.components.last else { return [] }
        let letters = Array(word)
        var words = [word + "s", word.capitalized, word.uppercased()]
        for index in letters.indices {
            var missing = letters
            missing.remove(at: index)
            words.append(String(missing))
            var doubled = letters
            doubled.insert(letters[index], at: index)
            words.append(String(doubled))
            if index + 1 < letters.count {
                var swapped = letters
                swapped.swapAt(index, index + 1)
                words.append(String(swapped))
            }
        }
        return words.map { ConfigKey(key.components.dropLast() + [$0]) }
    }
    
    /// Returns the command line arguments for the network
    public var arguments: [String] {
        switch self {
            case .mainnet:
                return ["--mainnet"]
            case .preprod:
                return ["--testnet-magic", "\(testnetMagic!)"]
            case .preview:
                return ["--testnet-magic", "\(testnetMagic!)"]
            case .guildnet:
                return ["--testnet-magic", "\(testnetMagic!)"]
            case .sanchonet:
                return ["--testnet-magic", "\(testnetMagic!)"]
            case .custom(let magic):
                return ["--testnet-magic", "\(magic)"]
        }
    }
}

// MARK: - Config Reader

extension ConfigReader {
    /// Whether `key` has a value of any type. The typed reads return `nil` both for a missing
    /// value and for one of another type.
    func hasValue(forKey key: ConfigKey) -> Bool {
        string(forKey: key) != nil || int(forKey: key) != nil || double(forKey: key) != nil
            || bool(forKey: key) != nil || stringArray(forKey: key) != nil
            || intArray(forKey: key) != nil
    }
}

// MARK: - Network Codable
// Moved to SwiftCardanoCore (Network.swift) — core now owns Network's Codable conformance so
// consumers don't depend on this CLI toolkit for it.


// MARK: - Hardware Wallet Types

/// Enumeration of supported hardware wallet types
public enum HardwareWalletType: String, CaseIterable, Codable {
    case ledger = "LEDGER"
    case trezor = "TREZOR"
    
    public var displayName: String {
        switch self {
            case .ledger:
                return "Ledger"
            case .trezor:
                return "Trezor"
        }
    }
}

// MARK: - Derivation Type

/// Enumeration of supported derivation types for hardware wallets
public enum DerivationType: String, CaseIterable, Codable {
    case ledger = "LEDGER"
    case icarus = "ICARUS"
    case icarusTrezor = "ICARUS_TREZOR"
    
    public var displayName: String {
        switch self {
            case .ledger:
                return "Ledger"
            case .icarus:
                return "Icarus"
            case .icarusTrezor:
                return "Icarus Trezor"
        }
    }
}


// MARK: - Vote Public Key Input Types

/// Enumeration of supported vote public key input formats
public enum VotePublicKeyInput {
    /// Vote public key from jcli format file (ed25519extended format)
    case jcli(FilePath)
    /// Bech32-encoded vote public key string
    case string(String)
    /// Vote public key from hardware wallet signing file format
    case hwsFile(FilePath)
    /// Vote public key from cardano-cli file format
    case file(FilePath)
}

// MARK: - Sign Output Format

/// Output format options for CardanoSigner
public enum SignOutputFormat {
    case hex
    case json
    case jsonExtended
    case jcli
    case bech
}

/// Predefined derivation paths for key generation
public enum DerivationPath {
    case payment
    case stake
    case cip36
    case drep
    case ccCold
    case ccHot
    case pool
    case calidus
    case custom(String)
    
    public var pathString: String {
        switch self {
            case .payment:
                return "payment"
            case .stake:
                return "stake"
            case .cip36:
                return "cip36"
            case .drep:
                return "drep"
            case .ccCold:
                return "cc-cold"
            case .ccHot:
                return "cc-hot"
            case .pool:
                return "pool"
            case .calidus:
                return "calidus"
            case .custom(let path):
                return path
        }
    }
}

/// Mnemonic input options for CardanoSigner
///
/// - Important: cardano-signer takes the words only as a command line argument. All users of the
///   machine can read them in the process list while the command runs, with either case.
public enum MnemonicInput {
    /// Mnemonic words as a string
    case words(String)
    /// The path of a file with the mnemonic words, separated by white space
    case file(FilePath)
}

/// Derivation methods supported by CardanoSigner
public enum CardanoSignerDerivationMethod {
    /// Ledger hardware wallet derivation
    case ledger
    /// Trezor hardware wallet derivation
    case trezor
    /// Byron (Daedalus) derivation - supports 12/27 word seeds
    case byron
    /// Yoroi Byron derivation - supports 15/21 word seeds
    case yoroi
    /// Exodus Shelley payment derivation
    case exodus
    /// Exodus Shelley stake derivation
    case exodusStake
}

/// CIP signing modes for CardanoSigner
public enum CipSignMode: String {
    /// CIP-8 signing mode
    case cip8 = "--cip8"
    /// CIP-30 signing mode  
    case cip30 = "--cip30"
    /// CIP-36 signing mode
    case cip36 = "--cip36"
    /// CIP-88 signing mode
    case cip88 = "--cip88"
    /// CIP-100 signing mode
    case cip100 = "--cip100"
}


public enum OfficialImage: String {
    case cardanoNode = "ghcr.io/intersectmbo/cardano-node"
    case ogmios = "cardanosolutions/ogmios"
    case kupo = "cardanosolutions/kupo"
    case mithril = "ghcr.io/input-output-hk/mithril-client"
}
