import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent showing Dock icon at runtime (belt-and-suspenders with LSUIElement)
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // Handle OAuth2 callback URL: soniqbridge://oauth/callback?code=...
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first,
              url.scheme == "soniqbridge",
              url.host == "oauth"
        else { return }
        NotificationCenter.default.post(name: .oauthCallback, object: url)
    }
}

extension Notification.Name {
    static let oauthCallback = Notification.Name("com.soniqbridge.oauthCallback")
}
