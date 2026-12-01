import SwiftUI
import UIKit
import AntigravityCore

struct GitView: View {
    @EnvironmentObject private var app: AppState

    @State private var output = ""
    @State private var lastArgs: [String] = []
    @State private var result: GitResult?
    @State private var running = false
    @State private var pendingConfirm: [String]?
    @State private var confirmReason: String?
    @State private var commitMessage = ""
    @State private var branchName = ""
    @State private var customArgs = ""
    @State private var showCustom = false

    private var projectId: String? { app.activeProjectId }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                introCard
                if let confirmReason, let pending = pendingConfirm {
                    confirmCard(reason: confirmReason) {
                        pendingConfirm = nil
                        self.confirmReason = nil
                        Task { await git(pending, confirm: true) }
                    }
                }
                actionsCard
                inputCard
                outputCard
            }
            .padding(14)
        }
        .task { await git(["status"]) }
    }

    private var introCard: some View {
        Card(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Git trong project")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text("Chỉ subcommand an toàn · HOME cô lập · không prompt credential")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                if let result {
                    StatusBadge(text: "exit \(result.exitCode)", color: result.ok ? Theme.success : Theme.danger)
                }
            }
        }
    }

    private func confirmCard(reason: String, action: @escaping () -> Void) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(Theme.warning)
                    Text("Git cần xác nhận")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if let pendingConfirm {
                    Text("git " + pendingConfirm.joined(separator: " "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
                HStack(spacing: 8) {
                    Button("Xác nhận chạy", action: action)
                        .buttonStyle(SecondaryButtonStyle(tint: Theme.warning))
                    Button("Huỷ") {
                        pendingConfirm = nil
                        self.confirmReason = nil
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.textSecondary))
                }
            }
        }
    }

    private var actionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Thao tác nhanh", icon: "bolt")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    action("Status", "list.bullet", ["status"])
                    action("Diff", "plus.forwardslash.minus", ["diff"])
                    action("Log", "clock", ["log", "--oneline", "-20"])
                    action("Init", "plus.circle", ["init"])
                    action("Add all", "tray.and.arrow.down", ["add", "-A"])
                    action("Branches", "arrow.triangle.branch", ["branch", "-a"])
                    action("Stash", "archivebox", ["stash"])
                    action("Fetch", "arrow.down.circle", ["fetch"])
                }
                Toggle("Hiện thao tác nâng cao", isOn: $showCustom)
                    .font(.caption)
                    .tint(Theme.purpleBright)
            }
        }
    }

    private var inputCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "Commit", icon: "checkmark.seal")
                HStack(spacing: 8) {
                    TextField("Nội dung commit", text: $commitMessage, axis: .vertical)
                        .font(.footnote)
                        .lineLimit(1...3)
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.backgroundDeep.opacity(0.6)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                    Button {
                        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !message.isEmpty else { return }
                        commitMessage = ""
                        Task { await git(["commit", "-m", message]) }
                    } label: {
                        Text("Commit")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.backgroundDeep)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Theme.brandGradient))
                    }
                    .buttonStyle(.plain)
                    .disabled(commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || running)
                }

                HStack(spacing: 8) {
                    TextField("Tên branch để checkout", text: $branchName)
                        .font(.footnote)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.backgroundDeep.opacity(0.6)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                    Button {
                        let name = branchName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        branchName = ""
                        Task { await git(["checkout", name]) }
                    } label: {
                        Text("Checkout")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.purpleBright)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Theme.purple.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .disabled(branchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || running)
                }

                if showCustom {
                    HStack(spacing: 8) {
                        Text("git")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Theme.textTertiary)
                        TextField("rev-parse HEAD", text: $customArgs)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Chạy") {
                            let args = customArgs.split(separator: " ").map(String.init)
                            guard !args.isEmpty else { return }
                            customArgs = ""
                            Task { await git(args) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.purpleBright)
                        .disabled(running)
                    }
                }
            }
        }
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("GIT OUTPUT")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                if running { ProgressView().controlSize(.mini).tint(Theme.purpleBright) }
                if !output.isEmpty {
                    Button {
                        UIPasteboard.general.string = output
                        app.showToast("Đã copy output", style: .info)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            ConsoleView(text: output, maxHeight: 340)
        }
    }

    private func action(_ label: String, _ icon: String, _ args: [String]) -> some View {
        Button {
            Task { await git(args) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(Theme.purpleBright)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.backgroundDeep.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(running || projectId == nil)
    }

    private func git(_ args: [String], confirm: Bool = false) async {
        guard let projectId else { return }
        running = true
        defer { running = false }
        lastArgs = args
        output = output.isEmpty ? "" : output + "\n"
        output += "$ git \(args.joined(separator: " "))\n"
        do {
            let result = try await app.api.git(projectId: projectId, args: args, confirm: confirm)
            self.result = result
            let text = [result.stdout, result.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
            output += text.isEmpty ? "(không có output)" : text
            pendingConfirm = nil
            confirmReason = nil
        } catch let error as APIError {
            if error.needsConfirmation {
                pendingConfirm = args
                confirmReason = error.message
                output += "⚠︎ \(error.message)\n"
            } else {
                output += "✖︎ \(error.message)\n"
            }
        } catch {
            output += "✖︎ \(AppState.message(for: error))\n"
        }
    }
}
