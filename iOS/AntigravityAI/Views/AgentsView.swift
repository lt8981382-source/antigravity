import SwiftUI
import Combine
import AntigravityCore

struct AgentsView: View {
    @EnvironmentObject private var app: AppState

    @State private var tasks: [AgentTaskSummary] = []
    @State private var loading = false
    @State private var showCreate = false
    @State private var goal = ""
    @State private var role = "coordinator"
    @State private var useProject = true
    @State private var creating = false
    @State private var selectedTask: AgentTaskSummary?

    var body: some View {
        Group {
            if app.usingDirectAI {
                LocalAgentsView()
            } else {
                gatewayBody
            }
        }
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
        .commandPaletteToolbar()
    }

    private var gatewayBody: some View {
        List {
            Section {
                Button {
                    showCreate = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Theme.purpleBright)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Giao việc cho AI Agent")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            Text("Coordinator lập kế hoạch, chạy tool và cần bạn duyệt bước nguy hiểm.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                    }
                }
                .listRowBackground(Theme.surface)
            }

            if loading && tasks.isEmpty {
                LoadingRow(label: "Đang tải agent task…").listRowBackground(Theme.surface)
            } else if tasks.isEmpty {
                Section {
                    EmptyStateView(
                        icon: "point.3.connected.trianglepath.dotted",
                        title: "Chưa có agent task",
                        message: "Giao mục tiêu rõ ràng, ví dụ: “Tạo project Swift hello world và chạy test”."
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(tasks) { task in
                        Button {
                            selectedTask = task
                        } label: {
                            taskRow(task)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Theme.surface)
                    }
                } header: {
                    HStack {
                        Text("Tasks")
                        Spacer()
                        if tasks.contains(where: { AgentStatus.isRunning($0.status) }) {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini).tint(Theme.purpleBright)
                                Text("đang chạy")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
            guard tasks.contains(where: { AgentStatus.isRunning($0.status) }) else { return }
            Task { await load(silent: true) }
        }
        .sheet(isPresented: $showCreate) { createSheet }
        .sheet(item: $selectedTask) { task in
            AgentDetailView(taskId: task.id) {
                Task { await load(silent: true) }
            }
        }
    }

    private func taskRow(_ task: AgentTaskSummary) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Theme.statusColor(task.status).opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: icon(for: task.status))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.statusColor(task.status))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(task.goal)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text(TimeFormat.relative(task.createdAt))
                    if task.needsApproval {
                        Text("· cần duyệt")
                            .foregroundStyle(Theme.warning)
                    }
                }
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
            StatusBadge(text: task.statusLabel, color: Theme.statusColor(task.status))
        }
        .padding(.vertical, 3)
    }

    private func icon(for status: String) -> String {
        switch status {
        case "completed": return "checkmark"
        case "failed": return "xmark"
        case "running": return "bolt.fill"
        case "queued": return "clock"
        case "awaiting_approval": return "hand.raised.fill"
        case "cancelled": return "stop.fill"
        default: return "exclamationmark"
        }
    }

    private var createSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $goal)
                        .frame(minHeight: 110)
                        .font(.callout)
                        .scrollContentBackground(.hidden)
                } header: {
                    Text("Mục tiêu")
                } footer: {
                    Text("Mục tiêu càng cụ thể càng tốt. Agent chỉ dùng tool có trong gateway và sẽ dừng để xin duyệt khi gặp bước nguy hiểm.")
                }

                Section {
                    Picker("Vai trò", selection: $role) {
                        Text("Coordinator").tag("coordinator")
                        Text("Planner").tag("planner")
                        Text("Coder").tag("coder")
                        Text("Reviewer").tag("reviewer")
                        Text("Tester").tag("tester")
                    }
                    Toggle("Gắn vào project hiện tại", isOn: $useProject)
                        .disabled(app.activeProject == nil)
                    if let project = app.activeProject, useProject {
                        LabeledContent("Project", value: project.name)
                    }
                } header: {
                    Text("Cấu hình")
                }

                if !app.hasProvider {
                    Section {
                        Label("Chưa có provider. Agent sẽ báo needs_config thay vì giả lập.", systemImage: "key.slash")
                            .font(.caption)
                            .foregroundStyle(Theme.warning)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Agent mới")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { showCreate = false }
                        .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await create() }
                    } label: {
                        if creating { ProgressView().tint(Theme.purpleBright) } else { Text("Giao việc") }
                    }
                    .foregroundStyle(Theme.purpleBright)
                    .disabled(creating || goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func load(silent: Bool = false) async {
        guard !app.usingDirectAI else {
            if !silent { app.showToast("Agent cần gateway, không chạy ở Direct AI.", style: .info) }
            return
        }
        if !silent { loading = true }
        defer { loading = false }
        do {
            tasks = try await app.api.agentTasks()
        } catch {
            if !silent { app.present(error) }
        }
    }

    private func create() async {
        creating = true
        defer { creating = false }
        do {
            let task = try await app.api.createAgentTask(
                goal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
                projectId: useProject ? app.activeProjectId : nil,
                role: role
            )
            goal = ""
            showCreate = false
            await load(silent: true)
            app.showToast("Đã tạo agent task", style: .success)
            _ = task
        } catch {
            app.present(error)
        }
    }
}

