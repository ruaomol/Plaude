import Foundation

/// Reads the catalog and library through the user's signed-in Apple Music web player.
@MainActor
enum PiriAppleMusicWebCatalog {
    private static let editorialCacheKey = "AppleMusicJapaneseEditorialCache"

    enum Command {
        case storefront
        case japaneseCohort(Editorial?, preferred: Editorial?)
        case songSearch(String, storefront: String)
        case otherSearch(String, kind: PiriAppleMusicPlayback.Kind, storefront: String)
        case relatedSongs(String, kind: PiriAppleMusicPlayback.Kind, storefront: String)
        case charts(storefront: String)

        var stage: String { arguments["operation"] as? String ?? "catalog" }

        var arguments: [String: Any] {
            switch self {
            case .storefront: ["operation": "storefront", "value": "", "region": ""]
            case .japaneseCohort(let editorial, let preferred):
                ["operation": "japaneseCohort", "value": "", "region": "",
                 "playlistIDs": PiriMusicKitJapanese.playlistIDs,
                 "cachedStorefront": editorial?.storefront ?? "",
                 "cachedSongs": editorial?.songs.map(\.bridgeValue) ?? [],
                 "preferredStorefront": preferred?.storefront ?? "",
                 "preferredSongs": preferred?.songs.map(\.bridgeValue) ?? []]
            case .songSearch(let term, let storefront): ["operation": "songSearch", "value": term, "region": storefront]
            case .otherSearch(let term, let kind, let storefront):
                ["operation": "otherSearch", "value": term, "region": storefront, "kind": kind.rawValue]
            case .relatedSongs(let id, let kind, let storefront):
                ["operation": "relatedSongs", "value": id, "region": storefront, "kind": kind.rawValue]
            case .charts(let storefront): ["operation": "charts", "value": "", "region": storefront]
            }
        }

