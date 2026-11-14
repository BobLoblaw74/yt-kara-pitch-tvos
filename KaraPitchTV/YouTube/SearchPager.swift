import Foundation

/// Hands out one search's results `pageSize` at a time for the TV, fetching YouTube pages as it
/// goes. A YouTube page has about 20 videos, fewer once live streams and long videos are dropped,
/// so a batch can take more than one page; any extras wait for the next batch.
@MainActor
final class SearchPager {
    typealias Page = (results: [SearchResult], next: String?)

    nonisolated static let pageSize = 15
    /// Gives up on a batch after this many pages, in case YouTube keeps sending nothing usable.
    nonisolated static let maxFetchesPerBatch = 4

    private let fetch: @Sendable (_ token: String?) async throws -> Page
    private var token: String?
    private var started = false
    private var seen = Set<String>()
    private var buffer: [SearchResult] = []
    private(set) var isLoading = false

    /// `fetch` gets nil for the first page, then each page's continuation token.
    init(fetch: @escaping @Sendable (_ token: String?) async throws -> Page) {
        self.fetch = fetch
    }

    var hasMore: Bool { !started || token != nil || !buffer.isEmpty }

    /// The next batch, or nothing when the results have run out or a batch is already loading.
    func next() async throws -> [SearchResult] {
        guard !isLoading, hasMore else { return [] }
        isLoading = true
        defer { isLoading = false }
        var fetches = 0
        while buffer.count < Self.pageSize, !started || token != nil, fetches < Self.maxFetchesPerBatch {
            let page = try await fetch(token)
            started = true
            token = page.next
            fetches += 1
            buffer += page.results.filter { seen.insert($0.url).inserted }
        }
        let batch = Array(buffer.prefix(Self.pageSize))
        buffer.removeFirst(batch.count)
        return batch
    }

    /// One batch for the phone, whose searches the server doesn't keep: from `token` (nil for the
    /// first), YouTube pages until there are `pageSize` songs, the pages run out, or
    /// `maxFetchesPerBatch` is reached. It returns every song on those pages, not just
    /// `pageSize`, since nothing can wait for the next call; the phone drops songs it already has.
    nonisolated static func batch(
        from token: String?,
        fetch: @Sendable (_ token: String?) async throws -> Page
    ) async throws -> Page {
        var token = token
        var seen = Set<String>()
        var results: [SearchResult] = []
        var fetches = 0
        repeat {
            let page = try await fetch(token)
            token = page.next
            fetches += 1
            results += page.results.filter { seen.insert($0.url).inserted }
        } while results.count < pageSize && token != nil && fetches < maxFetchesPerBatch
        return (results, token)
    }
}
