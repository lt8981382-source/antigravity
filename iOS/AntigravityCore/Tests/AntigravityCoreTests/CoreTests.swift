import XCTest
@testable import AntigravityCore

final class SSEParserTests: XCTestCase {
    func testFrameSplitAcrossChunks() {
        var parser = SSEParser()
        XCTAssertTrue(parser.feed("event: delta\n").isEmpty)
        XCTAssertTrue(parser.feed("data: {\"text\":\"hi\"}").isEmpty)
        let events = parser.feed("\n\n")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.event, "delta")
        XCTAssertEqual(events.first?.data, "{\"text\":\"hi\"}")
    }

    func testCRLFAndComments() {
        var parser = SSEParser()
        let events = parser.feed(": keep-alive\r\nevent: done\r\ndata: {}\r\n\r\n")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.event, "done")
    }

    func testMultipleFramesInOneChunk() {
        var parser = SSEParser()
        let events = parser.feed("data: a\n\ndata: b\n\n")
        XCTAssertEqual(events.map(\.data), ["a", "b"])
    }

    func testMultilineDataIsJoined() {
        var parser = SSEParser()
        let events = parser.feed("data: line1\ndata: line2\n\n")
        XCTAssertEqual(events.first?.data, "line1\nline2")
    }

    func testCommentOnlyFrameIsIgnored() {
        var parser = SSEParser()
        XCTAssertTrue(parser.feed(": ping\n\n").isEmpty)
    }
}

final class JSONValueTests: XCTestCase {
    func testDecodesAllKinds() throws {
        let json = "{\"s\":\"x\",\"n\":1.5,\"i\":2,\"b\":true,\"a\":[1,null],\"o\":{\"k\":\"v\"}}"
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        XCTAssertEqual(value["s"]?.stringValue, "x")
        XCTAssertEqual(value["n"]?.doubleValue, 1.5)
        XCTAssertEqual(value["i"]?.intValue, 2)
        XCTAssertEqual(value["b"]?.boolValue, true)
        XCTAssertEqual(value["a"]?.arrayValue?.count, 2)
        XCTAssertEqual(value["o"]?["k"]?.stringValue, "v")
    }

    func testPrettyPrintedContainsKeys() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data("{\"alpha\":1}".utf8))
        XCTAssertTrue(value.prettyPrinted.contains("alpha"))
    }
}

final class CommandCatalogTests: XCTestCase {
    private let sample = """
    {"generatedAt":"now","count":2,"groups":[
      {"group":"AI & Agent","commands":[
        {"name":"agent","group":"AI & Agent","description":"Tạo agent","usage":"/agent <goal>","capability":"provider","action":"agent.create","reason":null,"shortcut":null},
        {"name":"agents","group":"AI & Agent","description":"Danh sách agent","usage":"/agents","capability":"core","action":"agent.roster","reason":null,"shortcut":null}
      ]},
      {"group":"Session","commands":[
        {"name":"help","group":"Session","description":"Trợ giúp","usage":"/help","capability":"core","action":"help.show"}
      ]}
    ]}
    """

    func testDecodesAndSearches() throws {
        let snapshot = try JSONDecoder().decode(CommandCatalog.Snapshot.self, from: Data(sample.utf8))
        let catalog = CommandCatalog(groups: snapshot.groups, generatedAt: snapshot.generatedAt)
        XCTAssertEqual(catalog.total, 3)
        XCTAssertEqual(catalog.find("/help")?.name, "help")
        XCTAssertEqual(catalog.search("agent").first?.name, "agent")
        XCTAssertEqual(catalog.search("/agents").first?.name, "agents")
        XCTAssertTrue(catalog.search("trợ").contains { $0.name == "help" })
    }

    func testFallbackIsNeverEmpty() {
        XCTAssertGreaterThan(CommandCatalog.fallback.total, 0)
        XCTAssertNotNil(CommandCatalog.fallback.find("help"))
    }
}

