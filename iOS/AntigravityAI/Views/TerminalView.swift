import SwiftUI
import UIKit
import AntigravityCore

struct TerminalView: View {
    @EnvironmentObject private var app: AppState

    @State private var command = ""
    @State private var output = ""
    @State private var result: TerminalResult?
    @State private var running = false
    @State private var pendingConfirm: String?
    @State private var confirmReason: String?
    @State private var history: [TerminalRunRecord] = []
    @State private var showHistory = false
    @FocusState private var focused: Bool

    private var projectId: String? { app.activeProjectId }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    metricsCard
                    if let confirmReason {
                        confirmCard(confirmReason)
                    }
                    outputCard
                    if !history.isEmpty && !showHistory {
                        historyTeaser
                    }
                    if showHistory {
                        historyCard
                    }
                }
                .padding(14)
            }

            composer
        }
        .task { await loadHistory() }
        .onDisappear { focused = false }
    }

    private var metricsCard: some View {
        Card(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(Theme.purpleBright)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.usingDirectAI ? "Local terminal (iOS)" : "Sandbox terminal")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(app.usingDirectAI
                         ? "Chạy trực tiếp trên iPhone · lệnh file + JavaScriptCore (`help`, `js`, `eval`)"
                         : "Chạy trong thư mục project · timeout 60s · chặn lệnh nguy hiểm")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                if let result {
                    StatusBadge(
                        text: result.exitCode.map { "exit \($0)" } ?? "no exit",
                        color: (result.exitCode ?? 1) == 0 ? Theme.success : Theme.danger
                    )
                    if result.risk != "safe" {
                        StatusBadge(text: result.risk, color: Theme.warning)
                    }
                }
            }
        }
    }

    private func confirmCard(_ reason: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(Theme.warning)
                    Text("Cần xác nhận")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let pending = pendingConfirm {
                    Text(pending)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(3)
                }
                HStack(spacing: 8) {
                    Button {
                        guard let pending = pendingConfirm else { return }
                        pendingConfirm = nil
                        confirmReason = nil
                        Task { await run(pending, confirm: true) }
                    } label: {
                        Label("Chạy với --confirm", systemImage: "play.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.warning))
                    Button("Huỷ") {
                        pendingConfirm = nil
                        confirmReason = nil
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.textSecondary))
                }
            }
        }
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("OUTPUT")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                if !output.isEmpty {
                    Button {
                        UIPasteboard.general.string = output
                        app.showToast("Đã copy output", style: .info)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            ConsoleView(text: output, maxHeight: 300)
            if let result, result.truncated {
                Text("Output đã bị cắt bớt.")
                    .font(.caption2)
                    .foregroundStyle(Theme.warning)
            }
            if let result, result.timedOut {
                Text("Lệnh vượt quá thời gian cho phép và đã bị dừng.")
                    .font(.caption2)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var historyTeaser: some View {
        Button {
            withAnimation { showHistory = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                Text("Lịch sử \(history.count) lệnh")
                Spacer()
                Image(systemName: "chevron.down")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(title: "Lịch sử", icon: "clock")
                Spacer()
                Button("Ẩn") {
                    withAnimation { showHistory = false }
                }
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
            }
            ForEach(history) { run in
                Button {
                    command = run.command
                    focused = true
                } label: {
                    HStack(spacing: 8) {
                        Text("\(run.exitCode ?? -1)")
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                            .foregroundStyle((run.exitCode ?? 1) == 0 ? Theme.success : Theme.danger)
                            .frame(width: 26)
                        Text(run.command)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Spacer()
                        Text(TimeFormat.relative(run.createdAt))
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
                if run.id != history.last?.id {
                    Divider().overlay(Theme.border)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
    }

    private var composer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("$")
                    .font(.system(.footnote, design: .monospaced).weight(.bold))
                    .foregroundStyle(Theme.purpleBright)
                TextField("npm test", text: $command)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit {
                        Task { await run(command, confirm: false) }
                    }
                if running {
                    ProgressView().controlSize(.small).tint(Theme.purpleBright)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.backgroundDeep.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))

            HStack(spacing: 8) {
                quick("ls")
                quick("pwd")
                quick("git status")
                quick("npm test")
                Spacer()
                Button {
                    Task { await run(command, confirm: false) }
                } label: {
                    Label("Chạy", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.backgroundDeep)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.brandGradient))
                }
                .buttonStyle(.plain)
                .disabled(running || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || projectId == nil)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface.opacity(0.96))
    }

    private func quick(_ value: String) -> some View {
        Button(value) {
            command = value
            focused = true
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.surfaceHigh))
    }

    private func run(_ raw: String, confirm: Bool) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let projectId else { return }
        pendingConfirm = nil
        confirmReason = nil
        running = true
        output = output.isEmpty ? "" : output + "\n"
        output += "$ \(trimmed)\n"
        defer { running = false }
        if app.usingDirectAI {
            if trimmed == "clear" {
                output = ""
                command = ""
                return
            }
            let localResult = app.localTerminal.execute(command: trimmed, projectId: projectId, confirm: confirm)
            if localResult.risk == "risky" && !confirm {
                pendingConfirm = trimmed
                confirmReason = localResult.stderr
                output += "⚠︎ \(localResult.stderr)\n"
                return
            }
            self.result = localResult
            output += localResult.combinedOutput
            if localResult.combinedOutput.isEmpty { output += "(không có output)" }
            command = ""
            await loadHistory()
            return
        }
        do {
            let result = try await app.api.execute(projectId: projectId, command: trimmed, confirm: confirm)
            self.result = result
            output += result.combinedOutput
            if result.combinedOutput.isEmpty { output += "(không có output)" }
            command = ""
            await loadHistory()
        } catch let error as APIError {
            if error.needsConfirmation {
                pendingConfirm = trimmed
                confirmReason = error.message
                output += "⚠︎ \(error.message)\n"
            } else {
                output += "✖︎ \(error.message)\n"
                app.lastError = error.message
            }
        } catch {
            output += "✖︎ \(AppState.message(for: error))\n"
            app.present(error)
        }
    }

    private func loadHistory() async {
        if app.usingDirectAI {
            if let projectId {
                history = app.localTerminal.history(projectId: projectId)
            }
            return
        }
        do {
            history = try await app.api.terminalHistory(limit: 20)
        } catch {
            // History is a convenience; keep terminal usable if it fails.
        }
    }
}
