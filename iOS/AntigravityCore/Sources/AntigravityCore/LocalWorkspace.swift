import Foundation

/// On-device workspace manager backed by `FileManager` in the app's Documents
/// directory (`Documents/Workspaces`). Files saved here are real files on the
/// iPhone and can also be viewed in the iOS Files app when file sharing is
/// enabled in Info.plist.
public final class LocalWorkspace: @unchecked Sendable {
    public enum WorkspaceError: LocalizedError, Equatable {
        case invalidPath(String)
        case projectNotFound(String)
        case fileNotFound(String)
        case alreadyExists(String)
        case invalidName(String)

        public var errorDescription: String? {
            switch self {
            case .invalidPath(let path): return "Đường dẫn không hợp lệ hoặc vượt ngoài workspace: \(path)"
            case .projectNotFound(let id): return "Không tìm thấy project local: \(id)"
            case .fileNotFound(let path): return "Không tìm thấy file: \(path)"
            case .alreadyExists(let path): return "Mục đã tồn tại: \(path)"
            case .invalidName(let name): return "Tên không hợp lệ: \(name)"
            }
        }
    }

    public let rootURL: URL
    private let fm: FileManager
    private let lock = NSLock()
    private static let maxReadBytes = 512 * 1024

    public init(rootURL: URL? = nil, fileManager: FileManager = .default) {
        self.fm = fileManager
        if let rootURL {
            self.rootURL = rootURL.standardizedFileURL
        } else {
            let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.rootURL = docs.appendingPathComponent("Workspaces", isDirectory: true).standardizedFileURL
        }
        try? fm.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
    }

    // MARK: - Projects

    public func listProjects() -> [Project] {
        lock.lock()
        defer { lock.unlock() }
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        guard let urls = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var projects: [Project] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { continue }
            let name = url.lastPathComponent
            let createdMs = Int64((values?.creationDate ?? Date()).timeIntervalSince1970 * 1000)
            let updatedMs = Int64((values?.contentModificationDate ?? Date()).timeIntervalSince1970 * 1000)
            projects.append(Project(
                id: name,
                name: name,
                description: "Local workspace trên thiết bị",
                createdAt: createdMs,
                updatedAt: updatedMs
            ))
        }
        return projects.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    public func createProject(name: String) throws -> Project {
        lock.lock()
        defer { lock.unlock() }
        let sanitized = sanitizeProjectName(name)
        guard !sanitized.isEmpty else { throw WorkspaceError.invalidName(name) }
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let dir = rootURL.appendingPathComponent(sanitized, isDirectory: true)
        if fm.fileExists(atPath: dir.path) {
            throw WorkspaceError.alreadyExists(sanitized)
        }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let readme = dir.appendingPathComponent("README.md")
        let starter = "# \(sanitized)\n\nProject local trên iOS (Antigravity AI).\n"
        try starter.data(using: .utf8)?.write(to: readme)

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return Project(
            id: sanitized,
            name: sanitized,
            description: "Local workspace trên thiết bị",
            createdAt: nowMs,
            updatedAt: nowMs
        )
    }

    public func deleteProject(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let dir = try projectDirectory(id: id)
        try fm.removeItem(at: dir)
    }

    public func projectDirectory(id: String) throws -> URL {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("..") else {
            throw WorkspaceError.projectNotFound(id)
        }
        let dir = rootURL.appendingPathComponent(trimmed, isDirectory: true).standardizedFileURL
        guard dir.path.hasPrefix(rootURL.path + "/") else {
            throw WorkspaceError.invalidPath(id)
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkspaceError.projectNotFound(id)
        }
        return dir
    }

    /// Resolves a relative path inside a project, strictly preventing path traversal.
    public func resolve(projectId: String, relativePath: String) throws -> URL {
        let projectRoot = try projectDirectory(id: projectId)
        let cleaned = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == "/" {
            return projectRoot
        }
        let trimmed = cleaned.hasPrefix("/") ? String(cleaned.dropFirst()) : cleaned
        let target = projectRoot.appendingPathComponent(trimmed).standardizedFileURL
        let rootPrefix = projectRoot.path.hasSuffix("/") ? projectRoot.path : projectRoot.path + "/"
        guard target.path == projectRoot.path || target.path.hasPrefix(rootPrefix) else {
            throw WorkspaceError.invalidPath(relativePath)
        }
        return target
    }

    // MARK: - Files

    public func listFiles(projectId: String, path: String = "") throws -> [FileEntry] {
        lock.lock()
        defer { lock.unlock() }
        let projectRoot = try projectDirectory(id: projectId)
        let dir = try resolve(projectId: projectId, relativePath: path)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkspaceError.fileNotFound(path)
        }

