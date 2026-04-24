import Foundation

/// Resolves Apple Music catalog IDs using the iTunes Search API.
/// Free, requires no auth, no entitlements, and works for all storefronts.
/// The trackId returned by the iTunes API is identical to the Apple Music catalog ID.
actor MusicKitBridge {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest  = 8
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    func fetchCatalogID(for trackName: String, artist: String) async -> String? {
        // Try exact search first, then artist-only fallback
        if let id = await search(term: "\(trackName) \(artist)") { return id }
        if let id = await search(term: trackName, artistHint: artist) { return id }
        return nil
    }

    private func search(term: String, artistHint: String? = nil) async -> String? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            .init(name: "term",   value: term),
            .init(name: "media",  value: "music"),
            .init(name: "entity", value: "song"),
            .init(name: "limit",  value: "10"),
        ]
        guard let url = comps.url,
              let (data, _) = try? await Self.session.data(from: url),
              let json = try? JSONDecoder().decode(SearchResponse.self, from: data)
        else { return nil }

        let nameLC   = term.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        let artistLC = artistHint?.lowercased() ?? ""

        // Prefer exact title + artist match
        for result in json.results {
            let titleMatch  = result.trackName.lowercased().hasPrefix(nameLC)
            let artistMatch = artistLC.isEmpty ||
                              result.artistName.lowercased().contains(artistLC) ||
                              artistLC.contains(result.artistName.lowercased())
            if titleMatch && artistMatch {
                return String(result.trackId)
            }
        }
        // Fall back to first result
        return json.results.first.map { String($0.trackId) }
    }
}

// MARK: - Decodable response types

private struct SearchResponse: Decodable {
    let results: [SearchResult]
}

private struct SearchResult: Decodable {
    let trackId: Int
    let trackName: String
    let artistName: String
}
