import Foundation

protocol SonosAPI: Sendable {
    func play(group: SonosGroup) async throws
    func pause(group: SonosGroup) async throws
    func next(group: SonosGroup) async throws
    func previous(group: SonosGroup) async throws
    func searchAndPlay(group: SonosGroup, trackName: String, artist: String, catalogID: String) async throws
    func isReachable(group: SonosGroup) async -> Bool
}
