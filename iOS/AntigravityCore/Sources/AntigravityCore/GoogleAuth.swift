import Foundation
import CryptoKit

/// Configuration for Google OAuth 2.0 (PKCE) on iOS.
///
/// Users supply their own iOS OAuth Client ID created in Google Cloud Console
/// (`<id>.apps.googleusercontent.com`). The redirect URI uses Google's standard
/// reversed-client-ID scheme (`com.googleusercontent.apps.<id>:/oauth2redirect`).
public struct GoogleAuthConfig: Codable, Equatable, Sendable {
    public var clientId: String
    public var includeGeminiScope: Bool

    public init(clientId: String = "", includeGeminiScope: Bool = false) {
        self.clientId = clientId
        self.includeGeminiScope = includeGeminiScope
    }

    public static let storageKey = "google-auth-config"

    public var trimmedClientId: String {
        clientId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool {
        trimmedClientId.contains(".apps.googleusercontent.com")
    }

    /// Reversed client ID scheme required by Google iOS OAuth.
    public var callbackScheme: String? {
        let id = trimmedClientId
        guard !id.isEmpty else { return nil }
        return id.split(separator: ".").reversed().joined(separator: ".")
    }

    public var redirectURI: String? {
        guard let scheme = callbackScheme else { return nil }
        return "\(scheme):/oauth2redirect"
    }

    public var scopes: [String] {
        var list = ["openid", "email", "profile"]
        if includeGeminiScope {
            list.append("https://www.googleapis.com/auth/generative-language.retriever")
        }
        return list
    }
}

public struct GoogleAccount: Codable, Equatable, Sendable {
    public let email: String
    public let name: String?
    public let picture: String?
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date

    public static let storageKey = "google-account-session"

    public init(
        email: String,
        name: String?,
        picture: String?,
        accessToken: String,
        refreshToken: String?,
        expiresAt: Date
    ) {
        self.email = email
        self.name = name
        self.picture = picture
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public var isExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

public struct GooglePKCESession: Sendable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let state: String
    public let authorizationURL: URL
    public let redirectURI: String
    public let callbackScheme: String
}

/// Pure-Foundation Google OAuth 2.0 PKCE helper (zero third-party SDKs).
public enum GoogleOAuthPKCE {
    public enum AuthError: LocalizedError, Equatable {
        case invalidClientId
        case cancelled
        case stateMismatch
        case missingCode(String?)
        case tokenExchangeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidClientId:
                return "Client ID Google không hợp lệ. Cần dạng xxx.apps.googleusercontent.com từ Google Cloud Console."
            case .cancelled:
                return "Đã huỷ đăng nhập Google."
            case .stateMismatch:
                return "Phản hồi OAuth không khớp state bảo mật."
            case .missingCode(let detail):
                return detail ?? "Google không trả về mã xác thực."
            case .tokenExchangeFailed(let detail):
                return "Không đổi được token Google: \(detail)"
            }
        }
    }

    public static func makeSession(config: GoogleAuthConfig) throws -> GooglePKCESession {
        guard config.isConfigured,
              let scheme = config.callbackScheme,
              let redirectURI = config.redirectURI else {
            throw AuthError.invalidClientId
        }

        let verifier = randomURLSafeString(byteCount: 32)
        let challenge = sha256Base64URL(verifier)
        let state = randomURLSafeString(byteCount: 16)

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.trimmedClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: config.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account"),
        ]

        guard let url = components.url else { throw AuthError.invalidClientId }
        return GooglePKCESession(
            codeVerifier: verifier,
            codeChallenge: challenge,
            state: state,
            authorizationURL: url,
            redirectURI: redirectURI,
            callbackScheme: scheme
        )
    }

    public static func extractCode(from callbackURL: URL, expectedState: String) throws -> String {
        let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        let items = components?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value {
            throw AuthError.missingCode("Google trả lỗi: \(err)")
        }
        let state = items.first(where: { $0.name == "state" })?.value
        guard state == expectedState else { throw AuthError.stateMismatch }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw AuthError.missingCode(nil)
        }
        return code
    }

    public static func exchangeCode(
        code: String,
        session: GooglePKCESession,
        config: GoogleAuthConfig,
        urlSession: URLSession = .shared
    ) async throws -> GoogleAccount {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let formItems = [
            "client_id": config.trimmedClientId,
            "code": code,
            "code_verifier": session.codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": session.redirectURI,
        ]
        request.httpBody = formEncode(formItems).data(using: .utf8)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AuthError.tokenExchangeFailed(String(body.prefix(240)))
        }

        struct TokenResponse: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Int?
        }

        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        let profile = try? await fetchUserInfo(accessToken: token.access_token, urlSession: urlSession)
        let expiresAt = Date().addingTimeInterval(TimeInterval(token.expires_in ?? 3600))
        return GoogleAccount(
            email: profile?.email ?? "google-user",
            name: profile?.name,
            picture: profile?.picture,
            accessToken: token.access_token,
            refreshToken: token.refresh_token,
            expiresAt: expiresAt
        )
    }

    private struct UserInfo: Decodable {
        let email: String?
        let name: String?
        let picture: String?
    }

    private static func fetchUserInfo(accessToken: String, urlSession: URLSession) async throws -> UserInfo {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v3/userinfo")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await urlSession.data(for: request)
        return try JSONDecoder().decode(UserInfo.self, from: data)
    }

    // MARK: - Crypto helpers

    public static func sha256Base64URL(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for i in 0..<byteCount {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return base64URLEncode(Data(bytes))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ pairs: [String: String]) -> String {
        pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}
