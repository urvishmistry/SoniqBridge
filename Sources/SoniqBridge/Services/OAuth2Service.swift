import Foundation
import Security

/// Manages Sonos OAuth2 + PKCE flow and token persistence in the macOS Keychain.
final class OAuth2Service: @unchecked Sendable {
    private(set) var isAuthenticated: Bool = false
    private(set) var pendingVerifier: String?

    private static let keychainService = "com.soniqbridge.SoniqBridge"
    private static let keychainAccount = "SonosOAuthToken"

    // Sonos OAuth2 endpoints
    private static let authBase  = "https://api.sonos.com/login/v3/oauth"
    private static let tokenBase = "https://api.sonos.com/login/v3/oauth/access"

    // Register at https://developer.sonos.com and fill these in
    private static let clientID     = Bundle.main.object(forInfoDictionaryKey: "SonosClientID") as? String ?? ""
    private static let clientSecret = Bundle.main.object(forInfoDictionaryKey: "SonosClientSecret") as? String ?? ""
    private static let redirectURI  = "soniqbridge://oauth/callback"

    init() {
        isAuthenticated = loadToken() != nil
    }

    // MARK: Authorization URL (PKCE)

    func authorizationURL() -> URL {
        let verifier  = PKCE.generateVerifier()
        let challenge = PKCE.challenge(for: verifier)
        pendingVerifier = verifier

        var comps = URLComponents(string: Self.authBase)!
        comps.queryItems = [
            .init(name: "client_id",             value: Self.clientID),
            .init(name: "response_type",          value: "code"),
            .init(name: "redirect_uri",           value: Self.redirectURI),
            .init(name: "scope",                  value: "playback-control-all"),
            .init(name: "code_challenge",         value: challenge),
            .init(name: "code_challenge_method",  value: "S256"),
        ]
        return comps.url!
    }

    // MARK: Token exchange

    func exchangeCode(_ code: String, verifier: String) async throws -> OAuthToken {
        var req = URLRequest(url: URL(string: Self.tokenBase)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let credentials = "\(Self.clientID):\(Self.clientSecret)"
            .data(using: .utf8)!.base64EncodedString()
        req.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")

        let body = [
            "grant_type":    "authorization_code",
            "code":          code,
            "redirect_uri":  Self.redirectURI,
            "code_verifier": verifier,
        ].map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)" }
         .joined(separator: "&")
        req.httpBody = body.data(using: .utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONDecoder().decode(TokenResponse.self, from: data)
        let token = OAuthToken(
            accessToken:  json.access_token,
            refreshToken: json.refresh_token,
            expiresAt:    Date().addingTimeInterval(TimeInterval(json.expires_in))
        )
        try saveToken(token)
        isAuthenticated = true
        pendingVerifier = nil
        return token
    }

    // MARK: Valid token (auto-refreshes)

    func validToken() async throws -> OAuthToken {
        guard var token = loadToken() else { throw SyncError.cloudUnavailable(401) }
        if token.isExpired { token = try await refresh(token) }
        return token
    }

    // MARK: Sign out

    func signOut() {
        deleteToken()
        isAuthenticated = false
        pendingVerifier = nil
    }

    // MARK: Private

    private func refresh(_ token: OAuthToken) async throws -> OAuthToken {
        var req = URLRequest(url: URL(string: Self.tokenBase)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let credentials = "\(Self.clientID):\(Self.clientSecret)"
            .data(using: .utf8)!.base64EncodedString()
        req.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")

        let body = "grant_type=refresh_token&refresh_token=\(token.refreshToken)"
        req.httpBody = body.data(using: .utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONDecoder().decode(TokenResponse.self, from: data)
        let newToken = OAuthToken(
            accessToken:  json.access_token,
            refreshToken: json.refresh_token,
            expiresAt:    Date().addingTimeInterval(TimeInterval(json.expires_in))
        )
        try saveToken(newToken)
        return newToken
    }

    // MARK: Keychain

    private func saveToken(_ token: OAuthToken) throws {
        let data = try JSONEncoder().encode(token)
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: Self.keychainAccount,
            kSecValueData:   data,
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.saveFailed(status) }
    }

    private func loadToken() -> OAuthToken? {
        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      Self.keychainService,
            kSecAttrAccount:      Self.keychainAccount,
            kSecReturnData:       true,
            kSecMatchLimit:       kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(OAuthToken.self, from: data)
    }

    private func deleteToken() {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private struct TokenResponse: Decodable {
    let access_token: String
    let refresh_token: String
    let expires_in: Int
}

private enum KeychainError: Error {
    case saveFailed(OSStatus)
}
