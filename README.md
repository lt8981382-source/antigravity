# Antigravity AI — Mobile Full Edition

> **by dang van an - dvamod2k15**
> Ứng dụng AI đa nhà cung cấp cho iPhone, viết bằng SwiftUI (iOS 16+), đi kèm
> gateway Node.js zero-dependency và ~110 lệnh trong Command Palette.

<p align="center">
  <strong>ANTIGRAVITY AI</strong><br/>
  MOBILE FULL EDITION<br/>
  <em>Initializing workspace…</em>
</p>

---

## Đây là gì?

Một monorepo gồm hai phần chạy độc lập:

| Thành phần | Công nghệ | Vai trò |
| --- | --- | --- |
| `iOS/` | SwiftUI, iOS 16+, không dependency bên thứ ba | App iPhone: chat, agent, workspace, terminal, git, browser, 111 lệnh |
| `Backend/` | Node 24+ native TypeScript, `node:sqlite`, `node:test` | Gateway API: auth, provider, command, sandbox, agent, audit |
| `.github/workflows/` | GitHub Actions (macOS) | Build IPA chưa ký + workflow ký bằng chứng chỉ của bạn |
| `scripts/` | Node / Bash | Sinh catalog lệnh, build IPA, kiểm tra IPA, đóng gói source |

App có **hai chế độ**:

1. **Gateway mode** — kết nối backend của bạn. Đầy đủ workspace, terminal, git,
   agent, command, usage, audit. Key provider nằm trên gateway (mã hoá AES-256-GCM).
2. **Direct AI mode** — chỉ chat. API key lưu trong **Keychain** trên iPhone, gọi
   thẳng Gemini / OpenAI / Anthropic / Groq / DeepSeek / OpenRouter / Mistral / Qwen.
   Không cần server. Các tính năng cần workspace/terminal sẽ báo rõ "cần gateway",
   **không giả lập kết quả**.

---

## Tính năng thật (và giới hạn thật)

### Có implementation thật

- **Chat streaming** qua gateway hoặc trực tiếp provider (SSE parser tự viết, xử lý
  frame bị cắt, CRLF, multi-line data).
- **Provider**: Gemini, OpenAI, Anthropic, DeepSeek, Groq, OpenRouter, Mistral,
  Qwen/DashScope, Hugging Face, Cloudflare Workers AI, Ollama/self-hosted,
  OpenAI-compatible tuỳ chỉnh.
- **Fallback provider** khi provider hiện tại lỗi (không vượt quota).
- **111 lệnh** chia 8 nhóm, mỗi lệnh có `capability` + `action` + trạng thái thật.
- **Workspace**: project sandbox, file browser, editor, rename/copy/delete, search
  theo tên/nội dung, export/import zip.
- **Terminal sandbox**: chạy trong thư mục project, timeout, giới hạn output,
  phân loại safe/risky/blocked, yêu cầu `--confirm` với lệnh nguy hiểm.
- **Git**: subcommand allowlist, HOME cô lập, không prompt credential.
- **Browser reader**: tải HTML và trả text sạch, chặn SSRF (localhost, IP nội bộ,
  metadata cloud, scheme lạ).
- **Agent system**: Coordinator/Planner/Coder/Reviewer/Tester, task, step, event,
  duyệt bước nguy hiểm, huỷ task.
- **Bảo mật**: scrypt cho mật khẩu, token phiên, rate limit, audit log, path jail,
  key mã hoá AES-256-GCM, không trả key về client.
- **Command Palette** hoạt động offline từ `commands.json`; lệnh unsupported hiện
  badge và lý do cụ thể.

### Không hỗ trợ (hiện rõ trong app, không fake)

15 lệnh được đánh dấu `unsupported` kèm lý do, ví dụ: `preview`, `screenshot`,
`debugger`, `mcp`, `plugin`, `hooks`, `schedule`, `remote-control`, `deploy`,
`release`, `cd`, `build-status`, `credits`, `add-dir`. Danh sách đầy đủ và lý do
nằm trong [docs/COMMANDS.md](docs/COMMANDS.md).

### Cần điều kiện

- Chat và agent cần **API key provider** (hoặc Ollama/self-hosted).
- Workspace/terminal/git/agent cần **gateway** đang chạy và đăng nhập.
- IPA cần **tự ký** bằng chứng chỉ của bạn trước khi cài lên iPhone.

---

## Bắt đầu nhanh

### 1. Chạy backend

```bash
cd Backend
node --version          # cần >= 24 (đã test với 26)
node src/server.ts      # mặc định http://127.0.0.1:8787
```

