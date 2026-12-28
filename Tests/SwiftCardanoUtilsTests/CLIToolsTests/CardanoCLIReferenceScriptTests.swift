import Foundation
import SwiftCardanoCore
import Testing

@testable import SwiftCardanoUtils

@Suite("Reference scripts as cardano-cli prints them")
struct CardanoCLIReferenceScriptTests {
    /// The script of a `query utxo` entry whose reference script is `json`.
    private static func script(_ json: String) throws -> ScriptType? {
        let response = """
            {"39a7a284c2a0948189dc45dec670211cd4d72f7b66c5726c08d9b3df11e44d58#0":{"address":"addr_test1qp4kux2v7xcg9urqssdffff5p0axz9e3hcc43zz7pcuyle0e20hkwsu2ndpd9dh9anm4jn76ljdz0evj22stzrw9egxqmza5y3","value":{"lovelace":1},"referenceScript":{"script":\(json),"scriptLanguage":""}}}
            """
        return try CardanoCLI.parseUTxOs(Data(response.utf8)).first?.output.script
    }

    /// A tiny Plutus program, wrapped once, the form its hash is taken over.
    static let plutusHex = "450101002499"

    @Test("A Plutus reference script is the same however many times cardano-cli wraps it", arguments: [
        plutusHex, "46" + plutusHex,
    ])
    func plutusReferenceScript(_ hex: String) throws {
        let bytes = Data(hex: Self.plutusHex)
        let expected: [(String, ScriptType)] = [
            ("PlutusScriptV1", .plutusV1Script(PlutusV1Script(data: bytes))),
            ("PlutusScriptV2", .plutusV2Script(PlutusV2Script(data: bytes))),
            ("PlutusScriptV3", .plutusV3Script(PlutusV3Script(data: bytes))),
        ]
        for (type, script) in expected {
            #expect(try Self.script(#"{"type":"\#(type)","description":"","cborHex":"\#(hex)"}"#) == script)
        }
    }

    @Test("A script in an unusual encoding keeps its bytes, wrapped or not", arguments: [
        // A V1 or V2 script with a byte after its byte string.
        ("PlutusScriptV1", "45010000249900", "47"),
        ("PlutusScriptV2", "45010000249900", "47"),
        // An eight-byte length.
        ("PlutusScriptV2", "5b00000000000000050100002499", "4e"),
        ("PlutusScriptV3", "5b00000000000000050101002499", "4e"),
        // A one-byte length where none is needed.
        ("PlutusScriptV2", "58050100002499", "47"),
    ])
    func unusualEncoding(_ type: String, _ hex: String, _ wrapper: String) throws {
        let bytes = Data(hex: hex)
        let expected: ScriptType = switch type {
        case "PlutusScriptV1": .plutusV1Script(PlutusV1Script(data: bytes))
        case "PlutusScriptV2": .plutusV2Script(PlutusV2Script(data: bytes))
        default: .plutusV3Script(PlutusV3Script(data: bytes))
        }
        for printed in [hex, wrapper + hex] {
            #expect(try Self.script(#"{"type":"\#(type)","description":"","cborHex":"\#(printed)"}"#) == expected)
        }
    }

    @Test("A native reference script is read from cborHex or from its clauses")
    func nativeReferenceScript() throws {
        let key = VerificationKeyHash(payload: Data(repeating: 7, count: 28))
        let native = ScriptType.nativeScript(.scriptPubkey(ScriptPubkey(keyHash: key)))
        let hex = "8200581c" + key.payload.toHex
        for json in [
            #"{"type":"SimpleScript","description":"","cborHex":"\#(hex)"}"#,
            #"{"type":"sig","keyHash":"\#(key.payload.toHex)"}"#,
        ] {
            #expect(try scriptHash(script: #require(try Self.script(json))) == scriptHash(script: native))
        }
    }

    @Test("A reference script of an unknown type, or without its bytes, throws", arguments: [
        #"{"type":"PlutusScriptV9","description":"","cborHex":"450101002499"}"#,
        #"{"type":"SimpleScript","description":""}"#,
        #"{"type":"PlutusScriptV3","description":""}"#,
    ])
    func badReferenceScript(_ json: String) {
        #expect(throws: SwiftCardanoUtilsError.self) { _ = try Self.script(json) }
    }
}