        static let script = #"""
        if (music.isAuthorized !== true) return {error: 'sign-in'};
        const base = '/v1/catalog/' + region.toLowerCase();
        const encoded = encodeURIComponent(value);
        const load = async (path, allowsNotFound = false) => {
            const status = result => Number(result?.status ?? result?.response?.status ?? result?.errors?.[0]?.status);
            let response;
            try {
                response = await music.api.music(path);
            } catch (error) {
                if (allowsNotFound && status(error) === 404) return null;
                throw error;
            }
            if (allowsNotFound && status(response) === 404) return null;
            if (!response?.data || status(response) >= 400) throw {status: status(response)};
            return response.data;
        };
        if (operation === 'storefront') {
            const body = await load('/v1/me/storefront');
            const id = body.data?.[0]?.id;
            if (typeof id !== 'string' || !/^[a-z]{2}$/i.test(id)) throw new Error('account storefront');
            return JSON.stringify(id.toLowerCase());
        }
        const song = item => {
            const a = item.attributes;
            if (!a || typeof a.name !== 'string' || typeof a.artistName !== 'string') return null;
            const artists = item.relationships?.artists?.data;
            const artistIDs = Array.isArray(artists) ? artists.map(artist => String(artist?.id)).filter(id => /^\d+$/.test(id)) : [];
            return {id: item.id, title: a.name, artist: a.artistName, album: a.albumName,
                    hasLyrics: a.hasLyrics === true, playable: !!a.playParams, duration: a.durationInMillis / 1000,
                    artistIDs: artistIDs.length ? artistIDs : null};
        };
        const songs = items => (Array.isArray(items) ? items : []).filter(item => item?.type === 'songs').map(song).filter(Boolean);
        const librarySong = item => {
            const a = item.attributes ?? {};
            return { id: a.playParams?.catalogId, title: a.name, artist: a.artistName };
        };
        const searchLibrary = async title => {
            const body = await load('/v1/me/library/search?types=library-songs&limit=25&term=' + encodeURIComponent(title));
            if (!body.results || typeof body.results !== 'object') throw new Error('library response');
            const result = body.results['library-songs'];
            if (result?.next) throw new Error('incomplete library results');
            return (result?.data ?? []).map(librarySong);
        };
        const recentLibrary = async () => {
            const body = await load('/v1/me/library/songs?limit=50&sort=-dateAdded');
            if (!Array.isArray(body.data)) throw new Error('recent library response');
            return body.data.map(librarySong);
        };
        if (operation === 'japaneseCohort') {
            const startedAt = performance.now();
            const accountRegion = (await load('/v1/me/storefront')).data?.[0]?.id;
            if (typeof accountRegion !== 'string' || !/^[a-z]{2}$/i.test(accountRegion)) throw new Error('account storefront');
            const storefront = accountRegion.toLowerCase();
            const root = '/v1/catalog/' + storefront;
            const kana = /[\u3041-\u3096\u30A1-\u30FA]/;
            const isCandidate = item => typeof item.id === 'string' && /^\d{1,20}$/.test(item.id) &&
                item.playable && item.hasLyrics && item.duration >= 120 && kana.test(item.title + (item.album ?? ''));
            const matchingKey = text => (text ?? '').normalize('NFKD').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
            let recentPromise;
            let readFailure;
            let hadReadFailure = false;
            const checkedIDs = new Set();
            const screen = async (candidates, shouldShuffle = true) => {
                const unchecked = candidates.filter(item => !checkedIDs.has(item.id));
                for (let i = shouldShuffle ? unchecked.length - 1 : 0; i > 0; i--) {
                    const j = Math.floor(Math.random() * (i + 1));
                    [unchecked[i], unchecked[j]] = [unchecked[j], unchecked[i]];
                }
                const bounded = unchecked.slice(0, 12);
                const selected = [];
                for (let offset = 0; offset < bounded.length && selected.length < 3; offset += 5) {
                    const group = bounded.slice(offset, offset + 5);
                    group.forEach(item => checkedIDs.add(item.id));
                    const ids = encodeURIComponent(group.map(item => item.id).join(','));
                    // The first group overlaps independent requests. Later groups skip
                    // title searches for songs the relationship has already ruled out.
                    const titleChecks = offset === 0
                        ? group.map(item => searchLibrary(item.title).then(
                            matches => ({matches}), error => ({error, failed: true}))) : [];
                    const relations = await load(root + '/songs?ids=' + ids + '&include=library');
                    if (!Array.isArray(relations.data)) throw new Error('library relationship');
                    const byID = new Map(relations.data.map(item => [String(item.id), item.relationships?.library?.data]));
                    const screened = await Promise.allSettled(group.map(async (item, index) => {
                        const entries = byID.get(item.id);
                        if (!byID.has(item.id) || (Array.isArray(entries) && entries.length)) return null;
                        const sameSong = saved => String(saved.id) === item.id ||
                            (matchingKey(saved.title) === matchingKey(item.title) && matchingKey(saved.artist) === matchingKey(item.artist));
                        if (!Array.isArray(entries) && !recentPromise) recentPromise = recentLibrary();
                        const check = titleChecks[index]?.then(result => {
                            if (result.failed) throw result.error;
                            return result.matches;
                        }) ?? searchLibrary(item.title);
                        const [matches, recent] = await Promise.all([check, Array.isArray(entries) ? [] : recentPromise]);
                        return matches.some(sameSong) || recent.some(sameSong) ? null : item;
                    }));
                    for (const result of screened) {
                        if (result.status === 'fulfilled' && result.value) selected.push(result.value);
                        if (result.status === 'rejected') {
                            readFailure = result.reason;
                            hadReadFailure = true;
                        }
                    }
                }
                return selected.slice(0, 5);
            };
            const result = (selected, editorial = null, usedEditorialCache = false) => {
                if (!selected.length && hadReadFailure) throw readFailure;
                return JSON.stringify({songs: selected.slice(0, 5), storefront, checked: checkedIDs.size > 0,
                                       editorial, usedEditorialCache,
                                       elapsedMilliseconds: Math.round(performance.now() - startedAt)});
            };
            const preferred = storefront === preferredStorefront ? preferredSongs.filter(isCandidate) : [];
            const retained = await screen(preferred, false);
            if (retained.length && retained.length === preferred.length) return result(retained);
            if (storefront === cachedStorefront) {
                const cached = await screen(cachedSongs.filter(isCandidate));
                if (cached.length || retained.length) return result(retained.concat(cached), null, true);
            }
            const available = await Promise.allSettled(playlistIDs.map(id => load(root + '/playlists/' + id + '/tracks?limit=50', true)));
            const successful = available.filter(result => result.status === 'fulfilled').map(result => result.value);
            if (!successful.length) throw available[0]?.reason ?? new Error('playlist request');
            const candidates = [...new Map(successful.flatMap(item => songs(item?.data)).filter(isCandidate)
                .map(item => [item.id, item])).values()].slice(0, 60);
            return result(retained.concat(await screen(candidates)), {storefront, songs: candidates});
        }
        if (!/^[a-z]{2}$/i.test(region)) {
            throw new Error('storefront');
        }
        if (operation === 'songSearch') {
            const body = await load(base + '/search?types=songs&limit=12&term=' + encoded);
            if (!body.results || typeof body.results !== 'object') throw new Error('search response');
            return JSON.stringify(songs(body.results.songs?.data));
        }
        if (operation === 'otherSearch' && ['album', 'artist', 'playlist'].includes(kind)) {
            const type = kind + 's';
            const body = await load(base + '/search?types=' + type + '&limit=12&term=' + encoded);
            if (!body.results || typeof body.results !== 'object') throw new Error('search response');
            return JSON.stringify((body.results[type]?.data ?? []).map(item => ({
                id: item.id, title: item.attributes?.name, artist: item.attributes?.artistName ?? item.attributes?.curatorName
            })).filter(item => typeof item.title === 'string'));
        }
        if (operation === 'relatedSongs' && ['album', 'artist', 'playlist'].includes(kind)) {
            const validID = kind === 'playlist' ? /^pl\.[a-z0-9-]+$/i.test(value) : /^\d+$/.test(value);
            if (!validID) throw new Error('invalid catalog identifier');
            const suffix = kind === 'artist' ? '/view/top-songs?limit=15&include=artists' : '/tracks?limit=50';
            const body = await load(base + '/' + kind + 's/' + encoded + suffix, true);
            return JSON.stringify(songs(body?.data));
        }
        if (operation === 'charts') {
            const body = await load(base + '/charts?types=songs&limit=12');
            return JSON.stringify(songs(body.results?.songs?.[0]?.data));
        }
        throw new Error('unknown catalog operation');
        """#
    }

    struct Song: Codable {
        let id: String
        let title: String
        let artist: String
        let album: String?
        let hasLyrics: Bool
        let playable: Bool
        let duration: Double?
        var artistIDs: [String]? = nil

        var validID: Bool { !id.isEmpty && id.utf8.allSatisfy { (48...57).contains($0) } }

        var bridgeValue: [String: Any] {
            ["id": id, "title": title, "artist": artist, "album": album ?? "",
             "hasLyrics": hasLyrics, "playable": playable, "duration": duration ?? 0]
        }
    }

    struct Selection {
        let command: PiriAppleMusicWebSession.Command
        let songs: [Song]

        init(_ song: Song) {
            command = .playSong(song.id)
            songs = [song]
        }

        init(japaneseSongs: [Song]) {
            command = .playJapaneseQueue(japaneseSongs.map(\.id))
            songs = japaneseSongs
        }

        init(collectionID: String, kind: PiriAppleMusicPlayback.Kind, songs: [Song]) {
            command = .playCatalog(id: collectionID, type: kind.rawValue)
            self.songs = songs
        }
    }

    private struct CatalogItem: Decodable {
        let id: String
        let title: String
        let artist: String?

        var label: String { [title, artist].compactMap { $0 }.joined(separator: " · ") }
    }

    struct JapaneseCohort: Decodable {
        let songs: [Song]
        let storefront: String
        let checked: Bool
        let editorial: Editorial?
        let usedEditorialCache: Bool
        let elapsedMilliseconds: Int
    }

    struct Editorial: Codable {
        let storefront: String
        let songs: [Song]
    }

    private struct EditorialCache: Codable {
        let editorial: Editorial
        let savedAt: Date
    }

    enum Failure: LocalizedError {
        case noMatch, artistMismatch, ambiguous([String]), libraryUnavailable

        var logName: String {
            switch self {
            case .noMatch: "catalogNoMatch"
            case .artistMismatch: "catalogArtistMismatch"
            case .ambiguous: "catalogAmbiguous"
            case .libraryUnavailable: "catalogLibraryUnavailable"
            }
        }

        var errorDescription: String? {
            switch self {
            case .noMatch: "Apple Music 曲库没有匹配的歌曲。"
            case .artistMismatch: "Apple Music 曲库没找到由指定歌手领衔的可播放歌曲。"
            case .ambiguous(let choices): "找到多个同名结果。\n" + choices.prefix(4).joined(separator: "\n")
            case .libraryUnavailable: "暂时无法核对 Apple Music 资料库。"
            }
        }
    }

    static func japanese(in session: PiriAppleMusicWebSession, valid: @escaping @MainActor () -> Bool) async throws -> Song {
        try await japaneseCohort(in: session, valid: valid).songs[0]
    }

    static func japaneseCohort(in session: PiriAppleMusicWebSession,
                               preferred: Editorial? = nil,
                               valid: @escaping @MainActor () -> Bool) async throws -> JapaneseCohort {
        let cache = UserDefaults.standard.data(forKey: editorialCacheKey).flatMap {
            try? JSONDecoder().decode(EditorialCache.self, from: $0)
        }
        let age = cache.map { Date.now.timeIntervalSince($0.savedAt) } ?? .infinity
        let editorial = (0..<(12 * 60 * 60)).contains(age) ? cache?.editorial : nil
        let cohort: JapaneseCohort = try await read(.japaneseCohort(editorial, preferred: preferred), in: session, valid: valid)
        if let editorial = cohort.editorial, !editorial.songs.isEmpty,
           let data = try? JSONEncoder().encode(EditorialCache(editorial: editorial, savedAt: .now)) {
            UserDefaults.standard.set(data, forKey: editorialCacheKey)
        }
        guard !cohort.songs.isEmpty else {
            throw cohort.checked ? PiriMusicKitJapanese.SelectionError.noSongsOutsideLibrary : Failure.noMatch
        }
        return cohort
    }

    static func song(named query: PiriAppleMusicPlayback.LibraryQuery, in session: PiriAppleMusicWebSession,
                     valid: @escaping @MainActor () -> Bool) async throws -> Song {
        let storefront: String = try await read(.storefront, in: session, valid: valid)
        let artistTracks: [Song]
        if let artistID = verifiedArtistID(for: query.artist) {
            artistTracks = try await read(.relatedSongs(artistID, kind: .artist, storefront: storefront),
                                          in: session, valid: valid)
            if let match = try matchedSong(in: artistTracks, query: query), key(match.title) == key(query.term) { return match }
        } else {
            artistTracks = []
        }
        let artist = storefront == "cn" && verifiedArtistID(for: query.artist) != nil ? "宇多田光" : query.artist
        let term = [query.term, artist].compactMap { $0 }.joined(separator: " ")
        guard (1...160).contains(term.count) else { throw Failure.noMatch }
        let results: [Song] = try await read(.songSearch(term, storefront: storefront), in: session, valid: valid)
        if let match = try matchedSong(in: results + artistTracks, query: query) { return match }
        if artist != nil {
            let unrestricted: [Song] = try await read(.songSearch(query.term, storefront: storefront), in: session, valid: valid)
            if let match = try matchedSong(in: unrestricted, query: query) { return match }
        }
        throw Failure.noMatch
    }

    static func selection(for query: PiriAppleMusicPlayback.LibraryQuery, in session: PiriAppleMusicWebSession,
                          excludingPlayingTrack previousID: String? = nil,
                          valid: @escaping @MainActor () -> Bool) async throws -> Selection {
        if query.kind == .song { return try await Selection(song(named: query, in: session, valid: valid)) }
        let term = [query.term, query.artist].compactMap { $0 }.joined(separator: " ")
        guard (1...160).contains(term.count) else { throw Failure.noMatch }
        let storefront: String = try await read(.storefront, in: session, valid: valid)
        if query.kind == .artist, let id = verifiedArtistID(for: query.term) {
            let related: [Song] = try await read(.relatedSongs(id, kind: .artist, storefront: storefront), in: session, valid: valid)
            return try artistSelection(related, artist: query.term, artistID: id, excluding: previousID)
        }
        let items: [CatalogItem] = try await read(.otherSearch(term, kind: query.kind, storefront: storefront),
                                                   in: session, valid: valid)
        let matches = items.filter { item in
            key(item.title) == key(query.term) && (query.artist == nil || sameArtist(item.artist, query.artist))
        }
        guard let first = matches.first else { throw Failure.noMatch }
        let ambiguous = query.kind == .album ? matches.contains { key($0.artist) != key(first.artist) }
            : matches.contains { $0.id != first.id }
        if ambiguous { throw Failure.ambiguous(matches.map(\.label)) }
        let related: [Song] = try await read(.relatedSongs(first.id, kind: query.kind, storefront: storefront),
                                               in: session, valid: valid)
        if query.kind == .artist { return try artistSelection(related, artist: first.title, artistID: first.id, excluding: previousID) }
        let songs = related.filter { $0.validID && $0.playable }
        guard !songs.isEmpty else { throw Failure.noMatch }
        return Selection(collectionID: first.id, kind: query.kind, songs: songs)
    }

    private static func artistSelection(_ tracks: [Song], artist: String, artistID: String,
                                        excluding previousID: String?) throws -> Selection {
        let eligible = tracks.filter { $0.validID && $0.playable && $0.id != previousID }
        guard !eligible.isEmpty else { throw Failure.noMatch }
        let solo = eligible.first { track in
            sameArtist(track.artist, artist) && (track.artistIDs?.contains(artistID) ?? true)
        }
        let firstBilled = eligible.first { track in
            track.artistIDs?.first == artistID && matchesLeadPerformer(track.artist, expected: artist)
        }
        guard let song = solo ?? firstBilled else { throw Failure.artistMismatch }
        return Selection(song)
    }

    static func matchedSong(in songs: [Song], query: PiriAppleMusicPlayback.LibraryQuery) throws -> Song? {
        let eligible = songs.filter { song in
            song.validID && song.playable && (query.artist == nil || sameArtist(song.artist, query.artist))
        }
        let exact = eligible.filter { key($0.title) == key(query.term) }
        let candidates = exact.isEmpty ? eligible.filter {
            key($0.title.replacingOccurrences(of: remasterSuffix, with: "", options: [.regularExpression, .caseInsensitive]))
                == key(query.term)
        } : exact
        guard let first = candidates.first else { return nil }
        guard candidates.allSatisfy({ sameArtist($0.artist, first.artist) }) else {
            throw Failure.ambiguous(candidates.map { "\($0.title) · \($0.artist)" })
        }
        return first
    }

    private static let remasterSuffix = #"\s*[\(（\[]\s*(?:(?:19|20)\d{2}\s+)?remaster(?:ed)?(?:\s+(?:19|20)\d{2})?\s*[\)）\]]\s*$"#

    private static func sameArtist(_ first: String?, _ second: String?) -> Bool {
        if key(first) == key(second) { return true }
        guard let id = verifiedArtistID(for: first) else { return false }
        return verifiedArtistID(for: second) == id
    }

    static func matchesLeadPerformer(_ credit: String?, expected: String) -> Bool {
        guard let credit, !key(credit).isEmpty, !key(expected).isEmpty else { return false }
        if sameArtist(credit, expected) { return true }
        let boundaries = #"\s+(?:feat\.?|ft\.?|featuring|with|and|&|×|x)\s+|\s*[,、／]\s*"#
        guard let range = credit.range(of: boundaries, options: [.regularExpression, .caseInsensitive]) else { return false }
        return sameArtist(String(credit[..<range.lowerBound]), expected)
    }

    // Apple Music uses the same artist ID for these names across its storefronts.
    static func verifiedArtistID(for name: String?) -> String? {
        switch key(name) {
        case "utada", "hikaruutada", "utadahikaru", "宇多田光", "宇多田ヒカル", "宇多田ひかる", "うただひかる": "18756224"
        default: nil
        }
    }

    static func featured(in session: PiriAppleMusicWebSession, valid: @escaping @MainActor () -> Bool) async throws -> Selection {
        let storefront: String = try await read(.storefront, in: session, valid: valid)
        let songs: [Song] = try await read(.charts(storefront: storefront), in: session, valid: valid)
        guard let song = songs.first(where: { $0.validID && $0.playable && ($0.duration ?? 0) > 60 }) else {
            throw Failure.noMatch
        }
        return Selection(song)
    }

    private static func read<T: Decodable>(_ command: Command, in session: PiriAppleMusicWebSession,
                                            valid: @escaping @MainActor () -> Bool) async throws -> T {
        let data = try await session.execute(.catalog(command), valid: valid)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func key(_ value: String?) -> String {
        (value ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }
}