Lần chạy đầu tạo `Backend/data/` gồm SQLite và `master.key` (quyền 0600).
Đổi cổng/host bằng biến môi trường:

```bash
HOST=0.0.0.0 PORT=8787 DATA_DIR=/srv/antigravity node src/server.ts
```

Đăng ký tài khoản (app cũng có màn hình đăng ký):

```bash
curl -s http://127.0.0.1:8787/api/auth/register \
  -H 'Content-Type: application/json' \
  -d '{"email":"you@example.com","password":"mot-mat-khau-du-dai"}'
```

Sau đó mở app, nhập `http://<IP-LAN>:8787`, đăng nhập, vào
**Settings → Providers** để thêm API key.

> Khi đưa gateway ra Internet, hãy đặt sau reverse proxy HTTPS (Caddy/Nginx) và
> bật `TRUST_PROXY=1` nếu cần. Không mở thẳng cổng HTTP ra ngoài.

### 2. Dùng Direct AI (không cần server)

Mở app → màn hình đăng nhập → **Vào Direct AI** → chọn provider → nhập API key →
Lưu. Key chỉ nằm trong Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).

### 3. Build IPA

Xem hướng dẫn chi tiết từng bước cho người chỉ có iPhone:
**[docs/BUILD-IOS.md](docs/BUILD-IOS.md)**.

Tóm tắt:

1. Push source lên GitHub.
2. Vào **Actions → iOS · Tests + Unsigned IPA → Run workflow**.
3. Tải artifact `AntigravityAI-unsigned-*.ipa`.
4. Dùng ESign / Feather / Sideloadly / AltStore + chứng chỉ của bạn để ký và cài.

Workflow `iOS · Signed IPA (own certificate)` là tuỳ chọn nếu bạn muốn GitHub ký
hộ bằng certificate để trong GitHub Secrets.

---

## Cấu trúc repo

```text
Backend/
  src/
    server.ts              # toàn bộ route API
    config.ts              # env, đường dẫn, master key
    db.ts                  # SQLite schema + migration
    providers/             # adapter, registry, SSE, fallback
    commands/              # 111 lệnh, parser, executor
    workspace/             # path jail, file, zip
    terminal/              # sandbox
    git/                   # git runner
    browser/               # fetch + SSRF guard
    agents/                # orchestrator
    security/              # scrypt, token, rate limit, crypto
  test/                    # 60 test node:test
iOS/
  project.yml              # XcodeGen
  AntigravityCore/         # Swift Package: models, API client, SSE, Direct AI, Keychain
  AntigravityAI/           # app SwiftUI: Splash, Login, Chat, Agents, Workspace, Settings
  AntigravityAI/Resources/ # commands.json, Info.plist, Assets
.github/workflows/         # backend tests, unsigned IPA, signed IPA
scripts/                   # sinh docs/catalog, build, verify, source zip
docs/                      # SETUP, BUILD-IOS, COMMANDS, SECURITY, ARCHITECTURE, BUILD-REPORT
```

---

## Kiểm thử

```bash
# Backend: 60 test
cd Backend && node --test test/*.test.ts

# iOS Core (chạy trên macOS / GitHub Actions)
cd iOS/AntigravityCore && swift test

# Sinh lại catalog lệnh sau khi sửa registry
node scripts/gen-commands.mjs
node scripts/gen-command-docs.mjs
```

---

## Bảo mật & trung thực

- Không hardcode API key trong app, repo hay workflow.
- Không có cơ chế vượt quota, không giả lập phản hồi AI.
- Không có certificate, private key hay IPA "làm sẵn" trong repo.
- Kết quả lệnh unsupported luôn kèm lý do; app không giả vờ đã chạy.
- Terminal là sandbox mức ứng dụng, **không phải** container cách ly tuyệt đối.
  Chỉ chạy code của chính bạn; xem [docs/SECURITY.md](docs/SECURITY.md).

Chi tiết: [docs/SECURITY.md](docs/SECURITY.md) ·
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) ·
[docs/BUILD-REPORT.md](docs/BUILD-REPORT.md).

---

## Giấy phép & credit

Mã nguồn phục vụ học tập/cá nhân. Bạn tự chịu trách nhiệm với API key, chi phí
provider và nội dung mình chạy. Không dùng để vượt giới hạn dịch vụ hoặc xâm nhập
hệ thống không được phép.

**Antigravity AI — Mobile Full Edition** · by **dang van an - dvamod2k15** · 2026
