import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SwiftCardanoCore
import Testing

@testable import SwiftCardanoUtils

/// Answers every request: the whole document at `/fast`, and only its first byte elsewhere.
private final class PoolServer: URLProtocol, @unchecked Sendable {
    static let document = Data(
        #"{"name":"A pool","description":"d","ticker":"POOL","homepage":"https://example.com"}"#.utf8)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if url.path == "/fast" {
            client?.urlProtocol(self, didLoad: Self.document)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didLoad: Self.document.prefix(1))
        }
    }

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PoolServer.self]
        return URLSession(configuration: configuration)
    }
}

@Suite("A pool operator's metadata server cannot hold up toPoolParams")
struct PoolMetadataDownloadTests {
    private static func params(_ path: String) throws -> PoolStateParams {
        PoolStateParams(
            cost: 340_000_000, deposit: 500_000_000, margin: 0,
            metadata: PoolStateMetadata(
                hash: String(repeating: "ab", count: 32), url: "https://pool.example/\(path)"),
            owners: [], pledge: 1, relays: [],
            rewardAccount: PoolStateRewardAccount(
                keyHash: String(repeating: "01", count: 28), network: "Mainnet"),
            vrf: String(repeating: "02", count: 32))
    }

    private static let pool = Result { try PoolOperator(from: Data(repeating: 1, count: 28)) }

    @Test("A document that never ends is given up on, and a quick one is read")
    func deadline() async throws {
        let session = PoolServer.session
        defer { session.invalidateAndCancel() }
        let pool = try Self.pool.get()

        let clock = ContinuousClock()
        let start = clock.now
        try await PoolMetadataDownload.$limit.withValue(.milliseconds(200)) {
            let params = try await Self.params("slow").toPoolParams(poolOperator: pool, session: session)
            #expect(params.poolMetadata?.name == nil)
            #expect(params.poolMetadata?.url?.text == "https://pool.example/slow")
            await #expect(throws: SwiftCardanoUtilsError.self) {
                try await Self.params("slow").toPoolParams(poolOperator: pool, strict: true, session: session)
            }
        }
        #expect(clock.now - start < .seconds(20))

        let quick = try await Self.params("fast").toPoolParams(poolOperator: pool, session: session)
        #expect(quick.poolMetadata?.name == "A pool")
    }
}
