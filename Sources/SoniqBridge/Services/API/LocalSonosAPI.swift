import Foundation

struct LocalSonosAPI: SonosAPI {
    func play(group: SonosGroup) async throws {
        try await client(for: group).play()
    }
    func pause(group: SonosGroup) async throws {
        try await client(for: group).pause()
    }
    func next(group: SonosGroup) async throws {
        try await client(for: group).next()
    }
    func previous(group: SonosGroup) async throws {
        try await client(for: group).previous()
    }

    /// Search Apple Music through Sonos's own ContentDirectory, get back the Sonos-generated
    /// URI + metadata (with correct auth token), then play. This bypasses all manual DIDL
    /// and SA_RINCON token construction entirely.
    func loadAppleMusicTrack(group: SonosGroup, uri: String, didlMetadata: String) async throws {
        // uri/didlMetadata parameters are ignored here — we search via ContentDirectory instead.
        // The coordinator passes catalogID as the uri for us to extract the query.
        // See SonosBridgeCoordinator which calls searchAndPlay directly.
        try await client(for: group).playNow(uri: uri, metadata: didlMetadata)
    }

    func searchAndPlay(group: SonosGroup, trackName: String, artist: String, catalogID: String) async throws {
        try await client(for: group).searchAndPlayAppleMusic(trackName: trackName, artist: artist, catalogID: catalogID)
    }

    func isReachable(group: SonosGroup) async -> Bool {
        guard let url = URL(string: "http://\(group.coordinator.ipAddress):\(group.coordinator.port)/status") else {
            return false
        }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 3
        guard let (_, response) = try? await SonosUPnPClient.session.data(for: req),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200...499).contains(http.statusCode)
    }

    private func client(for group: SonosGroup) -> SonosUPnPClient {
        SonosUPnPClient(device: group.coordinator)
    }
}

// MARK: - UPnP/SOAP Engine

final class SonosUPnPClient: Sendable {
    let device: SonosDevice

    init(device: SonosDevice) {
        self.device = device
    }

