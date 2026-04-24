import Foundation

/// Sonos Cloud API v2 implementation of SonosAPI.
/// Used as fallback when local LAN is unreachable.
final class CloudSonosAPI: SonosAPI {
    private let oauth2Service: OAuth2Service
    private static let baseURL = "https://api.ws.sonos.com/control/api/v2"

    init(oauth2Service: OAuth2Service) {
        self.oauth2Service = oauth2Service
    }

    func play(group: SonosGroup) async throws {
        try await post(path: "/groups/\(group.id)/playback/play", body: EmptyBody())
    }

    func pause(group: SonosGroup) async throws {
        try await post(path: "/groups/\(group.id)/playback/pause", body: EmptyBody())
    }

    func next(group: SonosGroup) async throws {
        try await post(path: "/groups/\(group.id)/playback/skipToNextTrack", body: EmptyBody())
    }

    func previous(group: SonosGroup) async throws {
        try await post(path: "/groups/\(group.id)/playback/skipToPreviousTrack", body: EmptyBody())
    }

    func searchAndPlay(group: SonosGroup, trackName: String, artist: String, catalogID: String) async throws {
        throw SyncError.cloudUnavailable(0)
    }

    func isReachable(group: SonosGroup) async -> Bool {
        guard let token = try? await oauth2Service.validToken() else { return false }
        guard let url = URL(string: "\(Self.baseURL)/groups") else { return false }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 5
        guard let (_, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200...299).contains(http.statusCode)
    }

    // MARK: Private

    private func post(path: String, body: some Encodable) async throws {
        let token = try await oauth2Service.validToken()
        guard let url = URL(string: "\(Self.baseURL)\(path)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        req.timeoutInterval = 10

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            _ = String(data: data, encoding: .utf8) ?? ""
            throw SyncError.cloudUnavailable(code)
        }
    }

}

private struct EmptyBody: Encodable {}
