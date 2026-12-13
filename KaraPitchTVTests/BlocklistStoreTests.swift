import Foundation
import Synchronization
import Testing
@testable import KaraPitchTV

struct BlocklistStoreTests {
    @Test func matchesWholeWordsIgnoringCaseAndAccents() {
        let filter = BlockFilter(["live", "Cafe del mar", "a+b"])
        #expect(filter.blocks("Hello (LIVE at Wembley)"))
        #expect(filter.blocks("live!"))
        #expect(!filter.blocks("Oliver"))
        #expect(!filter.blocks("Lively Up Yourself"))
        #expect(filter.blocks("Café Del Mar - Karaoke"))
        #expect(filter.blocks("Song (a+b mix)"))
        #expect(!BlockFilter([]).blocks("anything"))
        let results = ["Song (Live)", "Song (Karaoke)"].map { SearchResult(url: $0, title: $0) }
        #expect(filter.apply(results).map(\.title) == ["Song (Karaoke)"])
    }

    @Test func addsCleanSortedTermsWithoutDuplicates() async throws {
        let store = BlocklistStore()
        try await store.add("  remix ")
        try await store.add("Live   Version")
        #expect(try await store.add("REMIX") == ["Live Version", "remix"])
        await #expect(throws: BlocklistStore.Failure.empty) { try await store.add("   ") }
        await #expect(throws: BlocklistStore.Failure.tooLong) { try await store.add(String(repeating: "x", count: 41)) }
        #expect(await store.remove("live  version") == ["remix"])
        #expect(await store.remove("nope") == ["remix"])
    }

    @Test func refusesPastTheLimit() async throws {
        let store = BlocklistStore(saved: (1...BlocklistStore.maxTerms).map { "word\($0)" })
        await #expect(throws: BlocklistStore.Failure.full) { try await store.add("one more") }
        #expect(try await store.add("WORD7").count == BlocklistStore.maxTerms)
    }

    @Test func savedTermsComeBack() async throws {
        let saved = Mutex<[String]>([])
        let store = BlocklistStore(save: { terms in saved.withLock { $0 = terms } })
        try await store.add("live")
        try await store.add("cover")
        #expect(saved.withLock { $0 } == ["cover", "live"])
        let again = BlocklistStore(saved: saved.withLock { $0 } + ["LIVE", " "])
        #expect(await again.terms == ["cover", "live"])
    }
}
