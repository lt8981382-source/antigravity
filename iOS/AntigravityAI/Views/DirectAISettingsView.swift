import SwiftUI
import AntigravityCore

struct DirectAISettingsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var config: DirectAIConfig = .defaultConfig
    @State private var showKey = false
    @State private var testing = false
    @State private var testMessage: String?
    @State private var testOK = false

    var body: some View {
        Form {
            Section {
                Picker("Nhà cung cấp", selection: $config.kind) {
                    ForEach(DirectAI.kinds, id: \.self) { kind in
                        Text(DirectAI.label(kind: kind)).tag(kind)
                    }
                }
                .onChange(of: config.kind) { kind in
                    config.baseURL = DirectAI.defaultBaseURL(kind: kind)
                    config.model = DirectAI.defaultModel(kind: kind)
                    testMessage = nil
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("API key")
                        Spacer()
                        Button(showKey ? "Ẩn" : "Hiện") { showKey.toggle() }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.purpleBright)
                    }
                    if showKey {
                        TextField("API key", text: $config.apiKey)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField("API key", text: $config.apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Text("Key chỉ lưu trong Keychain (không sync iCloud). App không gửi key tới server Antigravity.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }

                TextField("Model", text: $config.model)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Base URL", text: $config.baseURL)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } header: {
                Text("Direct AI")
            } footer: {
                Text("Chat trực tiếp từ iPhone tới nhà cung cấp. Không hỗ trợ workspace, terminal, git, agent hay command — các phần đó cần gateway.")
            }

            if !DirectAI.suggestedModels(kind: config.kind).isEmpty {
                Section("Model gợi ý") {
                    ForEach(DirectAI.suggestedModels(kind: config.kind), id: \.self) { model in
                        Button {
                            config.model = model
                        } label: {
                            HStack {
                                Text(model)
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                if config.model == model {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Theme.purpleBright)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        if testing { ProgressView().tint(Theme.purpleBright) }
                        Text(testing ? "Đang kiểm tra…" : "Gửi thử một câu")
                        Spacer()
                        Image(systemName: "paperplane.fill")
                    }
                }
                .disabled(testing || !config.isReady)

                if let testMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: testOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(testOK ? Theme.success : Theme.warning)
                        Text(testMessage)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } footer: {
                Text("Gửi thử dùng đúng key/model ở trên, tốn một lượt gọi nhỏ từ tài khoản của bạn.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Direct AI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Lưu") {
                    app.saveDirectConfig(config)
                    app.enableDirectMode()
                    dismiss()
                }
                .foregroundStyle(Theme.purpleBright)
                .disabled(!config.isReady)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Huỷ") { dismiss() }
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .onAppear {
            config = app.directConfig
            if config.kind.isEmpty { config = .defaultConfig }
        }
    }

    private func test() async {
        testing = true
        testMessage = nil
        let started = Date()
        do {
            var received = ""
            let stream = app.directAI.stream(
                config: config,
                messages: [ChatMessage(role: "user", content: "Trả lời đúng một câu: OK")],
                maxTokens: 64
            )
            for try await event in stream {
                if case .delta(let text, _, _) = event { received += text }
                if received.count > 200 { break }
            }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            if received.isEmpty {
                testOK = false
                testMessage = "Kết nối được nhưng provider không trả nội dung (\(ms)ms)."
            } else {
                testOK = true
                testMessage = "OK (\(ms)ms): \(received.prefix(160))"
            }
        } catch {
            testOK = false
            testMessage = AppState.message(for: error)
        }
        testing = false
    }
}
