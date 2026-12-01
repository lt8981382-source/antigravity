import Foundation

/// On-device provider access for users who do not run the gateway.
///
/// This is deliberately limited to chat streaming. Workspace, terminal, git,
/// agents and command execution require the gateway and are reported as such.
public struct DirectAIConfig: Codable, Equatable, Sendable {
    public var kind: String
    public var model: String
    public var baseURL: String
    public var apiKey: String

    public init(kind: String, model: String, baseURL: String, apiKey: String) {
        self.kind = kind
        self.model = model
        self.baseURL = baseURL
        self.apiKey = apiKey
    }

    public static let storageKey = "direct-ai-config"

    public static let defaultConfig = DirectAIConfig(
        kind: "gemini",
        model: "gemini-2.0-flash",
        baseURL: DirectAI.defaultBaseURL(kind: "gemini"),
        apiKey: ""
    )

    public var isReady: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isEmpty && !baseURL.isEmpty
    }
}

public enum DirectAI {
    public static let kinds = ["gemini", "openai", "anthropic", "groq", "deepseek", "openrouter", "mistral", "qwen", "custom"]

    public static func label(kind: String) -> String {
        switch kind {
        case "gemini": return "Google Gemini"
        case "openai": return "OpenAI"
        case "anthropic": return "Anthropic"
        case "groq": return "Groq"
        case "deepseek": return "DeepSeek"
        case "openrouter": return "OpenRouter"
        case "mistral": return "Mistral"
        case "qwen": return "Qwen (DashScope)"
        case "custom": return "OpenAI-compatible (custom)"
        default: return kind
        }
    }

    public static func defaultBaseURL(kind: String) -> String {
        switch kind {
        case "gemini": return "https://generativelanguage.googleapis.com"
        case "openai": return "https://api.openai.com/v1"
        case "anthropic": return "https://api.anthropic.com"
        case "groq": return "https://api.groq.com/openai/v1"
        case "deepseek": return "https://api.deepseek.com/v1"
        case "openrouter": return "https://openrouter.ai/api/v1"
        case "mistral": return "https://api.mistral.ai/v1"
        case "qwen": return "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
        default: return ""
        }
    }

    public static func defaultModel(kind: String) -> String {
        switch kind {
        case "gemini": return "gemini-2.0-flash"
        case "openai": return "gpt-4o-mini"
        case "anthropic": return "claude-3-5-haiku-latest"
        case "groq": return "llama-3.1-8b-instant"
        case "deepseek": return "deepseek-chat"
        case "openrouter": return "openai/gpt-4o-mini"
        case "mistral": return "mistral-small-latest"
        case "qwen": return "qwen-plus"
        default: return ""
        }
    }

    public static func suggestedModels(kind: String) -> [String] {
        switch kind {
        case "gemini": return [
            "gemini-4-hydrogen",
            "gemini-4-carbon",
            "gemini-3.5-pro",
            "gemini-3.5-flash",
            "gemini-3-pro",
            "gemini-3-flash",
            "gemini-2.5-pro",
            "gemini-2.5-flash",
            "gemini-2.5-flash-lite",
            "gemini-2.0-flash-thinking-exp",
            "gemini-2.0-flash",
            "gemini-2.0-flash-lite",
            "gemini-1.5-pro",
            "gemini-1.5-flash",
        ]
        case "openai": return ["gpt-4.1", "gpt-4.1-mini", "gpt-4o", "gpt-4o-mini", "o3", "o3-mini", "o4-mini", "o1"]
        case "anthropic": return ["claude-opus-4-20250514", "claude-sonnet-4-20250514", "claude-3-7-sonnet-latest", "claude-3-5-sonnet-latest", "claude-3-5-haiku-latest"]
        case "groq": return ["llama-3.3-70b-versatile", "deepseek-r1-distill-llama-70b", "llama-3.1-8b-instant", "mixtral-8x7b-32768"]
        case "deepseek": return ["deepseek-reasoner", "deepseek-chat"]
        case "openrouter": return ["google/gemini-2.5-pro", "anthropic/claude-sonnet-4", "openai/gpt-4.1", "deepseek/deepseek-r1", "openai/gpt-4o-mini"]
        case "mistral": return ["mistral-large-latest", "codestral-latest", "mistral-small-latest"]
        case "qwen": return ["qwen-max", "qwen-plus", "qwen-turbo", "qwen2.5-coder-32b-instruct", "qwq-32b"]
        default: return []
        }
    }

    public static func estimateTokens(_ text: String) -> Int {
        max(1, Int(ceil(Double(text.count) / 4.0)))
    }
}

