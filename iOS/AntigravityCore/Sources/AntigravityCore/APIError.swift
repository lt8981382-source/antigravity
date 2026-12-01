import Foundation

/// A structured error returned by the gateway (or raised by the client).
public struct APIError: Error, LocalizedError, Equatable, Sendable {
    public let status: Int
    public let code: String
    public let message: String

    public init(status: Int, code: String, message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }

    public var isUnauthorized: Bool { status == 401 }
    public var needsConfirmation: Bool { code == "needs_confirm" }

    public static func network(_ message: String) -> APIError {
        APIError(status: 0, code: "network_error", message: message)
    }

    public static func invalidURL(_ raw: String) -> APIError {
        APIError(status: 0, code: "invalid_url", message: "URL không hợp lệ: \(raw)")
    }

    public static func decoding(_ message: String) -> APIError {
        APIError(status: 0, code: "decoding_error", message: "Phản hồi không đúng định dạng: \(message)")
    }
}

/// Wire shape of `{ "error": { "code": "...", "message": "..." } }`.
struct ErrorEnvelope: Decodable {
    struct Inner: Decodable {
        let code: String
        let message: String
    }
    let error: Inner
}
