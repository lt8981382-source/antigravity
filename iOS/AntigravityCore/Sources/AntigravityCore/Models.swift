import Foundation

// MARK: - JSON

/// A lossless-enough JSON value used where the backend returns free-form data
/// (command results, agent events, settings). Keeps the client honest: nothing
/// is silently dropped when a payload does not match a typed model.
public enum JSONValue: Codable, Equatable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case .number(let value) = self { return Int(value) }
        if case .string(let value) = self { return Int(value) }
        return nil
    }

    public var doubleValue: Double? {
        if case .number(let value) = self { return value }
        if case .string(let value) = self { return Double(value) }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    /// Pretty-printed JSON for result viewers. Non-JSON strings are returned as-is.
    public var prettyPrinted: String {
        if case .string(let value) = self { return value }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: self)
    }

    public var displayText: String {
        switch self {
        case .null: return "—"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return value.rounded() == value ? String(Int(value)) : String(value)
        case .string(let value): return value
        case .array, .object: return prettyPrinted
        }
    }
}

// MARK: - Auth

public struct User: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let email: String

    public init(id: String, email: String) {
        self.id = id
        self.email = email
    }
}

public struct AuthSession: Codable, Sendable {
    public let token: String
    public let expiresAt: Int64?
    public let user: User

    public init(token: String, expiresAt: Int64?, user: User) {
        self.token = token
        self.expiresAt = expiresAt
        self.user = user
    }
}

public struct MeResponse: Codable, Sendable {
    public let user: User
    public let settings: [String: JSONValue]?
}

public struct HealthResponse: Codable, Sendable {
    public let status: String
    public let service: String?
    public let version: String?
    public let node: String?
    public let time: String?
}

// MARK: - Projects & files

public struct Project: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let createdAt: Int64
    public let updatedAt: Int64

    public init(id: String, name: String, description: String?, createdAt: Int64, updatedAt: Int64) {
        self.id = id
        self.name = name
        self.description = description
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var updatedDate: Date { Date(timeIntervalSince1970: Double(updatedAt) / 1000) }
}

public struct ProjectsResponse: Codable, Sendable {
    public let projects: [Project]
    public let activeProjectId: String?
}

public struct FileEntry: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String
    public let type: String
    public let size: Int64
    public let modifiedAt: Int64

    public init(name: String, path: String, type: String, size: Int64, modifiedAt: Int64) {
        self.name = name
        self.path = path
        self.type = type
        self.size = size
        self.modifiedAt = modifiedAt
    }

    public var id: String { path }
    public var isDirectory: Bool { type == "dir" }

    public var sizeLabel: String {
        guard !isDirectory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

public struct TreeNode: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String
    public let type: String
    public let children: [TreeNode]?

    public var id: String { path }
    public var isDirectory: Bool { type == "dir" }
}

public struct FileContent: Codable, Sendable {
    public let path: String
    public let content: String
    public let truncated: Bool
}

public struct FileListResponse: Codable, Sendable {
    public let entries: [FileEntry]
}

public struct TreeResponse: Codable, Sendable {
    public let tree: [TreeNode]
}

public struct SaveFileResponse: Codable, Sendable {
    public let ok: Bool
    public let path: String?
    public let bytes: Int?
}

public struct SearchHit: Codable, Identifiable, Hashable, Sendable {
    public let name: String?
    public let path: String
    public let type: String?
    public let size: Int64?
    public let modifiedAt: Int64?
    public let line: Int?
    public let text: String?

    public init(name: String?, path: String, type: String?, size: Int64?, modifiedAt: Int64?, line: Int?, text: String?) {
        self.name = name
        self.path = path
        self.type = type
        self.size = size
        self.modifiedAt = modifiedAt
        self.line = line
        self.text = text
    }

    public var id: String { "\(path):\(line ?? 0)" }
}

public struct SearchResponse: Codable, Sendable {
    public let hits: [SearchHit]
}

public struct Toolchain: Codable, Sendable {
    public let kind: String
    public let install: String?
    public let build: String?
    public let test: String?
    public let lint: String?
    public let format: String?
}

public struct ToolchainResponse: Codable, Sendable {
    public let toolchain: Toolchain
}

