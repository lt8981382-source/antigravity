import Foundation

/// Client for the Antigravity AI gateway.
///
/// The client never stores secrets itself: the session token is supplied by the
/// caller (and kept in the Keychain by the app). Provider API keys are sent to
/// the gateway once, then encrypted server-side with AES-256-GCM.
public final class APIClient: @unchecked Sendable {
    private let session: URLSession
    private let lock = NSLock()
    private var _baseURL: URL
    private var _token: String?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(baseURL: URL, token: String? = nil, session: URLSession? = nil) {
        self._baseURL = baseURL
        self._token = token
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 90
            configuration.timeoutIntervalForResource = 300
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpAdditionalHeaders = ["Accept": "application/json"]
            self.session = URLSession(configuration: configuration)
        }
    }

    public var baseURL: URL {
        lock.lock()
        defer { lock.unlock() }
        return _baseURL
    }

    public var token: String? {
        lock.lock()
        defer { lock.unlock() }
        return _token
    }

    public var hostLabel: String {
        let url = baseURL
        return url.host.map { host in url.port.map { port in "\(host):\(port)" } ?? host } ?? url.absoluteString
    }

    public func setBaseURL(_ url: URL) {
        lock.lock()
        _baseURL = url
        lock.unlock()
    }

    public func setToken(_ token: String?) {
        lock.lock()
        _token = token
        lock.unlock()
    }

    /// Accepts `host:port`, `http(s)://host`, or a full URL with a path prefix.
    public static func normalizeBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: String
        if trimmed.contains("://") {
            candidate = trimmed
        } else {
            candidate = "http://\(trimmed)"
        }
        guard let url = URL(string: candidate), let host = url.host, !host.isEmpty else { return nil }
        guard url.scheme == "http" || url.scheme == "https" else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        while components?.path.hasSuffix("/") == true, components?.path != "/" {
            components?.path.removeLast()
        }
        if components?.path == "/" { components?.path = "" }
        return components?.url
    }

    // MARK: - Core requests

    private func makeRequest(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil,
        authenticated: Bool = true
    ) throws -> URLRequest {
        let base = baseURL
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidURL(base.absoluteString)
        }
        let prefix = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = prefix + path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.invalidURL(path) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let body { request.httpBody = body }
        if authenticated, let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func encode<Body: Encodable>(_ body: Body) throws -> Data {
        do {
            return try encoder.encode(body)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func decodeError(status: Int, data: Data) -> APIError {
        if let envelope = try? decoder.decode(ErrorEnvelope.self, from: data) {
            return APIError(status: status, code: envelope.error.code, message: envelope.error.message)
        }
        let text = String(data: data.prefix(500), encoding: .utf8) ?? ""
        return APIError(status: status, code: "http_\(status)", message: text.isEmpty ? "HTTP \(status)" : text)
    }

    private func responseData(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.network("Không nhận được phản hồi HTTP.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw decodeError(status: http.statusCode, data: data)
            }
            return data
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw APIError.network(Self.describe(error))
        } catch {
            throw APIError.network(error.localizedDescription)
        }
    }

    private func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        authenticated: Bool = true,
        as type: Response.Type = Response.self
    ) async throws -> Response {
        let request = try makeRequest(method, path, query: query, body: body, authenticated: authenticated)
        let data = try await responseData(request)
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private static func describe(_ error: URLError) -> String {
        switch error.code {
        case .cannotFindHost: return "Không tìm thấy máy chủ. Kiểm tra URL gateway."
        case .cannotConnectToHost: return "Không kết nối được tới gateway. Kiểm tra IP/port và firewall."
        case .notConnectedToInternet: return "iPhone chưa có kết nối mạng."
        case .timedOut: return "Gateway phản hồi quá lâu (timeout)."
        case .secureConnectionFailed, .serverCertificateUntrusted:
            return "TLS/HTTPS lỗi. Với server tự ký, hãy dùng HTTP nội bộ hoặc cài chứng chỉ tin cậy."
        case .appTransportSecurityRequiresSecureConnection:
            return "iOS chặn HTTP. Dùng HTTPS hoặc bật NSAllowsLocalNetworking (đã bật cho mạng nội bộ)."
        default: return error.localizedDescription
        }
    }

    // MARK: - Health & auth

    public func health() async throws -> HealthResponse {
        try await send("GET", "/api/health", authenticated: false)
    }

    public func register(email: String, password: String, displayName: String? = nil) async throws -> AuthSession {
        struct Body: Encodable {
            let email: String
            let password: String
            let displayName: String?
        }
        return try await send("POST", "/api/auth/register", body: encode(Body(email: email, password: password, displayName: displayName)), authenticated: false)
    }

    public func login(email: String, password: String) async throws -> AuthSession {
        struct Body: Encodable {
            let email: String
            let password: String
        }
        return try await send("POST", "/api/auth/login", body: encode(Body(email: email, password: password)), authenticated: false)
    }

    public func me() async throws -> MeResponse {
        try await send("GET", "/api/auth/me")
    }

    @discardableResult
    public func logout() async throws -> OkResponse {
        try await send("POST", "/api/auth/logout")
    }

    // MARK: - Providers

    public func providers() async throws -> [ProviderCatalogItem] {
        let response: ProvidersResponse = try await send("GET", "/api/providers")
        return response.providers
    }

    @discardableResult
    public func saveProvider(
        kind: String,
        apiKey: String? = nil,
        baseUrl: String? = nil,
        defaultModel: String? = nil,
        accountId: String? = nil,
        enabled: Bool? = nil
    ) async throws -> ProviderStatus {
        struct Body: Encodable {
            let apiKey: String?
            let baseUrl: String?
            let defaultModel: String?
            let accountId: String?
            let enabled: Bool?
        }
        let response: ProviderSaveResponse = try await send(
            "PUT",
            "/api/providers/\(kind)",
            body: encode(Body(apiKey: apiKey, baseUrl: baseUrl, defaultModel: defaultModel, accountId: accountId, enabled: enabled))
        )
        return response.provider
    }

    @discardableResult
    public func deleteProvider(kind: String) async throws -> OkResponse {
        try await send("DELETE", "/api/providers/\(kind)")
    }

    public func testProvider(kind: String) async throws -> ProviderTestResult {
        try await send("POST", "/api/providers/\(kind)/test")
    }

    public func models(kind: String) async throws -> ModelListResponse {
        try await send("GET", "/api/models", query: [URLQueryItem(name: "kind", value: kind)])
    }

    // MARK: - Chat

    private struct ChatStreamRequest: Encodable {
        let messages: [ChatMessage]
        let provider: String?
        let model: String?
        let projectId: String?
        let allowFallback: Bool
    }

    public func chatStream(
        messages: [ChatMessage],
        provider: String? = nil,
        model: String? = nil,
        projectId: String? = nil,
        allowFallback: Bool = true
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let body = try self.encode(
                        ChatStreamRequest(messages: messages, provider: provider, model: model, projectId: projectId, allowFallback: allowFallback)
                    )
                    let request = try self.makeRequest("POST", "/api/chat/stream", body: body)
                    let (bytes, response) = try await self.session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw APIError.network("Không nhận được phản hồi stream.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 65_536 { break }
                        }
                        throw self.decodeError(status: http.statusCode, data: data)
                    }
                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        for event in parser.feed(line + "\n") {
                            try Self.consume(event: event, into: continuation)
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func consume(event: SSEEvent, into continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation) throws {
        switch event.event {
        case "meta":
            continuation.yield(.meta)
        case "delta":
            struct Payload: Decodable {
                let text: String
                let provider: String?
                let model: String?
            }
            guard let data = SSE.jsonData(from: event), let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
            continuation.yield(.delta(text: payload.text, provider: payload.provider ?? "", model: payload.model ?? ""))
        case "usage":
            struct Payload: Decodable {
                let tokensIn: Int?
                let tokensOut: Int?
            }
            if let data = SSE.jsonData(from: event), let payload = try? JSONDecoder().decode(Payload.self, from: data) {
                continuation.yield(.usage(tokensIn: payload.tokensIn ?? 0, tokensOut: payload.tokensOut ?? 0))
            }
        case "done":
            struct Payload: Decodable {
                let provider: String?
                let model: String?
                let chars: Int?
            }
            if let data = SSE.jsonData(from: event), let payload = try? JSONDecoder().decode(Payload.self, from: data) {
                continuation.yield(.done(provider: payload.provider ?? "", model: payload.model ?? "", chars: payload.chars ?? 0))
            }
        case "error":
            struct Payload: Decodable {
                let message: String?
            }
            let message = (try? JSONDecoder().decode(Payload.self, from: SSE.jsonData(from: event) ?? Data()))?.message
            throw APIError(status: 502, code: "stream_error", message: message ?? "Stream lỗi từ gateway.")
        default:
            break
        }
    }

    public func chatHistory(projectId: String?) async throws -> [ChatMessageRecord] {
        var query: [URLQueryItem] = []
        if let projectId { query.append(URLQueryItem(name: "projectId", value: projectId)) }
        let response: ChatHistoryResponse = try await send("GET", "/api/chat/messages", query: query)
        return response.messages
    }

    // MARK: - Commands

    public func commandCatalog(query: String = "") async throws -> CommandCatalogResponse {
        var items: [URLQueryItem] = []
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        return try await send("GET", "/api/commands", query: items)
    }

    public func autocomplete(_ query: String) async throws -> [CommandInfo] {
        let response: AutocompleteResponse = try await send(
            "GET",
            "/api/commands/autocomplete",
            query: [URLQueryItem(name: "q", value: query)]
        )
        return response.suggestions
    }

    public func commandHistory() async throws -> [CommandHistoryEntry] {
        let response: CommandHistoryResponse = try await send("GET", "/api/commands/history")
        return response.history
    }

    /// Runs a slash command. A 400 response still carries a structured
    /// `CommandRunResult` (needs_project, needs_confirm, unsupported), so it is
    /// decoded instead of being turned into a generic HTTP error.
    public func runCommand(input: String, projectId: String? = nil) async throws -> CommandRunResult {
        struct Body: Encodable {
            let input: String
            let projectId: String?
        }
        let request = try makeRequest("POST", "/api/commands/run", body: encode(Body(input: input, projectId: projectId)))
        let data: Data
        var status = 0
        do {
            let (payload, response) = try await session.data(for: request)
            data = payload
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch let error as URLError {
            throw APIError.network(Self.describe(error))
        }
        guard status == 200 || status == 400 else {
            throw decodeError(status: status, data: data)
        }
        do {
            return try decoder.decode(CommandRunResult.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    public func customCommands() async throws -> [CustomCommand] {
        let response: CustomCommandsResponse = try await send("GET", "/api/commands/custom")
        return response.commands
    }

    @discardableResult
    public func saveCustomCommand(name: String, description: String?, template: String) async throws -> OkResponse {
        struct Body: Encodable {
            let name: String
            let description: String?
            let template: String
        }
        return try await send("POST", "/api/commands/custom", body: encode(Body(name: name, description: description, template: template)))
    }

    @discardableResult
    public func deleteCustomCommand(name: String) async throws -> OkResponse {
        try await send("DELETE", "/api/commands/custom/\(name)")
    }

    // MARK: - Projects & files

    public func projects() async throws -> ProjectsResponse {
        try await send("GET", "/api/projects")
    }

    public func createProject(name: String, description: String? = nil) async throws -> Project {
        struct Body: Encodable {
            let name: String
            let description: String?
        }
        struct Response: Decodable {
            let project: Project
        }
        let response: Response = try await send("POST", "/api/projects", body: encode(Body(name: name, description: description)))
        return response.project
    }

    @discardableResult
    public func deleteProject(id: String) async throws -> OkResponse {
        try await send("DELETE", "/api/projects/\(id)", query: [URLQueryItem(name: "confirm", value: "true")])
    }

    public func files(projectId: String, path: String = "") async throws -> [FileEntry] {
        let response: FileListResponse = try await send(
            "GET",
            "/api/projects/\(projectId)/files",
            query: [URLQueryItem(name: "path", value: path)]
        )
        return response.entries
    }

    public func tree(projectId: String, path: String = "", depth: Int = 3) async throws -> [TreeNode] {
        let response: TreeResponse = try await send(
            "GET",
            "/api/projects/\(projectId)/tree",
            query: [
                URLQueryItem(name: "path", value: path),
                URLQueryItem(name: "depth", value: String(depth)),
            ]
        )
        return response.tree
    }

    public func readFile(projectId: String, path: String) async throws -> FileContent {
        try await send("GET", "/api/projects/\(projectId)/file", query: [URLQueryItem(name: "path", value: path)])
    }

    @discardableResult
    public func writeFile(projectId: String, path: String, content: String) async throws -> SaveFileResponse {
        struct Body: Encodable {
            let path: String
            let content: String
        }
        return try await send("PUT", "/api/projects/\(projectId)/file", body: encode(Body(path: path, content: content)))
    }

    @discardableResult
    public func renameFile(projectId: String, from: String, to: String) async throws -> OkResponse {
        struct Body: Encodable {
            let from: String
            let to: String
        }
        return try await send("POST", "/api/projects/\(projectId)/file/rename", body: encode(Body(from: from, to: to)))
    }

    @discardableResult
    public func copyFile(projectId: String, from: String, to: String) async throws -> OkResponse {
        struct Body: Encodable {
            let from: String
            let to: String
        }
        return try await send("POST", "/api/projects/\(projectId)/file/copy", body: encode(Body(from: from, to: to)))
    }

    @discardableResult
    public func deleteFile(projectId: String, path: String) async throws -> OkResponse {
        struct Body: Encodable {
            let path: String
            let confirm: Bool
        }
        return try await send("POST", "/api/projects/\(projectId)/file/delete", body: encode(Body(path: path, confirm: true)))
    }

    public func search(projectId: String, query: String, content: Bool = false) async throws -> [SearchHit] {
        let response: SearchResponse = try await send(
            "GET",
            "/api/projects/\(projectId)/search",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "mode", value: content ? "content" : "name"),
            ]
        )
        return response.hits
    }

    public func toolchain(projectId: String) async throws -> Toolchain {
        let response: ToolchainResponse = try await send("GET", "/api/projects/\(projectId)/deps")
        return response.toolchain
    }

    public func exportProject(projectId: String) async throws -> ExportResult {
        try await send("POST", "/api/projects/\(projectId)/export")
    }

    public func importProject(zipData: Data, name: String) async throws -> ImportResult {
        let request = try makeRequest(
            "POST",
            "/api/projects/import",
            body: zipData,
            contentType: "application/octet-stream"
        )
        var importRequest = request
        importRequest.setValue(name, forHTTPHeaderField: "x-project-name")
        let data = try await responseData(importRequest)
        do {
            return try decoder.decode(ImportResult.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    public func git(projectId: String, args: [String], confirm: Bool = false) async throws -> GitResult {
        struct Body: Encodable {
            let args: [String]
            let confirm: Bool
        }
        let request = try makeRequest(
            "POST",
            "/api/projects/\(projectId)/git",
            body: encode(Body(args: args, confirm: confirm))
        )
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 || status == 409 {
            do {
                return try decoder.decode(GitResult.self, from: data)
            } catch {
                throw APIError.decoding(error.localizedDescription)
            }
        }
        throw decodeError(status: status, data: data)
    }

    // MARK: - Terminal

    public func execute(projectId: String, command: String, confirm: Bool = false) async throws -> TerminalResult {
        struct Body: Encodable {
            let projectId: String
            let command: String
            let confirm: Bool
        }
        return try await send("POST", "/api/terminal/exec", body: encode(Body(projectId: projectId, command: command, confirm: confirm)))
    }

    public func terminalHistory(limit: Int = 50) async throws -> [TerminalRunRecord] {
        let response: TerminalHistoryResponse = try await send(
            "GET",
            "/api/terminal/history",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        return response.runs
    }

    // MARK: - Browser

    public func fetchPage(url: String) async throws -> PageResult {
        struct Body: Encodable {
            let url: String
        }
        return try await send("POST", "/api/browser/fetch", body: encode(Body(url: url)))
    }

    // MARK: - Agents

    public func agentTasks() async throws -> [AgentTaskSummary] {
        let response: AgentTasksResponse = try await send("GET", "/api/agents/tasks")
        return response.tasks
    }

    public func agentTask(id: String) async throws -> AgentTaskDetail {
        try await send("GET", "/api/agents/tasks/\(id)")
    }

    public func createAgentTask(goal: String, projectId: String? = nil, role: String = "coordinator") async throws -> AgentTaskSummary {
        struct Body: Encodable {
            let goal: String
            let projectId: String?
            let role: String
        }
        let response: AgentTaskResponse = try await send(
            "POST",
            "/api/agents/tasks",
            body: encode(Body(goal: goal, projectId: projectId, role: role))
        )
        return response.task
    }

    @discardableResult
    public func cancelAgentTask(id: String) async throws -> OkResponse {
        try await send("POST", "/api/agents/tasks/\(id)/cancel")
    }

    @discardableResult
    public func approveAgentTask(id: String) async throws -> AgentTaskResponse {
        try await send("POST", "/api/agents/tasks/\(id)/approve")
    }

    @discardableResult
    public func runAgentTask(id: String) async throws -> AgentTaskResponse {
        try await send("POST", "/api/agents/tasks/\(id)/run")
    }

    // MARK: - Usage / audit / settings / artifacts

    public func usage(days: Int = 30) async throws -> UsageResponse {
        try await send("GET", "/api/usage", query: [URLQueryItem(name: "days", value: String(days))])
    }

    public func audit(limit: Int = 50) async throws -> [AuditEntry] {
        let response: AuditResponse = try await send(
            "GET",
            "/api/audit",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        return response.logs
    }

    public func settings() async throws -> [String: JSONValue] {
        let response: SettingsResponse = try await send("GET", "/api/settings")
        return response.settings
    }

    @discardableResult
    public func setSetting(key: String, value: JSONValue) async throws -> OkResponse {
        struct Body: Encodable {
            let key: String
            let value: JSONValue
        }
        return try await send("PUT", "/api/settings", body: encode(Body(key: key, value: value)))
    }

    public func artifacts() async throws -> [Artifact] {
        let response: ArtifactsResponse = try await send("GET", "/api/artifacts")
        return response.artifacts
    }

    public func artifactData(name: String) async throws -> Data {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let request = try makeRequest("GET", "/api/artifacts/\(encoded)")
        return try await responseData(request)
    }

    public func artifactDownloadURL(name: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        let prefix = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        components.path = prefix + "/api/artifacts/\(encoded)"
        return components.url
    }
}

// MARK: - Settings shape used by the app

/// The gateway stores settings as arbitrary JSON. These are the keys the app
/// reads and writes; unknown keys are preserved by the server.
public enum SettingKey {
    public static let activeProject = "active_project"
    public static let defaultProvider = "default_provider"
    public static let defaultModel = "default_model"
    public static let temperature = "temperature"
    public static let maxTokens = "max_tokens"
    public static let effort = "effort"
    public static let boost = "boost"
    public static let offline = "offline"
    public static let fallbackOrder = "fallback_order"
}
