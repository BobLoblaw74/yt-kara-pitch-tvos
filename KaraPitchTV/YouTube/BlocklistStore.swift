import Foundation

/// Words that keep a video out of search results (on the TV and the phone) when its title has
/// them, kept on the TV between launches. A term matches whole words, ignoring case and accents:
/// "live" hides "Hello (Live)" but not "Oliver", and "remix" hides "REMIX".
actor BlocklistStore {
    static let maxTerms = 100
    static let maxTermLength = 40

    enum Failure: Error, Equatable, CustomStringConvertible {
        case empty, tooLong, full

        var description: String {
            switch self {
            case .empty: "Type a word to block"
            case .tooLong: "Keep it under \(BlocklistStore.maxTermLength) letters"
            case .full: "The list is full. Remove a word first"
            }
        }
    }

    /// Sorted, as typed (cleaned of extra spaces), one per meaning: "Live" and "live" are the same.
    private(set) var terms: [String]
    private let save: @Sendable ([String]) -> Void

    init(saved: [String] = [], save: @escaping @Sendable ([String]) -> Void = { _ in }) {
        var seen = Set<String>()
        terms = saved.compactMap(Self.clean).filter { seen.insert(Self.fold($0)).inserted }.sorted(by: Self.order)
        self.save = save
    }

    /// Kept in the TV's UserDefaults.
    static func persisted(_ defaults: UserDefaults = .standard, key: String = "blocklist") -> BlocklistStore {
        nonisolated(unsafe) let defaults = defaults
        return BlocklistStore(saved: defaults.stringArray(forKey: key) ?? [], save: { defaults.set($0, forKey: key) })
    }

    @discardableResult
    func add(_ term: String) throws(Failure) -> [String] {
        guard let term = Self.clean(term) else { throw .empty }
        guard term.count <= Self.maxTermLength else { throw .tooLong }
        guard !terms.contains(where: { Self.fold($0) == Self.fold(term) }) else { return terms }
        guard terms.count < Self.maxTerms else { throw .full }
        terms = (terms + [term]).sorted(by: Self.order)
        save(terms)
        return terms
    }

    @discardableResult
    func remove(_ term: String) -> [String] {
        let folded = Self.fold(term.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        terms.removeAll { Self.fold($0) == folded }
        save(terms)
        return terms
    }

    /// A snapshot for filtering a batch of results.
    func filter() -> BlockFilter { BlockFilter(terms) }

    private static func clean(_ term: String) -> String? {
        let words = term.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : words
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func order(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }
}

/// Tells whether a title has any blocked term in it, as whole words.
struct BlockFilter: Sendable {
    private let patterns: [NSRegularExpression]

    init(_ terms: [String]) {
        // Not next to another letter or digit, so a term only matches whole words.
        patterns = terms.compactMap {
            try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: BlocklistStore.fold($0)))(?![\\p{L}\\p{N}])")
        }
    }

    func blocks(_ title: String) -> Bool {
        guard !patterns.isEmpty else { return false }
        let folded = BlocklistStore.fold(title)
        let range = NSRange(folded.startIndex..., in: folded)
        return patterns.contains { $0.firstMatch(in: folded, range: range) != nil }
    }

    func apply(_ results: [SearchResult]) -> [SearchResult] {
        patterns.isEmpty ? results : results.filter { !blocks($0.title) }
    }
}