public struct ExportResult: Codable, Sendable {
    public let artifact: String
    public let path: String?
    public let size: Int64
}

public struct ImportResult: Codable, Sendable {
    public let project: Project
    public let entries: Int
}

public struct Artifact: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let size: Int64
    public let modifiedAt: Int64

    public var id: String { name }
}

public struct ArtifactsResponse: Codable, Sendable {
    public let artifacts: [Artifact]
}

// MARK: - Commands

public struct CommandInfo: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let group: String
    public let description: String
    public let usage: String
    public let capability: String
    public let action: String
    public let reason: String?
    public let shortcut: String?

    public var id: String { name }
    public var isUnsupported: Bool { capability == "unsupported" }
}

public struct CommandGroup: Codable, Identifiable, Hashable, Sendable {
    public let group: String
    public let commands: [CommandInfo]

    public var id: String { group }
}

public struct CommandCatalogResponse: Codable, Sendable {
    public let total: Int
    public let groups: [CommandGroup]
    public let suggestions: [CommandInfo]?
    public let favorites: [String]?
}

public struct AutocompleteResponse: Codable, Sendable {
    public let suggestions: [CommandInfo]
}

public struct CommandRunResult: Codable, Sendable {
    public let ok: Bool
    public let status: String
    public let message: String
    public let data: JSONValue?
    public let command: String

    public var statusLabel: String {
        switch status {
        case "ok": return "OK"
        case "queued": return "Đã xếp hàng"
        case "needs_config": return "Cần cấu hình"
        case "needs_project": return "Cần project"
        case "needs_confirm": return "Cần xác nhận"
        case "unsupported": return "Không hỗ trợ"
        default: return "Lỗi"
        }
    }
}

public struct CommandHistoryEntry: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let args: String
    public let createdAt: Int64

    public var id: String { "\(name)-\(createdAt)" }
}

public struct CommandHistoryResponse: Codable, Sendable {
    public let history: [CommandHistoryEntry]
}

public struct CustomCommand: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let template: String
    public let createdAt: Int64
}

public struct CustomCommandsResponse: Codable, Sendable {
    public let commands: [CustomCommand]
}

// MARK: - Chat

public struct ChatMessage: Codable, Hashable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct ChatMessageRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let role: String
    public let content: String
    public let provider: String?
    public let model: String?
    public let createdAt: Int64

    public init(id: String, role: String, content: String, provider: String?, model: String?, createdAt: Int64) {
        self.id = id
        self.role = role
        self.content = content
        self.provider = provider
        self.model = model
        self.createdAt = createdAt
    }
}

public struct ChatHistoryResponse: Codable, Sendable {
    public let messages: [ChatMessageRecord]
}

/// A locally rendered chat turn (not persisted on the device).
public struct ChatTurn: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case complete
        case streaming
        case failed(String)
    }

    public let id: UUID
    public var role: String
    public var text: String
    public var provider: String?
    public var model: String?
    public var state: State

    public init(id: UUID = UUID(), role: String, text: String, provider: String? = nil, model: String? = nil, state: State = .complete) {
        self.id = id
        self.role = role
        self.text = text
        self.provider = provider
        self.model = model
        self.state = state
    }

    public var isUser: Bool { role == "user" }
}

public enum ChatStreamEvent: Equatable, Sendable {
    case meta
    case delta(text: String, provider: String, model: String)
    case usage(tokensIn: Int, tokensOut: Int)
    case done(provider: String, model: String, chars: Int)
}

// MARK: - Providers

public struct ProviderStatus: Codable, Hashable, Sendable {
    public let kind: String
    public let label: String
    public let configured: Bool
    public let enabled: Bool
    public let source: String
    public let baseUrl: String?
    public let defaultModel: String?
    public let keyHint: String?
    public let hasAccountId: Bool
}

public struct ProviderCatalogItem: Codable, Identifiable, Hashable, Sendable {
    public let kind: String
    public let label: String
    public let freeTier: Bool
    public let supportsStreaming: Bool
    public let defaultBaseUrl: String
    public let requiresApiKey: Bool
    public let notes: String?
    public let status: ProviderStatus
    public let suggestedModels: [String]

    public var id: String { kind }
}

public struct ProvidersResponse: Codable, Sendable {
    public let providers: [ProviderCatalogItem]
}

