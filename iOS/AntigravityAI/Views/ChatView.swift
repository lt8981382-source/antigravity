import SwiftUI
import UIKit
import AntigravityCore

struct ChatView: View {
    @EnvironmentObject private var app: AppState

    @State private var turns: [ChatTurn] = []
    @State private var input = ""
    @State private var streamingTask: Task<Void, Never>?
    @State private var isStreaming = false
    @State private var providerOverride: String?
    @State private var modelOverride = ""
    @State private var showSettings = false
    @State private var showHistory = false
    @State private var history: [ChatMessageRecord] = []
    @State private var shareText: String?
    @State private var thoughtMode: PrismThoughtMode = .balanced
    @FocusState private var inputFocused: Bool

    private var activeProvider: String? {
        app.usingDirectAI ? app.directConfig.kind : (providerOverride ?? app.defaultProviderKind)
    }

    private var activeModel: String? {
        if app.usingDirectAI {
            return app.directConfig.isReady ? app.directConfig.model : nil
        }
        return modelOverride.isEmpty ? app.defaultModelName : modelOverride
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isStreaming && isConfigured
    }

    private var isConfigured: Bool {
        if app.usingDirectAI { return app.directConfig.isReady }
        return app.hasProvider && app.api.token != nil
    }

    private var estimatedContextTokens: Int {
        turns.reduce(0) { $0 + DirectAI.estimateTokens($1.text) } + DirectAI.estimateTokens(input)
    }