// MARK: - Detail

struct AgentDetailView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    let taskId: String
    let onChange: () -> Void

    @State private var detail: AgentTaskDetail?
    @State private var loading = false
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let detail {
                        header(detail)
                        if let result = detail.result, !result.isEmpty {
                            Card {
                                VStack(alignment: .leading, spacing: 6) {
                                    SectionTitle(title: "Kết quả", icon: "checkmark.seal")
                                    MarkdownText(text: result)
                                }
                            }
                        }
                        if let error = detail.error, !error.isEmpty {
                            ErrorBanner(message: error)
                        }
                        stepsCard(detail)
                        eventsCard(detail)
                        actions(detail)
                    } else if loading {
                        LoadingRow(label: "Đang tải agent task…")
                    } else {
                        EmptyStateView(
                            icon: "questionmark.folder",
                            title: "Không tải được task",
                            message: errorText ?? "Gateway không trả về chi tiết."
                        )
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("Agent task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                        .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await load(silent: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(Theme.purpleBright)
                    }
                }
            }
            .task { await load() }
        }
    }

    private func header(_ detail: AgentTaskDetail) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    StatusBadge(text: detail.statusLabel, color: Theme.statusColor(detail.status))
                    StatusBadge(text: detail.role, color: Theme.purpleBright)
                    if detail.needsApproval {
                        StatusBadge(text: "CẦN DUYỆT", color: Theme.warning)
                    }
                    Spacer()
                }
                Text(detail.goal)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Text("Tạo \(TimeFormat.relative(detail.createdAt))")
                    Text("Cập nhật \(TimeFormat.relative(detail.updatedAt))")
                }
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                if let projectId = detail.projectId {
                    Text("project: \(projectId)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    private func stepsCard(_ detail: AgentTaskDetail) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Steps", icon: "list.number")
                if detail.steps.isEmpty {
                    Text("Chưa có bước nào được ghi nhận.")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    ForEach(detail.steps) { step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(step.idx)")
                                .font(.system(.caption2, design: .monospaced).weight(.bold))
                                .foregroundStyle(Theme.backgroundDeep)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Theme.statusColor(step.status)))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(step.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Theme.text)
                                    Text(step.role)
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                if let output = step.output, !output.isEmpty {
                                    Text(output)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(5)
                                }
                            }
                            Spacer(minLength: 0)
                            Text(step.status)
                                .font(.caption2)
                                .foregroundStyle(Theme.statusColor(step.status))
                        }
                        if step.id != detail.steps.last?.id {
                            Divider().overlay(Theme.border)
                        }
                    }
                }
            }
        }
    }

    private func eventsCard(_ detail: AgentTaskDetail) -> some View {
        Card {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    if detail.events.isEmpty {
                        Text("Không có event.")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    ForEach(detail.events, id: \.seq) { event in
                        HStack(alignment: .top, spacing: 8) {
                            Text("#\(event.seq)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                            Text(event.type)
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(Theme.purpleBright)
                            Text(event.payload?.displayText ?? "")
                                .font(.caption2)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                SectionTitle(title: "Events (\(detail.events.count))", icon: "waveform.path.ecg")
            }
        }
    }

    private func actions(_ detail: AgentTaskDetail) -> some View {
        VStack(spacing: 9) {
            if detail.needsApproval || detail.status == "awaiting_approval" {
                Button {
                    Task { await approve() }
                } label: {
                    Label("Duyệt và chạy tiếp", systemImage: "checkmark.shield.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                .disabled(busy)
            }
            if detail.status == "queued" {
                Button {
                    Task { await run() }
                } label: {
                    Label("Chạy task", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                .disabled(busy)
            }
            if AgentStatus.isRunning(detail.status) {
                Button {
                    Task { await cancel() }
                } label: {
                    Label("Huỷ task", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(fullWidth: true, tint: Theme.danger))
                .disabled(busy)
            }
        }
    }

    private func load(silent: Bool = false) async {
        if !silent { loading = true }
        defer { loading = false }
        do {
            detail = try await app.api.agentTask(id: taskId)
        } catch {
            errorText = AppState.message(for: error)
            if !silent { app.present(error) }
        }
    }

    private func approve() async {
        busy = true
        defer { busy = false }
        do {
            let response = try await app.api.approveAgentTask(id: taskId)
            let task = response.task
            detail = try? await app.api.agentTask(id: task.id)
            onChange()
            app.showToast("Đã duyệt bước tiếp theo", style: .success)
        } catch {
            app.present(error)
        }
    }

    private func run() async {
        busy = true
        defer { busy = false }
        do {
            _ = try await app.api.runAgentTask(id: taskId)
            await load(silent: true)
            onChange()
        } catch {
            app.present(error)
        }
    }

    private func cancel() async {
        busy = true
        defer { busy = false }
        do {
            _ = try await app.api.cancelAgentTask(id: taskId)
            await load(silent: true)
            onChange()
            app.showToast("Đã huỷ task", style: .info)
        } catch {
            app.present(error)
        }
    }
}

// MARK: - On-device Local Coding Agent (Direct AI mode)

private struct LocalAgentsView: View {
    @EnvironmentObject private var app: AppState
    @State private var goal = ""
    @State private var running = false
    @State private var steps: [LocalAgentStep] = []
    @State private var finalReply = ""
    @State private var errorText: String?
    @State private var pendingEdit: PendingFileEdit?
    @State private var editContinuation: CheckedContinuation<Bool, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "cpu")
                                .foregroundStyle(Theme.purpleBright)
                            Text("Local Coding Agent (iOS)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            if let project = app.activeProject {
                                StatusBadge(text: project.name, color: Theme.teal)
                            }
                        }
                        Text("Agent đọc/tạo/sửa file trực tiếp trong Local Workspace trên iPhone và chạy lệnh JS / file qua Local Terminal.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)

                        TextField("Ví dụ: Tạo file calc.js tính giai thừa và chạy thử bằng js calc.js", text: $goal, axis: .vertical)
                            .lineLimit(2...5)
                            .font(.subheadline)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.backgroundDeep.opacity(0.6)))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))

                        Button {
                            Task { await runAgent() }
                        } label: {
                            HStack(spacing: 8) {
                                if running {
                                    ProgressView().tint(Theme.backgroundDeep)
                                } else {
                                    Image(systemName: "play.fill")
                                }
                                Text(running ? "Agent đang làm việc…" : "Chạy Local Agent")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                        .disabled(running || goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let errorText {
                    ErrorBanner(message: errorText) { self.errorText = nil }
                }

                if !steps.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CÁC BƯỚC ĐÃ CHẠY")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(Theme.textTertiary)
                        ForEach(steps) { step in
                            Card(padding: 12) {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: step.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                        .foregroundStyle(step.isError ? Theme.danger : Theme.success)
                                        .font(.caption)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(step.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Theme.text)
                                        Text(step.detail)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(Theme.textSecondary)
                                            .lineLimit(4)
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                }

                if !finalReply.isEmpty {
                    Card(padding: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("KẾT QUẢ")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.1)
                                .foregroundStyle(Theme.purpleBright)
                            Text(finalReply)
                                .font(.footnote)
                                .foregroundStyle(Theme.text)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(Theme.background)
        .task { await app.refreshProjects(silent: true) }
        .sheet(item: $pendingEdit) { edit in
            DiffApprovalSheet(edit: edit) { approved in
                pendingEdit = nil
                editContinuation?.resume(returning: approved)
                editContinuation = nil
            }
        }
    }

    private func runAgent() async {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard app.directConfig.isReady else {
            errorText = "Chưa cấu hình API key trong Settings → Direct AI."
            return
        }
        if app.activeProjectId == nil {
            await app.refreshProjects(silent: true)
        }
        guard let projectId = app.activeProjectId else {
            errorText = "Chưa có project local."
            return
        }

        running = true
        errorText = nil
        steps = []
        finalReply = ""
        defer { running = false }

        do {
            let reply = try await app.localAgent.run(
                goal: trimmed,
                projectId: projectId,
                config: app.directConfig,
                onApproveWrite: { edit in
                    await withCheckedContinuation { continuation in
                        Task { @MainActor in
                            pendingEdit = edit
                            editContinuation = continuation
                        }
                    }
                }
            ) { step in
                Task { @MainActor in
                    steps.append(step)
                }
            }
            finalReply = reply
        } catch {
            errorText = AppState.message(for: error)
        }
    }
}

private struct DiffApprovalSheet: View {
    let edit: PendingFileEdit
    let onDecision: (Bool) -> Void

    private var diffLines: [(prefix: String, text: String, color: Color)] {
        let oldLines = edit.oldContent.isEmpty ? [] : edit.oldContent.components(separatedBy: .newlines)
        let newLines = edit.newContent.components(separatedBy: .newlines)
        var result: [(String, String, Color)] = []
        for line in oldLines {
            if !newLines.contains(line) {
                result.append(("- ", line, Theme.danger))
            }
        }
        for line in newLines {
            if !oldLines.contains(line) {
                result.append(("+ ", line, Theme.success))
            } else {
                result.append(("  ", line, Theme.textSecondary))
            }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(diffLines.enumerated()), id: \.offset) { _, item in
                        Text("\(item.prefix)\(item.text)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(item.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 2)
                            .background(item.prefix == "+ " ? Theme.success.opacity(0.1) : (item.prefix == "- " ? Theme.danger.opacity(0.1) : Color.clear))
                    }
                }
                .padding(.vertical, 10)
            }
            .background(Theme.backgroundDeep)
            .navigationTitle("Diff: \((edit.path as NSString).lastPathComponent)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Từ chối") { onDecision(false) }
                        .foregroundStyle(Theme.danger)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Áp dụng") { onDecision(true) }
                        .foregroundStyle(Theme.success)
                }
            }
        }
    }
}
