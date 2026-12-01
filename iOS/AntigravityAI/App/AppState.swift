import Foundation
import SwiftUI
import AntigravityCore

enum GatewayStatus: Equatable {
    case unknown
    case online(version: String?)
    case offline(String)

    var label: String {
        switch self {
        case .unknown: return "Đang kiểm tra…"
        case .online(let version): return version.map { "Gateway online · v\($0)" } ?? "Gateway online"
        case .offline: return "Gateway offline"
        }
    }

    var color: Color {
        switch self {
        case .unknown: return Theme.textSecondary
        case .online: return Theme.success
        case .offline: return Theme.danger
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    enum Phase: Equatable {
        case splash
        case login
        case ready
    }

    // MARK: Published state

    @Published private(set) var phase: Phase = .splash
    @Published var user: User?
    @Published var baseURLString: String
    @Published var gatewayStatus: GatewayStatus = .unknown
    @Published var projects: [Project] = []
    @Published var activeProjectId: String?
    @Published var providers: [ProviderCatalogItem] = []
    @Published var gatewaySettings: [String: JSONValue] = [:]
    @Published var isBusy = false
    @Published var lastError: String?
    @Published var toast: Toast?
    @Published var isCommandPalettePresented = false
    @Published var commandPaletteSeed = ""
    @Published var usingDirectAI: Bool
    @Published var directConfig: DirectAIConfig
    @Published var googleConfig: GoogleAuthConfig
    @Published var googleAccount: GoogleAccount?
    @Published var catalog: CommandCatalog

    // MARK: Services

    let api: APIClient
    let directAI = DirectAIClient()
    let localWorkspace = LocalWorkspace()
    let localTerminal: LocalTerminal
    let localAgent: LocalCodingAgent
    let googleSignIn = GoogleSignInPresenter()
    let keychain: KeychainStore

    private var didBoot = false
    private var splashFinished = false
    private var sessionToken: String?

    private enum Storage {
        static let baseURL = "gateway-url"
        static let directMode = "direct-mode-enabled"
        static let tokenAccount = "session-token"
    }

    // MARK: Init

    init() {
        let defaults = UserDefaults.standard
        let savedURL = defaults.string(forKey: Storage.baseURL) ?? "http://192.168.1.10:8787"
        baseURLString = savedURL
        let url = APIClient.normalizeBaseURL(savedURL) ?? URL(string: "http://127.0.0.1:8787")!
        let store = KeychainStore()
        keychain = store
        let token = store.string(for: Storage.tokenAccount)
        sessionToken = token
        api = APIClient(baseURL: url, token: token)
        usingDirectAI = defaults.bool(forKey: Storage.directMode)
        directConfig = store.codable(DirectAIConfig.self, for: DirectAIConfig.storageKey) ?? .defaultConfig
        googleConfig = store.codable(GoogleAuthConfig.self, for: GoogleAuthConfig.storageKey) ?? GoogleAuthConfig()
        googleAccount = store.codable(GoogleAccount.self, for: GoogleAccount.storageKey)
        localTerminal = LocalTerminal(workspace: localWorkspace)
        localAgent = LocalCodingAgent(directAI: directAI, workspace: localWorkspace, terminal: localTerminal)
        catalog = CommandCatalog.loadBundled() ?? .fallback
        if usingDirectAI {
            loadLocalProjects()
        }
    }

    // MARK: Derived

    var activeProject: Project? {
        projects.first { $0.id == activeProjectId }
    }

    var isAuthenticated: Bool { user != nil || usingDirectAI }

    var providerCount: Int {
        providers.filter { $0.status.configured && $0.status.enabled }.count
    }

    var hasProvider: Bool { providerCount > 0 }

    var defaultProviderKind: String? {
        gatewaySettings[SettingKey.defaultProvider]?.stringValue
    }

    var defaultModelName: String? {
        gatewaySettings[SettingKey.defaultModel]?.stringValue
    }

    var preferredProvider: String {
        defaultProviderKind ?? providers.first(where: { $0.status.configured })?.kind ?? "gemini"
    }

    var preferredModel: String? {
        if let model = defaultModelName, !model.isEmpty { return model }
        return providers.first(where: { $0.kind == preferredProvider })?.status.defaultModel
    }

    // MARK: Boot

    func boot() async {
        guard !didBoot else { return }
        didBoot = true
        let started = Date()

        Task { await self.bootstrapNetwork() }

        let elapsed = Date().timeIntervalSince(started)
        if elapsed < 3.0 {
            try? await Task.sleep(nanoseconds: UInt64((3.0 - elapsed) * 1_000_000_000))
        }
        splashFinished = true
        if isAuthenticated {
            phase = .ready
        } else if phase != .login {
            phase = .login
        }
    }

    private func bootstrapNetwork() async {
        if sessionToken != nil {
            do {
                let me = try await withTimeout(6) { try await self.api.me() }
                user = me.user
                gatewaySettings = me.settings ?? [:]
                await refreshProjects(silent: true)
                await refreshProviders(silent: true)
            } catch {
                if let apiError = error as? APIError, apiError.isUnauthorized {
                    clearSession()
                } else {
                    gatewayStatus = .offline(Self.message(for: error))
                }
            }
        }
        await refreshHealth()
        if splashFinished, !usingDirectAI, user != nil, phase == .login {
            phase = .ready
        }
    }

    func refreshHealth() async {
        guard let url = APIClient.normalizeBaseURL(baseURLString) else {
            gatewayStatus = .offline("URL không hợp lệ")
            return
        }
        api.setBaseURL(url)
        do {
            let health = try await withTimeout(4) { try await self.api.health() }
            gatewayStatus = health.status == "ok" ? .online(version: health.version) : .offline("Phản hồi lạ")
        } catch {
            gatewayStatus = .offline(Self.message(for: error))
        }
    }

    // MARK: Auth

    func login(email: String, password: String) async -> Bool {
        guard prepareBaseURL() else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let session = try await api.login(email: email, password: password)
            apply(session: session)
            await afterLogin()
            return true
        } catch {
            present(error)
            return false
        }
    }

    func register(email: String, password: String, displayName: String? = nil) async -> Bool {
        guard prepareBaseURL() else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            let session = try await api.register(email: email, password: password, displayName: displayName)
            apply(session: session)
            await afterLogin()
            return true
        } catch {
            present(error)
            return false
        }
    }

