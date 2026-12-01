import SwiftUI
import AntigravityCore

struct CommandPaletteView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    var embedded: Bool = false

    @State private var query = ""
    @State private var selectedGroup: String?
    @State private var selected: CommandInfo?
    @State private var recent: [CommandInfo] = []
    @FocusState private var searchFocused: Bool

    private var results: [CommandInfo] {
        let base = selectedGroup.map { group in
            app.catalog.groups.first { $0.group == group }?.commands ?? []
        } ?? app.catalog.all
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else {
            if let selectedGroup { return base }
            return recent + app.catalog.all.filter { command in !recent.contains(where: { $0.name == command.name }) }
        }
        let cleaned = needle.hasPrefix("/") ? String(needle.dropFirst()) : needle
        return base
            .compactMap { command -> (CommandInfo, Int)? in
                let name = command.name.lowercased()
                if name == cleaned { return (command, 0) }
                if name.hasPrefix(cleaned) { return (command, 1) }
                if name.contains(cleaned) { return (command, 2) }
                if command.group.lowercased().contains(cleaned) { return (command, 3) }
                if command.description.lowercased().contains(cleaned) { return (command, 4) }
                if command.usage.lowercased().contains(cleaned) { return (command, 5) }
                return nil
            }
            .sorted { lhs, rhs in
                if lhs.1 == rhs.1 { return lhs.0.name < rhs.0.name }
                return lhs.1 < rhs.1
            }
            .map(\.0)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                groupChips
                Divider().overlay(Theme.border)
                if results.isEmpty {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "Không tìm thấy lệnh",
                        message: "Thử từ khoá khác, hoặc xoá bộ lọc nhóm."
                    )
                    Spacer()
                } else {
                    List {
                        if query.isEmpty && selectedGroup == nil && !recent.isEmpty {
                            Section("Gần đây") {
                                ForEach(recent) { command in
                                    row(command)
                                }
                            }
                        }
                        Section {
                            ForEach(results) { command in
                                row(command)
                            }
                        } header: {
                            Text("\(results.count) lệnh")
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background)
            .navigationTitle("Command Palette")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Đóng") { dismiss() }
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .sheet(item: $selected) { command in
                CommandRunnerSheet(command: command) {
                    remember(command)
                }
            }
        }
        .onAppear {
            if !app.commandPaletteSeed.isEmpty {
                query = app.commandPaletteSeed
                if let match = app.catalog.find(app.commandPaletteSeed) {
                    selected = match
                }
                app.commandPaletteSeed = ""
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.textTertiary)
            TextField("Tìm lệnh, nhóm hoặc mô tả…", text: $query)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                chip(label: "Tất cả", active: selectedGroup == nil) {
                    selectedGroup = nil
                }
                ForEach(app.catalog.groups) { group in
                    chip(label: group.group, active: selectedGroup == group.group) {
                        selectedGroup = selectedGroup == group.group ? nil : group.group
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private func chip(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? Theme.backgroundDeep : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? AnyShapeStyle(Theme.brandGradient) : AnyShapeStyle(Theme.surface)))
                .overlay(Capsule().stroke(Theme.border, lineWidth: active ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    private func row(_ command: CommandInfo) -> some View {
        Button {
            selected = command
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text("/\(command.name)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(command.isUnsupported ? Theme.textSecondary : Theme.purpleBright)
                    .frame(width: 124, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(command.description)
                        .font(.caption)
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        StatusBadge(
                            text: Theme.capabilityLabel(command.capability),
                            color: Theme.capabilityColor(command.capability)
                        )
                        if let shortcut = command.shortcut, !shortcut.isEmpty {
                            Text(shortcut)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Theme.surface)
    }

    private func remember(_ command: CommandInfo) {
        recent.removeAll { $0.name == command.name }
        recent.insert(command, at: 0)
        if recent.count > 5 { recent.removeLast() }
    }
}

// MARK: - Runner

private struct CommandRunnerSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    let command: CommandInfo
    let onRun: () -> Void

    @State private var argument = ""
    @State private var running = false
    @State private var result: CommandRunResult?
    @State private var showRaw = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    if !app.usingDirectAI {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Tham số")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                HStack(spacing: 4) {
                                    Text("/\(command.name)")
                                        .font(.system(.footnote, design: .monospaced))
                                        .foregroundStyle(Theme.purpleBright)
                                    TextField("tham số…", text: $argument)
                                        .font(.system(.footnote, design: .monospaced))
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.backgroundDeep.opacity(0.6)))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                                Text(command.usage)
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }

                    if app.usingDirectAI {
                        ErrorBanner(message: "Direct AI chỉ chat trực tiếp với provider. Lệnh /\(command.name) cần gateway (workspace, terminal, git, agent).")
                    }

                    if command.isUnsupported {
                        unsupportedNotice
                    }

                    if let result {
                        resultCard(result)
                    }

                    actions

                    if !command.isUnsupported || app.usingDirectAI {
                        commandDetail
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("/\(command.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private var header: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("/\(command.name)")
                        .font(.system(.title3, design: .monospaced).weight(.bold))
                        .foregroundStyle(Theme.purpleBright)
                    StatusBadge(
                        text: Theme.capabilityLabel(command.capability),
                        color: Theme.capabilityColor(command.capability)
                    )
                    Spacer()
                }
                Text(command.description)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(command.usage)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .textSelection(.enabled)
            }
        }
    }

    private var unsupportedNotice: some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "nosign")
                    .foregroundStyle(Theme.danger)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Lệnh không được hỗ trợ")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(command.reason ?? "Không có lý do được ghi trong registry.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 9) {
            Button {
                Task { await run(extraConfirm: false) }
            } label: {
                HStack(spacing: 6) {
                    if running { ProgressView().tint(Theme.backgroundDeep) }
                    else { Image(systemName: "play.fill") }
                    Text("Chạy lệnh")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            .disabled(running || app.usingDirectAI || command.isUnsupported)

            if result?.status == "needs_confirm" {
                Button {
                    Task { await run(extraConfirm: true) }
                } label: {
                    Label("Chạy lại với --confirm", systemImage: "exclamationmark.shield.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(fullWidth: true, tint: Theme.warning))
                .disabled(running)
            }

            if result != nil {
                Button {
                    result = nil
                    argument = ""
                } label: {
                    Label("Xoá kết quả", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(fullWidth: true, tint: Theme.textSecondary))
            }
        }
    }

    private func resultCard(_ result: CommandRunResult) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusBadge(
                        text: result.statusLabel,
                        color: Theme.statusColor(result.status),
                        filled: result.ok
                    )
                    Text("/\(result.command)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                    Spacer()
                }
                Text(result.message)
                    .font(.footnote)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let data = result.data, data != .null {
                    DisclosureGroup(isExpanded: $showRaw) {
                        ConsoleView(text: data.prettyPrinted, maxHeight: 280)
                            .padding(.top, 6)
                    } label: {
                        Text("Dữ liệu trả về")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.purpleBright)
                    }
                }
            }
        }
    }

    private var commandDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Thông tin", icon: "info.circle")
            KeyValueRow(key: "Nhóm", value: command.group)
            KeyValueRow(key: "Action", value: command.action, mono: true)
            KeyValueRow(key: "Capability", value: command.capability, mono: true)
            if let reason = command.reason {
                KeyValueRow(key: "Lý do", value: reason)
            }
            if app.activeProject != nil {
                KeyValueRow(key: "Project", value: app.activeProject?.name ?? "—")
            }
        }
    }

    private func run(extraConfirm: Bool) async {
        running = true
        defer { running = false }
        let trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        var input = "/\(command.name)"
        if !trimmed.isEmpty { input += " " + trimmed }
        if extraConfirm {
            input += trimmed.contains("--confirm") ? "" : " --confirm"
        }
        let response = await app.runCommand(input)
        if let response {
            result = response
            onRun()
            if response.ok {
                app.showToast(response.status == "queued" ? "Đã xếp hàng tác vụ" : "Lệnh hoàn tất", style: .success)
            }
        }
    }
}
