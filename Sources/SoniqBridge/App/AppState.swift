import AppKit
import Combine

@MainActor
final class AppState: ObservableObject {
    // MARK: Published state

    @Published private(set) var discoveredGroups: [SonosGroup] = []
    @Published var selectedGroup: SonosGroup? {
        didSet { coordinator.setTargetGroup(selectedGroup) }
    }
    @Published private(set) var currentTrack: MusicTrack?
    @Published private(set) var playerState: PlayerState = .stopped
    @Published private(set) var bridgeStatus: BridgeStatus = .idle
    @Published private(set) var isDiscovering = false
    @Published var useCloudAPIFallback: Bool = Defaults.useCloudAPIFallback {
        didSet {
            Defaults.useCloudAPIFallback = useCloudAPIFallback
            coordinator.useCloudFallback = useCloudAPIFallback
        }
    }
    @Published private(set) var isCloudAuthenticated = false

    // MARK: Services

    let discoveryService = SonosDiscoveryService()
    let musicObserver = MusicObserver()
    private let oauth2Service = OAuth2Service()
    private lazy var coordinator = SonosBridgeCoordinator(
        oauth2Service: oauth2Service,
        useCloudFallback: Defaults.useCloudAPIFallback
    )

    private var cancellables = Set<AnyCancellable>()

    // MARK: Init

    init() {
        wireBindings()
        restoreSelectedGroup()

        Task {
            isDiscovering = true
            await discoveryService.startDiscovery()
            isDiscovering = false
        }
        musicObserver.startObserving()

        // Handle OAuth callback notifications from AppDelegate
        NotificationCenter.default.publisher(for: .oauthCallback)
            .compactMap { $0.object as? URL }
            .sink { [weak self] url in Task { await self?.handleOAuthCallback(url: url) } }
            .store(in: &cancellables)
    }

    // MARK: Room selection

    func selectGroup(_ group: SonosGroup) {
        selectedGroup = group
        Defaults.selectedGroupID = group.id
        updateBridgeStatus()
    }

    func rescanForDevices() {
        Task {
            isDiscovering = true
            discoveryService.stopDiscovery()
            await discoveryService.startDiscovery()
            isDiscovering = false
        }
    }

    // MARK: Cloud OAuth

    func beginOAuthFlow() {
        let url = oauth2Service.authorizationURL()
        NSWorkspace.shared.open(url)
    }

    func handleOAuthCallback(url: URL) async {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
              let verifier = oauth2Service.pendingVerifier
        else { return }
        do {
            _ = try await oauth2Service.exchangeCode(code, verifier: verifier)
            isCloudAuthenticated = true
        } catch {
            bridgeStatus = .error(.cloudUnavailable(0))
        }
    }

    func signOutCloud() {
        oauth2Service.signOut()
        isCloudAuthenticated = false
    }

    // MARK: Private

    private func wireBindings() {
        // Relay discovery changes
        discoveryService.$groups
            .receive(on: DispatchQueue.main)
            .sink { [weak self] groups in
                guard let self else { return }
                self.discoveredGroups = groups
                // Re-select if the previously selected group disappeared
                if let id = self.selectedGroup?.id,
                   let refreshed = groups.first(where: { $0.id == id }) {
                    self.selectedGroup = refreshed
                }
                self.updateBridgeStatus()
            }
            .store(in: &cancellables)

        // Relay Music.app changes → coordinator
        musicObserver.onChange = { [weak self] track, state in
            guard let self else { return }
            self.currentTrack = track
            self.playerState = state
            Task { await self.coordinator.handleStateChange(track: track, state: state) }
        }

        // Relay coordinator status → bridgeStatus
        coordinator.onStatusChange = { [weak self] status in
            self?.bridgeStatus = status
        }

        // Relay child objectWillChange so SwiftUI views update
        [discoveryService.objectWillChange.eraseToAnyPublisher(),
         musicObserver.objectWillChange.eraseToAnyPublisher()]
            .forEach { pub in
                pub.receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.objectWillChange.send() }
                    .store(in: &cancellables)
            }

        isCloudAuthenticated = oauth2Service.isAuthenticated
    }

    private func restoreSelectedGroup() {
        guard let id = Defaults.selectedGroupID else { return }
        // Will be matched once groups populate
        discoveryService.$groups
            .first(where: { !$0.isEmpty })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] groups in
                guard let self, self.selectedGroup == nil,
                      let group = groups.first(where: { $0.id == id })
                else { return }
                self.selectedGroup = group
                self.coordinator.setTargetGroup(group)
                self.updateBridgeStatus()
            }
            .store(in: &cancellables)
    }

    private func updateBridgeStatus() {
        guard let group = selectedGroup else {
            bridgeStatus = .idle
            return
        }
        if case .error = bridgeStatus { return }
        if case .cloudAuthRequired = bridgeStatus { return }
        bridgeStatus = currentTrack != nil ? .mirroring(roomName: group.name) : .waitingForRoom
    }
}
