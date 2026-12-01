import SwiftUI
import AntigravityCore

struct SettingsView: View {
    @EnvironmentObject private var app: AppState

    @State private var serverURL = ""
    @State private var showLogoutConfirm = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.surfaceHigh)
                            .frame(width: 52, height: 52)
                        Image(systemName: "sparkles")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Theme.brandGradient)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ANTIGRAVITY AI")
                            .font(.system(.subheadline, design: .rounded).weight(.heavy))
                            .tracking(1.5)
                            .foregroundStyle(Theme.brandGradient)
                        Text("by dang van an - dvamod2k15")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                        Text("v1.0.0 · Full Edition")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Theme.surface)

            Section {
                HStack {
                    Text("Trạng thái")
                    Spacer()
                    Circle().fill(app.gatewayStatus.color).frame(width: 7, height: 7)
                    Text(app.usingDirectAI ? "Direct AI" : app.gatewayStatus.label)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                if !app.usingDirectAI {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gateway URL")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                        HStack(spacing: 8) {
                            TextField("http://192.168.1.10:8787", text: $serverURL)
                                .font(.system(.footnote, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                            Button("Lưu") {
                                app.updateBaseURL(serverURL)
                                Task {
                                    await app.refreshHealth()
                                    if app.user != nil { await app.refreshProjects(silent: true) }
                                }
                                app.showToast("Đã lưu gateway URL", style: .success)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.purpleBright)
                        }
                    }
                    .padding(.vertical, 2)

                    if let user = app.user {
                        HStack {
                            Text("Tài khoản")
                            Spacer()
                            Text(user.email)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                NavigationLink {
                    ProvidersView()
                } label: {
                    Label("Providers", systemImage: "key.fill")
                }
                NavigationLink {
                    GatewaySettingsView()
                } label: {
                    Label("Gateway settings", systemImage: "slider.horizontal.3")
                }
            } header: {
                Text("Gateway")
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle(isOn: Binding(
                    get: { app.usingDirectAI },
                    set: { value in
                        if value { app.enableDirectMode() } else { app.disableDirectMode() }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Direct AI trên thiết bị")
                        Text("Chat bằng API key trong Keychain, không cần gateway.")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .tint(Theme.teal)

                NavigationLink {
                    DirectAISettingsView()
                } label: {
                    Label("Cấu hình Direct AI", systemImage: "iphone.gen3")
                }
            } header: {
                Text("Direct AI")
            }
            .listRowBackground(Theme.surface)

            Section {
                NavigationLink {
                    CommandPaletteView(embedded: true)
                } label: {
                    HStack {
                        Label("Command Palette", systemImage: "command")
                        Spacer()
                        Text("\(app.catalog.total) lệnh")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                NavigationLink {
                    UsageView()
                } label: {
                    Label("Usage", systemImage: "chart.bar.fill")
                }
                NavigationLink {
                    AuditView()
                } label: {
                    Label("Audit log", systemImage: "list.bullet.rectangle")
                }
                NavigationLink {
                    ArtifactsView()
                } label: {
                    Label("Artifacts", systemImage: "shippingbox.fill")
                }
            } header: {
                Text("Vận hành")
            }
            .listRowBackground(Theme.surface)

            Section {
                NavigationLink {
                    AboutView()
                } label: {
                    Label("Về app & bảo mật", systemImage: "info.circle")
                }
            } header: {
                Text("Thông tin")
            }
            .listRowBackground(Theme.surface)

            Section {
                if app.user != nil {
                    Button(role: .destructive) {
                        showLogoutConfirm = true
                    } label: {
                        Label("Đăng xuất", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .listRowBackground(Theme.surface)

            Section {
                Text("Không hardcode API key · Không vượt quota · Không giả lập kết quả. Unsupported command luôn hiện lý do.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
            .listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .commandPaletteToolbar()
        .onAppear { serverURL = app.baseURLString }
        .confirmationDialog("Đăng xuất khỏi gateway?", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("Đăng xuất", role: .destructive) {
                Task { await app.logout() }
            }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("Token phiên sẽ bị xoá khỏi Keychain. Project và provider vẫn nằm trên gateway.")
        }
        .refreshable {
            await app.refreshHealth()
            await app.refreshProviders(silent: true)
        }
    }
}

// MARK: - Gateway settings

struct GatewaySettingsView: View {
    @EnvironmentObject private var app: AppState

    @State private var provider = ""
    @State private var model = ""
    @State private var temperature = 0.5
    @State private var maxTokens = 1200.0
    @State private var allowFallback = true
    @State private var offline = false
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Model mặc định") {
                Picker("Provider", selection: $provider) {
                    Text("Theo gateway").tag("")
                    ForEach(app.providers) { item in
                        Text(item.label).tag(item.kind)
                    }
                }
                TextField("Model (tuỳ chọn)", text: $model)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let current = app.providers.first(where: { $0.kind == provider }) {
                    Menu {
                        ForEach(current.suggestedModels, id: \.self) { item in
                            Button(item) { model = item }
                        }
                    } label: {
                        Label("Gợi ý model", systemImage: "list.bullet")
                            .font(.caption)
                    }
                }
            }

            Section("Tham số") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text(String(format: "%.2f", temperature))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Theme.purpleBright)
                    }
                    Slider(value: $temperature, in: 0...2, step: 0.05)
                        .tint(Theme.purpleBright)
                }
                VStack(alignment: .leading) {
                    HStack {
                        Text("Max tokens")
                        Spacer()
                        Text("\(Int(maxTokens))")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Theme.purpleBright)
                    }
                    Slider(value: $maxTokens, in: 256...8192, step: 128)
                        .tint(Theme.purpleBright)
                }
                Toggle("Fallback provider khi lỗi", isOn: $allowFallback)
                    .tint(Theme.purpleBright)
                Toggle("Chế độ offline (chỉ lệnh local)", isOn: $offline)
                    .tint(Theme.purpleBright)
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    Label("Lưu settings", systemImage: "checkmark.circle.fill")
                }
                .disabled(!loaded)
            } footer: {
                Text("Fallback chỉ chuyển provider khi provider hiện tại lỗi; không vượt quota hay giả lập phản hồi.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Gateway settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        await app.refreshSettings()
        provider = app.gatewaySettings[SettingKey.defaultProvider]?.stringValue ?? ""
        model = app.gatewaySettings[SettingKey.defaultModel]?.stringValue ?? ""
        if let value = app.gatewaySettings[SettingKey.temperature]?.doubleValue { temperature = value }
        if let value = app.gatewaySettings[SettingKey.maxTokens]?.intValue { maxTokens = Double(value) }
        loaded = true
    }

    private func save() async {
        await app.updateSetting(key: SettingKey.defaultProvider, value: provider.isEmpty ? .null : .string(provider))
        await app.updateSetting(key: SettingKey.defaultModel, value: model.isEmpty ? .null : .string(model))
        await app.updateSetting(key: SettingKey.temperature, value: .number(temperature))
        await app.updateSetting(key: SettingKey.maxTokens, value: .number(maxTokens))
        await app.updateSetting(key: SettingKey.offline, value: .bool(offline))
        await app.updateSetting(key: SettingKey.effort, value: .string(allowFallback ? "balanced" : "strict"))
        app.showToast("Đã lưu gateway settings", style: .success)
    }
}

// MARK: - Usage

struct UsageView: View {
    @EnvironmentObject private var app: AppState
    @State private var days = 30
    @State private var usage: UsageResponse?
    @State private var loading = false

    var body: some View {
        List {
            Section {
                Picker("Khoảng thời gian", selection: $days) {
                    Text("7 ngày").tag(7)
                    Text("30 ngày").tag(30)
                    Text("90 ngày").tag(90)
                }
                .pickerStyle(.segmented)
                .onChange(of: days) { _ in Task { await load() } }
            }
            .listRowBackground(Theme.surface)

            if loading {
                LoadingRow().listRowBackground(Theme.surface)
            } else if let usage {
                if usage.usage.isEmpty {
                    Text("Chưa có lượt gọi AI nào trong \(usage.days) ngày.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .listRowBackground(Theme.surface)
                } else {
                    ForEach(usage.usage) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(row.provider)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.purpleBright)
                                Text(row.model)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(row.calls) calls")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            HStack(spacing: 14) {
                                Label("\(row.tokensIn) in", systemImage: "arrow.down")
                                Label("\(row.tokensOut) out", systemImage: "arrow.up")
                            }
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                        }
                        .listRowBackground(Theme.surface)
                    }
                    Section {
                        let totalIn = usage.usage.reduce(Int64(0)) { $0 + $1.tokensIn }
                        let totalOut = usage.usage.reduce(Int64(0)) { $0 + $1.tokensOut }
                        LabeledContent("Tổng tokens vào", value: "\(totalIn)")
                        LabeledContent("Tổng tokens ra", value: "\(totalOut)")
                        LabeledContent("Tổng lượt gọi", value: "\(usage.usage.reduce(Int64(0)) { $0 + $1.calls })")
                    }
                    .listRowBackground(Theme.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            usage = try await app.api.usage(days: days)
        } catch {
            app.present(error)
        }
    }
}

// MARK: - Audit

struct AuditView: View {
    @EnvironmentObject private var app: AppState
    @State private var logs: [AuditEntry] = []
    @State private var loading = false

    var body: some View {
        List {
            if loading {
                LoadingRow().listRowBackground(Theme.surface)
            } else if logs.isEmpty {
                Text("Chưa có audit log.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .listRowBackground(Theme.surface)
            } else {
                ForEach(logs) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.action)
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .foregroundStyle(Theme.purpleBright)
                            Spacer()
                            Text(TimeFormat.short(entry.createdAt))
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        if let detail = entry.detail {
                            Text(detail.displayText)
                                .font(.caption2)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(3)
                        }
                        if let ip = entry.ip {
                            Text(ip)
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Audit log")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            logs = try await app.api.audit(limit: 100)
        } catch {
            app.present(error)
        }
    }
}

// MARK: - Artifacts

struct ArtifactsView: View {
    @EnvironmentObject private var app: AppState
    @State private var artifacts: [Artifact] = []
    @State private var loading = false
    @State private var previewName: String?
    @State private var previewData: Data?
    @State private var showShare = false

    var body: some View {
        List {
            if loading {
                LoadingRow().listRowBackground(Theme.surface)
            } else if artifacts.isEmpty {
                Text("Chưa có artifact. Dùng `/export` để nén project thành zip trên gateway.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .listRowBackground(Theme.surface)
            } else {
                ForEach(artifacts) { artifact in
                    Button {
                        Task { await preview(artifact) }
                    } label: {
                        HStack {
                            Image(systemName: "doc.zipper")
                                .foregroundStyle(Theme.purpleBright)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artifact.name)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(Theme.text)
                                Text("\(ByteCountFormatter.string(fromByteCount: artifact.size, countStyle: .file)) · \(TimeFormat.short(artifact.modifiedAt))")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Artifacts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: Binding(
            get: { previewName.map(SharePayload.init) },
            set: { previewName = $0?.text }
        )) { payload in
            NavigationStack {
                Group {
                    if let previewData, let text = String(data: previewData, encoding: .utf8) {
                        ScrollView {
                            Text(text)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(14)
                        }
                    } else {
                        EmptyStateView(icon: "doc.zipper", title: payload.text, message: "Artifact nhị phân. Dùng nút Chia sẻ để lưu ra Files.")
                    }
                }
                .background(Theme.background)
                .navigationTitle(payload.text)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if previewData != nil {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button {
                                showShare = true
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(Theme.purpleBright)
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: [previewData ?? Data()])
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            artifacts = try await app.api.artifacts()
        } catch {
            app.present(error)
        }
    }

    private func preview(_ artifact: Artifact) async {
        do {
            previewData = try await app.api.artifactData(name: artifact.name)
            previewName = artifact.name
        } catch {
            app.present(error)
        }
    }
}

// MARK: - About

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ANTIGRAVITY AI")
                            .font(.system(.headline, design: .rounded).weight(.heavy))
                            .tracking(1.5)
                            .foregroundStyle(Theme.brandGradient)
                        Text("Mobile Full Edition · v1.0.0")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Text("by dang van an - dvamod2k15")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(title: "Cam kết", icon: "checkmark.shield")
                        bullet("Không hardcode API key trong app hoặc repo.")
                        bullet("Không có cơ chế vượt quota nhà cung cấp AI.")
                        bullet("Không giả lập kết quả lệnh; lệnh không hỗ trợ trả status unsupported kèm lý do.")
                        bullet("Terminal chạy trong sandbox, chặn path traversal và lệnh nguy hiểm.")
                        bullet("Browser chặn SSRF tới địa chỉ nội bộ/metadata cloud.")
                        bullet("Mật khẩu hash scrypt; token phiên lưu Keychain trên iOS.")
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(title: "Thành phần", icon: "square.stack.3d.up")
                        bullet("SwiftUI iOS 16+, không dependency bên thứ ba.")
                        bullet("Gateway Node 26 native TypeScript + SQLite.")
                        bullet("\(CommandCatalogBundle.total) lệnh trong palette, phân loại capability.")
                        bullet("Providers: Gemini, OpenAI, Anthropic, DeepSeek, Groq, OpenRouter, Mistral, Qwen, Hugging Face, Cloudflare, Ollama, custom.")
                    }
                }

                Text("Giấy phép: mã nguồn phục vụ học tập/cá nhân. Bạn tự chịu trách nhiệm với API key và chi phí provider.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(18)
        }
        .screenBackground()
        .navigationTitle("Về app")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Theme.purpleBright).frame(width: 4, height: 4).padding(.top, 6)
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Small helper so About can show the palette size without loading AppState.
enum CommandCatalogBundle {
    static var total: Int {
        (CommandCatalog.loadBundled() ?? .fallback).total
    }
}