    private func apply(session: AuthSession) {
        user = session.user
        sessionToken = session.token
        api.setToken(session.token)
        try? keychain.set(session.token, for: Storage.tokenAccount)
        UserDefaults.standard.set(baseURLString, forKey: Storage.baseURL)
        usingDirectAI = false
        UserDefaults.standard.set(false, forKey: Storage.directMode)
        gatewayStatus = .online(version: nil)
    }

    private func afterLogin() async {
        phase = .ready
        await refreshHealth()
        await refreshProjects(silent: true)
        await refreshProviders(silent: true)
        await refreshSettings()
    }

    func logout() async {
        if user != nil { _ = try? await api.logout() }
        clearSession()
        user = nil
        projects = []
        providers = []
        activeProjectId = nil
        gatewaySettings = [:]
        usingDirectAI = false
        UserDefaults.standard.set(false, forKey: Storage.directMode)
        phase = .login
    }

    private func clearSession() {
        api.setToken(nil)
        sessionToken = nil
        keychain.remove(Storage.tokenAccount)
    }

    // MARK: Direct AI mode & Google Sign-In

    func enableDirectMode() {
        usingDirectAI = true
        phase = .ready
        UserDefaults.standard.set(true, forKey: Storage.directMode)
        saveDirectConfig(directConfig)
        loadLocalProjects()
        showToast("Đã bật Direct AI + Local Workspace trên iOS", style: .success)
    }

    func saveGoogleConfig(_ config: GoogleAuthConfig) {
        googleConfig = config
        try? keychain.setCodable(config, for: GoogleAuthConfig.storageKey)
    }

    func signInWithGoogle() async -> Bool {
        guard googleConfig.isConfigured else {
            lastError = "Chưa cấu hình Google OAuth Client ID (dạng xxx.apps.googleusercontent.com)."
            return false
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let account = try await googleSignIn.signIn(config: googleConfig)
            googleAccount = account
            try? keychain.setCodable(account, for: GoogleAccount.storageKey)
            enableDirectMode()
            showToast("Đã đăng nhập Google: \(account.email)", style: .success)
            return true
        } catch {
            present(error)
            return false
        }
    }

    func signOutGoogle() {
        googleAccount = nil
        keychain.remove(GoogleAccount.storageKey)
        showToast("Đã đăng xuất Google", style: .info)
    }

    func loadLocalProjects() {
        var list = localWorkspace.listProjects()
        if list.isEmpty, let starter = try? localWorkspace.createProject(name: "my-project") {
            list = [starter]
        }
        projects = list
        if let current = activeProjectId, projects.contains(where: { $0.id == current }) {
            // keep
        } else {
            activeProjectId = projects.first?.id
        }
    }

    func disableDirectMode() {
        usingDirectAI = false
        UserDefaults.standard.set(false, forKey: Storage.directMode)
        phase = user == nil ? .login : .ready
        showToast("Đã tắt Direct AI", style: .info)
    }

    func saveDirectConfig(_ config: DirectAIConfig) {
        directConfig = config
        try? keychain.setCodable(config, for: DirectAIConfig.storageKey)
        UserDefaults.standard.set(true, forKey: Storage.directMode)
    }

    // MARK: Base URL & session errors

    @discardableResult
    func prepareBaseURL() -> Bool {
        guard let url = APIClient.normalizeBaseURL(baseURLString) else {
            lastError = "URL gateway không hợp lệ. Ví dụ: http://192.168.1.10:8787"
            return false
        }
        baseURLString = url.absoluteString
        api.setBaseURL(url)
        UserDefaults.standard.set(baseURLString, forKey: Storage.baseURL)
        return true
    }

