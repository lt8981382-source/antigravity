/**
 * Command registry. Every command exposes a real action key. Commands whose
 * capability is "unsupported" carry an explicit reason and are shown with a
 * badge in the app — they are never silently faked.
 */
export type Capability = "core" | "provider" | "project" | "git" | "network" | "unsupported";

export interface CommandDef {
  name: string;
  group: string;
  description: string;
  usage: string;
  capability: Capability;
  action: string;
  /** Why the command is not implemented, when capability is "unsupported". */
  reason?: string;
  shortcut?: string;
}

export const GROUPS = [
  "AI & Agent",
  "Project & Workspace",
  "Development",
  "Git",
  "Agent Tools",
  "AI Management",
  "Deployment",
  "Session",
] as const;

const c = (
  name: string,
  group: string,
  description: string,
  usage: string,
  capability: Capability,
  action: string,
  extra: { reason?: string; shortcut?: string } = {},
): CommandDef => ({ name, group, description, usage, capability, action, ...extra });

export const COMMANDS: CommandDef[] = [
  // AI & Agent
  c("agent", "AI & Agent", "Tạo tác vụ cho AI Agent với vai trò chỉ định", "/agent <goal>", "provider", "agent.create"),
  c("agents", "AI & Agent", "Xem danh sách agent và vai trò", "/agents", "core", "agent.roster"),
  c("goal", "AI & Agent", "Đặt mục tiêu lớn và để Coordinator chia việc", "/goal <objective>", "provider", "agent.create"),
  c("plan", "AI & Agent", "Lập kế hoạch nhiều bước, chưa thực thi", "/plan <goal>", "provider", "agent.plan"),
  c("grill-me", "AI & Agent", "Phản biện gay gắt kế hoạch/đoạn code hiện tại", "/grill-me <text>", "provider", "chat.quick"),
  c("boost", "AI & Agent", "Bật chế độ suy luận sâu cho các lần gọi sau", "/boost [on|off]", "core", "setting.boost"),
  c("swarm", "AI & Agent", "Chia mục tiêu cho nhiều subagent song song", "/swarm <goal>", "provider", "agent.create"),
  c("teamwork", "AI & Agent", "Điều phối nhiều agent theo vai trò", "/teamwork <goal>", "provider", "agent.create"),
  c("ask", "AI & Agent", "Hỏi nhanh một câu, không tạo task", "/ask <question>", "provider", "chat.quick"),
  c("think", "AI & Agent", "Yêu cầu suy luận từng bước", "/think <question>", "provider", "chat.quick"),
  c("model", "AI & Agent", "Chọn model mặc định", "/model <provider>/<model>", "core", "setting.model"),
  c("effort", "AI & Agent", "Đặt mức nỗ lực suy luận", "/effort low|medium|high", "core", "setting.effort"),
  c("btw", "AI & Agent", "Ghi chú phụ ngoài luồng chính", "/btw <note>", "core", "chat.note"),
  c("review", "AI & Agent", "Review code trong project", "/review [path]", "provider", "agent.create"),
  c("fix", "AI & Agent", "Tìm và sửa lỗi trong project", "/fix <description>", "provider", "agent.create"),
  c("debug", "AI & Agent", "Phân tích lỗi và đề xuất nguyên nhân", "/debug <error>", "provider", "agent.create"),
  c("explain", "AI & Agent", "Giải thích code hoặc khái niệm", "/explain <target>", "provider", "chat.quick"),
  c("refactor", "AI & Agent", "Tái cấu trúc code", "/refactor <path>", "provider", "agent.create"),
  c("optimize", "AI & Agent", "Tối ưu hiệu năng", "/optimize <path>", "provider", "agent.create"),
  c("test", "AI & Agent", "Sinh test cho code", "/test <path>", "provider", "agent.create"),
  c("generate", "AI & Agent", "Sinh code mới từ mô tả", "/generate <spec>", "provider", "agent.create"),
  c("document", "AI & Agent", "Viết tài liệu cho project", "/document [path]", "provider", "agent.create"),
  c("continue", "AI & Agent", "Tiếp tục tác vụ agent đang dừng", "/continue <task-id>", "core", "agent.continue"),
  c("cancel", "AI & Agent", "Huỷ tác vụ agent", "/cancel [task-id] [all]", "core", "agent.cancel"),

  // Project & Workspace
  c("new", "Project & Workspace", "Tạo project mới", "/new <name>", "core", "project.create"),
  c("new-project", "Project & Workspace", "Tạo project mới kèm template", "/new-project <name> [template]", "core", "project.create"),
  c("open", "Project & Workspace", "Chọn project đang làm việc", "/open <name|id>", "core", "project.open"),
  c("projects", "Project & Workspace", "Liệt kê project", "/projects", "core", "project.list"),
  c("workspace", "Project & Workspace", "Thông tin workspace hiện tại", "/workspace", "core", "project.info"),
  c("add-dir", "Project & Workspace", "Thêm thư mục ngoài workspace", "/add-dir <path>", "unsupported", "unsupported", {
    reason: "Chỉ cho phép thư mục nằm trong workspace để tránh truy cập file hệ thống ngoài ý muốn.",
  }),
  c("files", "Project & Workspace", "Liệt kê file trong project", "/files [path]", "project", "file.list"),
  c("tree", "Project & Workspace", "Cây thư mục project", "/tree [depth]", "project", "file.tree"),
  c("search", "Project & Workspace", "Tìm file theo tên", "/search <query>", "project", "file.search"),
  c("codesearch", "Project & Workspace", "Tìm nội dung trong code", "/codesearch <query>", "project", "file.grep"),
  c("rename", "Project & Workspace", "Đổi tên file/thư mục", "/rename <from> <to>", "project", "file.rename"),
  c("move", "Project & Workspace", "Di chuyển file/thư mục", "/move <from> <to>", "project", "file.move"),
  c("copy", "Project & Workspace", "Sao chép file/thư mục, hoặc copy tin nhắn trợ lý nếu bỏ trống tham số", "/copy [from to]", "core", "copy.dual"),
  c("delete", "Project & Workspace", "Xoá file/thư mục (cần xác nhận)", "/delete <path> --confirm", "project", "file.delete"),
  c("backup", "Project & Workspace", "Tạo bản backup ZIP cho project", "/backup", "project", "project.export"),
  c("restore", "Project & Workspace", "Khôi phục project từ ZIP", "/restore <artifact>", "project", "project.import"),
  c("export", "Project & Workspace", "Export project ra ZIP", "/export", "project", "project.export"),
  c("import", "Project & Workspace", "Import project từ ZIP", "/import", "core", "project.import"),

  // Development
  c("code", "Development", "Mở/đọc file", "/code <path>", "project", "file.read"),
  c("build", "Development", "Build project (cần xác nhận)", "/build --confirm", "project", "terminal.build"),
  c("run", "Development", "Chạy project (cần xác nhận)", "/run --confirm", "project", "terminal.run"),
  c("terminal", "Development", "Chạy lệnh trong sandbox", "/terminal <command>", "project", "terminal.exec"),
  c("console", "Development", "Xem lịch sử lệnh terminal", "/console [n]", "core", "terminal.history"),
  c("preview", "Development", "Preview web server của project", "/preview", "unsupported", "unsupported", {
    reason: "Backend chưa chạy reverse-proxy preview; sẽ bổ sung ở giai đoạn hạ tầng.",
  }),
  c("browser", "Development", "Tải và đọc nội dung website công khai", "/browser <url>", "network", "browser.fetch"),
  c("screenshot", "Development", "Chụp screenshot website", "/screenshot <url>", "unsupported", "unsupported", {
    reason: "Cần headless Chromium (Playwright); chưa cài trong image backend để giữ nhẹ. Dùng /browser để đọc nội dung.",
  }),
  c("logs", "Development", "Xem audit log gần đây", "/logs [n]", "core", "logs.recent"),
  c("debugger", "Development", "Debugger tương tác", "/debugger", "unsupported", "unsupported", {
    reason: "Chưa có DAP server; dùng /debug hoặc /terminal để chẩn đoán.",
  }),
  c("dependencies", "Development", "Liệt kê dependency của project", "/dependencies", "project", "project.deps"),
  c("packages", "Development", "Quản lý package", "/packages", "project", "project.deps"),
  c("environment", "Development", "Thông tin môi trường backend", "/environment", "core", "env.info"),
  c("compiler", "Development", "Chạy compiler detected (cần xác nhận)", "/compiler --confirm", "project", "terminal.build"),
  c("linter", "Development", "Chạy linter detected (cần xác nhận)", "/linter --confirm", "project", "terminal.lint"),
  c("formatter", "Development", "Chạy formatter detected (cần xác nhận)", "/formatter --confirm", "project", "terminal.format"),
  c("coverage", "Development", "Chạy coverage (cần xác nhận)", "/coverage --confirm", "project", "terminal.test"),

  // Git
  c("git", "Git", "Trạng thái git của project", "/git", "git", "git.status"),
  c("branch", "Git", "Liệt kê/tạo chuyển branch", "/branch [name]", "git", "git.branch"),
  c("commit", "Git", "Commit thay đổi", "/commit <message>", "git", "git.commit"),
  c("push", "Git", "Push lên remote (cần xác nhận)", "/push [remote] [branch]", "git", "git.push"),
  c("pull", "Git", "Pull từ remote", "/pull [remote] [branch]", "git", "git.pull"),
  c("clone", "Git", "Clone repository vào project mới", "/clone <url>", "git", "git.clone"),
  c("merge", "Git", "Merge branch", "/merge <branch>", "git", "git.merge"),
  c("diff", "Git", "Xem diff", "/diff [path]", "git", "git.diff"),
  c("stash", "Git", "Stash thay đổi", "/stash [push|pop|list]", "git", "git.stash"),
  c("rollback", "Git", "Hoàn tác thay đổi về commit", "/rollback <ref> --confirm", "git", "git.rollback"),
  c("history", "Git", "Lịch sử commit", "/history [n]", "git", "git.log"),
  c("rebase", "Git", "Rebase branch (cần xác nhận)", "/rebase <branch> --confirm", "git", "git.rebase"),
  c("resolve-conflicts", "Git", "Liệt kê file conflict", "/resolve-conflicts", "git", "git.conflicts"),

  // Agent Tools
  c("mcp", "Agent Tools", "Quản lý MCP server", "/mcp", "unsupported", "unsupported", {
    reason: "MCP client chưa được bật trong backend MVP.",
  }),
  c("plugin", "Agent Tools", "Quản lý plugin", "/plugin", "unsupported", "unsupported", {
    reason: "Hệ plugin sandbox chưa triển khai.",
  }),
  c("plugins", "Agent Tools", "Liệt kê plugin", "/plugins", "unsupported", "unsupported", {
    reason: "Hệ plugin sandbox chưa triển khai.",
  }),
  c("skills", "Agent Tools", "Xem skill/role có sẵn", "/skills", "core", "skills.list"),
  c("hooks", "Agent Tools", "Quản lý hook", "/hooks", "unsupported", "unsupported", {
    reason: "Hook runtime chưa triển khai.",
  }),
  c("rules", "Agent Tools", "Xem working rules", "/rules", "core", "rules.list"),
  c("permissions", "Agent Tools", "Xem ma trận quyền của command", "/permissions", "core", "permissions.list"),
  c("artifact", "Agent Tools", "Xem artifact đã tạo", "/artifact", "core", "artifact.list"),
  c("tasks", "Agent Tools", "Xem task agent", "/tasks", "core", "agent.tasks"),
  c("schedule", "Agent Tools", "Lên lịch tác vụ", "/schedule", "unsupported", "unsupported", {
    reason: "Scheduler chưa triển khai; cần worker bền vững (cron/queue).",
  }),
  c("remote-control", "Agent Tools", "Điều khiển phiên từ xa", "/remote-control", "unsupported", "unsupported", {
    reason: "Remote control cần kênh WebSocket + pairing; chưa triển khai.",
  }),

  // AI Management
  c("providers", "AI Management", "Quản lý provider và kiểm tra kết nối", "/providers [test <kind>]", "core", "provider.list"),
  c("models", "AI Management", "Liệt kê model của provider", "/models [kind]", "core", "provider.models"),
  c("usage", "AI Management", "Thống kê token đã dùng", "/usage [days]", "core", "usage.summary"),
  c("credits", "AI Management", "Số dư credit", "/credits", "unsupported", "unsupported", {
    reason: "Không có API credit thống nhất giữa các provider; xem trang billing của từng provider.",
  }),
  c("context", "AI Management", "Ước lượng context đang dùng", "/context", "core", "context.stats"),
  c("token", "AI Management", "Đếm token ước lượng của text", "/token <text>", "core", "token.count"),
  c("fallback", "AI Management", "Xem/đặt thứ tự fallback provider", "/fallback [kind,...]", "core", "fallback.getset"),
  c("offline", "AI Management", "Bật/tắt chế độ offline", "/offline [on|off]", "core", "setting.offline"),
  c("settings", "AI Management", "Xem/cập nhật settings", "/settings [key] [value]", "core", "setting.all"),

  // Deployment
  c("deploy", "Deployment", "Deploy project", "/deploy", "unsupported", "unsupported", {
    reason: "Chưa có target deploy/cloud account; cần cấu hình hạ tầng cụ thể.",
  }),
  c("export-ipa", "Deployment", "Hướng dẫn build IPA qua GitHub Actions", "/export-ipa", "core", "ipa.instructions"),
  c("export-zip", "Deployment", "Export source/project ZIP", "/export-zip", "project", "project.export"),
  c("release", "Deployment", "Tạo release", "/release", "unsupported", "unsupported", {
    reason: "Release cần GitHub token + quyền repo; chưa cấu hình.",
  }),
  c("version", "Deployment", "Phiên bản app/backend", "/version", "core", "version.info"),
  c("changelog", "Deployment", "Xem CHANGELOG", "/changelog", "core", "changelog.show"),
  c("ci", "Deployment", "Hướng dẫn CI", "/ci", "core", "ci.instructions"),
  c("cd", "Deployment", "Hướng dẫn CD", "/cd", "unsupported", "unsupported", {
    reason: "CD cần target hạ tầng và secrets; chưa cấu hình.",
  }),
  c("build-status", "Deployment", "Trạng thái build CI", "/build-status", "unsupported", "unsupported", {
    reason: "Cần GitHub token (GH_TOKEN) và repo để đọc Actions API.",
  }),

  // Session
  c("resume", "Session", "Tiếp tục task/phiên gần nhất", "/resume [task-id]", "core", "session.resume"),
  c("rewind", "Session", "Bỏ tin nhắn cuối", "/rewind", "core", "chat.rewind"),
  c("fork", "Session", "Tạo nhánh hội thoại mới", "/fork", "core", "chat.fork"),
  c("rename-session", "Session", "Đổi tên phiên", "/rename-session <name>", "core", "chat.rename"),
  c("clear", "Session", "Xoá lịch sử chat của project", "/clear --confirm", "core", "chat.clear"),
  c("title", "Session", "Đặt tiêu đề hội thoại", "/title <text>", "core", "chat.title"),
  c("feedback", "Session", "Gửi feedback", "/feedback <text>", "core", "feedback.save"),
  c("help", "Session", "Trợ giúp", "/help [command]", "core", "help.show"),
  c("antigravity-guide", "Session", "Hướng dẫn sử dụng", "/antigravity-guide", "core", "guide.show"),
  c("exit", "Session", "Đóng phiên (client-side)", "/exit", "core", "client.exit"),
];

/** The spec lists /copy in two groups; it is exposed once with dual behaviour. */

export const COMMAND_MAP = new Map(COMMANDS.map((cmd) => [cmd.name, cmd]));

export function commandGroups(): Array<{ group: string; commands: CommandDef[] }> {
  return GROUPS.map((group) => ({
    group,
    commands: COMMANDS.filter((cmd) => cmd.group === group),
  }));
}

export function findCommands(query: string): CommandDef[] {
  const q = query.trim().toLowerCase();
  if (!q) return COMMANDS;
  return COMMANDS.filter(
    (cmd) =>
      cmd.name.includes(q) ||
      cmd.group.toLowerCase().includes(q) ||
      cmd.description.toLowerCase().includes(q),
  );
}
