import Foundation
import SystemPackage
import Testing
@testable import SwiftCardanoUtils

@Suite("CardanoSigner Command Tests")
struct CardanoSignerCommandTests {
    /// Prints one argument per line.
    private let printArguments = #"printf '%s\n' "$@""#

    private func lines(_ output: String) -> [String] {
        output.split(separator: "\n").map(String.init)
    }

    @Test("Each command passes its subcommand once")
    func subcommandIsPassedOnce() async throws {
        let signer = try await ScriptedTools().signer(printArguments)
        #expect(lines(try await signer.keygen(path: "payment")) == ["keygen", "--path=payment"])
        #expect(lines(try await signer.canonize(data: "x")) == ["canonize", "--cip100", "--data=x"])
        #expect(lines(try await signer.sign.cip100(data: "x", secretKey: "k", authorName: "n"))
            == ["sign", "--cip100", "--data=x", "--secret-key=k", "--author-name=n"])
    }

    @Test("A value that starts with a hyphen stays the value of its option")
    func valueCannotBecomeAnOption() async throws {
        let signer = try await ScriptedTools().signer(printArguments)
        #expect(lines(try await signer.sign.cip8(dataText: "--out-file=/tmp/x", secretKey: "k", address: "--json"))
            == ["sign", "--cip8", "--data=--out-file=/tmp/x", "--secret-key=k", "--address=--json"])
    }

    @Test("Numeric options are passed as two arguments, the only form the tool accepts")
    func numericOptions() async throws {
        let signer = try await ScriptedTools().signer(printArguments)
        let output = try await signer.sign.cip36(
            votePublicKeys: ["v"], voteWeights: [2], secretKey: "k", paymentAddress: "a", nonce: 5, votePurpose: 1)
        #expect(lines(output) == [
            "sign", "--cip36", "--vote-public-key=v", "--vote-weight", "2", "--payment-address=a",
            "--secret-key=k", "--nonce", "5", "--vote-purpose", "1",
        ])
    }

    @Test("CIP-88 writes the CBOR to its own file")
    func cip88OutputFiles() async throws {
        let signer = try await ScriptedTools().signer(printArguments)
        let output = lines(try await signer.sign(
            mode: .cip88, calidusPublicKey: "c", secretKey: "k", outCBOR: "/o.cbor", outFile: "/o.json"))
        #expect(output.contains("--out-cbor=/o.cbor"))
        #expect(output.contains("--out-file=/o.json"))
    }

    @Test("A mode without a parameter it needs throws")
    func missingParameterThrows() async throws {
        let signer = try await ScriptedTools().signer(printArguments)
        for mode in [CipSignMode.cip8, .cip30, .cip36, .cip88, .cip100] {
            await #expect(throws: SwiftCardanoUtilsError.self) { try await signer.sign(mode: mode, dataText: "x") }
        }
        await #expect(throws: SwiftCardanoUtilsError.self) {
            try await signer.sign(mode: .cip8, dataText: "x", secretKey: "k")
        }
    }

    // MARK: - Secrets

    @Test("Mnemonics and passphrase are in neither the error nor the log")
    func secretsAreHidden() async throws {
        let recorder = LogRecorder()
        let signer = try await ScriptedTools().signer(
            "echo \"stdout $*\"; echo \"Error: bad words $*\" >&2; exit 1", logger: recorder.logger)
        let error = await #expect(throws: SwiftCardanoUtilsError.self) {
            try await signer.keygen(mnemonics: .words("MNEMO alpha beta"), passphrase: "PASSPHRASE1")
        }
        let texts = [error?.localizedDescription ?? "", String(reflecting: error), recorder.text]
        for text in texts {
            #expect(!text.contains("alpha"))
            #expect(!text.contains("PASSPHRASE1"))
        }
        #expect(texts[0].contains("Error: bad words"))
        #expect(recorder.text.contains("Error: bad words"))
    }

    @Test("The words are read from a mnemonics file")
    func mnemonicsFile() async throws {
        let tools = try ScriptedTools()
        let signer = try await tools.signer(printArguments)
        let file = try tools.write("one two\nthree \n", to: "words.txt")
        #expect(lines(try await signer.keygen(mnemonics: .file(file))) == ["keygen", "--mnemonics=one two three"])

        let empty = try tools.write(" \n", to: "empty.txt")
        for file in [empty, "/no/such/file"] {
            await #expect(throws: SwiftCardanoUtilsError.self) { try await signer.keygen(mnemonics: .file(file)) }
        }
    }

    // MARK: - Verify

    private func verify(_ body: String, format: SignOutputFormat = .hex, outFile: FilePath? = nil) async throws -> Bool {
        try await ScriptedTools().signer(body).verify
            .cip8(coseSign1: "a", coseKey: "b", outputFormat: format, outFile: outFile)
    }

    @Test("A verification result is read from text, JSON and with an output file")
    func verificationResults() async throws {
        #expect(try await verify("echo true"))
        #expect(try await !verify("echo false; exit 1"))
        #expect(try await verify("echo 'Warning: old runtime' >&2; echo true"))
        #expect(try await verify(#"echo '{ "result": "true" }'"#, format: .json))
        #expect(try await !verify(#"echo '{ "workMode": "x", "result": "false" }'; exit 1"#, format: .jsonExtended))
        #expect(try await verify("exit 0", outFile: "/tmp/result"))
        #expect(try await !verify("exit 1", outFile: "/tmp/result"))
    }

    @Test("A verification that could not be done throws", arguments: [
        "echo 'cannot run' >&2; exit 127", "echo 'Error: bad signature' >&2; exit 1", "exit 0",
        "echo true; exit 1", "echo false", "echo garbage", "kill -9 $$",
    ])
    func failedVerificationThrows(body: String) async throws {
        await #expect(throws: SwiftCardanoUtilsError.self) { try await verify(body) }
    }

    @Test("An error is not an invalid signature when there is an output file")
    func failedVerificationWithOutputFileThrows() async throws {
        await #expect(throws: SwiftCardanoUtilsError.self) {
            try await verify("echo 'Error: bad key' >&2; exit 1", outFile: "/tmp/result")
        }
    }
}
