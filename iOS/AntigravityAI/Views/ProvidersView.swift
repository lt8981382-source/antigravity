import SwiftUI
import AntigravityCore

struct ProvidersView: View {
    @EnvironmentObject private var app: AppState

    @State private var isLoading = false
    @State private var selected: ProviderCatalogItem?
    @State private var testResults: [String: String] = [:]
    @State private var testingKind: String?
    @State private var expanded: Set<String> = []

    var body: some View {
        List {
            Section {
                if app.providers.isEmpty {
                    if isLoading {
                        LoadingRow(label: "Đang tải provider…")
                            .listRowBackground(Color.clear)
                    } else {
                        Text("Không tải được danh sách provider. Kiểm tra gateway rồi thử lại.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Color.clear)
                    }
                }
                ForEach(app.providers) { provider in
                    providerRow(provider)
                        .listRowBackground(Theme.surface)
                }
            } header: {
                Text("Providers")
            } footer: {
                Text("Key được mã hoá AES-256-GCM trên gateway. App chỉ nhận key hint, không bao giờ nhận lại key. Không có cơ chế vượt quota — mọi lượt gọi tính vào tài khoản provider của bạn.")
            }

            Section("Ghi chú") {
                Label("Free tier tuỳ provider, có thể hết hạn mức.", systemImage: "info.circle")
                Label("Ollama/self-hosted cần địa chỉ truy cập từ gateway.", systemImage: "server.rack")
                Label("Fallback tự động khi provider lỗi nếu bật trong settings.", systemImage: "arrow.triangle.branch")
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Providers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(Theme.purpleBright)
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $selected) { provider in
            ProviderEditSheet(provider: provider) {
                Task { await load() }
            }
        }
    }

    private func providerRow(_ provider: ProviderCatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .fill((provider.status.configured ? Theme.success : Theme.textTertiary).opacity(0.15))
                        .frame(width: 32, height: 32)
                    Image(systemName: provider.status.configured ? "checkmark.shield.fill" : "key")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(provider.status.configured ? Theme.success : Theme.textTertiary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(provider.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        if provider.freeTier {
                            StatusBadge(text: "FREE TIER", color: Theme.teal)
                        }
                    }
                    Text(provider.status.configured
                         ? "\(provider.status.keyHint ?? "đã có key") · \(provider.status.defaultModel ?? "model mặc định")"
                         : (provider.requiresApiKey ? "Chưa cấu hình" : "Không cần API key"))
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    selected = provider
                } label: {
                    Text(provider.status.configured ? "Sửa" : "Thêm key")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.purpleBright)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.purple.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }

            if let result = testResults[provider.kind] {
                Text(result)
                    .font(.caption2)
                    .foregroundStyle(result.hasPrefix("OK") ? Theme.success : Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if provider.status.configured {
                HStack(spacing: 8) {
                    Button {
                        Task { await test(provider.kind) }
                    } label: {
                        HStack(spacing: 4) {
                            if testingKind == provider.kind {
                                ProgressView().controlSize(.mini).tint(Theme.purpleBright)
                            } else {
                                Image(systemName: "bolt.horizontal")
                            }
                            Text("Test")
                        }
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.teal)
                    .disabled(testingKind != nil)

                    Button {
                        Task { await loadModels(provider.kind) }
                    } label: {
                        Label("Models", systemImage: "square.stack.3d.up")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.purpleBright)

                    Button {
                        Task { await setDefault(provider.kind) }
                    } label: {
                        Label("Mặc định", systemImage: "star")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.warning)

                    Spacer()

                    Menu {
                        if provider.status.enabled {
                            Button("Tạm tắt") { Task { await setEnabled(provider.kind, enabled: false) } }
                        } else {
                            Button("Bật lại") { Task { await setEnabled(provider.kind, enabled: true) } }
                        }
                        if !provider.notes.isNilOrEmpty {
                            Text(provider.notes ?? "")
                        }
                        Button(role: .destructive) {
                            Task { await remove(provider.kind) }
                        } label: {
                            Label("Xoá key", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Actions

    private func load() async {
        isLoading = true
        await app.refreshProviders(silent: true)
        isLoading = false
    }

    private func test(_ kind: String) async {
        testingKind = kind
        testResults[kind] = "Đang test…"
        do {
            let result = try await app.api.testProvider(kind: kind)
            testResults[kind] = result.ok
                ? "OK · \(result.latencyMs)ms · \(result.detail)"
                : "Lỗi · \(result.detail)"
        } catch {
            testResults[kind] = AppState.message(for: error)
        }
        testingKind = nil
    }

    private func loadModels(_ kind: String) async {
        do {
            let response = try await app.api.models(kind: kind)
            let preview = response.models.prefix(8).joined(separator: ", ")
            testResults[kind] = "\(response.models.count) model (\(response.source)): \(preview)"
        } catch {
            testResults[kind] = AppState.message(for: error)
        }
    }

    private func setDefault(_ kind: String) async {
        await app.updateSetting(key: SettingKey.defaultProvider, value: .string(kind))
        if let provider = app.providers.first(where: { $0.kind == kind }), let model = provider.status.defaultModel {
            await app.updateSetting(key: SettingKey.defaultModel, value: .string(model))
        }
        app.showToast("Đã đặt \(kind) làm provider mặc định", style: .success)
    }

    private func setEnabled(_ kind: String, enabled: Bool) async {
        do {
            _ = try await app.api.saveProvider(kind: kind, enabled: enabled)
            await load()
        } catch {
            app.present(error)
        }
    }

    private func remove(_ kind: String) async {
        do {
            _ = try await app.api.deleteProvider(kind: kind)
            await load()
            app.showToast("Đã xoá key \(kind)", style: .success)
        } catch {
            app.present(error)
        }
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}

// MARK: - Edit sheet

struct ProviderEditSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    let provider: ProviderCatalogItem
    let onSave: () -> Void

    @State private var apiKey = ""
    @State private var baseUrl = ""
    @State private var model = ""
    @State private var accountId = ""
    @State private var enabled = true
    @State private var mode: Mode = .primary
    @State private var isSaving = false

    private enum Mode: String, CaseIterable {
        case primary = "Cấu hình chính"
        case advanced = "Nâng cao"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Provider")
                        Spacer()
                        Text(provider.label)
                            .foregroundStyle(Theme.purpleBright)
                    }
                    if provider.status.configured {
                        HStack {
                            Text("Key hiện tại")
                            Spacer()
                            Text(provider.status.keyHint ?? "đã lưu")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    SecureField(provider.status.configured ? "API key mới (để trống = giữ nguyên)" : "API key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                } header: {
                    Text("API key")
                } footer: {
                    Text(provider.requiresApiKey
                         ? "Key được gửi một lần qua HTTPS/tới gateway của bạn và mã hoá tại đó."
                         : "Provider này không bắt buộc key (self-hosted).")
                }

                Section {
                    TextField("Model mặc định", text: $model)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !provider.suggestedModels.isEmpty {
                        Menu {
                            ForEach(provider.suggestedModels, id: \.self) { item in
                                Button(item) { model = item }
                            }
                        } label: {
                            Label("Chọn từ gợi ý", systemImage: "list.bullet")
                                .font(.caption)
                        }
                    }
                } footer: {
                    if let current = provider.status.defaultModel {
                        Text("Đang dùng: \(current)")
                    }
                }

                Section {
                    Picker("Chế độ", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Bật provider", isOn: $enabled)
                    if mode == .advanced {
                        TextField("Base URL (tuỳ chọn)", text: $baseUrl)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("Account ID (Cloudflare)", text: $accountId)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !provider.defaultBaseUrl.isEmpty {
                            Text("Mặc định: \(provider.defaultBaseUrl)")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                } header: {
                    Text("Tuỳ chọn")
                }

                if let notes = provider.notes, !notes.isEmpty {
                    Section("Ghi chú provider") {
                        Text(notes)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(provider.status.configured ? "Sửa \(provider.label)" : "Thêm \(provider.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { dismiss() }
                        .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView().tint(Theme.purpleBright) } else { Text("Lưu") }
                    }
                    .foregroundStyle(Theme.purpleBright)
                    .disabled(isSaving)
                }
            }
            .onAppear {
                baseUrl = provider.status.baseUrl ?? provider.defaultBaseUrl
                model = provider.status.defaultModel ?? provider.suggestedModels.first ?? ""
                enabled = provider.status.enabled
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await app.api.saveProvider(
                kind: provider.kind,
                apiKey: trimmedKey.isEmpty ? nil : trimmedKey,
                baseUrl: mode == .advanced && !baseUrl.isEmpty ? baseUrl : nil,
                defaultModel: model.isEmpty ? nil : model,
                accountId: mode == .advanced && !accountId.isEmpty ? accountId : nil,
                enabled: enabled
            )
            await app.refreshProviders(silent: true)
            app.showToast("Đã lưu \(provider.label)", style: .success)
            onSave()
            dismiss()
        } catch {
            app.present(error)
        }
    }
}
