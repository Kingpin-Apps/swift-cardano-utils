import Foundation
import SystemPackage

extension CardanoSigner {
    
    /// Implementation of keygen commands
    public struct KeyGenCommandImpl: CommandProtocol {
        var baseCLI: any BinaryInterfaceable
        
        var baseCommand: [String] { [] }
        
        init(baseCLI: any BinaryInterfaceable) {
            self.baseCLI = baseCLI
        }
        
        /// Generate Cardano ed25519/ed25519-extended keys with comprehensive parameter support
        /// - Parameters:
        ///   - path: Derivation path string or predefined path type
        ///   - mnemonics: Mnemonic words, or a file with the words separated by spaces or new lines
        ///   - passphrase: Optional passphrase for hardware wallet derivation
        ///   - derivationMethod: Derivation method (ledger, trezor, byron, yoroi, exodus, etc.)
        ///   - address: Optional Byron address for auto-derivation-path discovery in Byron mode
        ///   - cip36: Generate CIP36 conform vote keys
        ///   - votePurpose: Vote purpose when using CIP36
        ///   - vkeyExtended: Generate 64byte publicKey with chain code
        ///   - withChainCode: Generate 96byte privateKey with chain code
        ///   - outputFormat: Output format (hex, json, json-extended)
        ///   - outFile: Path to general output file
        ///   - outSkey: Path to output skey file
        ///   - outVkey: Path to output vkey file
        ///   - outId: Path to output id file (for pool, drep, calidus IDs)
        ///   - outMnemonics: Path to output mnemonics file
        ///   - outAddr: Path to output address file
        /// - Returns: Generated key output
        /// - Throws: ``SwiftCardanoUtilsError`` if the mnemonics file cannot be read or the command
        ///   fails. The mnemonics and the passphrase are hidden in the error.
        /// - Important: cardano-signer takes the mnemonics and the passphrase only as command line
        ///   arguments. All users of the machine can read them in the process list while the
        ///   command runs, also when the mnemonics come from a file.
        public func callAsFunction(
            path: String? = nil,
            mnemonics: MnemonicInput? = nil,
            passphrase: String? = nil,
            derivationMethod: CardanoSignerDerivationMethod? = nil,
            address: String? = nil,
            cip36: Bool = false,
            votePurpose: UInt? = nil,
            vkeyExtended: Bool = false,
            withChainCode: Bool = false,
            outputFormat: SignOutputFormat = .hex,
            outFile: FilePath? = nil,
            outSkey: FilePath? = nil,
            outVkey: FilePath? = nil,
            outId: FilePath? = nil,
            outMnemonics: FilePath? = nil,
            outAddr: FilePath? = nil
        ) async throws -> String {
            var args: [String] = []
            
            // Add optional derivation path
            if let keyPath = path {
                args.append("--path=\(keyPath)")
            }
            
            // Add optional mnemonics
            if let mnemonicInput = mnemonics {
                switch mnemonicInput {
                    case .words(let words):
                        args.append("--mnemonics=\(words)")
                    case .file(let filePath):
                        args.append("--mnemonics=\(try Self.words(in: filePath))")
                }
            }
            
            // Add optional passphrase
            if let phrase = passphrase {
                args.append("--passphrase=\(phrase)")
            }
            
            // Add derivation method flags
            if let method = derivationMethod {
                switch method {
                    case .ledger:
                        args.append("--ledger")
                    case .trezor:
                        args.append("--trezor")
                    case .byron:
                        args.append("--byron")
                    case .yoroi:
                        args.append("--yoroi")
                    case .exodus:
                        args.append("--exodus")
                    case .exodusStake:
                        args.append("--exodus-stake")
                }
            }
            
            // Add optional Byron address for auto-discovery
            if let byronAddr = address {
                args.append("--address=\(byronAddr)")
            }
            
            // Add CIP-36 flag
            if cip36 {
                args.append("--cip36")
                
                // Add vote purpose if specified
                if let purpose = votePurpose {
                    args.append(contentsOf: ["--vote-purpose", String(purpose)])
                }
            }
            
            // Add extended vkey flag
            if vkeyExtended {
                args.append("--vkey-extended")
            }
            
            // Add with chain code flag
            if withChainCode {
                args.append("--with-chain-code")
            }
            
            // Add output format
            switch outputFormat {
                case .json:
                    args.append("--json")
                case .jsonExtended:
                    args.append("--json-extended")
                case .hex, .jcli, .bech:
                    break // Default format
            }
            
            // Add output files if specified
            if let file = outFile {
                args.append("--out-file=\(file.string)")
            }
            
            if let skey = outSkey {
                args.append("--out-skey=\(skey.string)")
            }
            
            if let vkey = outVkey {
                args.append("--out-vkey=\(vkey.string)")
            }
            
            if let id = outId {
                args.append("--out-id=\(id.string)")
            }
            
            if let mnemonicsFile = outMnemonics {
                args.append("--out-mnemonics=\(mnemonicsFile.string)")
            }
            
            if let addr = outAddr {
                args.append("--out-addr=\(addr.string)")
            }
            
            return try await executeCommand("keygen", arguments: args)
        }
        
        /// The mnemonic words in a text file, with one space between them.
        private static func words(in file: FilePath) throws -> String {
            guard let data = FileManager.default.contents(atPath: file.string) else {
                throw SwiftCardanoUtilsError.fileNotFound(file.string)
            }
            let words = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty else {
                throw SwiftCardanoUtilsError.invalidParameters("The mnemonics file is empty: \(file.string)")
            }
            return words.joined(separator: " ")
        }
    }
}
