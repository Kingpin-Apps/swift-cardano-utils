import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SwiftCardanoCore

/// The download of the metadata file a pool's certificate names.
///
/// The pool's operator runs the server the file is on, and could keep a caller waiting:
/// a request timeout starts again with every byte that arrives. So the whole download has
/// one short time limit. It is a race with a timer, not `timeoutIntervalForResource`,
/// which Foundation on Linux ignores.
enum PoolMetadataDownload {
    /// The time the whole download may take.
    @TaskLocal static var limit: Duration = .seconds(5)

    static func fetch(
        url: Url, poolMetadataHash: PoolMetadataHash?, session: URLSession
    ) async throws -> PoolMetadata {
        let limit = limit
        return try await withThrowingTaskGroup(of: PoolMetadata.self) { group in
            // The download ends when it is cancelled, so leaving the group does not wait for it.
            defer { group.cancelAll() }
            group.addTask {
                try await PoolMetadata.fetch(url: url, poolMetadataHash: poolMetadataHash, session: session)
            }
            group.addTask {
                try await Task.sleep(for: limit)
                throw SwiftCardanoUtilsError.networkError(
                    "Pool metadata at \(url.text) did not arrive within \(limit)")
            }
            guard let metadata = try await group.next() else { throw CancellationError() }
            return metadata
        }
    }
}
