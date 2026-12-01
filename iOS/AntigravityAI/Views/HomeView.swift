import SwiftUI
import AntigravityCore

struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @Binding var selection: MainTab

    @State private var usage: UsageResponse?
    @State private var tasks: [AgentTaskSummary] = []
    @State private var showNewProject = false
    @State private var newProjectName = ""

    private struct QuickAction: Identifiable {
        let tab: MainTab
        let title: String
        let icon: String
        let color: Color
        var id: MainTab { tab }
    }

    private var quickActions: [QuickAction] {
        [
            QuickAction(tab: .chat, title: "Chat với AI", icon: "bubble.left.and.bubble.right.fill", color: Theme.purple),
            QuickAction(tab: .agents, title: "AI Agents", icon: "point.3.connected.trianglepath.dotted", color: Theme.pink),
            QuickAction(tab: .workspace, title: "Workspace", icon: "folder.fill", color: Theme.info),
            QuickAction(tab: .settings, title: "Settings", icon: "gearshape.fill", color: Theme.textSecondary),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                brandHeader
                if let error = app.lastError {
                    ErrorBanner(message: error) { app.clearError() }
                }
                if !app.usingDirectAI && !app.hasProvider {
                    providerWarning
                }
                projectCard
                quickGrid
                if let usage {
                    usageCard(usage)
                }
                recentAgents
                commandSuggestions
                footer
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .screenBackground()
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .commandPaletteToolbar()
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .refreshable { await reload() }
        .task { await reload() }
        .sheet(isPresented: $showNewProject) { newProjectSheet }
    }

    // MARK: Sections

    private var brandHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ANTIGRAVITY AI")
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .tracking(1.8)
                    .foregroundStyle(Theme.brandGradient)
                Text("by dang van an - dvamod2k15")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 6) {
                    Circle().fill(app.gatewayStatus.color).frame(width: 6, height: 6)
                    Text(app.usingDirectAI ? "Direct AI · key trong Keychain" : app.gatewayStatus.label)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.top, 2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                StatusBadge(
                    text: app.usingDirectAI ? "DIRECT" : (app.hasProvider ? "\(app.providerCount) PROVIDER" : "NO PROVIDER"),
                    color: app.usingDirectAI ? Theme.teal : (app.hasProvider ? Theme.success : Theme.warning)
                )
                if let user = app.user {
                    Text(user.email)
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var providerWarning: some View {
        Button {
            selection = .settings
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "key.slash.fill")
                    .foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Chưa có AI provider")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text("Thêm API key trong Settings → Providers. Không có key thì chat và agent sẽ báo rõ là chưa cấu hình, không giả lập kết quả.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.warning.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.warning.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var projectCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle(title: "Active project", icon: "folder")
                    Spacer()
                    Button {
                        showNewProject = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.purpleBright)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Theme.purple.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }

                if let active = app.activeProject {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Theme.purple.opacity(0.16))
                                .frame(width: 40, height: 40)
                            Image(systemName: "folder.fill")
                                .foregroundStyle(Theme.purpleBright)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(active.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            Text("Cập nhật \(TimeFormat.relative(active.updatedAt))")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Menu {
                            ForEach(app.projects) { project in
                                Button {
                                    app.selectProject(project)
                                } label: {
                                    if project.id == app.activeProjectId {
                                        Label(project.name, systemImage: "checkmark")
                                    } else {
                                        Text(project.name)
                                    }
                                }
                            }
                            if app.projects.isEmpty {
                                Text("Chưa có project")
                            }
                        } label: {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.purpleBright)
                                .padding(8)
                                .background(Circle().fill(Theme.purple.opacity(0.12)))
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            selection = .workspace
                        } label: {
                            Label("Mở workspace", systemImage: "arrow.up.right.square")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        Button {
                            app.openCommandPalette(seed: "")
                        } label: {
                            Label("Lệnh", systemImage: "command")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(SecondaryButtonStyle(tint: Theme.textSecondary))
                        Spacer()
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(Theme.textSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Chưa có project")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.text)
                            Text("Tạo project để dùng file, terminal, git.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Button("Tạo") { showNewProject = true }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
    }

    private var quickGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Quick actions", icon: "bolt")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(quickActions) { item in
                    Button {
                        selection = item.tab
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(item.color)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(item.color.opacity(0.14)))
                            Text(item.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface.opacity(0.9)))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func usageCard(_ response: UsageResponse) -> some View {
        let tokensIn = response.usage.reduce(Int64(0)) { $0 + $1.tokensIn }
        let tokensOut = response.usage.reduce(Int64(0)) { $0 + $1.tokensOut }
        let calls = response.usage.reduce(Int64(0)) { $0 + $1.calls }
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "Usage · \(response.days) ngày", icon: "chart.bar")
                HStack(spacing: 10) {
                    metric("Calls", "\(calls)", Theme.purpleBright)
                    metric("Tokens in", compact(tokensIn), Theme.info)
                    metric("Tokens out", compact(tokensOut), Theme.pink)
                }
                if response.usage.isEmpty {
                    Text("Chưa có lượt gọi AI nào được ghi nhận.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    ForEach(response.usage.prefix(3)) { row in
                        HStack(spacing: 8) {
                            Text(row.provider)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            Text(row.model)
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(row.calls) calls")
                                .font(.caption2)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.backgroundDeep.opacity(0.45)))
    }

    private var recentAgents: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(title: "Agent gần đây", icon: "point.3.connected.trianglepath.dotted")
                Spacer()
                Button("Tất cả") { selection = .agents }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.purpleBright)
            }
            if tasks.isEmpty {
                Card {
                    Text("Chưa có agent task. Mở tab Agents để giao mục tiêu cho Coordinator.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                ForEach(tasks.prefix(3)) { task in
                    Card(padding: 12) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.caption)
                                .foregroundStyle(Theme.purpleBright)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Theme.purple.opacity(0.14)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(task.goal)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(2)
                                Text(TimeFormat.relative(task.createdAt))
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer(minLength: 0)
                            StatusBadge(text: task.statusLabel, color: Theme.statusColor(task.status))
                        }
                    }
                }
            }
        }
    }

    private var commandSuggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Command palette", subtitle: "\(app.catalog.total) lệnh · có badge Không hỗ trợ", icon: "command")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["agent", "plan", "review", "fix", "export-ipa", "help"], id: \.self) { name in
                        if let command = app.catalog.find(name) {
                            Button {
                                app.openCommandPalette(seed: command.name)
                            } label: {
                                HStack(spacing: 5) {
                                    Text("/\(command.name)")
                                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                                    Circle()
                                        .fill(Theme.capabilityColor(command.capability))
                                        .frame(width: 5, height: 5)
                                }
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Theme.surface))
                                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().overlay(Theme.border)
            Text("Antigravity AI Mobile – Full Edition · v1.0.0")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
            Text("Không hardcode API key · Không vượt quota · Không giả lập kết quả")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary.opacity(0.8))
        }
        .padding(.top, 6)
    }

    // MARK: New project sheet

    private var newProjectSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Tên project (a-z, 0-9, - _)", text: $newProjectName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Project được lưu trong workspace sandbox của gateway. Không thể dùng ../ để thoát thư mục.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Project mới")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { showNewProject = false }
                        .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tạo") {
                        let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        showNewProject = false
                        newProjectName = ""
                        Task {
                            if let project = await app.createProject(name: name) {
                                app.selectProject(project)
                                selection = .workspace
                                await reload()
                            }
                        }
                    }
                    .disabled(newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .foregroundStyle(Theme.purpleBright)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Loading

    private func reload() async {
        guard !app.usingDirectAI, app.api.token != nil else { return }
        await app.refreshProjects(silent: true)
        async let usageTask: Void = loadUsage()
        async let tasksTask: Void = loadTasks()
        _ = await (usageTask, tasksTask)
    }

    private func loadUsage() async {
        if let response = try? await app.api.usage(days: 30) {
            usage = response
        }
    }

    private func loadTasks() async {
        if let response = try? await app.api.agentTasks() {
            tasks = response
        }
    }

    private func compact(_ value: Int64) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000) }
        return "\(value)"
    }
}
