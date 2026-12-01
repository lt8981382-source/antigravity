import Foundation
import AuthenticationServices
import UIKit
import AntigravityCore

/// Presents Google OAuth 2.0 PKCE inside iOS's built-in `ASWebAuthenticationSession`.
@MainActor
final class GoogleSignInPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var activeSession: ASWebAuthenticationSession?

    func signIn(config: GoogleAuthConfig) async throws -> GoogleAccount {
        let pkce = try GoogleOAuthPKCE.makeSession(config: config)
        let callbackURL = try await present(url: pkce.authorizationURL, callbackScheme: pkce.callbackScheme)
        let code = try GoogleOAuthPKCE.extractCode(from: callbackURL, expectedState: pkce.state)
        return try await GoogleOAuthPKCE.exchangeCode(code: code, session: pkce, config: config)
    }

    private func present(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] callbackURL, error in
                self?.activeSession = nil
                if let error {
                    if (error as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: GoogleOAuthPKCE.AuthError.cancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: GoogleOAuthPKCE.AuthError.missingCode(nil))
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            if !session.start() {
                self.activeSession = nil
                continuation.resume(throwing: GoogleOAuthPKCE.AuthError.missingCode("Không mở được phiên đăng nhập Google."))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return window
        }
        return scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}