    // HTTP/1.1 only — Sonos port 1400 rejects HTTP/2 negotiation
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest  = 5
        cfg.timeoutIntervalForResource = 10
        cfg.httpAdditionalHeaders = ["Connection": "close", "User-Agent": "SoniqBridge/1.0"]
        return URLSession(configuration: cfg)
    }()

    // MARK: Transport Controls

    func play() async throws {
        try await invokeAVTransport(action: "Play", body: "<InstanceID>0</InstanceID><Speed>1</Speed>")
    }
    func pause() async throws {
        try await invokeAVTransport(action: "Pause", body: "<InstanceID>0</InstanceID>")
    }
    func next() async throws {
        try await invokeAVTransport(action: "Next", body: "<InstanceID>0</InstanceID>")
    }
    func previous() async throws {
        try await invokeAVTransport(action: "Previous", body: "<InstanceID>0</InstanceID>")
    }

    func playNow(uri: String, metadata: String) async throws {
        let body = "<InstanceID>0</InstanceID>" +
                   "<CurrentURI>\(uri.escapedXMLEntities)</CurrentURI>" +
                   "<CurrentURIMetaData>\(metadata.escapedXMLEntities)</CurrentURIMetaData>"
        try await invokeAVTransport(action: "SetAVTransportURI", body: body)
        try await play()
    }

    // MARK: Apple Music via ContentDirectory Search

    /// Play Apple Music by searching Sonos ContentDirectory, or constructing URI directly.
    /// ContentDirectory capability is cached after first attempt — on S2 firmware it always fails,
    /// so subsequent calls skip straight to the sn scan.
    func searchAndPlayAppleMusic(trackName: String, artist: String, catalogID: String) async throws {
        // Skip ContentDirectory dance on devices where it's known to fail (S2 firmware).
        if Defaults.contentDirectorySupported != false {
            guard let service = try await findAppleMusicService() else {
                throw SonosError.appleMusicNotLinked
            }

            var result = try? await searchAppleMusic(service: service, trackName: trackName, artist: artist)
            if result == nil {
                result = try? await searchAppleMusic(service: service, trackName: trackName, artist: "")
            }

            if let track = result {
                print("[SoniqBridge] Playing via ContentDirectory: \(track.name)")
                try await playNow(uri: track.uri, metadata: track.metadata)
                return
            }
            // ContentDirectory didn't work — mark as unsupported so we skip it next time.
            Defaults.contentDirectorySupported = false
        }

        print("[SoniqBridge] Using direct URI for catalogID=\(catalogID)")
        try await playAppleMusicByID(catalogID: catalogID, trackName: trackName, artist: artist)
    }

    private func playAppleMusicByID(catalogID: String, trackName: String, artist: String) async throws {
        // Strategy 1: Cached sn, no SA_RINCON desc — fast path on S2 firmware.
        // URI format matches what the Sonos app uses: song%3a (not track%3A), flags=0.
        if let cachedSN = Defaults.appleMusicSN {
            let uri = appleMusicURI(catalogID: catalogID, sn: cachedSN)
            let didl = buildAppleMusicDIDL(catalogID: catalogID, trackName: trackName, artist: artist, uri: uri, includeDesc: false)
            print("[SoniqBridge] Trying cached sn=\(cachedSN)")
            if (try? await playNow(uri: uri, metadata: didl)) != nil, try await isTransportPlaying() {
                print("[SoniqBridge] ✓ sn=\(cachedSN) confirmed playing")
                return
            }
            print("[SoniqBridge] sn=\(cachedSN) not playing — clearing cached sn")
            Defaults.appleMusicSN = nil
        }

        // Strategy 2: Scan sn=0-15 to discover the linked account slot.
        for slot in 0...15 {
            try Task.checkCancellation()
            let uri = appleMusicURI(catalogID: catalogID, sn: slot)
            let didl = buildAppleMusicDIDL(catalogID: catalogID, trackName: trackName, artist: artist, uri: uri, includeDesc: false)
            print("[SoniqBridge] Scanning sn=\(slot)")
            guard (try? await playNow(uri: uri, metadata: didl)) != nil else { continue }
            if try await isTransportPlaying() {
                print("[SoniqBridge] ✓ sn=\(slot) confirmed playing — caching")
                Defaults.appleMusicSN = slot
                return
            }
        }
        throw SonosError.trackNotFound(trackName)
    }

    /// Builds the Apple Music streaming URI in the format the Sonos app uses on S2 firmware.
    /// Using song%3a (not track%3A) and flags=0 matches observed Sonos app behaviour.
    private func appleMusicURI(catalogID: String, sn: Int) -> String {
        // Matches the exact URI format the Sonos app uses for Apple Music on S2 firmware.
        "x-sonos-http:song%3a\(catalogID).unknown?sid=204&flags=0&sn=\(sn)"
    }

    /// Polls GetTransportInfo until the state is stable (PLAYING or STOPPED), up to ~4 seconds.
    /// Throws CancellationError if the enclosing Task is cancelled during the wait.
    private func isTransportPlaying() async throws -> Bool {
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(1000))
            guard let xml = try? await invokeAVTransport(action: "GetTransportInfo",
                                                         body: "<InstanceID>0</InstanceID>") else { return false }
            let state = extractValue(from: xml, tag: "CurrentTransportState") ?? ""
            print("[SoniqBridge] Transport state:", state)
            switch state {
            case "PLAYING":           return true
            case "STOPPED", "PAUSED_PLAYBACK": return false
            default: break  // TRANSITIONING — keep polling
            }
        }
        return false  // timed out
    }

    private func buildAppleMusicDIDL(catalogID: String, trackName: String, artist: String, uri: String, includeDesc: Bool) -> String {
        let escapedTitle = trackName.escapedXMLEntities
        let escapedArtist = artist.escapedXMLEntities
        let escapedURI = uri.escapedXMLEntities
        let sn = Defaults.appleMusicSN ?? 0
        let desc = includeDesc ? """
            <desc id="cdudn" nameSpace="urn:schemas-rinconnetworks-com:metadata-1-0/">SA_RINCON52231_X_#Svc52231-\(sn)-Token</desc>
            """ : ""
        return """
        <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">
        <item id="00032020\(catalogID)" parentID="00020000catalog" restricted="true">
        <dc:title>\(escapedTitle)</dc:title><dc:creator>\(escapedArtist)</dc:creator>
        <upnp:class>object.item.audioItem.musicTrack</upnp:class>
        <res protocolInfo="sonos.com-http:*:audio/mp4:*">\(escapedURI)</res>
        \(desc)
        </item></DIDL-Lite>
        """
    }

    /// Returns the Apple Music sn from AVTransport only when Sonos is actively PLAYING.
    /// A PLAYING state during polling means the Sonos app (or a verified SoniqBridge play) set the URI —
    /// not our sn scan, which cycles through STOPPED states quickly.
    func captureAppleMusicSN() async -> Int? {
        guard let stateXML = try? await invokeAVTransport(action: "GetTransportInfo",
                                                          body: "<InstanceID>0</InstanceID>"),
              extractValue(from: stateXML, tag: "CurrentTransportState") == "PLAYING"
        else { return nil }
        guard let posXML = try? await invokeAVTransport(action: "GetPositionInfo",
                                                        body: "<InstanceID>0</InstanceID>") else { return nil }
        let raw = extractValue(from: posXML, tag: "TrackURI") ?? ""
        let uri = raw.unescapedXMLEntities
        guard uri.contains("sid=204") else { return nil }
        print("[SoniqBridge] Captured Apple Music URI from transport:", uri.prefix(120))
        if let r = uri.range(of: "&sn=") {
            let snStr = String(uri[r.upperBound...].prefix(while: { $0.isNumber }))
            if let sn = Int(snStr) { return sn }
        }
        return nil
    }

    // MARK: ContentDirectory Diagnostics

    func logContentDirectoryCapabilities() async {
        if let xml = try? await invokeContentDirectory(action: "GetSearchCapabilities", body: "") {
            print("[SoniqBridge] GetSearchCapabilities:", extractValue(from: xml, tag: "SearchCaps") ?? xml.prefix(200))
        }
        if let xml = try? await invokeContentDirectory(action: "GetSortCapabilities", body: "") {
            print("[SoniqBridge] GetSortCapabilities:", extractValue(from: xml, tag: "SortCaps") ?? xml.prefix(200))
        }
    }

    // MARK: Music Service Discovery

    func findAppleMusicService() async throws -> LinkedMusicService? {
        let services = try await getLinkedServices()
        print("[SoniqBridge] Linked Sonos services:", services.map { "\($0.name) (id=\($0.id))" })
        return services.first { $0.name.lowercased().contains("apple") }
    }

    func getLinkedServices() async throws -> [LinkedMusicService] {
        let xml = try await invokeMusicServices(action: "ListAvailableServices", body: "")

        let listXML = (extractValue(from: xml, tag: "AvailableServiceDescriptorList") ?? "")
                          .unescapedXMLEntities

        // Parse all services from the descriptor list.
        var allServices: [LinkedMusicService] = []
        var seen: Set<String> = []
        var s = listXML.startIndex..<listXML.endIndex
        while let start = listXML.range(of: "<Service ", range: s) {
            guard let tagEnd = listXML.range(of: ">", range: start.upperBound..<listXML.endIndex) else { break }
            let tag  = String(listXML[start.lowerBound..<tagEnd.upperBound])
            let id   = extractAttr(from: tag, attribute: "Id")   ?? ""
            let name = extractAttr(from: tag, attribute: "Name") ?? ""
            if !id.isEmpty && !name.isEmpty && seen.insert(id).inserted {
                allServices.append(LinkedMusicService(id: id, name: name))
            }
            s = tagEnd.upperBound..<listXML.endIndex
        }

        print("[SoniqBridge] Available Sonos services:", allServices.map { "\($0.name) (id=\($0.id))" })

        // Try to cross-reference with enrolled accounts for accuracy.
        // If /status/accounts is unreachable or returns unexpected XML, fall back
        // to name-based matching so Apple Music is still found.
        let enrolledTypes = (try? await fetchEnrolledAccountTypes()) ?? []
        if !enrolledTypes.isEmpty {
            let enrolled = allServices.filter { svc in
                guard let idInt = Int(svc.id) else { return false }
                return enrolledTypes.contains(idInt * 256 + 7)
            }
            if !enrolled.isEmpty { return enrolled }
        }

        // Fallback: return services whose name contains "apple".
        // If the service isn't actually linked, ContentDirectory search returns 0 results.
        return allServices.filter { $0.name.lowercased().contains("apple") }
    }

    private func fetchEnrolledAccountTypes() async throws -> Set<Int> {
        guard let url = URL(string: "http://\(device.ipAddress):\(device.port)/status/accounts") else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let xml = String(data: data, encoding: .utf8)
        else { return [] }

        print("[SoniqBridge] /status/accounts raw XML:", xml.prefix(1200))

        var result = Set<Int>()
        var search = xml.startIndex..<xml.endIndex
        while let start = xml.range(of: "<Account ", range: search),
              let tagEnd = xml.range(of: ">", range: start.upperBound..<xml.endIndex) {
            let tag       = String(xml[start.lowerBound..<tagEnd.upperBound])
            let isDeleted = extractAttr(from: tag, attribute: "Deleted") == "1"
            if !isDeleted, let typeStr = extractAttr(from: tag, attribute: "Type"),
               let typeInt = Int(typeStr) {
                result.insert(typeInt)
            }
            search = tagEnd.upperBound..<xml.endIndex
        }
        print("[SoniqBridge] Enrolled Sonos account types:", result.sorted())
        return result
    }

    // MARK: ContentDirectory Search

    private func searchAppleMusic(
        service: LinkedMusicService,
        trackName: String,
        artist: String
    ) async throws -> SonosTrackResult? {
        let query = artist.isEmpty ? trackName : "\(trackName) \(artist)"
        let escapedQuery = query.escapedXMLEntities

        // Try Search action first (optional in UPnP ContentDirectory).
        // Fall back to Browse on S:OB/{serviceId} if Search is not implemented (UPnP 401).
        let xml: String
        do {
            xml = try await invokeContentDirectory(
                action: "Search",
                body: """
                <ContainerID>S:\(service.id)</ContainerID>
                <SearchCriteria>dc:title contains "\(escapedQuery)"</SearchCriteria>
                <Filter>*</Filter>
                <StartingIndex>0</StartingIndex>
                <RequestedCount>20</RequestedCount>
                <SortCriteria></SortCriteria>
                """
            )
            print("[SoniqBridge] Used ContentDirectory Search for '\(query)'")
        } catch SonosError.upnpError(let msg) where msg.contains("401") || msg.contains("Invalid") {
            // Search not supported — explore what the service root exposes via Browse.
            print("[SoniqBridge] Search not supported (\(msg)), browsing service root S:\(service.id)")
            xml = try await invokeContentDirectory(
                action: "Browse",
                body: """
                <ObjectID>S:\(service.id)</ObjectID>
                <BrowseFlag>BrowseDirectChildren</BrowseFlag>
                <Filter>*</Filter>
                <StartingIndex>0</StartingIndex>
                <RequestedCount>40</RequestedCount>
                <SortCriteria></SortCriteria>
                """
            )
            let rawResult = extractValue(from: xml, tag: "Result") ?? xml
            print("[SoniqBridge] Browse S:\(service.id) raw result (first 1200 chars):", rawResult.unescapedXMLEntities.prefix(1200))
            print("[SoniqBridge] Used ContentDirectory Browse S:\(service.id)")
        }
        let results = parseTracks(from: xml)
        print("[SoniqBridge] ContentDirectory result count for '\(query)':", results.count)

        if results.isEmpty { return nil }

        // Prefer exact title + artist match
        let nameLower   = trackName.lowercased()
        let artistLower = artist.lowercased()

        if !artist.isEmpty,
           let exact = results.first(where: {
               $0.name.lowercased() == nameLower &&
               $0.artist.lowercased().contains(artistLower)
           }) { return exact }

        // Fallback: first result whose title matches
        return results.first(where: { $0.name.lowercased().hasPrefix(nameLower.prefix(10)) })
            ?? results.first
    }

    private func parseTracks(from xml: String) -> [SonosTrackResult] {
        let didl = (extractValue(from: xml, tag: "Result") ?? "").unescapedXMLEntities
        guard !didl.isEmpty else { return [] }

        var results: [SonosTrackResult] = []
        var search = didl.startIndex..<didl.endIndex

        while let start = didl.range(of: "<item ", range: search),
              let end   = didl.range(of: "</item>", range: start.upperBound..<didl.endIndex) {
            let block    = String(didl[start.lowerBound..<end.upperBound])
            let name     = (extractValue(from: block, tag: "dc:title")   ?? "").unescapedXMLEntities
            let artist   = (extractValue(from: block, tag: "dc:creator") ?? "").unescapedXMLEntities
            let uri      = extractValue(from: block, tag: "res")          ?? ""
            // r:resMD is entity-encoded DIDL-Lite; one unescape gives us the raw metadata
            let metadata = (extractValue(from: block, tag: "r:resMD")    ?? "").unescapedXMLEntities

            if !name.isEmpty && !uri.isEmpty {
                results.append(SonosTrackResult(name: name, artist: artist, uri: uri, metadata: metadata))
            }
            search = end.upperBound..<didl.endIndex
        }
        return results
    }

    // MARK: SOAP Helpers

    @discardableResult
    func invokeAVTransport(action: String, body: String) async throws -> String {
        let url = device.baseURL.appendingPathComponent("MediaRenderer/AVTransport/Control")
        let soapAction = "urn:schemas-upnp-org:service:AVTransport:1#\(action)"
        return try await performSOAP(
            url: url, action: soapAction,
            envelope: buildEnvelope(ns: "urn:schemas-upnp-org:service:AVTransport:1", action: action, body: body)
        )
    }

    @discardableResult
    private func invokeContentDirectory(action: String, body: String) async throws -> String {
        let url = device.baseURL.appendingPathComponent("MediaServer/ContentDirectory/Control")
        let soapAction = "urn:schemas-upnp-org:service:ContentDirectory:1#\(action)"
        return try await performSOAP(
            url: url, action: soapAction,
            envelope: buildEnvelope(ns: "urn:schemas-upnp-org:service:ContentDirectory:1", action: action, body: body)
        )
    }

    @discardableResult
    private func invokeMusicServices(action: String, body: String) async throws -> String {
        let url = device.baseURL.appendingPathComponent("MusicServices/Control")
        let soapAction = "urn:schemas-upnp-org:service:MusicServices:1#\(action)"
        return try await performSOAP(
            url: url, action: soapAction,
            envelope: buildEnvelope(ns: "urn:schemas-upnp-org:service:MusicServices:1", action: action, body: body)
        )
    }

    private func buildEnvelope(ns: String, action: String, body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body><u:\(action) xmlns:u="\(ns)">\(body)</u:\(action)></s:Body>
        </s:Envelope>
        """
    }

    @discardableResult
    private func performSOAP(url: URL, action: String, envelope: String) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue(action, forHTTPHeaderField: "SOAPACTION")
        request.httpBody = envelope.data(using: .utf8)
        request.timeoutInterval = 5

        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            print("[SoniqBridge] SOAP error \((response as? HTTPURLResponse)?.statusCode ?? 0) for \(action):")
            print("[SoniqBridge] SOAP error body:", body.prefix(800))
            throw SonosError.upnpError(extractUPnPError(from: body))
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func extractUPnPError(from xml: String) -> String {
        let code = extractValue(from: xml, tag: "errorCode")
        let desc = extractValue(from: xml, tag: "errorDescription")
        switch (code, desc) {
        case let (c?, d?) where !d.isEmpty: return "UPnP \(c): \(d)"
        case let (c?, _):                   return "UPnP error \(c)"
        case let (_, d?) where !d.isEmpty:  return d
        default: return "Unknown UPnP error"
        }
    }
}

// MARK: - Models

struct LinkedMusicService: Sendable {
    let id: String     // "204" for Apple Music
    let name: String
}

struct SonosTrackResult: Sendable {
    let name: String
    let artist: String
    let uri: String       // x-sonos-http:... with correct sn + auth embedded by Sonos
    let metadata: String  // unescaped DIDL-Lite ready for SetAVTransportURI
}

enum SonosError: LocalizedError {
    case upnpError(String)
    case appleMusicNotLinked
    case trackNotFound(String)

    var errorDescription: String? {
        switch self {
        case .upnpError(let msg):       return "UPnP error: \(msg)"
        case .appleMusicNotLinked:      return "Apple Music not linked in Sonos app"
        case .trackNotFound(let name):  return "'\(name)' not found in Apple Music on Sonos"
        }
    }
}
