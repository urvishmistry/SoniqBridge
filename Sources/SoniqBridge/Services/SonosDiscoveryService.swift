import Foundation
import Network

/// Discovers Sonos devices via Bonjour (_sonos._tcp) with SSDP as fallback.
/// Publishes [SonosGroup] after fetching group topology from the first discovered device.
@MainActor
final class SonosDiscoveryService: ObservableObject {
    @Published private(set) var groups: [SonosGroup] = []
    @Published private(set) var isScanning = false

    private var resolver: NetServiceResolver?
    private var fetchTasks: [String: Task<Void, Never>] = [:]
    private var topologyTask: Task<Void, Never>?
    private var discoveredDevices: [SonosDevice] = []

    // HTTP/1.1 only — Sonos port 1400 rejects HTTP/2 negotiation
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest  = 5
        cfg.timeoutIntervalForResource = 10
        cfg.httpAdditionalHeaders = ["Connection": "close", "User-Agent": "SoniqBridge/1.0"]
        return URLSession(configuration: cfg)
    }()

    func startDiscovery() async {
        isScanning = true
        startBonjour()
    }

    /// Queries http://{ip}:1400/status/accounts and returns the SerialNum of the
    /// Apple Music account. Apple Music service type = 52231 (204 × 256 + 7).
    /// Returns nil when Apple Music is not linked in the Sonos app.
    func fetchAppleMusicServiceSlot(from device: SonosDevice) async -> Int? {
        guard let url = URL(string: "http://\(device.ipAddress):\(device.port)/status/accounts") else {
            return nil
        }
        guard let (data, _) = try? await Self.session.data(from: url),
              let xml = String(data: data, encoding: .utf8)
        else { return nil }

        // Collect all non-deleted accounts for diagnostics
        var allTypes: [(type: String, serial: String)] = []
        var search = xml.startIndex..<xml.endIndex
        while let tagStart = xml.range(of: "<Account ", range: search),
              let tagEnd   = xml.range(of: ">", range: tagStart.upperBound..<xml.endIndex) {
            let tag       = String(xml[tagStart.lowerBound..<tagEnd.upperBound])
            let isDeleted = extractAttr(from: tag, attribute: "Deleted") == "1"
            let typeStr   = extractAttr(from: tag, attribute: "Type")      ?? "?"
            let serialStr = extractAttr(from: tag, attribute: "SerialNum") ?? "0"
            if !isDeleted { allTypes.append((type: typeStr, serial: serialStr)) }
            search = tagEnd.upperBound..<xml.endIndex
        }

        print("[SoniqBridge] Sonos linked accounts on \(device.name):", allTypes.map { "type=\($0.type) sn=\($0.serial)" })

        // Apple Music service type = 52231
        if let am = allTypes.first(where: { $0.type == "52231" }), let sn = Int(am.serial) {
            return sn
        }
        return nil
    }

    func stopDiscovery() {
        isScanning = false
        resolver?.stop()
        resolver = nil
        topologyTask?.cancel()
        fetchTasks.values.forEach { $0.cancel() }
        fetchTasks.removeAll()
    }

    func refreshGroupTopology(from device: SonosDevice) async {
        guard let url = URL(string: "http://\(device.ipAddress):\(device.port)/ZoneGroupTopology/Control") else { return }
        let soapAction = "urn:schemas-upnp-org:service:ZoneGroupTopology:1#GetZoneGroupState"
        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body><u:GetZoneGroupState xmlns:u="urn:schemas-upnp-org:service:ZoneGroupTopology:1"></u:GetZoneGroupState></s:Body>
        </s:Envelope>
        """
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue(soapAction, forHTTPHeaderField: "SOAPACTION")
        request.httpBody = envelope.data(using: .utf8)

        guard let (data, _) = try? await Self.session.data(for: request),
              let xml = String(data: data, encoding: .utf8)
        else {
            rebuildGroupsFromDevices()
            return
        }
        let parsed = parseZoneGroupState(xml)
        if parsed.isEmpty {
            rebuildGroupsFromDevices()
        } else {
            groups = parsed.map { group in
                let coordinator = discoveredDevices.first(where: { $0.id == group.coordinator.id })
                               ?? group.coordinator
                let members = group.members.map { m in
                    discoveredDevices.first(where: { $0.id == m.id }) ?? m
                }
                return SonosGroup(id: group.id, name: coordinator.name,
                                  coordinator: coordinator, members: members)
            }
        }
    }

    // MARK: Private — Bonjour

    private func startBonjour() {
        let r = NetServiceResolver()
        resolver = r
        r.onIPv4Discovered = { [weak self] ip in
            Task { @MainActor [weak self] in
                guard let self, self.fetchTasks[ip] == nil,
                      let url = URL(string: "http://\(ip):1400/xml/device_description.xml")
                else { return }
                self.fetchTasks[ip] = Task { await self.fetchDescription(from: url) }
            }
        }
        r.start()
    }

    private func fetchDescription(from url: URL) async {
        guard let (data, _) = try? await Self.session.data(from: url),
              let xml = String(data: data, encoding: .utf8),
              let ip = url.host,
              let device = parseDescription(xml: xml, ip: ip, port: url.port ?? 1400)
        else { return }

        guard !discoveredDevices.contains(where: { $0.id == device.id }) else { return }
        discoveredDevices.append(device)
        scheduleTopologyRefresh()
    }

    private func parseDescription(xml: String, ip: String, port: Int) -> SonosDevice? {
        func value(_ tag: String) -> String? {
            guard let s = xml.range(of: "<\(tag)>"),
                  let e = xml.range(of: "</\(tag)>", range: s.upperBound..<xml.endIndex)
            else { return nil }
            return String(xml[s.upperBound..<e.lowerBound])
        }
        guard let udn = value("UDN") else { return nil }
        let uuid = udn.replacingOccurrences(of: "uuid:", with: "")
        return SonosDevice(
            id: uuid,
            name: value("roomName") ?? value("friendlyName") ?? "Unknown",
            modelName: value("modelName") ?? "Sonos",
            ipAddress: ip,
            port: port
        )
    }

    private func scheduleTopologyRefresh() {
        topologyTask?.cancel()
        topologyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            guard let first = self.discoveredDevices.first else { return }
            await self.refreshGroupTopology(from: first)
        }
    }

    private func rebuildGroupsFromDevices() {
        groups = discoveredDevices.map {
            SonosGroup(id: $0.id, name: $0.name, coordinator: $0, members: [])
        }
    }

    private func parseZoneGroupState(_ xml: String) -> [SonosGroup] {
        guard let encoded = extractValue(from: xml, tag: "ZoneGroupState") else { return [] }
        let zonesXML = encoded.unescapedXMLEntities

        var result: [SonosGroup] = []
        var search = zonesXML.startIndex..<zonesXML.endIndex

        while let gStart = zonesXML.range(of: "<ZoneGroup ", range: search),
              let gEnd   = zonesXML.range(of: "</ZoneGroup>", range: gStart.upperBound..<zonesXML.endIndex) {
            let groupXML      = String(zonesXML[gStart.lowerBound..<gEnd.upperBound])
            let coordinatorID = extractAttr(from: groupXML, attribute: "Coordinator") ?? ""
            let groupID       = extractAttr(from: groupXML, attribute: "ID") ?? coordinatorID

            var members: [SonosDevice] = []
            var mSearch = groupXML.startIndex..<groupXML.endIndex
            while let mStart = groupXML.range(of: "<ZoneGroupMember ", range: mSearch) {
                let mEnd = groupXML.range(of: "/>", range: mStart.upperBound..<groupXML.endIndex)
                        ?? groupXML.range(of: ">",  range: mStart.upperBound..<groupXML.endIndex)
                guard let mEnd else { break }
                let tag  = String(groupXML[mStart.lowerBound..<mEnd.upperBound])
                let uuid = extractAttr(from: tag, attribute: "UUID") ?? ""
                let zone = extractAttr(from: tag, attribute: "ZoneName") ?? "Unknown"
                let ip   = extractAttr(from: tag, attribute: "Location")
                    .flatMap { URL(string: $0)?.host } ?? ""
                members.append(SonosDevice(id: uuid, name: zone, modelName: "Sonos", ipAddress: ip, port: 1400))
                mSearch = mEnd.upperBound..<groupXML.endIndex
            }

            guard let coordinator = members.first(where: { $0.id == coordinatorID }) ?? members.first
            else { search = gEnd.upperBound..<zonesXML.endIndex; continue }

            result.append(SonosGroup(
                id: groupID,
                name: coordinator.name,
                coordinator: coordinator,
                members: members.filter { $0.id != coordinator.id }
            ))
            search = gEnd.upperBound..<zonesXML.endIndex
        }
        return result
    }
}

// MARK: - NetServiceResolver

private final class NetServiceResolver: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    var onIPv4Discovered: ((String) -> Void)?

    private let browser = NetServiceBrowser()
    private var services: Set<NetService> = []

    func start() {
        browser.delegate = self
        browser.schedule(in: .main, forMode: .common)
        browser.searchForServices(ofType: "_sonos._tcp.", inDomain: "local.")
    }

    func stop() {
        browser.stop()
        services.forEach { $0.stop() }
        services.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.insert(service)
        service.delegate = self
        service.schedule(in: .main, forMode: .common)
        service.resolve(withTimeout: 10)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.remove(service)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let addresses = sender.addresses else { return }
        for data in addresses {
            if let ip = Self.extractIPv4(from: data) {
                onIPv4Discovered?(ip)
                return
            }
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        services.remove(sender)
    }

    private static func extractIPv4(from data: Data) -> String? {
        data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            let family = base.load(as: sockaddr.self).sa_family
            guard family == sa_family_t(AF_INET) else { return nil }
            let sin = base.load(as: sockaddr_in.self)
            var addr = sin.sin_addr
            var buffer = [UInt8](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
