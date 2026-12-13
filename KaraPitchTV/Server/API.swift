import Foundation

// The JSON contract of the Android app's `KaraServer.kt` (Android SPEC §4.7): the same names, nil
// fields left out (`explicitNulls = false`), every other field always present (`encodeDefaults`).

struct AddRequest: Decodable {
    let url: String
    var singer: String?
    var key: Int?
    // From a search result: when title is given the entry skips the metadata lookup.
    var title: String?
    var channel: String?
    var thumb: String?
    var durationSec: Int64?
}

struct UpdateRequest: Decodable {
    var singer: String?
    var key: Int?
}

/// Saves a song to a singer's favorites; the song's fields are those of a search result.
struct FavoriteRequest: Decodable {
    let singer: String
    let url: String
    let title: String
    var channel: String?
    var thumb: String?
    var durationSec: Int64?
}

/// A singer's favorites, newest first.
struct FavoritesResponse: Encodable {
    let favorites: [SearchResult]
}

struct BlockTermRequest: Decodable {
    let term: String
}

/// The blocked words, sorted.
struct BlocklistResponse: Encodable {
    let terms: [String]
}

/// Skips the song playing, if it's still the one with this entry id.
struct SkipRequest: Decodable {
    let id: String
}

struct MoveRequest: Decodable {
    let index: Int
}

struct SearchResponse: Encodable {
    let results: [SearchResult]
    /// Pass as `page` for more results; left out when there are no more.
    var next: String?
}

/// A genre tile for the phone. Its name is what `/api/search?genre=` takes.
struct GenreDTO: Encodable {
    let name: String
    let emoji: String
    /// Tile color, as a hue from 0 to 1.
    let hue: Double

    init(_ genre: Genre) {
        name = genre.name
        emoji = genre.emoji
        hue = genre.hue
    }
}

struct GenresResponse: Encodable {
    let genres: [GenreDTO]
}

struct UpNextDTO: Encodable {
    let entryId: String
    let secondsLeft: Int
}

struct StateResponse: Encodable {
    let version: Int64
    /// idle | upnext | playing
    let phase: String
    var upNext: UpNextDTO?
    var nowPlaying: QueueEntry?
    var player: PlayerSnapshot?
    let queue: [QueueEntry]
}

struct ErrorResponse: Encodable {
    let error: String
}
