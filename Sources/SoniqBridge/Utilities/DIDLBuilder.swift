import Foundation

enum DIDLBuilder {
    /// Builds the DIDL-Lite XML for SetAVTransportURI CurrentURIMetaData.
    ///
    /// The SA_RINCON descriptor tells Sonos to use its stored Apple Music token.
    /// serviceSlot (sn) must match the SerialNum from /status/accounts for Type 52231.
    static func buildAppleMusicDIDL(
        catalogID: String,
        trackName: String,
        artist: String,
        album: String,
        serviceSlot: Int
    ) -> String {
        let safeTitle  = trackName.escapedXMLEntities
        let safeArtist = artist.escapedXMLEntities
        let safeAlbum  = album.escapedXMLEntities
        // serviceType = 204 × 256 + 7 = 52231
        let descriptor = "SA_RINCON52231_X_#Svc52231-\(serviceSlot)-Token"
        return """
        <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" \
        xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" \
        xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">
        <item id="10032020track:\(catalogID)" restricted="true">
        <dc:title>\(safeTitle)</dc:title>
        <dc:creator>\(safeArtist)</dc:creator>
        <upnp:album>\(safeAlbum)</upnp:album>
        <upnp:class>object.item.audioItem.musicTrack</upnp:class>
        <desc id="cdudn" nameSpace="urn:schemas-rinconnetworks-com:metadata-1-0/">\(descriptor)</desc>
        </item>
        </DIDL-Lite>
        """
    }

    /// Builds the Sonos URI for native Apple Music playback.
    /// flags=8232 requests Dolby Atmos; flags=8224 for standard AAC.
    /// sid=204 is Sonos's Apple Music service ID.
    static func buildAppleMusicURI(catalogID: String, serviceSlot: Int, atmos: Bool = true) -> String {
        let flags = atmos ? 8232 : 8224
        return "x-sonos-http:track%3A\(catalogID).mp4?sid=204&flags=\(flags)&sn=\(serviceSlot)"
    }
}
