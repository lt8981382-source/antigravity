import Foundation
import JavaScriptCore

/// On-device terminal engine for iOS.
///
/// Because iOS sandboxing forbids `fork`/`exec` of external binaries (`bash`,
/// `python`, `git`), this engine executes real file/workspace commands via
/// `LocalWorkspace` and real JavaScript via Apple's built-in `JavaScriptCore`.
public final class LocalTerminal: @unchecked Sendable {
    private let workspace: LocalWorkspace
    private let lock = NSLock()
    private var cwdByProject: [String: String] = [:]
    private var historyByProject: [String: [TerminalRunRecord]] = [:]

    public init(workspace: LocalWorkspace) {
        self.workspace = workspace
    }

    public func currentDirectory(projectId: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return cwdByProject[projectId] ?? ""
    }

    public func history(projectId: String) -> [TerminalRunRecord] {
        lock.lock()
        defer { lock.unlock() }
        return historyByProject[projectId] ?? []
    }

    @discardableResult
    public func execute(command raw: String, projectId: String, confirm: Bool = false) -> TerminalResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TerminalResult(command: raw, exitCode: 0, stdout: "", stderr: "", timedOut: false, truncated: false, risk: "safe")
        }

        let result = runInternal(command: trimmed, projectId: projectId, confirm: confirm)

        lock.lock()
        var records = historyByProject[projectId] ?? []
        records.insert(
            TerminalRunRecord(
                command: trimmed,
                exitCode: result.exitCode,
                risk: result.risk,
                createdAt: Int64(Date().timeIntervalSince1970 * 1000)
            ),
            at: 0
        )
        if records.count > 40 { records = Array(records.prefix(40)) }
        historyByProject[projectId] = records
        lock.unlock()

        return result
    }

    // MARK: - Command dispatcher

    private func runInternal(command: String, projectId: String, confirm: Bool) -> TerminalResult {
        // Handle output redirection for echo: `echo "hello" > file.txt` or `>>`
        if let redirect = parseEchoRedirect(command) {
            do {
                let targetPath = resolveRelative(redirect.path, projectId: projectId)
                let finalContent: String
                if redirect.append, let existing = try? workspace.readFile(projectId: projectId, path: targetPath).content {
                    finalContent = existing + (existing.hasSuffix("\n") || existing.isEmpty ? "" : "\n") + redirect.text + "\n"
                } else {
                    finalContent = redirect.text + "\n"
                }
                try workspace.writeFile(projectId: projectId, path: targetPath, content: finalContent)
                return ok(command, stdout: "Đã ghi \(targetPath)")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }
        }

        let tokens = tokenize(command)
        guard let cmd = tokens.first else {
            return ok(command, stdout: "")
        }
        let args = Array(tokens.dropFirst())

        switch cmd {
        case "help":
            return ok(command, stdout: helpText)

        case "clear":
            return ok(command, stdout: "")

        case "pwd":
            let cwd = currentDirectory(projectId: projectId)
            return ok(command, stdout: cwd.isEmpty ? "/\(projectId)" : "/\(projectId)/\(cwd)")

        case "cd":
            let target = args.first ?? ""
            if target.isEmpty || target == "/" || target == "~" {
                setCwd("", projectId: projectId)
                return ok(command, stdout: "/\(projectId)")
            }
            let nextRel = resolveRelative(target, projectId: projectId)
            do {
                let url = try workspace.resolve(projectId: projectId, relativePath: nextRel)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                    return fail(command, stderr: "cd: không phải thư mục: \(target)")
                }
                setCwd(nextRel, projectId: projectId)
                return ok(command, stdout: nextRel.isEmpty ? "/\(projectId)" : "/\(projectId)/\(nextRel)")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "ls":
            let showAll = args.contains { $0.hasPrefix("-") && $0.contains("a") }
            let longFormat = args.contains { $0.hasPrefix("-") && $0.contains("l") }
            let pathArg = args.first { !$0.hasPrefix("-") } ?? ""
            let rel = pathArg.isEmpty ? currentDirectory(projectId: projectId) : resolveRelative(pathArg, projectId: projectId)
            do {
                let entries = try workspace.listFiles(projectId: projectId, path: rel)
                    .filter { showAll || !$0.name.hasPrefix(".") }
                if entries.isEmpty { return ok(command, stdout: "(trống)") }
                let lines = entries.map { entry -> String in
                    let display = entry.isDirectory ? "\(entry.name)/" : entry.name
                    if longFormat {
                        let kind = entry.isDirectory ? "d" : "-"
                        return "\(kind)  \(entry.sizeLabel.padding(toLength: 10, withPad: " ", startingAt: 0))  \(display)"
                    }
                    return display
                }
                return ok(command, stdout: lines.joined(separator: "\n"))
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "tree":
            let pathArg = args.first ?? ""
            let rel = pathArg.isEmpty ? currentDirectory(projectId: projectId) : resolveRelative(pathArg, projectId: projectId)
            do {
                var lines: [String] = [rel.isEmpty ? "." : rel]
                try buildTree(projectId: projectId, path: rel, prefix: "", depth: 0, lines: &lines)
                return ok(command, stdout: lines.joined(separator: "\n"))
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "cat":
            guard let target = args.first else { return fail(command, stderr: "cat: thiếu tên file") }
            do {
                let file = try workspace.readFile(projectId: projectId, path: resolveRelative(target, projectId: projectId))
                return TerminalResult(
                    command: command,
                    exitCode: 0,
                    stdout: file.content,
                    stderr: "",
                    timedOut: false,
                    truncated: file.truncated,
                    risk: "safe"
                )
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "head", "tail":
            var lineCount = 20
            var fileArg: String?
            var i = 0
            while i < args.count {
                if args[i] == "-n", i + 1 < args.count, let n = Int(args[i + 1]) {
                    lineCount = max(1, n)
                    i += 2
                } else if !args[i].hasPrefix("-") {
                    fileArg = args[i]
                    i += 1
                } else {
                    i += 1
                }
            }
            guard let target = fileArg else { return fail(command, stderr: "\(cmd): thiếu tên file") }
            do {
                let content = try workspace.readFile(projectId: projectId, path: resolveRelative(target, projectId: projectId)).content
                let lines = content.components(separatedBy: .newlines)
                let slice = cmd == "head" ? Array(lines.prefix(lineCount)) : Array(lines.suffix(lineCount))
                return ok(command, stdout: slice.joined(separator: "\n"))
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "wc":
            guard let target = args.last(where: { !$0.hasPrefix("-") }) else {
                return fail(command, stderr: "wc: thiếu tên file")
            }
            do {
                let content = try workspace.readFile(projectId: projectId, path: resolveRelative(target, projectId: projectId)).content
                let lines = content.components(separatedBy: .newlines).count
                let words = content.split { $0.isWhitespace }.count
                let bytes = content.utf8.count
                return ok(command, stdout: "\(lines) lines  \(words) words  \(bytes) bytes  \(target)")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "mkdir":
            let targets = args.filter { !$0.hasPrefix("-") }
            guard !targets.isEmpty else { return fail(command, stderr: "mkdir: thiếu tên thư mục") }
            do {
                for target in targets {
                    try workspace.createDirectory(projectId: projectId, path: resolveRelative(target, projectId: projectId))
                }
                return ok(command, stdout: "Đã tạo: \(targets.joined(separator: ", "))")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "touch":
            guard let target = args.first else { return fail(command, stderr: "touch: thiếu tên file") }
            let rel = resolveRelative(target, projectId: projectId)
            do {
                if (try? workspace.readFile(projectId: projectId, path: rel)) == nil {
                    try workspace.writeFile(projectId: projectId, path: rel, content: "")
                }
                return ok(command, stdout: "OK: \(rel)")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "echo":
            return ok(command, stdout: args.joined(separator: " "))

        case "cp":
            let targets = args.filter { !$0.hasPrefix("-") }
            guard targets.count >= 2 else { return fail(command, stderr: "cp: cần <nguồn> <đích>") }
            do {
                try workspace.copy(
                    projectId: projectId,
                    from: resolveRelative(targets[0], projectId: projectId),
                    to: resolveRelative(targets[1], projectId: projectId)
                )
                return ok(command, stdout: "Đã copy \(targets[0]) → \(targets[1])")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "mv":
            let targets = args.filter { !$0.hasPrefix("-") }
            guard targets.count >= 2 else { return fail(command, stderr: "mv: cần <nguồn> <đích>") }
            do {
                try workspace.rename(
                    projectId: projectId,
                    from: resolveRelative(targets[0], projectId: projectId),
                    to: resolveRelative(targets[1], projectId: projectId)
                )
                return ok(command, stdout: "Đã di chuyển \(targets[0]) → \(targets[1])")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "rm":
            let flags = args.filter { $0.hasPrefix("-") }
            let targets = args.filter { !$0.hasPrefix("-") }
            guard !targets.isEmpty else { return fail(command, stderr: "rm: thiếu đường dẫn") }
            let isRecursive = flags.contains { $0.contains("r") || $0.contains("R") }
            if isRecursive && !confirm {
                return TerminalResult(
                    command: command,
                    exitCode: 1,
                    stdout: "",
                    stderr: "Lệnh xoá đệ quy (rm -r) cần xác nhận trước khi chạy.",
                    timedOut: false,
                    truncated: false,
                    risk: "risky"
                )
            }
            do {
                for target in targets {
                    try workspace.delete(projectId: projectId, path: resolveRelative(target, projectId: projectId))
                }
                return ok(command, stdout: "Đã xoá: \(targets.joined(separator: ", "))")
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "find":
            let query = args.first ?? ""
            do {
                let hits = try workspace.search(projectId: projectId, query: query.isEmpty ? "." : query, searchContent: false)
                if hits.isEmpty { return ok(command, stdout: "(không có kết quả)") }
                return ok(command, stdout: hits.map(\.path).joined(separator: "\n"))
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "grep":
            guard let needle = args.first else { return fail(command, stderr: "grep: thiếu từ khoá") }
            do {
                let hits = try workspace.search(projectId: projectId, query: needle, searchContent: true)
                if hits.isEmpty { return ok(command, stdout: "(không tìm thấy)") }
                let lines = hits.map { "\($0.path):\($0.line ?? 0): \($0.text ?? "")" }
                return ok(command, stdout: lines.joined(separator: "\n"))
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "js", "node":
            guard let target = args.first else {
                return fail(command, stderr: "\(cmd): cần truyền file .js (hoặc dùng `eval <code>`)")
            }
            do {
                let file = try workspace.readFile(projectId: projectId, path: resolveRelative(target, projectId: projectId))
                return runJavaScript(code: file.content, command: command, projectId: projectId)
            } catch {
                return fail(command, stderr: error.localizedDescription)
            }

        case "eval":
            let code = command.dropFirst("eval".count).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { return fail(command, stderr: "eval: thiếu mã JavaScript") }
            return runJavaScript(code: code, command: command, projectId: projectId)

        default:
            return fail(
                command,
                stderr: "Lệnh `\(cmd)` không có trong Local Terminal của iOS (sandbox iOS không chạy được binary ngoài như bash/python/git).\nGõ `help` để xem các lệnh hỗ trợ trên iPhone, hoặc kết nối Backend Gateway."
            )
        }
    }

    // MARK: - JavaScriptCore runner

    private func runJavaScript(code: String, command: String, projectId: String) -> TerminalResult {
        guard let context = JSContext() else {
            return fail(command, stderr: "Không khởi tạo được JavaScriptCore.")
        }

        var stdoutLines: [String] = []
        var stderrLines: [String] = []

        context.exceptionHandler = { _, exception in
            if let message = exception?.toString() {
                stderrLines.append("Error: \(message)")
            }
        }

        let logBlock: @convention(block) () -> Void = {
            let args = JSContext.currentArguments() ?? []
            let line = args.compactMap { ($0 as? JSValue)?.toString() }.joined(separator: " ")
            stdoutLines.append(line)
        }
        let errBlock: @convention(block) () -> Void = {
            let args = JSContext.currentArguments() ?? []
            let line = args.compactMap { ($0 as? JSValue)?.toString() }.joined(separator: " ")
            stderrLines.append(line)
        }

        let consoleObj = JSValue(newObjectIn: context)
        consoleObj?.setObject(logBlock, forKeyedSubscript: "log" as NSString)
        consoleObj?.setObject(logBlock, forKeyedSubscript: "info" as NSString)
        consoleObj?.setObject(errBlock, forKeyedSubscript: "warn" as NSString)
        consoleObj?.setObject(errBlock, forKeyedSubscript: "error" as NSString)
        context.setObject(consoleObj, forKeyedSubscript: "console" as NSString)

        // Safe sandboxed `fs` bridge jailed to the current project
        let readFileBlock: @convention(block) (String) -> String = { [weak self] path in
            guard let self else { return "" }
            do {
                let rel = self.resolveRelative(path, projectId: projectId)
                return try self.workspace.readFile(projectId: projectId, path: rel).content
            } catch {
                stderrLines.append("fs.readFileSync error: \(error.localizedDescription)")
                return ""
            }
        }
        let writeFileBlock: @convention(block) (String, String) -> Bool = { [weak self] path, content in
            guard let self else { return false }
            do {
                let rel = self.resolveRelative(path, projectId: projectId)
                try self.workspace.writeFile(projectId: projectId, path: rel, content: content)
                return true
            } catch {
                stderrLines.append("fs.writeFileSync error: \(error.localizedDescription)")
                return false
            }
        }
        let readdirBlock: @convention(block) (String) -> [String] = { [weak self] path in
            guard let self else { return [] }
            let rel = path.isEmpty ? self.currentDirectory(projectId: projectId) : self.resolveRelative(path, projectId: projectId)
            return (try? self.workspace.listFiles(projectId: projectId, path: rel).map(\.name)) ?? []
        }

        let fsObj = JSValue(newObjectIn: context)
        fsObj?.setObject(readFileBlock, forKeyedSubscript: "readFileSync" as NSString)
        fsObj?.setObject(writeFileBlock, forKeyedSubscript: "writeFileSync" as NSString)
        fsObj?.setObject(readdirBlock, forKeyedSubscript: "readdirSync" as NSString)
        context.setObject(fsObj, forKeyedSubscript: "fs" as NSString)

        let value = context.evaluateScript(code)
        if stdoutLines.isEmpty, stderrLines.isEmpty, let value, !value.isUndefined {
            stdoutLines.append(value.toString() ?? "")
        }

        let exitCode = stderrLines.isEmpty ? 0 : 1
        return TerminalResult(
            command: command,
            exitCode: exitCode,
            stdout: stdoutLines.joined(separator: "\n"),
            stderr: stderrLines.joined(separator: "\n"),
            timedOut: false,
            truncated: false,
            risk: "safe"
        )
    }

    // MARK: - Helpers

    private func setCwd(_ rel: String, projectId: String) {
        lock.lock()
        cwdByProject[projectId] = rel
        lock.unlock()
    }

    private func resolveRelative(_ path: String, projectId: String) -> String {
        let base = path.hasPrefix("/") ? "" : currentDirectory(projectId: projectId)
        let combined = base.isEmpty ? path : "\(base)/\(path)"
        var stack: [String] = []
        for part in combined.split(separator: "/") {
            let s = String(part)
            if s == "." || s.isEmpty { continue }
            if s == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(s)
            }
        }
        return stack.joined(separator: "/")
    }

    private func buildTree(projectId: String, path: String, prefix: String, depth: Int, lines: inout [String]) throws {
        guard depth < 4, lines.count < 120 else { return }
        let entries = try workspace.listFiles(projectId: projectId, path: path)
            .filter { !$0.name.hasPrefix(".") }
        for (idx, entry) in entries.enumerated() {
            let isLast = idx == entries.count - 1
            let branch = isLast ? "└── " : "├── "
            lines.append("\(prefix)\(branch)\(entry.name)\(entry.isDirectory ? "/" : "")")
            if entry.isDirectory {
                let nextPrefix = prefix + (isLast ? "    " : "│   ")
                try buildTree(projectId: projectId, path: entry.path, prefix: nextPrefix, depth: depth + 1, lines: &lines)
            }
        }
    }

    private func tokenize(_ input: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        for ch in input {
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func parseEchoRedirect(_ command: String) -> (text: String, path: String, append: Bool)? {
        guard command.hasPrefix("echo ") else { return nil }
        let body = String(command.dropFirst("echo ".count))
        if let range = body.range(of: ">>") {
            let text = stripQuotes(String(body[..<range.lowerBound]))
            let path = stripQuotes(String(body[range.upperBound...]))
            return path.isEmpty ? nil : (text, path, true)
        }
        if let range = body.range(of: ">") {
            let text = stripQuotes(String(body[..<range.lowerBound]))
            let path = stripQuotes(String(body[range.upperBound...]))
            return path.isEmpty ? nil : (text, path, false)
        }
        return nil
    }

    private func stripQuotes(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            s = String(s.dropFirst().dropLast())
        }
        return s
    }

    private func ok(_ command: String, stdout: String) -> TerminalResult {
        TerminalResult(command: command, exitCode: 0, stdout: stdout, stderr: "", timedOut: false, truncated: false, risk: "safe")
    }

    private func fail(_ command: String, stderr: String) -> TerminalResult {
        TerminalResult(command: command, exitCode: 1, stdout: "", stderr: stderr, timedOut: false, truncated: false, risk: "safe")
    }

    private var helpText: String {
        """
        Local Terminal (iOS on-device)
        ------------------------------
        File & Workspace:
          ls [-la] [dir]       Liệt kê file/thư mục
          cd <dir> / pwd       Chuyển / xem thư mục hiện tại
          tree [dir]           Xem cây thư mục
          cat / head / tail    Đọc nội dung file
          wc <file>            Đếm dòng, từ, byte
          mkdir <dir>          Tạo thư mục
          touch <file>         Tạo file trống
          echo "text" > file   Ghi file (hoặc >> để ghi nối)
          cp / mv / rm         Sao chép / đổi tên / xoá
          find <name>          Tìm file theo tên
          grep <text>          Tìm nội dung trong file

        Chạy JavaScript (JavaScriptCore):
          js <file.js>         Chạy file JS (có console.log & fs.*)
          node <file.js>       Tương đương js <file.js>
          eval <code JS>       Chạy nhanh biểu thức JS
        """
    }
}
