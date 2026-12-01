import Foundation
import Security

public enum KeychainError: Error, LocalizedError {
    case status(OSStatus)
    case invalidData

    public var errorDescription: String? {
        switch self {
        case .status(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Keychain lỗi: \(message)"
        case .invalidData:
            return "Keychain chứa dữ liệu không hợp lệ."
        }
    }
}

/// Keychain-backed storage for the session token and provider keys.
/// Values are stored with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
/// so they are not synced to iCloud and never leave the device.
public struct KeychainStore: Sendable {
    public let service: String

    public init(service: String = "com.dvamod2k15.antigravity") {
        self.service = service
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func setData(_ data: Data, for account: String) throws {
        let query = baseQuery(account)
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    public func data(for account: String) -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return data
    }

    public func set(_ value: String, for account: String) throws {
        guard let data = value.data(using: .utf8) else { throw KeychainError.invalidData }
        try setData(data, for: account)
    }

    public func string(for account: String) -> String? {
        guard let data = data(for: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func remove(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    public func setCodable<T: Encodable>(_ value: T, for account: String) throws {
        let encoder = JSONEncoder()
        try setData(encoder.encode(value), for: account)
    }

    public func codable<T: Decodable>(_ type: T.Type, for account: String) -> T? {
        guard let data = data(for: account) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
