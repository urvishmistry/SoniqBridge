import Foundation

enum Defaults {
    static var selectedGroupID: String? {
        get { UserDefaults.standard.string(forKey: "selectedGroupID") }
        set { UserDefaults.standard.set(newValue, forKey: "selectedGroupID") }
    }

    static var useCloudAPIFallback: Bool {
        get { UserDefaults.standard.bool(forKey: "useCloudAPIFallback") }
        set { UserDefaults.standard.set(newValue, forKey: "useCloudAPIFallback") }
    }

    static var appleMusicSN: Int? {
        get {
            let v = UserDefaults.standard.integer(forKey: "appleMusicSN")
            return UserDefaults.standard.object(forKey: "appleMusicSN") == nil ? nil : v
        }
        set { UserDefaults.standard.set(newValue, forKey: "appleMusicSN") }
    }

    /// nil = unknown (try ContentDirectory); false = not supported (skip to direct URI)
    static var contentDirectorySupported: Bool? {
        get {
            guard UserDefaults.standard.object(forKey: "contentDirectorySupported") != nil else { return nil }
            return UserDefaults.standard.bool(forKey: "contentDirectorySupported")
        }
        set { UserDefaults.standard.set(newValue, forKey: "contentDirectorySupported") }
    }
}
