import Foundation

/// A single step recorded by the on-device `LocalCodingAgent`.
public struct LocalAgentStep: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let detail: String
    public let isError: Bool

    public init(id: UUID = UUID(), title: String, detail: String, isError: Bool = false) {
        self.id = id
        self.title = title
        self.detail = detail
        self.isError = isError
    }
}

/// Pending file write proposed by `LocalCodingAgent` for user diff review.
public struct PendingFileEdit: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let path: String
    public let oldContent: String
    public let newContent: String

    public init(id: UUID = UUID(), path: String, oldContent: String, newContent: String) {
        self.id = id
        self.path = path
        self.oldContent = oldContent
        self.newContent = newContent
    }
}

/// On-device coding agent that uses `DirectAIClient`, `LocalWorkspace`, and
/// `LocalTerminal` to read/write files and run local JS/file commands right on iPhone.
public final class LocalCodingAgent: @unchecked Sendable {
    private let directAI: DirectAIClient
    private let workspace: LocalWorkspace
    private let terminal: LocalTerminal

    public init(directAI: DirectAIClient, workspace: LocalWorkspace, terminal: LocalTerminal) {
        self.directAI = directAI
        self.workspace = workspace
        self.terminal = terminal
    }

    public func run(
        goal: String,
        projectId: String,
        config: DirectAIConfig,
        maxTurns: Int = 6,
        onApproveWrite: (@Sendable (PendingFileEdit) async -> Bool)? = nil,
        onStep: @Sendable (LocalAgentStep) -> Void
    ) async throws -> String {
        let files = (try? workspace.listFiles(projectId: projectId)) ?? []
        let fileSummary = files.map { $0.isDirectory ? "\($0.name)/" : $0.name }.joined(separator: ", ")

        let systemPrompt = """
        Bạn là Antigravity Local Coding Agent chạy trực tiếp trên iPhone (iOS).
        Project hiện tại: \(projectId). Các mục ở thư mục gốc: \(fileSummary.isEmpty ? "(trống)" : fileSummary).

        Bạn có thể dùng các tool bằng cách trả về ĐÚNG định dạng code block sau (mỗi lượt 1 hoặc nhiều block):
        1. Đọc file:
        ```tool:read_file
        path/to/file
        ```
        2. Ghi/tạo file:
        ```tool:write_file
        path: path/to/file
        ---
        nội dung file đầy đủ
        ```
        3. Chạy lệnh Local Terminal (ls, cat, mkdir, grep, js <file.js>, eval <code>):
        ```tool:run_cmd
        js main.js
        ```

        Khi đã hoàn thành mục tiêu, KHÔNG xuất thêm block `tool:...` nữa mà trả lời tóm tắt kết quả bằng tiếng Việt.
        """

        var messages: [ChatMessage] = [
            ChatMessage(role: "system", content: systemPrompt),
            ChatMessage(role: "user", content: goal),
        ]

        var finalReply = ""

        for turn in 1...maxTurns {
            onStep(LocalAgentStep(title: "Lượt \(turn): Đang gọi \(DirectAI.label(kind: config.kind))…", detail: config.model))

            var reply = ""
            for try await event in directAI.stream(config: config, messages: messages, temperature: 0.3, maxTokens: 2048) {
                if case .delta(let text, _, _) = event {
                    reply += text
                }
            }

            finalReply = reply
            messages.append(ChatMessage(role: "assistant", content: reply))

            let actions = parseToolBlocks(from: reply)
            if actions.isEmpty {
                onStep(LocalAgentStep(title: "Hoàn tất", detail: "Agent đã trả kết quả cuối cùng."))
                return finalReply
            }

            var toolOutputs: [String] = []
            for action in actions {
                switch action {
                case .readFile(let path):
                    do {
                        let content = try workspace.readFile(projectId: projectId, path: path).content
                        onStep(LocalAgentStep(title: "Đọc file: \(path)", detail: "\(content.count) ký tự"))
                        toolOutputs.append("[read_file \(path)]\n\(content)")
                    } catch {
                        onStep(LocalAgentStep(title: "Lỗi đọc \(path)", detail: error.localizedDescription, isError: true))
                        toolOutputs.append("[read_file \(path) ERROR] \(error.localizedDescription)")
                    }

                case .writeFile(let path, let content):
                    do {
                        if let onApproveWrite {
                            let existing = (try? workspace.readFile(projectId: projectId, path: path).content) ?? ""
                            let approved = await onApproveWrite(PendingFileEdit(path: path, oldContent: existing, newContent: content))
                            if !approved {
                                onStep(LocalAgentStep(title: "Đã từ chối sửa: \(path)", detail: "Người dùng không duyệt thay đổi", isError: true))
                                toolOutputs.append("[write_file \(path) REJECTED] Người dùng từ chối ghi file.")
                                continue
                            }
                        }
                        try workspace.writeFile(projectId: projectId, path: path, content: content)
                        onStep(LocalAgentStep(title: "Đã ghi file: \(path)", detail: "\(content.utf8.count) bytes"))
                        toolOutputs.append("[write_file \(path)] OK (\(content.utf8.count) bytes)")
                    } catch {
                        onStep(LocalAgentStep(title: "Lỗi ghi \(path)", detail: error.localizedDescription, isError: true))
                        toolOutputs.append("[write_file \(path) ERROR] \(error.localizedDescription)")
                    }

                case .runCmd(let cmd):
                    let res = terminal.execute(command: cmd, projectId: projectId, confirm: false)
                    let out = res.combinedOutput.isEmpty ? "(không có output)" : res.combinedOutput
                    onStep(LocalAgentStep(
                        title: "Lệnh: \(cmd)",
                        detail: String(out.prefix(240)),
                        isError: (res.exitCode ?? 1) != 0
                    ))
                    toolOutputs.append("[run_cmd \(cmd)] exit=\(res.exitCode ?? -1)\n\(out)")
                }
            }

            messages.append(ChatMessage(
                role: "user",
                content: "Kết quả thực thi tool:\n\n" + toolOutputs.joined(separator: "\n\n") + "\n\nTiếp tục nếu cần, hoặc kết luận ngắn gọn."
            ))
        }

        return finalReply
    }

    // MARK: - Tool block parser

    public enum ToolAction: Equatable, Sendable {
        case readFile(path: String)
        case writeFile(path: String, content: String)
        case runCmd(command: String)
    }

    public func parseToolBlocks(from text: String) -> [ToolAction] {
        var actions: [ToolAction] = []
        let lines = text.components(separatedBy: .newlines)
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```tool:") {
                let toolName = String(trimmed.dropFirst("```tool:".count)).trimmingCharacters(in: .whitespaces)
                var bodyLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces) == "```" {
                        break
                    }
                    bodyLines.append(lines[i])
                    i += 1
                }
                let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                switch toolName {
                case "read_file":
                    if !body.isEmpty { actions.append(.readFile(path: body)) }
                case "run_cmd":
                    if !body.isEmpty { actions.append(.runCmd(command: body)) }
                case "write_file":
                    if let sep = bodyLines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
                        let header = bodyLines[..<sep].joined(separator: "\n")
                        let content = bodyLines[(sep + 1)...].joined(separator: "\n")
                        let path = header
                            .replacingOccurrences(of: "path:", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !path.isEmpty {
                            actions.append(.writeFile(path: path, content: content))
                        }
                    }
                default:
                    break
                }
            }
            i += 1
        }
        return actions
    }
}
