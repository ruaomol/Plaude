import Foundation
import MusicKit

enum PiriMusicKitJapanese {
    enum SelectionError: LocalizedError {
        case noAvailableSongs
        case noSongsOutsideLibrary
        case libraryCheckUnavailable

        var errorDescription: String? {
            switch self {
            case .noAvailableSongs: "当前 Apple Music 曲库里没有找到合适的日语歌。"
            case .noSongsOutsideLibrary: "找到的日语歌都已在资料库里。"
            case .libraryCheckUnavailable: "暂时无法核对 Apple Music 资料库。"
            }
        }
    }

    // Apple Music editorial playlists: Today's Hits: Japan (Domestic), then New in J-Pop.
    // The catalog request resolves each ID in the listener's storefront, not Japan's storefront.
    static let playlistIDs = [
        "pl.2f5fcebf9ad247098e445d27011aecc4",
        "pl.32a7205ba49f4543b37e53477015dfed"
    ]

    static func select() async throws -> Song {
        async let storefront = MusicDataRequest.currentCountryCode
        var sawPlayableSong = false
        var sawUncheckedSong = false
        var checkedIDs = Set<MusicItemID>()

        for id in playlistIDs {
            try Task.checkCancellation()
            let playlistID = MusicItemID(id)
            var request = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: playlistID)
            request.properties = [.tracks]
            let response = try await request.response()
            let songs = response.items.first?.tracks?.compactMap { track -> Song? in
                guard case .song(let song) = track,
                      song.playParameters != nil,
                      song.hasLyrics,
                      hasKana(song.title) || (song.albumTitle.map(hasKana) ?? false),
                      checkedIDs.insert(song.id).inserted else { return nil }
                return song
            } ?? []
            guard !songs.isEmpty else { continue }
            sawPlayableSong = true

            let membership = try await libraryMembership(for: songs, storefront: storefront)
            for song in songs.shuffled() {
                try Task.checkCancellation()
                switch membership[song.id] {
                case false?:
                    if try await !isInMusicLibrary(song) { return song }
                case true?:
                    continue
                case nil:
                    sawUncheckedSong = true
                }
            }
        }

        if sawUncheckedSong { throw SelectionError.libraryCheckUnavailable }
        throw sawPlayableSong ? SelectionError.noSongsOutsideLibrary : SelectionError.noAvailableSongs
    }

    private static func libraryMembership(for songs: [Song], storefront: String) async throws -> [MusicItemID: Bool] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.music.apple.com"
        components.path = "/v1/catalog/\(storefront)/songs"
        components.queryItems = [
            URLQueryItem(name: "ids", value: songs.map(\.id.rawValue).joined(separator: ",")),
            URLQueryItem(name: "include", value: "library")
        ]
        guard let url = components.url else { throw SelectionError.libraryCheckUnavailable }
        // MusicKit automatically decorates Apple Music API requests with the account's tokens.
        let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        return try decodeLibraryMembership(response.data)
    }

    static func decodeLibraryMembership(_ data: Data) throws -> [MusicItemID: Bool] {
        let response = try JSONDecoder().decode(CatalogSongs.self, from: data)
        var membership: [MusicItemID: Bool] = [:]
        for song in response.data {
            // Missing relationship data conveys no answer about library membership.
            guard let entries = song.relationships?.library?.data else { continue }
            let id = MusicItemID(song.id)
            membership[id] = (membership[id] ?? false) || !entries.isEmpty
        }
        return membership
    }

    private static func isInMusicLibrary(_ song: Song) async throws -> Bool {
        var request = MusicLibraryRequest<Song>()
        request.filter(matching: \.title, equalTo: song.title)
        request.filter(matching: \.artistName, equalTo: song.artistName)
        request.limit = 1
        return try await !request.response().items.isEmpty
    }

    static func hasKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3041...0x3096).contains(scalar.value) || (0x30A1...0x30FA).contains(scalar.value)
        }
    }

    private struct CatalogSongs: Decodable {
        struct Item: Decodable {
            struct Relationships: Decodable {
                struct Library: Decodable {
                    struct Entry: Decodable { let id: String }
                    let data: [Entry]?
                }

                let library: Library?
            }

            let id: String
            let relationships: Relationships?
        }

        let data: [Item]
    }
}
