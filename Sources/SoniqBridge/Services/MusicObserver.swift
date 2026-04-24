import Foundation

/// Observes com.apple.Music.playerInfo distributed notifications.
/// Catalog ID resolution priority:
///   1. MusicKit SystemMusicPlayer (macOS 14+) — most reliable
///   2. Store URL from notification payload
///   3. AppleScript `store url of current track`
@MainActor
final class MusicObserver: ObservableObject {
    @Published private(set) var currentTrack: MusicTrack?
    @Published private(set) var playerState: PlayerState = .stopped

    var onChange: ((MusicTrack?, PlayerState) -> Void)?

    private let scriptBridge = AppleScriptBridge()
    private let musicKitBridge = MusicKitBridge()
    private var observer: NSObjectProtocol?

    func startObserving() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Log all keys so catalog ID issues can be diagnosed in Console.app
            #if DEBUG
            print("[SoniqBridge] Music notification keys:", notification.userInfo?.keys.map { "\($0)" } ?? [])
            if let storeURL = notification.userInfo?["Store URL"] {
                print("[SoniqBridge] Store URL:", storeURL)
            }
            #endif

            let rawState     = notification.userInfo?["Player State"] as? String
            let name         = notification.userInfo?["Name"]         as? String
            let artist       = notification.userInfo?["Artist"]       as? String ?? ""
            let album        = notification.userInfo?["Album"]        as? String ?? ""
            let storeURLStr  = notification.userInfo?["Store URL"]    as? String
            Task { @MainActor [weak self] in
                await self?.handle(rawState: rawState, name: name, artist: artist,
                                   album: album, storeURLString: storeURLStr)
            }
        }
    }

    func stopObserving() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observer = nil
    }

    // MARK: Private

    private func handle(rawState: String?, name: String?, artist: String,
                        album: String, storeURLString: String?) async {
        let newState = PlayerState(rawValue: rawState ?? "Stopped") ?? .stopped

        if newState == .stopped {
            currentTrack = nil
            playerState = .stopped
            onChange?(nil, .stopped)
            return
        }

        // If notification gave us no track name, try AppleScript for full info
        guard let name, !name.isEmpty else {
            playerState = newState
            onChange?(currentTrack, newState)
            return
        }

        var track = MusicTrack(
            name: name,
            artist: artist,
            album: album,
            storeURL: storeURLString.flatMap { URL(string: $0) }
        )

        // 1. Parse catalog ID from notification Store URL
        if let storeURL = track.storeURL {
            track.catalogID = StoreURLParser.extractCatalogID(from: storeURL)
        }

        // 2. iTunes Search API — free, no auth, works for all storefronts
        if track.catalogID == nil {
            track.catalogID = await musicKitBridge.fetchCatalogID(for: name, artist: artist)
            #if DEBUG
            print("[SoniqBridge] iTunes search catalogID:", track.catalogID ?? "nil")
            #endif
        }

        // 3. AppleScript fallback
        if track.catalogID == nil {
            if let fallbackURL = await scriptBridge.fetchCurrentStoreURL() {
                track.catalogID = StoreURLParser.extractCatalogID(from: fallbackURL)
                #if DEBUG
                print("[SoniqBridge] AppleScript storeURL:", fallbackURL, "→ catalogID:", track.catalogID ?? "nil")
                #endif
            }
        }

        let trackChanged = track != currentTrack
        let stateChanged = newState != playerState
        currentTrack = track
        playerState = newState

        if trackChanged || stateChanged {
            onChange?(track, newState)
        }
    }
}