    private var hasLastError: Bool {
        if case .failed = turns.last?.state { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            prismHUD
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if turns.isEmpty {
                            welcome
                        }
                        ForEach(turns) { turn in
                            ChatBubble(turn: turn)
                                .id(turn.id)
                        }
                        if isStreaming {
                            HStack(spacing: 8) {
                                ProgressView().tint(Theme.purpleBright)
                                Text("Đang nhận phản hồi…")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.horizontal, 4)
                            .id("streaming-indicator")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
                .onChange(of: turns.count) { _ in
                    scrollToEnd(proxy)
                }
                .onChange(of: turns.last?.text) { _ in
                    scrollToEnd(proxy, animated: false)
                }
            }
            composer
        }
        .screenBackground()
        .navigationTitle("Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    Button {
                        Task { await loadHistory() }
                    } label: {
                        Label("Lịch sử gateway", systemImage: "clock.arrow.circlepath")
                    }
                    Button {
                        shareText = turns.map { "\($0.isUser ? "Bạn" : "AI"): \($0.text)" }.joined(separator: "\n\n")
                    } label: {
                        Label("Chia sẻ hội thoại", systemImage: "square.and.arrow.up")
                    }
                    .disabled(turns.isEmpty)
                    Button(role: .destructive) {
                        turns = []
                    } label: {
                        Label("Xoá hội thoại", systemImage: "trash")
                    }
                    .disabled(turns.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 10) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: app.usingDirectAI ? "iphone.gen3" : "slider.horizontal.3")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.purpleBright)
                    }
                    CommandPaletteButton()
                }
            }
        }
        .sheet(isPresented: $showSettings) { ChatSettingsSheet() }
        .sheet(isPresented: $showHistory) {
            ChatHistorySheet(records: history) { record in
                input = record.content
                showHistory = false
            }
        }
        .sheet(item: Binding(
            get: { shareText.map(SharePayload.init) },
            set: { shareText = $0?.text }
        )) { payload in
            ShareSheet(items: [payload.text])
        }
    }

    // MARK: Status bar

    private var statusBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(app.usingDirectAI ? Theme.teal : app.gatewayStatus.color)
                    .frame(width: 7, height: 7)
                Text(app.usingDirectAI ? "Direct AI" : app.gatewayStatus.label)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if let provider = activeProvider {
                    StatusBadge(
                        text: "\(provider)\(activeModel.map { " · \($0)" } ?? "")",
                        color: isConfigured ? Theme.purpleBright : Theme.warning
                    )
                    .lineLimit(1)
                }
            }
            if !isConfigured {
                HStack(spacing: 8) {
                    Image(systemName: "key.slash.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.warning)
                    Text(app.usingDirectAI
                         ? "Nhập API key cho Direct AI để chat."
                         : "Cần gateway online + ít nhất một provider đã cấu hình.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                    Button("Cấu hình") { showSettings = true }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.purpleBright)
                }
            }
            if let error = app.lastError {
                ErrorBanner(message: error) { app.clearError() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.surface.opacity(0.85))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.purple.opacity(0.16)).frame(width: 66, height: 66)
                Image(systemName: "sparkles")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(Theme.brandGradient)
            }
            Text("ANTIGRAVITY AI")
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .tracking(2)
                .foregroundStyle(Theme.brandGradient)
            Text(app.usingDirectAI
                 ? "Chat trực tiếp với \(DirectAI.label(kind: app.directConfig.kind)). API key nằm trong Keychain của máy này."
                 : "Chat qua gateway của bạn. Gateway giữ API key và ghi usage; app không lưu key provider.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 18)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.starters, id: \.self) { starter in
                    Button {
                        input = starter
                        inputFocused = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(Theme.purpleBright)
                            Text(starter)
                                .font(.caption)
                                .foregroundStyle(Theme.text)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface.opacity(0.7)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 4)
    }

    private static let starters = [
        "Giải thích kiến trúc của một app iOS SwiftUI sạch.",
        "Viết hàm Swift parse SSE streaming an toàn.",
        "Review đoạn code sau và chỉ ra lỗi bảo mật.",
    ]

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 0) {
            if !app.usingDirectAI {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        providerChip
                        modelChip
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Nhắn cho Antigravity AI…", text: $input, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...6)
                    .textInputAutocapitalization(.sentences)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.backgroundDeep.opacity(0.7)))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))

                if isStreaming {
                    Button {
                        stopStreaming()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.danger)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(Theme.danger.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        send()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Theme.backgroundDeep)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(Theme.brandGradient))
                            .opacity(canSend ? 1 : 0.4)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.surface.opacity(0.95))
        }
    }

    private var providerChip: some View {
        Menu {
            Button("Mặc định gateway") {
                providerOverride = nil
                modelOverride = ""
            }
            ForEach(app.providers) { provider in
                Button(provider.label) {
                    providerOverride = provider.kind
                    modelOverride = ""
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                Text(activeProvider ?? "provider")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.purpleBright)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.purple.opacity(0.12)))
        }
    }

    private var modelChip: some View {
        Menu {
            ForEach(suggestedModels, id: \.self) { model in
                Button(model) { modelOverride = model }
            }
            if suggestedModels.isEmpty {
                Text("Chưa có model gợi ý")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up")
                Text(activeModel ?? "model mặc định")
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.surface))
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
        }
    }

    private var suggestedModels: [String] {
        guard let provider = activeProvider else { return [] }
        return app.providers.first { $0.kind == provider }?.suggestedModels ?? []
    }

    // MARK: Send / receive

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStreaming else { return }
        guard isConfigured else {
            showSettings = true
            return
        }
        input = ""
        turns.append(ChatTurn(role: "user", text: text))
        let reply = ChatTurn(
            role: "assistant",
            text: "",
            provider: activeProvider,
            model: activeModel,
            state: .streaming
        )
        turns.append(reply)
        isStreaming = true

        let history = turns
            .filter { $0.state != .failed("") }
            .dropLast()
            .map { ChatMessage(role: $0.role, content: $0.text) }

        streamingTask = Task {
            await streamReply(turnId: reply.id, messages: Array(history))
        }
    }

    private func streamReply(turnId: UUID, messages: [ChatMessage]) async {
        defer {
            isStreaming = false
            streamingTask = nil
        }
        do {
            let events: AsyncThrowingStream<ChatStreamEvent, Error>
            if app.usingDirectAI {
                events = app.directAI.stream(config: app.directConfig, messages: messages)
            } else {
                events = app.api.chatStream(
                    messages: messages,
                    provider: providerOverride,
                    model: modelOverride.isEmpty ? nil : modelOverride,
                    projectId: app.activeProjectId,
                    allowFallback: true
                )
            }
            for try await event in events {
                if Task.isCancelled { break }
                switch event {
                case .meta:
                    break
                case .delta(let text, let provider, let model):
                    append(text, to: turnId, provider: provider.isEmpty ? nil : provider, model: model.isEmpty ? nil : model)
                case .usage:
                    break
                case .done(let provider, let model, _):
                    finish(turnId: turnId, provider: provider.isEmpty ? nil : provider, model: model.isEmpty ? nil : model)
                }
            }
            finish(turnId: turnId, provider: nil, model: nil)
        } catch {
            fail(turnId: turnId, message: AppState.message(for: error))
        }
    }

    private func append(_ text: String, to id: UUID, provider: String?, model: String?) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].text += text
        if let provider { turns[index].provider = provider }
        if let model { turns[index].model = model }
    }

    private func finish(turnId: UUID, provider: String?, model: String?) {
        guard let index = turns.firstIndex(where: { $0.id == turnId }) else { return }
        if let provider { turns[index].provider = provider }
        if let model { turns[index].model = model }
        if turns[index].text.isEmpty {
            turns[index].state = .failed("Provider không trả về nội dung.")
        } else {
            turns[index].state = .complete
        }
    }

    private func fail(turnId: UUID, message: String) {
        guard let index = turns.firstIndex(where: { $0.id == turnId }) else { return }
        turns[index].state = .failed(message)
        if turns[index].text.isEmpty {
            turns[index].text = message
        }
        app.lastError = message
    }

    private func stopStreaming() {
        streamingTask?.cancel()
        streamingTask = nil
        isStreaming = false
        if let index = turns.indices.last, turns[index].state == .streaming {
            turns[index].state = turns[index].text.isEmpty ? .failed("Đã dừng.") : .complete
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let action = {
            if isStreaming {
                proxy.scrollTo("streaming-indicator", anchor: .bottom)
            } else if let id = turns.last?.id {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
        if animated {
            withAnimation(.easeOut(duration: 0.18)) { action() }
        } else {
            action()
        }
    }

    private func loadHistory() async {
        guard !app.usingDirectAI else {
            app.showToast("Direct AI không lưu lịch sử trên gateway.", style: .info)
            return
        }
        do {
            history = try await app.api.chatHistory(projectId: app.activeProjectId)
            showHistory = true
        } catch {
            app.present(error)
        }
    }
}

// MARK: - Bubble

private struct ChatBubble: View {
    let turn: ChatTurn

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            if turn.isUser { Spacer(minLength: 40) }

            if !turn.isUser {
                avatar
            }

            VStack(alignment: .leading, spacing: 6) {
                if turn.isUser {
                    Text(turn.text)
                        .font(.callout)
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                } else {
                    switch turn.state {
                    case .failed(let message) where turn.text == message:
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.warning)
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    default:
                        MarkdownText(text: turn.text.isEmpty ? "…" : turn.text)
                    }
                }
                if !turn.isUser, let provider = turn.provider {
                    Text("\(provider)\(turn.model.map { " · \($0)" } ?? "")")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(turn.isUser ? Theme.purple.opacity(0.26) : Theme.surface.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(turn.isUser ? Theme.purple.opacity(0.4) : Theme.border, lineWidth: 1)
            )

            if !turn.isUser { Spacer(minLength: 20) }
        }
        .contextMenu {
            Button {
                UIPasteboard.general.string = turn.text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(Theme.purple.opacity(0.18)).frame(width: 30, height: 30)
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.purpleBright)
        }
    }
}

// MARK: - Chat settings sheet

private struct ChatSettingsSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if app.usingDirectAI {
                    Section {
                        NavigationLink {
                            DirectAISettingsView()
                        } label: {
                            Label("Cấu hình Direct AI", systemImage: "iphone.gen3")
                        }
                    } header: {
                        Text("Direct AI")
                    } footer: {
                        Text("Key lưu trong Keychain. Không gửi qua gateway. Model mặc định: \(app.directConfig.model).")
                    }
                } else {
                    Section("Gateway") {
                        LabeledContent("Trạng thái", value: app.gatewayStatus.label)
                        LabeledContent("URL", value: app.baseURLString)
                        NavigationLink {
                            ProvidersView()
                        } label: {
                            Label("Providers (\(app.providerCount) đã cấu hình)", systemImage: "key.fill")
                        }
                        NavigationLink {
                            GatewaySettingsView()
                        } label: {
                            Label("Gateway settings", systemImage: "gearshape.2.fill")
                        }
                    }
                }
                Section {
                    NavigationLink {
                        DirectAISettingsView()
                    } label: {
                        Label("Chuyển sang Direct AI", systemImage: "bolt.horizontal.fill")
                    }
                } footer: {
                    Text("Direct AI chỉ hỗ trợ chat. Workspace, terminal, git, agent và command cần gateway.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Chat settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { dismiss() }
                        .foregroundStyle(Theme.purpleBright)
                }
            }
        }
    }
}

// MARK: - History sheet

private struct ChatHistorySheet: View {
    let records: [ChatMessageRecord]
    let onPick: (ChatMessageRecord) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    EmptyStateView(
                        icon: "clock",
                        title: "Chưa có lịch sử",
                        message: "Gateway chưa ghi nhận tin nhắn nào cho project hiện tại."
                    )
                } else {
                    List(records) { record in
                        Button {
                            onPick(record)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(record.role == "user" ? "Bạn" : "AI")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(record.role == "user" ? Theme.purpleBright : Theme.teal)
                                    Spacer()
                                    Text(TimeFormat.short(record.createdAt))
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                Text(record.content)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(3)
                            }
                        }
                        .listRowBackground(Theme.surface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background)
            .navigationTitle("Lịch sử chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }
}

// MARK: - Share

struct SharePayload: Identifiable {
    let text: String
    var id: String { text }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private extension ChatView {
    var prismHUD: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PrismMascotView(isStreaming: isStreaming, hasError: hasLastError)
                PrismContextVial(usedTokens: estimatedContextTokens, maxTokens: 128_000)
                PrismThoughtBar(mode: $thoughtMode)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .background(Theme.backgroundDeep.opacity(0.6))
    }
}
