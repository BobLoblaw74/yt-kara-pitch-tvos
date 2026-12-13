import Foundation
import Synchronization
import Testing
@testable import KaraPitchTV

struct FavoritesStoreTests {
    private static func song(_ n: Int, title: String? = nil) -> SearchResult {
        SearchResult(url: "https://www.youtube.com/watch?v=song\(n)", title: title ?? "Song \(n)", durationSec: 200)
    }

    @Test func namesMatchIgnoringCaseAndSpaces() async {
        let store = FavoritesStore()
        await store.add(Self.song(1), for: "  Ana   Maria ")
        #expect(await store.songs(for: "ana maria").map(\.title) == ["Song 1"])
        #expect(await store.songs(for: "Ana").isEmpty)
        #expect(await store.add(Self.song(2), for: "   ").isEmpty)
        #expect(FavoritesStore.key(" \n ") == nil)
    }

    @Test func newestFirstAndNoDuplicates() async {
        let store = FavoritesStore()
        await store.add(Self.song(1), for: "Ana")
        await store.add(Self.song(2), for: "Ana")
        let list = await store.add(Self.song(1, title: "Song 1 again"), for: "Ana")
        #expect(list.map(\.title) == ["Song 1 again", "Song 2"])
        #expect(await store.remove(url: Self.song(2).url, for: "ANA").map(\.title) == ["Song 1 again"])
        #expect(await store.remove(url: Self.song(1).url, for: "ana").isEmpty)
    }

    @Test func keepsAtMostTheLimitPerSinger() async {
        let store = FavoritesStore()
        for n in 1...(FavoritesStore.maxPerSinger + 5) { await store.add(Self.song(n), for: "Ana") }
        let list = await store.songs(for: "Ana")
        #expect(list.count == FavoritesStore.maxPerSinger)
        #expect(list.first?.title == "Song \(FavoritesStore.maxPerSinger + 5)")
    }

    @Test func savedListsComeBack() async {
        let saved = Mutex<Data?>(nil)
        let first = FavoritesStore(save: { data in saved.withLock { $0 = data } })
        await first.add(Self.song(1), for: "Ana")
        await first.add(Self.song(2), for: "Ben")
        let again = FavoritesStore(saved: saved.withLock { $0 })
        #expect(await again.songs(for: "ana").map(\.title) == ["Song 1"])
        #expect(await again.songs(for: "ben").map(\.title) == ["Song 2"])
        #expect(await FavoritesStore(saved: Data("junk".utf8)).songs(for: "ana").isEmpty)
    }

    @Test func dropsTheOldestListsWhenTooBig() async {
        let clock = Mutex(Date(timeIntervalSince1970: 0))
        let store = FavoritesStore(now: { clock.withLock { $0 += 1; return $0 } })
        let long = String(repeating: "x", count: 190)
        // About 300 bytes a song: 30 singers × 60 songs is well over the limit.
        for singer in 0..<30 {
            for n in 0..<60 { await store.add(Self.song(singer * 100 + n, title: long), for: "Singer \(singer)") }
        }
        #expect(await store.songs(for: "Singer 0").isEmpty)
        #expect(await store.songs(for: "Singer 29").count == 60)
    }
}