    func updateBaseURL(_ raw: String) {
        baseURLString = raw
        prepareBaseURL()
    }

    private func handleSessionError(_ error: Error) -> Bool {
        if let apiError = error as? APIError, apiError.isUnauthorized {
            clearSession()
            user = nil
            providerSessionExpiredNotice()
            return true
        }
        return false
    }

    private func providerSessionExpiredNotice() {
        if usingDirectAI { return }
        lastError = "Phiên đăng nhập đã hết hạn. Đăng nhập lại để tiếp tục."
        if splashFinished { phase = .login }
    }

    // MARK: Projects

    func refreshProjects(silent: Bool = false) async {
        if usingDirectAI {
            loadLocalProjects()
            return
        }
        guard api.token != nil else { return }
        do {
            let response = try await api.projects()
            projects = response.projects
            if let active = response.activeProjectId, projects.contains(where: { $0.id == active }) {
                activeProjectId = active
            } else if let current = activeProjectId, projects.contains(where: { $0.id == current }) {
                // keep
            } else {
                activeProjectId = projects.first?.id
            }
        } catch {
            if !handleSessionError(error) && !silent { present(error) }
        }
    }

    func createProject(name: String) async -> Project? {
        if usingDirectAI {
            do {
                let project = try localWorkspace.createProject(name: name)
                loadLocalProjects()
                activeProjectId = project.id
                showToast("Đã tạo project local \(project.name)", style: .success)
                return project
            } catch {
                present(error)
                return nil
            }
        }
        guard prepareBaseURL() else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            let project = try await api.createProject(name: name)
            projects.insert(project, at: 0)
            activeProjectId = project.id
            showToast("Đã tạo project \(project.name)", style: .success)
            return project
        } catch {
            present(error)
            return nil
        }
    }

    func selectProject(_ project: Project?) {
        activeProjectId = project?.id
        guard let project, !usingDirectAI else { return }
        Task {
            try? await api.setSetting(key: SettingKey.activeProject, value: .string(project.id))
        }
    }

    func deleteProject(_ project: Project) async {
        if usingDirectAI {
            do {
                try localWorkspace.deleteProject(id: project.id)
                loadLocalProjects()
                showToast("Đã xoá project local", style: .success)
            } catch {
                present(error)
            }
            return
        }
        do {
            try await api.deleteProject(id: project.id)
            projects.removeAll { $0.id == project.id }
            if activeProjectId == project.id { activeProjectId = projects.first?.id }
            showToast("Đã xoá project", style: .success)
        } catch {
            present(error)
        }
    }

    // MARK: Providers & settings

    func refreshProviders(silent: Bool = false) async {
        guard api.token != nil else { return }
        do {
            providers = try await api.providers()
        } catch {
            if !handleSessionError(error) && !silent { present(error) }
        }
    }

    func refreshSettings() async {
        guard api.token != nil else { return }
        do {
            gatewaySettings = try await api.settings()
        } catch {
            _ = handleSessionError(error)
        }
    }

    func updateSetting(key: String, value: JSONValue) async {
        gatewaySettings[key] = value
        do {
            try await api.setSetting(key: key, value: value)
            if key == SettingKey.defaultProvider || key == SettingKey.defaultModel {
                await refreshSettings()
            }
        } catch {
            present(error)
        }
    }

    // MARK: Commands

    func openCommandPalette(seed: String = "") {
        commandPaletteSeed = seed
        isCommandPalettePresented = true
    }

    func runCommand(_ input: String) async -> CommandRunResult? {
        guard prepareBaseURL() else { return nil }
        do {
            let result = try await api.runCommand(input: input, projectId: activeProjectId)
            if result.ok, ["/new", "/open", "/fork"].contains(where: { input.hasPrefix($0) }) {
                await refreshProjects(silent: true)
            }
            return result
        } catch {
            if !handleSessionError(error) { present(error) }
            return nil
        }
    }

    // MARK: Feedback helpers

    func showToast(_ message: String, style: Toast.Style = .info) {
        let newToast = Toast(message: message, style: style)
        toast = newToast
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self?.toast?.id == newToast.id {
                self?.toast = nil
            }
        }
    }

    func present(_ error: Error) {
        lastError = Self.message(for: error)
    }

    func clearError() {
        lastError = nil
    }

    static func message(for error: Error) -> String {
        if let apiError = error as? APIError { return apiError.message }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    // MARK: Timeout helper

    private func withTimeout<T>(_ seconds: Double, _ operation: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw APIError.network("Hết thời gian chờ (\(Int(seconds))s).")
            }
            guard let first = try await group.next() else {
                throw APIError.network("Không có phản hồi.")
            }
            group.cancelAll()
            return first
        }
    }
}