final class BaseURLTests: XCTestCase {
    func testNormalizesHostPort() {
        XCTAssertEqual(APIClient.normalizeBaseURL("192.168.1.10:8787")?.absoluteString, "http://192.168.1.10:8787")
        XCTAssertEqual(APIClient.normalizeBaseURL("https://ai.example.com/")?.absoluteString, "https://ai.example.com")
        XCTAssertEqual(APIClient.normalizeBaseURL("https://example.com/prefix/")?.absoluteString, "https://example.com/prefix")
    }

    func testRejectsInvalidInput() {
        XCTAssertNil(APIClient.normalizeBaseURL(""))
        XCTAssertNil(APIClient.normalizeBaseURL("ftp://example.com"))
        XCTAssertNil(APIClient.normalizeBaseURL("   "))
    }
}

final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class APIClientTests: XCTestCase {
    private func makeClient() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return APIClient(baseURL: URL(string: "https://gateway.test")!, token: "tok-123", session: session)
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    func testHealthSendsNoAuthorization() async throws {
        var captured: URLRequest?
        MockURLProtocol.handler = { request in
            captured = request
            let body = Data("{\"status\":\"ok\",\"service\":\"test\"}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let client = makeClient()
        let health = try await client.health()
        XCTAssertEqual(health.status, "ok")
        XCTAssertNil(captured?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(captured?.url?.path, "/api/health")
    }

    func testLoginDecodesSessionAndIncludesPathPrefix() async throws {
        var captured: URLRequest?
        MockURLProtocol.handler = { request in
            captured = request
            let body = Data("{\"token\":\"abc\",\"expiresAt\":123,\"user\":{\"id\":\"u1\",\"email\":\"a@b.co\"}}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let client = APIClient(baseURL: URL(string: "https://gateway.test/base")!, session: URLSession(configuration: configuration))
        let session = try await client.login(email: "a@b.co", password: "password123")
        XCTAssertEqual(session.token, "abc")
        XCTAssertEqual(session.user.email, "a@b.co")
        XCTAssertEqual(captured?.url?.path, "/base/api/auth/login")
        XCTAssertEqual(captured?.httpMethod, "POST")
    }

    func testUnauthorizedProducesStructuredError() async throws {
        MockURLProtocol.handler = { request in
            let body = Data("{\"error\":{\"code\":\"unauthorized\",\"message\":\"Thiếu token\"}}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, body)
        }
        let client = makeClient()
        do {
            _ = try await client.me()
            XCTFail("expected error")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 401)
            XCTAssertEqual(error.code, "unauthorized")
            XCTAssertTrue(error.isUnauthorized)
        }
    }

    func testRunCommandDecodes400Body() async throws {
        MockURLProtocol.handler = { request in
            let body = Data("{\"ok\":false,\"status\":\"needs_confirm\",\"message\":\"Thêm --confirm\",\"command\":\"/delete\"}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!, body)
        }
        let client = makeClient()
        let result = try await client.runCommand(input: "/delete notes.txt")
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.status, "needs_confirm")
        XCTAssertEqual(result.command, "/delete")
    }

    func testProviderKeyIsSentOnceAndNeverReturned() async throws {
        MockURLProtocol.handler = { request in
            let body = Data("{\"provider\":{\"kind\":\"gemini\",\"label\":\"Gemini\",\"configured\":true,\"enabled\":true,\"source\":\"db\",\"baseUrl\":null,\"defaultModel\":\"gemini-2.0-flash\",\"keyHint\":\"AIza••••abcd\",\"hasAccountId\":false}}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let client = makeClient()
        let status = try await client.saveProvider(kind: "gemini", apiKey: "AIza-secret-abcd")
        XCTAssertTrue(status.configured)
        XCTAssertFalse(status.keyHint?.contains("secret") ?? true)
    }
}

final class DirectAITests: XCTestCase {
    func testDefaultsAreConsistent() {
        for kind in DirectAI.kinds where kind != "custom" {
            XCTAssertFalse(DirectAI.defaultBaseURL(kind: kind).isEmpty, kind)
            XCTAssertFalse(DirectAI.defaultModel(kind: kind).isEmpty, kind)
            XCTAssertFalse(DirectAI.suggestedModels(kind: kind).isEmpty, kind)
        }
    }

    func testConfigReadiness() {
        var config = DirectAIConfig.defaultConfig
        XCTAssertFalse(config.isReady)
        config.apiKey = "key"
        XCTAssertTrue(config.isReady)
        config.model = ""
        XCTAssertFalse(config.isReady)
    }

    func testEstimateTokens() {
        XCTAssertEqual(DirectAI.estimateTokens("abcd"), 1)
        XCTAssertEqual(DirectAI.estimateTokens(String(repeating: "a", count: 40)), 10)
    }
}


final class LocalIOSFeaturesTests: XCTestCase {
    private func makeTempWorkspace() throws -> (LocalWorkspace, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("antigravity-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (LocalWorkspace(rootURL: dir), dir)
    }

    func testLocalWorkspaceCRUDAndPathJail() throws {
        let (ws, tempDir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let project = try ws.createProject(name: "demo-app")
        XCTAssertEqual(project.id, "demo-app")
        XCTAssertEqual(ws.listProjects().count, 1)

        try ws.writeFile(projectId: project.id, path: "src/hello.js", content: "console.log('hi');")
        let read = try ws.readFile(projectId: project.id, path: "src/hello.js")
        XCTAssertEqual(read.content, "console.log('hi');")

        let hits = try ws.search(projectId: project.id, query: "console", searchContent: true)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.path, "src/hello.js")

        XCTAssertThrowsError(try ws.resolve(projectId: project.id, relativePath: "../../etc/passwd"))
    }

    func testLocalTerminalCommandsAndJavaScriptCore() throws {
        let (ws, tempDir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let project = try ws.createProject(name: "js-proj")
        let term = LocalTerminal(workspace: ws)

        let echoRes = term.execute(command: "echo \"console.log(6 * 7)\" > app.js", projectId: project.id)
        XCTAssertEqual(echoRes.exitCode, 0)

        let jsRes = term.execute(command: "js app.js", projectId: project.id)
        XCTAssertEqual(jsRes.exitCode, 0)
        XCTAssertEqual(jsRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "42")

        let evalRes = term.execute(command: "eval 10 + 5", projectId: project.id)
        XCTAssertEqual(evalRes.exitCode, 0)
        XCTAssertEqual(evalRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "15")

        let rmRes = term.execute(command: "rm -rf app.js", projectId: project.id, confirm: false)
        XCTAssertEqual(rmRes.risk, "risky")
    }

    func testGoogleOAuthPKCEConfigAndCallback() throws {
        let cfg = GoogleAuthConfig(clientId: "12345-abc.apps.googleusercontent.com")
        XCTAssertTrue(cfg.isConfigured)
        XCTAssertEqual(cfg.callbackScheme, "com.googleusercontent.apps.12345-abc")

        let session = try GoogleOAuthPKCE.makeSession(config: cfg)
        XCTAssertTrue(session.authorizationURL.absoluteString.contains("accounts.google.com"))
        XCTAssertTrue(session.authorizationURL.absoluteString.contains("code_challenge_method=S256"))

        let callback = URL(string: "\(session.callbackScheme):/oauth2redirect?code=test-code&state=\(session.state)")!
        let code = try GoogleOAuthPKCE.extractCode(from: callback, expectedState: session.state)
        XCTAssertEqual(code, "test-code")
    }

    func testLocalAgentParsesToolBlocks() throws {
        let (ws, tempDir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let agent = LocalCodingAgent(directAI: DirectAIClient(), workspace: ws, terminal: LocalTerminal(workspace: ws))

        let sample = """
        Để tôi tạo file và chạy thử:
        ```tool:write_file
        path: main.js
        ---
        console.log("ok");
        ```
        ```tool:run_cmd
        js main.js
        ```
        """
        let actions = agent.parseToolBlocks(from: sample)
        XCTAssertEqual(actions, [
            .writeFile(path: "main.js", content: "console.log(\"ok\");"),
            .runCmd(command: "js main.js"),
        ])
    }
}