/// Streams chat completions directly from a provider, using a key kept in the
/// iOS Keychain. No request is made to the Antigravity gateway.
public final class DirectAIClient: @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 120
            configuration.timeoutIntervalForResource = 600
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    public func stream(
        config: DirectAIConfig,
        messages: [ChatMessage],
        temperature: Double = 0.5,
        maxTokens: Int = 1200
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard config.isReady else {
                        throw APIError(status: 0, code: "needs_config", message: "Chưa nhập API key/model cho chế độ Direct AI.")
                    }
                    switch config.kind {
                    case "gemini":
                        try await self.streamGemini(config: config, messages: messages, temperature: temperature, maxTokens: maxTokens, continuation: continuation)
                    case "anthropic":
                        try await self.streamAnthropic(config: config, messages: messages, temperature: temperature, maxTokens: maxTokens, continuation: continuation)
                    default:
                        try await self.streamOpenAICompatible(config: config, messages: messages, temperature: temperature, maxTokens: maxTokens, continuation: continuation)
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

    // MARK: - OpenAI-compatible

    private func streamOpenAICompatible(
        config: DirectAIConfig,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        guard let base = APIClient.normalizeBaseURL(config.baseURL) else {
            throw APIError.invalidURL(config.baseURL)
        }
        let url = base.appendingPathComponent("chat/completions")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": config.model,
            "stream": true,
            "temperature": temperature,
            "max_tokens": maxTokens,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
        ])

        let (bytes, response) = try await session.bytes(for: request)
        try await Self.validate(response, bytes: bytes)
        var parser = SSEParser()
        var chars = 0
        var tokensIn = 0
        var tokensOut = 0
        for try await line in bytes.lines {
            for event in parser.feed(line + "\n") {
                guard let data = event.data.data(using: .utf8) else { continue }
                if event.data == "[DONE]" { break }
                let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let error = (payload?["error"] as? [String: Any])?["message"] as? String {
                    throw APIError(status: 502, code: "provider_error", message: error)
                }
                if let usage = payload?["usage"] as? [String: Any] {
                    tokensIn = usage["prompt_tokens"] as? Int ?? tokensIn
                    tokensOut = usage["completion_tokens"] as? Int ?? tokensOut
                }
                let choices = payload?["choices"] as? [[String: Any]]
                let delta = choices?.first?["delta"] as? [String: Any]
                let text = (delta?["content"] as? String) ?? (choices?.first?["text"] as? String)
                if let text, !text.isEmpty {
                    chars += text.count
                    continuation.yield(.delta(text: text, provider: config.kind, model: config.model))
                }
            }
        }
        continuation.yield(.usage(tokensIn: tokensIn > 0 ? tokensIn : DirectAI.estimateTokens(messages.map(\.content).joined()), tokensOut: tokensOut > 0 ? tokensOut : DirectAI.estimateTokens(String(repeating: "x", count: chars))))
        continuation.yield(.done(provider: config.kind, model: config.model, chars: chars))
    }

    // MARK: - Gemini

    private func streamGemini(
        config: DirectAIConfig,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        guard let base = APIClient.normalizeBaseURL(config.baseURL) else {
            throw APIError.invalidURL(config.baseURL)
        }
        let cleanModel = config.model
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^models/", with: "", options: .regularExpression)
        let modelPath = cleanModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanModel
        var baseString = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let host = base.host?.lowercased(), host.contains("aistudio.google.com") || host.contains("makersuite.google.com") {
            baseString = "https://generativelanguage.googleapis.com"
        }
        baseString = baseString.replacingOccurrences(of: "/v1beta$", with: "", options: .regularExpression)
        baseString = baseString.replacingOccurrences(of: "/v1$", with: "", options: .regularExpression)
        let endpointString = "\(baseString)/v1beta/models/\(modelPath):streamGenerateContent"
        guard var components = URLComponents(string: endpointString) else {
            throw APIError.invalidURL(config.baseURL)
        }
        let cleanKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        components.queryItems = [
            URLQueryItem(name: "alt", value: "sse"),
            URLQueryItem(name: "key", value: cleanKey),
        ]
        guard let url = components.url else { throw APIError.invalidURL(config.baseURL) }

        let system = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n\n")
        var contents: [[String: Any]] = []
        for message in messages where message.role != "system" {
            contents.append([
                "role": message.role == "assistant" ? "model" : "user",
                "parts": [["text": message.content]],
            ])
        }
        var body: [String: Any] = [
            "contents": contents,
            "generationConfig": ["temperature": temperature, "maxOutputTokens": maxTokens],
        ]
        if !system.isEmpty {
            body["systemInstruction"] = ["parts": [["text": system]]]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(cleanKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await session.bytes(for: request)
        try await Self.validate(response, bytes: bytes)
        var parser = SSEParser()
        var chars = 0
        var tokensIn = 0
        var tokensOut = 0
        for try await line in bytes.lines {
            for event in parser.feed(line + "\n") {
                guard let data = event.data.data(using: .utf8) else { continue }
                guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let error = (payload["error"] as? [String: Any])?["message"] as? String {
                    throw APIError(status: 502, code: "provider_error", message: error)
                }
                if let usage = payload["usageMetadata"] as? [String: Any] {
                    tokensIn = usage["promptTokenCount"] as? Int ?? tokensIn
                    tokensOut = usage["candidatesTokenCount"] as? Int ?? tokensOut
                }
                let candidates = payload["candidates"] as? [[String: Any]]
                let parts = (candidates?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
                for part in parts ?? [] {
                    if let text = part["text"] as? String, !text.isEmpty {
                        chars += text.count
                        continuation.yield(.delta(text: text, provider: config.kind, model: config.model))
                    }
                }
            }
        }
        continuation.yield(.usage(tokensIn: tokensIn > 0 ? tokensIn : DirectAI.estimateTokens(messages.map(\.content).joined()), tokensOut: tokensOut > 0 ? tokensOut : DirectAI.estimateTokens(String(repeating: "x", count: chars))))
        continuation.yield(.done(provider: config.kind, model: config.model, chars: chars))
    }

    // MARK: - Anthropic

    private func streamAnthropic(
        config: DirectAIConfig,
        messages: [ChatMessage],
        temperature: Double,
        maxTokens: Int,
        continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation
    ) async throws {
        guard let base = APIClient.normalizeBaseURL(config.baseURL) else {
            throw APIError.invalidURL(config.baseURL)
        }
        let url = base.appendingPathComponent("v1/messages")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let system = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n\n")
        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": maxTokens,
            "temperature": temperature,
            "stream": true,
            "messages": messages.filter { $0.role != "system" }.map { ["role": $0.role == "assistant" ? "assistant" : "user", "content": $0.content] },
        ]
        if !system.isEmpty { body["system"] = system }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await session.bytes(for: request)
        try await Self.validate(response, bytes: bytes)
        var parser = SSEParser()
        var chars = 0
        var tokensIn = 0
        var tokensOut = 0
        for try await line in bytes.lines {
            for event in parser.feed(line + "\n") {
                guard let data = event.data.data(using: .utf8) else { continue }
                guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let type = payload["type"] as? String ?? event.event ?? ""
                if type == "error" {
                    let message = ((payload["error"] as? [String: Any])?["message"] as? String) ?? "Anthropic stream error"
                    throw APIError(status: 502, code: "provider_error", message: message)
                }
                if type == "message_start" {
                    let usage = (payload["message"] as? [String: Any])?["usage"] as? [String: Any]
                    tokensIn = usage?["input_tokens"] as? Int ?? tokensIn
                }
                if type == "message_delta" {
                    let usage = payload["usage"] as? [String: Any]
                    tokensOut = usage?["output_tokens"] as? Int ?? tokensOut
                }
                if type == "content_block_delta" {
                    let delta = payload["delta"] as? [String: Any]
                    if let text = delta?["text"] as? String, !text.isEmpty {
                        chars += text.count
                        continuation.yield(.delta(text: text, provider: config.kind, model: config.model))
                    }
                }
            }
        }
        continuation.yield(.usage(tokensIn: tokensIn > 0 ? tokensIn : DirectAI.estimateTokens(messages.map(\.content).joined()), tokensOut: tokensOut > 0 ? tokensOut : DirectAI.estimateTokens(String(repeating: "x", count: chars))))
        continuation.yield(.done(provider: config.kind, model: config.model, chars: chars))
    }

    // MARK: - Shared

    private static func validate(_ response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("Không nhận được phản hồi HTTP từ provider.")
        }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= 1024 { break }
                }
            } catch {
                // Ignore read errors while gathering diagnostics.
            }
            var detail = ""
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let err = obj["error"] as? [String: Any],
               let msg = err["message"] as? String {
                detail = msg
            } else if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                detail = String(text.prefix(240))
            }
            let message = detail.isEmpty
                ? "Provider trả về HTTP \(http.statusCode)."
                : "HTTP \(http.statusCode): \(detail)"
            throw APIError(status: http.statusCode, code: "provider_http", message: message)
        }
    }
}
