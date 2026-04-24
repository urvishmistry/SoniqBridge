import Foundation

// Shared XML parsing utilities used by both SonosDiscoveryService and SonosUPnPClient.

func extractValue(from xml: String, tag: String) -> String? {
    let closing = "</\(tag)>"
    if let s = xml.range(of: "<\(tag)>"),
       let e = xml.range(of: closing, range: s.upperBound..<xml.endIndex) {
        return String(xml[s.upperBound..<e.lowerBound])
    }
    if let s = xml.range(of: "<\(tag) "),
       let close = xml.range(of: ">", range: s.upperBound..<xml.endIndex),
       let e = xml.range(of: closing, range: close.upperBound..<xml.endIndex) {
        return String(xml[close.upperBound..<e.lowerBound])
    }
    return nil
}

func extractAttr(from xml: String, attribute: String) -> String? {
    for q in ["\"", "'"] {
        if let r = xml.range(of: "\(attribute)=\(q)"),
           let e = xml.range(of: q, range: r.upperBound..<xml.endIndex) {
            return String(xml[r.upperBound..<e.lowerBound])
        }
    }
    return nil
}

extension String {
    var unescapedXMLEntities: String {
        self
            .replacingOccurrences(of: "&lt;",   with: "<")
            .replacingOccurrences(of: "&gt;",   with: ">")
            .replacingOccurrences(of: "&amp;",  with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    var escapedXMLEntities: String {
        self
            .replacingOccurrences(of: "&",  with: "&amp;")
            .replacingOccurrences(of: "<",  with: "&lt;")
            .replacingOccurrences(of: ">",  with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'",  with: "&apos;")
    }
}