public struct ProviderSaveResponse: Codable, Sendable {
    public let provider: ProviderStatus
}

public struct ProviderTestResult: Codable, Sendable {
    public let ok: Bool
    public let detail: String
    public let latencyMs: Int
}

public struct ModelListResponse: Codable, Sendable {
    public let kind: String
    public let models: [String]
    public let source: String
}

// MARK: - Terminal / git / browser

public struct TerminalResult: Codable, Sendable {
    public let command: String
    public let exitCode: Int?
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public let truncated: Bool
    public let risk: String

    public var combinedOutput: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: stdout.isEmpty ? "" : "\n")
    }
}

public struct TerminalRunRecord: Codable, Identifiable, Hashable, Sendable {
    public let command: String
    public let exitCode: Int?
    public let risk: String
    public let createdAt: Int64

    public var id: String { "\(command)-\(createdAt)" }
}

public struct TerminalHistoryResponse: Codable, Sendable {
    public let runs: [TerminalRunRecord]
}

public struct GitResult: Codable, Sendable {
    public let ok: Bool
    public let exitCode: Int
    public let stdout: String
    public let stderr: String
}

public struct PageResult: Codable, Sendable {
    public let url: String
    public let finalUrl: String
    public let status: Int
    public let title: String
    public let text: String
    public let truncated: Bool
    public let contentType: String
}

// MARK: - Agents

public struct AgentTaskSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let goal: String
    public let status: String
    public let needsApproval: Bool
    public let projectId: String?
    public let createdAt: Int64
    public let updatedAt: Int64

    public var statusLabel: String { AgentStatus.label(for: status) }
}

public enum AgentStatus {
    public static func label(for status: String) -> String {
        switch status {
        case "queued": return "Đang chờ"
        case "running": return "Đang chạy"
        case "completed": return "Hoàn tất"
        case "failed": return "Thất bại"
        case "blocked": return "Bị chặn"
        case "cancelled": return "Đã huỷ"
        case "awaiting_approval": return "Chờ duyệt"
        default: return status
        }
    }

    public static func isRunning(_ status: String) -> Bool {
        status == "running" || status == "queued" || status == "awaiting_approval"
    }
}

public struct AgentStep: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let idx: Int
    public let role: String
    public let title: String
    public let status: String
    public let output: String?
}

public struct AgentEvent: Codable, Hashable, Sendable {
    public let seq: Int
    public let type: String
    public let payload: JSONValue?
    public let at: Int64

    public var id: Int { seq }
}

public struct AgentTaskDetail: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let goal: String
    public let status: String
    public let role: String
    public let projectId: String?
    public let needsApproval: Bool
    public let result: String?
    public let error: String?
    public let createdAt: Int64
    public let updatedAt: Int64
    public let steps: [AgentStep]
    public let events: [AgentEvent]

    public var statusLabel: String { AgentStatus.label(for: status) }
}

public struct AgentTasksResponse: Codable, Sendable {
    public let tasks: [AgentTaskSummary]
}

public struct AgentTaskResponse: Codable, Sendable {
    public let task: AgentTaskSummary
}

public struct AgentRunResponse: Codable, Sendable {
    public let task: AgentTaskSummary?
}

// MARK: - Usage / audit / settings

public struct UsageRow: Codable, Identifiable, Hashable, Sendable {
    public let provider: String
    public let model: String
    public let tokensIn: Int64
    public let tokensOut: Int64
    public let calls: Int64

    public var id: String { "\(provider)/\(model)" }
}

public struct UsageResponse: Codable, Sendable {
    public let days: Int
    public let usage: [UsageRow]
}

public struct AuditEntry: Codable, Identifiable, Hashable, Sendable {
    public let action: String
    public let detail: JSONValue?
    public let ip: String?
    public let createdAt: Int64

    public var id: String { "\(action)-\(createdAt)" }
}

public struct AuditResponse: Codable, Sendable {
    public let logs: [AuditEntry]
}

public struct SettingsResponse: Codable, Sendable {
    public let settings: [String: JSONValue]
}

public struct OkResponse: Codable, Sendable {
    public let ok: Bool
}

// MARK: - Dates

public enum TimeFormat {
    public static func relative(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    public static func short(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
