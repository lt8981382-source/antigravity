import SwiftUI
import UniformTypeIdentifiers
import AntigravityCore

struct FilesView: View {
    @EnvironmentObject private var app: AppState

    @State private var path = ""
    @State private var entries: [FileEntry] = []
    @State private var loading = false
    @State private var errorText: String?
    @State private var query = ""
    @State private var searchHits: [SearchHit] = []
    @State private var searching = false
    @State private var searchContent = false
    @State private var editing: FileEntry?
    @State private var openTabs: [FileEntry] = []
    @State private var renaming: FileEntry?
    @State private var renameText = ""
    @State private var showNewFile = false
    @State private var showNewFolder = false
    @State private var newName = ""
    @State private var showImporter = false
    @State private var exporting = false
    @State private var deleting: FileEntry?

    private var pathComponents: [PathCrumb] {
        var result: [PathCrumb] = []
        var accumulated: [String] = []
        for component in path.split(separator: "/") {
            accumulated.append(String(component))
            result.append(PathCrumb(name: String(component), path: accumulated.joined(separator: "/")))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if !path.isEmpty { PathBar(components: pathComponents, onTap: navigate) }
            if let errorText {
                ErrorBanner(message: errorText) { self.errorText = nil }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
            Group {
                if !query.isEmpty {
                    searchResults
                } else if loading && entries.isEmpty {
                    LoadingRow(label: "Đang đọc thư mục…")
                    Spacer()
                } else if entries.isEmpty {
                    EmptyStateView(
                        icon: "folder",
                        title: "Thư mục trống",
                        message: "Tạo file mới hoặc import project (.zip) để bắt đầu.",
                        actionTitle: "Tạo file",
                        action: { showNewFile = true }
                    )
                    Spacer()
                } else {
                    fileList
                }
            }
        }
        .task(id: path) { await load() }
        .task(id: app.activeProjectId) { await load() }
        .refreshable { await load() }
        .sheet(item: $editing) { entry in
            FileEditorView(
                projectId: app.activeProjectId ?? "",
                path: entry.path,
                openTabs: $openTabs,
                onSelectTab: { tab in
                    editing = tab
                },
                onSaved: {
                    Task { await load(silent: true) }
                }
            )
        }
        .onChange(of: editing) { newEntry in
            if let newEntry, !openTabs.contains(where: { $0.path == newEntry.path }) {
                openTabs.append(newEntry)
            }
        }
        .sheet(item: $renaming) { entry in
            renameSheet(entry)
        }
        .sheet(isPresented: $showNewFile) { newItemSheet(isFolder: false) }
        .sheet(isPresented: $showNewFolder) { newItemSheet(isFolder: true) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            Task { await importZip(result) }
        }
        .confirmationDialog(
            "Xoá \(deleting?.name ?? "mục này")?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Xoá", role: .destructive) {
                if let entry = deleting { Task { await remove(entry) } }
            }
            Button("Huỷ", role: .cancel) { deleting = nil }
        } message: {
            Text("Xoá vĩnh viễn khỏi workspace của gateway. Không thể hoàn tác từ app.")
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                    TextField("Tìm file trong project…", text: $query)
                        .font(.footnote)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await search() } }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            searchHits = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                .onChange(of: query) { value in
                    if value.isEmpty { searchHits = [] }
                }

