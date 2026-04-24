import Foundation

enum StoreURLParser {
    /// Extracts the Apple Music catalog track ID from a Store URL.
    ///
    /// Two URL variants:
    ///   Track in album: …/album/{name}/{albumID}?i={trackID}  → returns trackID
    ///   Standalone:     …/album/{name}/{trackID}              → returns trackID (last path component)
    static func extractCatalogID(from url: URL) -> String? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)

        // Prefer ?i= query param (track inside album)
        if let trackID = components?.queryItems?.first(where: { $0.name == "i" })?.value,
           !trackID.isEmpty {
            return trackID
        }

        // Fall back to last path component (standalone track / album)
        let last = url.lastPathComponent
        guard !last.isEmpty, last.allSatisfy({ $0.isNumber }) else { return nil }
        return last
    }

    static func extractCatalogID(from urlString: String) -> String? {
        URL(string: urlString).flatMap { extractCatalogID(from: $0) }
    }
}
