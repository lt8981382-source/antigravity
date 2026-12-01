import SwiftUI
import AntigravityCore

struct WorkspaceView: View {
    @EnvironmentObject private var app: AppState

    enum Section: String, CaseIterable, Identifiable {
        case files = "Files"
        case terminal = "Terminal"
        case git = "Git"
        case browser = "Browser"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .files: return "doc.text.fill"
            case .terminal: return "terminal.fill"
            case .git: return "arrow.triangle.branch"
            case .browser: return "safari.fill"
            }
        }
    }

    @State private var section: Section = .files
    @State private var showProjectMenu = false
    @State private var showNewProject = false
    @State private var newProjectName = ""

    var body: some View {
        VStack(spacing: 0) {
            projectHeader
            sectionPicker
            if app.activeProject != nil {
                switch section {
                case .files:
                    FilesView()
                case .terminal:
                    TerminalView()
                case .git:
                    GitView()
                case .browser:
                    BrowserView()
                }
            } else {
                EmptyStateView(
                    icon: "folder.badge.plus",
                    title: "Chưa có project",
                    message: "Tạo project để dùng file browser, editor, terminal sandbox, git và browser reader.",
                    actionTitle: "Tạo project",
                    action: { showNewProject = true }
                )
                Spacer()
            }
        }
        .screenBackground()
        .navigationTitle("Workspace")
        .navigationBarTitleDisplayMode(.inline)
        .commandPaletteToolbar()
        .task { await app.refreshProjects(silent: true) }
        .sheet(isPresented: $showNewProject) { newProjectSheet }
    }

    private var projectHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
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
                    if !app.projects.isEmpty { Divider() }
                    Button {
                        showNewProject = true
                    } label: {
                        Label("Project mới", systemImage: "plus")
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(Theme.purpleBright)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.activeProject?.name ?? "Chọn project")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text(app.projects.count == 1 ? "1 project" : "\(app.projects.count) project")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                }

                Spacer()

                IconButton(systemName: "plus") { showNewProject = true }
                IconButton(systemName: "arrow.clockwise") {
                    Task { await app.refreshProjects(silent: true) }
                }
            }

            if let project = app.activeProject {
                HStack(spacing: 8) {
                    StatusBadge(text: "ID \(project.id.prefix(8))", color: Theme.textTertiary)
                    Text("Cập nhật \(TimeFormat.relative(project.updatedAt))")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var sectionPicker: some View {
        HStack(spacing: 4) {
            ForEach(Section.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { section = item }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(item.rawValue)
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(section == item ? Theme.backgroundDeep : Theme.textSecondary)
                    .background(
                        RoundedRectangle(cornerRadius: 9)
                            .fill(section == item ? AnyShapeStyle(Theme.brandGradient) : AnyShapeStyle(Color.clear))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }

    private var newProjectSheet: some View {
        NavigationStack {
            Form {
                SwiftUI.Section {
                    TextField("Tên project (a-z, 0-9, - _)", text: $newProjectName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Project lưu trong sandbox workspace trên gateway; mọi đường dẫn bị giới hạn trong thư mục project.")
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
}

// MARK: - Path bar

struct PathCrumb: Identifiable {
    let name: String
    let path: String
    var id: String { path }
}

struct PathBar: View {
    let components: [PathCrumb]
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button {
                    onTap("")
                } label: {
                    Image(systemName: "house.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.purpleBright)
                }
                .buttonStyle(.plain)
                ForEach(components) { crumb in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                    Button {
                        onTap(crumb.path)
                    } label: {
                        Text(crumb.name)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
    }
}
