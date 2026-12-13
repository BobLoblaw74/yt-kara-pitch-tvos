import Foundation
import os

/// What the API needs from the TV session, read on the main actor.
struct SessionView: Sendable {
    var phase: Phase
    var player: PlayerSnapshot
}

/// Routes one request to the queue, the session and the bundled web UI, answering exactly as the
/// Android app's Ktor server does. `POST /api/react/{reaction}`,
/// `POST /api/skip`, `/api/favorites` and `/api/blocklist` are TV-only.
struct Router: Sendable {
    let store: QueueStore
    let session: @Sendable () async -> SessionView
    /// One batch of results from `token` (nil for the first), and the token for the batch after.
    let search: @Sendable (_ query: String, _ addKaraoke: Bool, _ token: String?) async throws -> SearchPager.Page
    /// The bytes of a bundled web file (`index.html`, `app.js`, …), or nil.
    let webFile: @Sendable (_ path: String) -> Data?
    /// Plays an audience reaction on the TV.
    var react: @Sendable (Reaction) async -> Void = { _ in }
    /// Skips the song with this entry id if it's the one playing; false if it isn't.
    var skip: @Sendable (_ id: String) async -> Bool = { _ in false }
    /// Each singer's saved songs.
    var favorites = FavoritesStore()
    /// Words that keep videos out of search results; `search` applies them, this edits them.
    var blocklist = BlocklistStore()

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        var response = await route(request)
        // CORS open to any origin, like Ktor's `anyHost()`.
        response.headers.append(("Access-Control-Allow-Origin", "*"))
        return response
    }

    private func route(_ request: HTTPRequest) async -> HTTPResponse {
        let segments = request.path.split(separator: "/").map(String.init)
        if request.method == "OPTIONS" {
            return HTTPResponse(status: 200, headers: [
                ("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS"),
                ("Access-Control-Allow-Headers", "Content-Type"),
                ("Access-Control-Max-Age", "86400"),
            ])
        }
        guard segments.first == "api" else {
            return request.method == "GET" ? staticFile(segments) : notFound()
        }
        let api = Array(segments.dropFirst())
        switch (request.method, api.count) {
        case ("GET", 1) where api[0] == "state":
            return await state(request)
        case ("GET", 1) where api[0] == "search":
            return await search(request)
        case ("GET", 1) where api[0] == "genres":
            return json(200, GenresResponse(genres: Genre.all.map(GenreDTO.init)))
        case ("POST", 1) where api[0] == "queue":
            return await add(request)
        case ("PATCH", 2) where api[0] == "queue":
            guard let body = decode(UpdateRequest.self, request) else { return badRequest() }
            guard let entry = await store.update(id: api[1], singer: body.singer, key: body.key) else { return notFound() }
            return json(200, entry)
        case ("POST", 3) where api[0] == "queue" && api[2] == "move":
            guard let body = decode(MoveRequest.self, request) else { return badRequest() }
            return await store.move(id: api[1], to: body.index) ? HTTPResponse(status: 204) : notFound()
        case ("DELETE", 2) where api[0] == "queue":
            return await store.remove(id: api[1]) ? HTTPResponse(status: 204) : notFound()
        case (_, 1) where api[0] == "blocklist":
            return await blocklist(request)
        case (_, 1) where api[0] == "favorites":
            return await favorites(request)
        case ("POST", 1) where api[0] == "skip":
            guard let body = decode(SkipRequest.self, request) else { return badRequest() }
            return await skip(body.id) ? HTTPResponse(status: 204) : json(409, ErrorResponse(error: "That song isn't playing anymore"))
        case ("POST", 2) where api[0] == "react":
            guard let reaction = Reaction(rawValue: api[1]) else { return notFound() }
            await react(reaction)
            return HTTPResponse(status: 204)
        default:
            return notFound()
        }
    }

    private func state(_ request: HTTPRequest) async -> HTTPResponse {
        let queue = await store.state
        let withPlayer = request.query["player"] == "1"
        if !withPlayer, let since = request.query["since"].flatMap(Int64.init), since == queue.version {
            return HTTPResponse(status: 304)
        }
        let view = await session()
        let phase: String
        var upNext: UpNextDTO?
        switch view.phase {
        case .idle: phase = "idle"
        case let .upNext(entry, secondsLeft):
            phase = "upnext"
            upNext = UpNextDTO(entryId: entry.id, secondsLeft: secondsLeft)
        case .playing: phase = "playing"
        }
        return json(200, StateResponse(
            version: queue.version,
            phase: phase,
            upNext: upNext,
            nowPlaying: queue.nowPlaying,
            player: withPlayer && queue.nowPlaying != nil ? view.player : nil,
            queue: queue.queue
        ))
    }

    private func search(_ request: HTTPRequest) async -> HTTPResponse {
        // A `genre` (by name, from `/api/genres`) narrows the search, or is the search when no `q`.
        let genre = request.query["genre"].flatMap { name in Genre.all.first { $0.name == name } }
        let query = SearchService.withGenre(request.query["q"] ?? "", genre)
        guard !query.isEmpty else { return json(400, ErrorResponse(error: "Type something to search for")) }
        do {
            // `page` is the `next` of the previous reply; a reply without `next` is the last.
            let token = request.query["page"].flatMap { $0.isEmpty ? nil : $0 }
            let batch = try await search(query, request.query["karaoke"] != "0", token)
            return json(200, SearchResponse(results: batch.results, next: batch.next))
        } catch {
            Logger.server.error("search failed for '\(query, privacy: .public)': \(String(describing: error), privacy: .public)")
            return json(502, ErrorResponse(error: "YouTube search failed"))
        }
    }

    /// GET lists `?singer=`'s favorites, POST saves one, DELETE removes `?singer=&url=`. Each
    /// answers with the singer's whole list.
    private func favorites(_ request: HTTPRequest) async -> HTTPResponse {
        switch request.method {
        case "GET":
            return json(200, FavoritesResponse(favorites: await favorites.songs(for: request.query["singer"] ?? "")))
        case "POST":
            guard let body = decode(FavoriteRequest.self, request) else { return badRequest() }
            guard FavoritesStore.key(body.singer) != nil else { return json(400, ErrorResponse(error: "Type your name first")) }
            guard let url = YouTubeURL.normalize(body.url) else { return json(400, ErrorResponse(error: "That isn't a YouTube video link")) }
            let title = body.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return badRequest() }
            let song = SearchResult(url: url, title: String(title.prefix(200)), channel: body.channel, thumb: body.thumb, durationSec: body.durationSec ?? 0)
            return json(200, FavoritesResponse(favorites: await favorites.add(song, for: body.singer)))
        case "DELETE":
            let url = request.query["url"].flatMap(YouTubeURL.normalize) ?? ""
            return json(200, FavoritesResponse(favorites: await favorites.remove(url: url, for: request.query["singer"] ?? "")))
        default:
            return notFound()
        }
    }

    /// GET lists the blocked words, POST `{"term"}` adds one, DELETE `?term=` removes one. Each
    /// answers with the whole list.
    private func blocklist(_ request: HTTPRequest) async -> HTTPResponse {
        switch request.method {
        case "GET":
            return json(200, BlocklistResponse(terms: await blocklist.terms))
        case "POST":
            guard let body = decode(BlockTermRequest.self, request) else { return badRequest() }
            do {
                return json(200, BlocklistResponse(terms: try await blocklist.add(body.term)))
            } catch {
                return json(error == .full ? 409 : 400, ErrorResponse(error: error.description))
            }
        case "DELETE":
            return json(200, BlocklistResponse(terms: await blocklist.remove(request.query["term"] ?? "")))
        default:
            return notFound()
        }
    }

    private func add(_ request: HTTPRequest) async -> HTTPResponse {
        guard let body = decode(AddRequest.self, request) else { return badRequest() }
        guard let url = YouTubeURL.normalize(body.url) else { return json(400, ErrorResponse(error: "That isn't a YouTube video link")) }
        let meta = body.title.flatMap { title in
            title.trimmingCharacters(in: .whitespaces).isEmpty
                ? nil : VideoMeta(title: String(title.prefix(200)), uploader: body.channel, thumb: body.thumb, durationSec: body.durationSec ?? 0)
        }
        do {
            return json(201, try await store.add(url: url, singer: body.singer, key: body.key, meta: meta))
        } catch {
            return json(409, ErrorResponse(error: String(describing: error)))
        }
    }

    private func staticFile(_ segments: [String]) -> HTTPResponse {
        let path = segments.isEmpty ? "index.html" : segments.joined(separator: "/")
        guard !path.contains(".."), let data = webFile(path) else { return notFound() }
        return HTTPResponse(status: 200, headers: [("Content-Type", Self.contentType(path))], body: data)
    }

    static func contentType(_ path: String) -> String {
        switch (path as NSString).pathExtension {
        case "html": "text/html; charset=UTF-8"
        case "css": "text/css; charset=UTF-8"
        case "js": "text/javascript; charset=UTF-8"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "json", "webmanifest": "application/json"
        default: "application/octet-stream"
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ request: HTTPRequest) -> T? {
        try? JSONDecoder().decode(type, from: request.body)
    }

    private func json(_ status: Int, _ value: some Encodable) -> HTTPResponse {
        let data = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: [("Content-Type", "application/json; charset=UTF-8")], body: data)
    }

    private func badRequest() -> HTTPResponse { json(400, ErrorResponse(error: "Bad request")) }

    private func notFound() -> HTTPResponse { json(404, ErrorResponse(error: "Not found")) }
}
