import Foundation

/// Each singer's saved songs, kept on the TV so they outlast the phone browser's storage and
/// the TV's address changing. Singers are told apart by name only (no accounts): "ana" and
/// " Ana " are the same list.
actor FavoritesStore {
    static let maxPerSinger = 200
    /// tvOS keeps UserDefaults small (about 500 KB), so the saved lists stay under this; the lists
    /// changed longest ago are dropped first.
    static let maxBytes = 400_000

    private struct Book: Codable {
        var songs: [SearchResult]
        var updated: Date
    }

    private var books: [String: Book]
    private let save: @Sendable (Data) -> Void
    private let now: @Sendable () -> Date

    /// `saved` is what `save` last wrote, or nil for none.
    init(
        saved: Data? = nil,
        save: @escaping @Sendable (Data) -> Void = { _ in },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        books = saved.flatMap { try? JSONDecoder().decode([String: Book].self, from: $0) } ?? [:]
        self.save = save
        self.now = now
    }

    /// Kept in the TV's UserDefaults.
    static func persisted(_ defaults: UserDefaults = .standard, key: String = "favorites") -> FavoritesStore {
        nonisolated(unsafe) let defaults = defaults
        return FavoritesStore(saved: defaults.data(forKey: key), save: { defaults.set($0, forKey: key) })
    }

    /// The name a list is filed under, or nil when there's no name.
    static func key(_ singer: String) -> String? {
        let words = singer.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : String(words.prefix(QueueStore.maxSinger)).lowercased()
    }

    /// Newest first.
    func songs(for singer: String) -> [SearchResult] {
        Self.key(singer).flatMap { books[$0]?.songs } ?? []
    }

    /// Saves `song` at the top of the list (moving it there if it's already saved).
    @discardableResult
    func add(_ song: SearchResult, for singer: String) -> [SearchResult] {
        guard let key = Self.key(singer) else { return [] }
        var songs = books[key]?.songs.filter { $0.url != song.url } ?? []
        songs.insert(song, at: 0)
        books[key] = Book(songs: Array(songs.prefix(Self.maxPerSinger)), updated: now())
        persist(keeping: key)
        return books[key]?.songs ?? []
    }

    @discardableResult
    func remove(url: String, for singer: String) -> [SearchResult] {
        guard let key = Self.key(singer), var book = books[key] else { return [] }
        book.songs.removeAll { $0.url == url }
        book.updated = now()
        books[key] = book.songs.isEmpty ? nil : book
        persist(keeping: key)
        return books[key]?.songs ?? []
    }

    private func persist(keeping key: String) {
        let encoder = JSONEncoder()
        var data = (try? encoder.encode(books)) ?? Data()
        // Over the size limit: drop whole lists, oldest first, never the one just changed.
        while data.count > Self.maxBytes,
            let oldest = books.filter({ $0.key != key }).min(by: { $0.value.updated < $1.value.updated })?.key {
            books[oldest] = nil
            data = (try? encoder.encode(books)) ?? Data()
        }
        save(data)
    }
}
