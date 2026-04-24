import Foundation

/// Fetches the current track's Store URL from Music.app via osascript.
/// Called when NSDistributedNotificationCenter omits the Store URL key.
actor AppleScriptBridge {
    func fetchCurrentStoreURL() async -> URL? {
        // Try `store url` first — present for Apple Music catalog tracks
        if let raw = await run("""
            tell application "Music"
                try
                    set t to current track
                    set u to store url of t
                    if u is missing value then return ""
                    return u as string
                on error
                    return ""
                end try
            end tell
            """),
           !raw.isEmpty,
           let url = URL(string: raw) {
            return url
        }
        return nil
    }

    /// Returns all notification-like track info via AppleScript as a fallback
    /// when the distributed notification payload is incomplete.
    func fetchCurrentTrackInfo() async -> (name: String, artist: String, album: String, storeURLString: String?)? {
        guard let output = await run("""
            tell application "Music"
                try
                    set t to current track
                    set tName   to name of t
                    set tArtist to artist of t
                    set tAlbum  to album of t
                    try
                        set tURL to (store url of t) as string
                    on error
                        set tURL to ""
                    end try
                    return tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tURL
                on error errMsg
                    return ""
                end try
            end tell
            """) else { return nil }

        let parts = output.trimmingCharacters(in: .whitespacesAndNewlines)
                          .components(separatedBy: "|||")
        guard parts.count == 4, !parts[0].isEmpty else { return nil }
        let storeURLString = parts[3].isEmpty ? nil : parts[3]
        return (name: parts[0], artist: parts[1], album: parts[2], storeURLString: storeURLString)
    }

    private func run(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do {
                try process.run()
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8))
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }
}