                Menu {
                    Toggle("Tìm trong nội dung file", isOn: $searchContent)
                    Button {
                        Task { await search() }
                    } label: {
                        Label("Tìm", systemImage: "magnifyingglass")
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.purpleBright)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.surface))
                        .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                }
            }

            HStack(spacing: 8) {
                Menu {
                    Button {
                        showNewFile = true
                    } label: {
                        Label("File mới", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showNewFolder = true
                    } label: {
                        Label("Thư mục mới", systemImage: "folder.badge.plus")
                    }
                    Divider()
                    Button {
                        showImporter = true
                    } label: {
                        Label("Import .zip", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        Task { await exportProject() }
                    } label: {
                        Label("Export .zip", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Label("Thêm", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.backgroundDeep)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.brandGradient))
                }

                if !path.isEmpty {
                    Button {
                        navigate(path.split(separator: "/").dropLast().joined(separator: "/"))
                    } label: {
                        Label("Lên", systemImage: "arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.surface))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if exporting {
                    ProgressView().controlSize(.small).tint(Theme.purpleBright)
                }
                Text("\(entries.count) mục")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    // MARK: Lists

    private var fileList: some View {
        List {
            ForEach(entries) { entry in
                Button {
                    if entry.isDirectory {
                        navigate(entry.path)
                    } else {
                        editing = entry
                    }
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(iconColor(entry).opacity(0.14))
                                .frame(width: 30, height: 30)
                            Image(systemName: icon(entry))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(iconColor(entry))
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text(entry.isDirectory ? "thư mục" : entry.sizeLabel)
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        if entry.isDirectory {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        } else {
                            Text(TimeFormat.relative(entry.modifiedAt))
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(Theme.surface)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        deleting = entry
                    } label: {
                        Label("Xoá", systemImage: "trash")
                    }
                    Button {
                        renameText = entry.name
                        renaming = entry
                    } label: {
                        Label("Đổi tên", systemImage: "pencil")
                    }
                    .tint(Theme.purple)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var searchResults: some View {
        Group {
            if searching {
                LoadingRow(label: "Đang tìm…")
                Spacer()
            } else if searchHits.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "Không có kết quả",
                    message: "Thử từ khoá khác hoặc bật tìm trong nội dung file."
                )
                Spacer()
            } else {
                List(searchHits) { hit in
                    Button {
                        open(hit)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.path)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(Theme.purpleBright)
                                .lineLimit(1)
                            if let line = hit.line {
                                Text("dòng \(line)")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            if let text = hit.text {
                                Text(text)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: Sheets

    private func newItemSheet(isFolder: Bool) -> some View {
        NavigationStack {
            Form {
                Section {
                    TextField(isFolder ? "Tên thư mục" : "Tên file", text: $newName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Tạo trong: /\(path.isEmpty ? "" : path)/")
                        .font(.caption2)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(isFolder ? "Thư mục mới" : "File mới")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") {
                        newName = ""
                        showNewFile = false
                        showNewFolder = false
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tạo") {
                        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        let folder = isFolder
                        newName = ""
                        showNewFile = false
                        showNewFolder = false
                        Task { await create(name: name, folder: folder) }
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .foregroundStyle(Theme.purpleBright)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func renameSheet(_ entry: FileEntry) -> some View {
        NavigationStack {
            Form {
                Section("Tên mới") {
                    TextField(entry.name, text: $renameText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Đổi tên")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { renaming = nil }
                        .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        renaming = nil
                        Task { await rename(entry, to: name) }
                    }
                    .foregroundStyle(Theme.purpleBright)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Actions

    private func navigate(_ newPath: String) {
        query = ""
        searchHits = []
        path = newPath
    }

    private func load(silent: Bool = false) async {
        guard let projectId = app.activeProjectId else { return }
        if !silent { loading = true }
        errorText = nil
        defer { loading = false }
        do {
            if app.usingDirectAI {
                entries = try app.localWorkspace.listFiles(projectId: projectId, path: path)
            } else {
                entries = try await app.api.files(projectId: projectId, path: path)
            }
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func search() async {
        guard let projectId = app.activeProjectId else { return }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            searchHits = []
            return
        }
        searching = true
        defer { searching = false }
        do {
            if app.usingDirectAI {
                searchHits = try app.localWorkspace.search(projectId: projectId, query: needle, searchContent: searchContent)
            } else {
                searchHits = try await app.api.search(projectId: projectId, query: needle, content: searchContent)
            }
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func open(_ hit: SearchHit) {
        guard hit.type != "dir" else {
            navigate(hit.path)
            return
        }
        editing = FileEntry(
            name: hit.name ?? (hit.path as NSString).lastPathComponent,
            path: hit.path,
            type: hit.type ?? "file",
            size: hit.size ?? 0,
            modifiedAt: hit.modifiedAt ?? 0
        )
        query = ""
        searchHits = []
    }

    private func create(name: String, folder: Bool) async {
        guard let projectId = app.activeProjectId else { return }
        let target = path.isEmpty ? name : "\(path)/\(name)"
        do {
            if app.usingDirectAI {
                if folder {
                    try app.localWorkspace.createDirectory(projectId: projectId, path: target)
                } else {
                    try app.localWorkspace.writeFile(projectId: projectId, path: target, content: "")
                    editing = FileEntry(name: name, path: target, type: "file", size: 0, modifiedAt: 0)
                }
            } else if folder {
                _ = try await app.api.writeFile(projectId: projectId, path: "\(target)/.gitkeep", content: "")
            } else {
                _ = try await app.api.writeFile(projectId: projectId, path: target, content: "")
                editing = FileEntry(name: name, path: target, type: "file", size: 0, modifiedAt: 0)
            }
            await load(silent: true)
            app.showToast(folder ? "Đã tạo thư mục" : "Đã tạo file", style: .success)
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func rename(_ entry: FileEntry, to name: String) async {
        guard let projectId = app.activeProjectId else { return }
        let folder = (entry.path as NSString).deletingLastPathComponent
        let target = folder.isEmpty ? name : "\(folder)/\(name)"
        do {
            if app.usingDirectAI {
                try app.localWorkspace.rename(projectId: projectId, from: entry.path, to: target)
            } else {
                _ = try await app.api.renameFile(projectId: projectId, from: entry.path, to: target)
            }
            await load(silent: true)
            app.showToast("Đã đổi tên", style: .success)
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func remove(_ entry: FileEntry) async {
        guard let projectId = app.activeProjectId else { return }
        deleting = nil
        do {
            if app.usingDirectAI {
                try app.localWorkspace.delete(projectId: projectId, path: entry.path)
            } else {
                _ = try await app.api.deleteFile(projectId: projectId, path: entry.path)
            }
            await load(silent: true)
            app.showToast("Đã xoá \(entry.name)", style: .success)
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func exportProject() async {
        guard let projectId = app.activeProjectId else { return }
        exporting = true
        defer { exporting = false }
        do {
            let result = try await app.api.exportProject(projectId: projectId)
            app.showToast("Đã export \(result.artifact) · \(ByteCountFormatter.string(fromByteCount: result.size, countStyle: .file))", style: .success)
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func importZip(_ result: Result<[URL], Error>) async {
        guard let projectId = app.activeProjectId else { return }
        do {
            let url = try result.get().first
            guard let url else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            let imported = try await app.api.importProject(zipData: data, name: name)
            await app.refreshProjects(silent: true)
            app.selectProject(imported.project)
            path = ""
            await load(silent: true)
            app.showToast("Đã import \(imported.entries) mục", style: .success)
            _ = projectId
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func icon(_ entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return "swift"
        case "ts", "js", "tsx", "jsx": return "chevron.left.forwardslash.chevron.right"
        case "json", "yml", "yaml", "toml": return "curlybraces"
        case "md", "txt": return "doc.text"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo"
        case "zip": return "doc.zipper"
        case "sh", "bash", "zsh": return "terminal"
        default: return "doc"
        }
    }

    private func iconColor(_ entry: FileEntry) -> Color {
        if entry.isDirectory { return Theme.warning }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return Theme.pink
        case "ts", "js", "tsx", "jsx": return Theme.info
        case "json", "yml", "yaml", "toml": return Theme.teal
        case "md", "txt": return Theme.textSecondary
        default: return Theme.purpleBright
        }
    }
}

// MARK: - Editor

struct FileEditorView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    let projectId: String
    let path: String
    @Binding var openTabs: [FileEntry]
    let onSelectTab: (FileEntry) -> Void
    let onSaved: () -> Void

    @State private var content = ""
    @State private var original = ""
    @State private var truncated = false
    @State private var loading = true
    @State private var saving = false
    @State private var errorText: String?
    @State private var showDiscard = false
    @State private var showHighlighted = false
    @FocusState private var editorFocused: Bool

    private var dirty: Bool { content != original }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !openTabs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(openTabs) { tab in
                                HStack(spacing: 6) {
                                    Button {
                                        onSelectTab(tab)
                                    } label: {
                                        Text(tab.name)
                                            .font(.system(size: 11, weight: tab.path == path ? .bold : .medium, design: .monospaced))
                                            .foregroundStyle(tab.path == path ? Theme.text : Theme.textSecondary)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        openTabs.removeAll { $0.path == tab.path }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(Theme.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(tab.path == path ? Theme.surfaceHigh : Theme.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(tab.path == path ? Theme.purpleBright.opacity(0.6) : Theme.border, lineWidth: 1)
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                    .background(Theme.backgroundDeep)
                }

                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.caption2)
                        .foregroundStyle(Theme.purpleBright)
                    Text(path)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        showHighlighted.toggle()
                    } label: {
                        Label(showHighlighted ? "Sửa" : "Màu code", systemImage: showHighlighted ? "pencil" : "paintbrush.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.teal)
                    }
                    .buttonStyle(.plain)
                    Text("\(content.count) ký tự")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Theme.surface)

                if truncated {
                    ErrorBanner(message: "File lớn hơn giới hạn đọc của gateway nên chỉ hiển thị một phần. Sửa và lưu sẽ ghi đè toàn bộ file — hãy cẩn thận.")
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }
                if let errorText {
                    ErrorBanner(message: errorText) { self.errorText = nil }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }

                if loading {
                    LoadingRow(label: "Đang mở file…")
                    Spacer()
                } else if showHighlighted {
                    ScrollView {
                        Text(CodeHighlighter.highlight(content, filename: path))
                            .font(.system(size: 13, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .textSelection(.enabled)
                    }
                    .background(Theme.backgroundDeep.opacity(0.85))
                } else {
                    TextEditor(text: $content)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .scrollContentBackground(.hidden)
                        .background(Theme.backgroundDeep.opacity(0.6))
                        .focused($editorFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
            .background(Theme.background)
            .navigationTitle((path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        if dirty { showDiscard = true } else { dismiss() }
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 10) {
                        if dirty {
                            Text("chưa lưu")
                                .font(.caption2)
                                .foregroundStyle(Theme.warning)
                        }
                        Button {
                            Task { await save() }
                        } label: {
                            if saving { ProgressView().tint(Theme.purpleBright) }
                            else { Text("Lưu") }
                        }
                        .foregroundStyle(dirty ? Theme.purpleBright : Theme.textTertiary)
                        .disabled(!dirty || saving || loading)
                    }
                }
            }
            .task { await load() }
            .confirmationDialog("Bỏ thay đổi chưa lưu?", isPresented: $showDiscard, titleVisibility: .visible) {
                Button("Bỏ thay đổi", role: .destructive) { dismiss() }
                Button("Tiếp tục sửa", role: .cancel) {}
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let file: FileContent
            if app.usingDirectAI {
                file = try app.localWorkspace.readFile(projectId: projectId, path: path)
            } else {
                file = try await app.api.readFile(projectId: projectId, path: path)
            }
            content = file.content
            original = file.content
            truncated = file.truncated
        } catch {
            errorText = AppState.message(for: error)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let result: SaveFileResponse
            if app.usingDirectAI {
                result = try app.localWorkspace.writeFile(projectId: projectId, path: path, content: content)
            } else {
                result = try await app.api.writeFile(projectId: projectId, path: path, content: content)
            }
            original = content
            truncated = false
            onSaved()
            app.showToast("Đã lưu \(result.bytes ?? content.utf8.count) bytes", style: .success)
        } catch {
            errorText = AppState.message(for: error)
        }
    }
}
