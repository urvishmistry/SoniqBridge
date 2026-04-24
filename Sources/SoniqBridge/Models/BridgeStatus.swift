import Foundation

enum BridgeStatus: Equatable, Sendable {
    case idle
    case waitingForRoom
    case mirroring(roomName: String)
    case error(SyncError)
    case cloudAuthRequired
}

enum SyncError: Error, Equatable, Sendable {
    case noRoomSelected
    case localUnavailable(String)
    case cloudUnavailable(Int)
    case catalogIDMissing
    case notAppleMusicTrack
    case appleMusicNotLinked     // Apple Music not linked in the Sonos app
}

extension BridgeStatus {
    var displayText: String {
        switch self {
        case .idle:                    return "Select a room to mirror"
        case .waitingForRoom:          return "Waiting for playback…"
        case .mirroring(let room):     return "Mirroring to \(room)"
        case .cloudAuthRequired:       return "Sign in to Sonos Cloud"
        case .error(let err):
            switch err {
            case .appleMusicNotLinked:
                return "Link Apple Music in the Sonos app first"
            case .catalogIDMissing:
                return "Couldn't get Apple Music track ID"
            case .notAppleMusicTrack:
                return "Track not in Apple Music catalog"
            case .localUnavailable(let msg):
                return "Sonos error: \(msg)"
            case .cloudUnavailable(let code):
                return "Cloud error (\(code))"
            case .noRoomSelected:
                return "No room selected"
            }
        }
    }

    var isError: Bool {
        if case .error = self { return true }
        if case .cloudAuthRequired = self { return true }
        return false
    }
}