        let urls = try fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: []
        )

        let rootPrefix = projectRoot.path.hasSuffix("/") ? projectRoot.path : projectRoot.path + "/"
        var entries: [FileEntry] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDirectory = values?.isDirectory ?? false
            let relPath = url.standardizedFileURL.path.hasPrefix(rootPrefix)
                ? String(url.standardizedFileURL.path.dropFirst(rootPrefix.count))
                : url.lastPathComponent
            let size = Int64(values?.fileSize ?? 0)
            let modifiedMs = Int64((values?.contentModificationDate ?? Date()).timeIntervalSince1970 * 1000)
            entries.append(FileEntry(
                name: url.lastPathComponent,
                path: relPath,
                type: isDirectory ? "dir" : "file",
                size: isDirectory ? 0 : size,
                modifiedAt: modifiedMs
            ))
        }

        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func readFile(projectId: String, path: String) throws -> FileContent {
        lock.lock()
        defer { lock.unlock() }
        let target = try resolve(projectId: projectId, relativePath: path)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.path, isDirectory: &isDir), !isDir.boolValue else {
            throw WorkspaceError.fileNotFound(path)
        }
        let data = try Data(contentsOf: target)
        let truncated = data.count > Self.maxReadBytes
        let slice = truncated ? data.prefix(Self.maxReadBytes) : data
        let content = String(data: slice, encoding: .utf8)
            ?? String(decoding: slice, as: UTF8.self)
        return FileContent(path: path, content: content, truncated: truncated)
    }

    @discardableResult
    public func writeFile(projectId: String, path: String, content: String) throws -> SaveFileResponse {
        lock.lock()
        defer { lock.unlock() }
        let target = try resolve(projectId: projectId, relativePath: path)
        let parent = target.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let data = Data(content.utf8)
        try data.write(to: target, options: .atomic)
        return SaveFileResponse(ok: true, path: path, bytes: data.count)
    }

    public func createDirectory(projectId: String, path: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let target = try resolve(projectId: projectId, relativePath: path)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
    }

    public func rename(projectId: String, from: String, to: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let src = try resolve(projectId: projectId, relativePath: from)
        let dst = try resolve(projectId: projectId, relativePath: to)
        guard fm.fileExists(atPath: src.path) else { throw WorkspaceError.fileNotFound(from) }
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dst.path) {
            throw WorkspaceError.alreadyExists(to)
        }
        try fm.moveItem(at: src, to: dst)
    }

    public func copy(projectId: String, from: String, to: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let src = try resolve(projectId: projectId, relativePath: from)
        let dst = try resolve(projectId: projectId, relativePath: to)
        guard fm.fileExists(atPath: src.path) else { throw WorkspaceError.fileNotFound(from) }
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dst.path) {
            try fm.removeItem(at: dst)
        }
        try fm.copyItem(at: src, to: dst)
    }

    public func delete(projectId: String, path: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let projectRoot = try projectDirectory(id: projectId)
        let target = try resolve(projectId: projectId, relativePath: path)
        guard target.path != projectRoot.path else {
            throw WorkspaceError.invalidPath("Không thể xoá thư mục gốc của project")
        }
        guard fm.fileExists(atPath: target.path) else { throw WorkspaceError.fileNotFound(path) }
        try fm.removeItem(at: target)
    }

    public func search(projectId: String, query: String, searchContent: Bool) throws -> [SearchHit] {
        lock.lock()
        defer { lock.unlock() }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        let projectRoot = try projectDirectory(id: projectId)
        let rootPrefix = projectRoot.path.hasSuffix("/") ? projectRoot.path : projectRoot.path + "/"

        guard let enumerator = fm.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        var hits: [SearchHit] = []
        let maxHits = 100

        for case let url as URL in enumerator {
            if hits.count >= maxHits { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = values?.isDirectory ?? false
            let relPath = url.standardizedFileURL.path.hasPrefix(rootPrefix)
                ? String(url.standardizedFileURL.path.dropFirst(rootPrefix.count))
                : url.lastPathComponent

            if !searchContent {
                if url.lastPathComponent.lowercased().contains(needle) || relPath.lowercased().contains(needle) {
                    hits.append(SearchHit(
                        name: url.lastPathComponent,
                        path: relPath,
                        type: isDir ? "dir" : "file",
                        size: Int64(values?.fileSize ?? 0),
                        modifiedAt: Int64((values?.contentModificationDate ?? Date()).timeIntervalSince1970 * 1000),
                        line: nil,
                        text: nil
                    ))
                }
            } else if !isDir, (values?.fileSize ?? 0) <= Self.maxReadBytes {
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    let lines = text.components(separatedBy: .newlines)
                    for (index, line) in lines.enumerated() {
                        if line.lowercased().contains(needle) {
                            hits.append(SearchHit(
                                name: url.lastPathComponent,
                                path: relPath,
                                type: "file",
                                size: Int64(values?.fileSize ?? 0),
                                modifiedAt: nil,
                                line: index + 1,
                                text: String(line.trimmingCharacters(in: .whitespaces).prefix(180))
                            ))
                            if hits.count >= maxHits { break }
                        }
                    }
                }
            }
        }
        return hits
    }

    private func sanitizeProjectName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ ."))
        let cleaned = trimmed.unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(cleaned))
            .replacingOccurrences(of: "..", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
}
