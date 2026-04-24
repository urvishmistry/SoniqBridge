import Foundation

struct MusicTrack: Equatable, Sendable {
    let name: String
    let artist: String
    let album: String
    let storeURL: URL?
    var catalogID: String?

    // x-sonos-http:track%3A{catalogID}.mp4?sid=204&flags=8232&sn=2
    // flags=8232 requests Dolby Atmos; 8224 for standard AAC.
    // sid=204 is Sonos's Apple Music service identifier.
    var sonosAppleMusicURI: String? {
        guard let id = catalogID else { return nil }
        return "x-sonos-http:track%3A\(id).mp4?sid=204&flags=8232&sn=2"
    }

    var isAppleMusicCatalogTrack: Bool { catalogID != nil }
}

enum PlayerState: String, Equatable, Sendable {
    case playing = "Playing"
    case paused  = "Paused"
    case stopped = "Stopped"
}
