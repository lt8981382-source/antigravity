import Foundation

/// Command metadata bundled with the app, generated from the backend registry
/// by `scripts/gen-commands.mjs`. The palette works offline and every command
/// carries its capability so unsupported ones display an explicit reason.
public struct CommandCatalog: Sendable {
    public struct Snapshot: Decodable {
        let generatedAt: String?
        let count: Int?
        let groups: [CommandGroup]
    }

    public let groups: [CommandGroup]
    public let generatedAt: String?

    public init(groups: [CommandGroup], generatedAt: String? = nil) {
        self.groups = groups
        self.generatedAt = generatedAt
    }

    public var all: [CommandInfo] { groups.flatMap(\.commands) }
    public var total: Int { groups.reduce(0) { $0 + $1.commands.count } }

    public func find(_ name: String) -> CommandInfo? {
        let clean = name.hasPrefix("/") ? String(name.dropFirst()) : name
        return all.first { $0.name == clean }
    }

    public func search(_ query: String) -> [CommandInfo] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return all }
        let cleaned = needle.hasPrefix("/") ? String(needle.dropFirst()) : needle
        return all
            .compactMap { command -> (CommandInfo, Int)? in
                let name = command.name.lowercased()
                let group = command.group.lowercased()
                let description = command.description.lowercased()
                let usage = command.usage.lowercased()
                if name == cleaned { return (command, 0) }
                if name.hasPrefix(cleaned) { return (command, 1) }
                if name.contains(cleaned) { return (command, 2) }
                if usage.contains(cleaned) { return (command, 3) }
                if group.contains(cleaned) { return (command, 4) }
                if description.contains(cleaned) { return (command, 5) }
                return nil
            }
            .sorted { lhs, rhs in
                if lhs.1 == rhs.1 { return lhs.0.name < rhs.0.name }
                return lhs.1 < rhs.1
            }
            .map(\.0)
    }

    public static func loadBundled(bundle: Bundle = .main) -> CommandCatalog? {
        guard let url = bundle.url(forResource: "commands", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        do {
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            return CommandCatalog(groups: snapshot.groups, generatedAt: snapshot.generatedAt)
        } catch {
            return nil
        }
    }

    /// Used only if `commands.json` is missing from the bundle, so the palette
    /// still offers the essential commands instead of an empty screen.
    public static let fallback: CommandCatalog = {
        func cmd(_ name: String, _ group: String, _ description: String, _ usage: String, _ capability: String) -> CommandInfo {
            CommandInfo(
                name: name,
                group: group,
                description: description,
                usage: usage,
                capability: capability,
                action: "unsupported",
                reason: "Catalog đầy đủ chưa được nhúng trong bundle này.",
                shortcut: nil
            )
        }
        let commands = [
            cmd("help", "Session", "Trợ giúp", "/help [command]", "core"),
            cmd("new", "Project & Workspace", "Tạo project", "/new <name>", "project"),
            cmd("open", "Project & Workspace", "Mở project", "/open <name>", "project"),
            cmd("files", "Project & Workspace", "Liệt kê file", "/files", "project"),
            cmd("terminal", "Development", "Chạy lệnh trong sandbox", "/terminal <command>", "project"),
            cmd("agent", "AI & Agent", "Tạo agent task", "/agent <goal>", "provider"),
            cmd("model", "AI & Agent", "Chọn model", "/model <provider>/<model>", "core"),
        ]
        return CommandCatalog(groups: ["Session", "Project & Workspace", "Development", "AI & Agent"].map { group in
            CommandGroup(group: group, commands: commands.filter { $0.group == group })
        })
    }()
}
