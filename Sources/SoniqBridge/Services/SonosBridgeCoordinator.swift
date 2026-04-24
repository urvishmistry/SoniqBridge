import Foundation

/// Translates Music.app state changes into Sonos API commands.
/// Tries LocalSonosAPI first; falls back to CloudSonosAPI when enabled and reachable.
@MainActor
final class SonosBridgeCoordinator {
    var onStatusChange: ((BridgeStatus) -> Void)?
    var useCloudFallback: Bool

    private let localAPI = LocalSonosAPI()
    private let cloudAPI: CloudSonosAPI
    private var targetGroup: SonosGroup?
    private var lastMirroredTrack: MusicTrack?
    private var lastMirroredState: PlayerState?
    private var snPollingTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?

    init(oauth2Service: OAuth2Service, useCloudFallback: Bool) {
        self.cloudAPI = CloudSonosAPI(oauth2Service: oauth2Service)
        self.useCloudFallback = useCloudFallback
    }

    func setTargetGroup(_ group: SonosGroup?) {
        targetGroup = group
        lastMirroredTrack = nil
        lastMirroredState = nil
        loadTask?.cancel()
        snPollingTask?.cancel()
        guard let group else { return }
        startSNPolling(for: group)
    }

    func handleStateChange(track: MusicTrack?, state: PlayerState) async {
        guard let group = targetGroup else {
            onStatusChange?(.idle)
            return
        }

        if state == .stopped {
            try? await execute(group: group) { api in try await api.pause(group: group) }
            lastMirroredState = .stopped
            return
        }

        if let track, track != lastMirroredTrack {
            await loadTrack(track, in: group)
            return
        }

        if let last = lastMirroredState, state != last {
            await syncPlayState(state, in: group)
        }
    }

    // MARK: Private

    private func loadTrack(_ track: MusicTrack, in group: SonosGroup) async {
        // Cancel any in-progress sn scan for the previous track and stop sn polling
        // (polling must not cache URIs we set during the scan).
        loadTask?.cancel()
        snPollingTask?.cancel()

        let t = Task {
            let catalogID = track.catalogID ?? ""
            do {
                try await self.execute(group: group) { api in
                    try await api.searchAndPlay(group: group, trackName: track.name, artist: track.artist, catalogID: catalogID)
                }
                guard !Task.isCancelled else { return }
                self.lastMirroredTrack = track
                self.lastMirroredState = .playing
                self.onStatusChange?(.mirroring(roomName: group.name))
            } catch is CancellationError {
                // Superseded by a newer track request — nothing to do.
            } catch {
                guard !Task.isCancelled else { return }
                print("[SoniqBridge] loadTrack failed:", error.localizedDescription)
                self.handleError(error, group: group)
            }
        }
        loadTask = t
        await t.value

        // Restart sn polling now that the scan is done (if sn still unknown).
        if Defaults.appleMusicSN == nil {
            startSNPolling(for: group)
        }
    }

    private func startSNPolling(for group: SonosGroup) {
        snPollingTask?.cancel()
        snPollingTask = Task {
            while !Task.isCancelled && Defaults.appleMusicSN == nil {
                let client = SonosUPnPClient(device: group.coordinator)
                if let sn = await client.captureAppleMusicSN() {
                    print("[SoniqBridge] Apple Music sn captured:", sn)
                    Defaults.appleMusicSN = sn
                    return
                }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func syncPlayState(_ state: PlayerState, in group: SonosGroup) async {
        do {
            switch state {
            case .playing:
                try await execute(group: group) { api in try await api.play(group: group) }
            case .paused, .stopped:
                try await execute(group: group) { api in try await api.pause(group: group) }
            }
            lastMirroredState = state
        } catch {
            handleError(error, group: group)
        }
    }

    private func execute(group: SonosGroup, _ operation: (any SonosAPI) async throws -> Void) async throws {
        do {
            try await operation(localAPI)
        } catch {
            guard useCloudFallback else { throw error }
            guard await cloudAPI.isReachable(group: group) else {
                onStatusChange?(.cloudAuthRequired)
                throw error
            }
            try await operation(cloudAPI)
        }
    }

    private func handleError(_ error: Error, group: SonosGroup) {
        if let syncErr = error as? SyncError {
            onStatusChange?(.error(syncErr))
        } else if let sonosErr = error as? SonosError {
            switch sonosErr {
            case .appleMusicNotLinked:
                onStatusChange?(.error(.appleMusicNotLinked))
            case .trackNotFound(let name):
                onStatusChange?(.error(.localUnavailable("'\(name)' not found in Apple Music on Sonos")))
            case .upnpError(let msg):
                onStatusChange?(.error(.localUnavailable(msg)))
            }
        } else {
            onStatusChange?(.error(.localUnavailable(error.localizedDescription)))
        }
    }
}
