# Kiến trúc — Antigravity AI Mobile Full Edition

## 1. Tổng quan

```text
┌──────────────────── iPhone (SwiftUI, iOS 16+) ────────────────────┐
│ Splash → Login / Direct AI → MainTabView                          │
│ Home · Chat · Agents · Workspace · Settings · Command Palette     │
│                    │                          │                   │
│            AntigravityCore               KeychainStore           │
│   (APIClient, SSE, Models, DirectAI, CommandCatalog)              │
└───────────────┬──────────────────────────────┬────────────────────┘
                │ HTTP/SSE                     │ HTTPS trực tiếp
                ▼                              ▼
┌─────────────────────── Gateway Node 26 ───────────────────────────┐
│ HTTP router → auth → rate limit → handlers → SQLite               │
│ providers · commands · agents · workspace · terminal · git ·       │
│ browser · usage · audit · artifacts                                │
└───────────────┬────────────────────────────────────────────────────┘
                ▼
       OpenAI-compatible / Anthropic / Gemini / Cloudflare / Ollama
```

Hai chế độ sử dụng:

- **Direct AI** (không cần server): iPhone gọi thẳng provider, key lưu Keychain.
  Chỉ chat streaming. Các tính năng còn lại báo rõ "cần gateway".
- **Gateway** (đầy đủ): iPhone gọi backend tự host; backend giữ key đã mã hoá,
  project, session, command engine và agent.

---

## 2. Backend (`Backend/`)

Zero runtime dependency. TypeScript chạy trực tiếp bằng Node 26 native type
stripping (`node src/server.ts`). Dùng `node:sqlite` (`DatabaseSync`), `node:test`.

| Thư mục | Trách nhiệm |
| --- | --- |
| `src/server.ts` | Khởi tạo DB, đăng ký ~60 route,serve static + SPA fallback |
| `src/http/router.ts`, `respond.ts` | Router nhỏ tự viết, parse body/query, `HttpError`, envelope lỗi `{error:{code,message}}` |
| `src/config.ts` | Đọc env: `HOST`, `PORT`, `DATA_DIR`, `ANTIGRAVITY_MASTER_KEY`, `ALLOW_REGISTRATION`, … |
| `src/db.ts` | Schema + migration: users, sessions, settings, provider_keys, projects, files(metadata), chat, commands, agents, terminal, audit, usage |
| `src/security/` | `auth.ts` (scrypt + bearer hash), `crypto.ts` (AES-256-GCM), `rateLimit.ts` |
| `src/providers/` | `registry.ts` + `catalog.ts` (12 provider), `adapters.ts` (OpenAI-compatible, Anthropic, Gemini, Cloudflare), `manager.ts` (fallback + usage), `sse.ts` |
| `src/commands/` | `registry.ts` (111 lệnh + capability/reason), `parser.ts`, `executor.ts` |
| `src/agents/orchestrator.ts` | Task queue, roles (coordinator/planner/coder/reviewer/tester), steps, events, approve |
| `src/workspace/projects.ts` | CRUD project, `safeResolve()` path jail, file read/write/search, zip import/export |
| `src/terminal/sandbox.ts` | Phân loại rủi ro, spawn `/bin/bash -lc` với env cô lập, timeout/limit |
| `src/git/run.ts` | Whitelist subcommand, `-c` flags, `needs_confirm` |
| `src/browser/fetchPage.ts` | SSRF guard + strip HTML → text |

### 2.1 Luồng request

1. `router` match method + path (có param `:id`, `:kind`).
2. `authenticate()` tra `sha256(bearer)` trong bảng `sessions` (ngoại lệ:
   `/api/health`, `/api/auth/register`, `/api/auth/login`).
3. Rate limit theo IP.
4. Handler validate input (`assertString`, giới hạn độ dài/kích thước), gọi service.
5. Lỗi ném `HttpError(status, code, message)` → envelope JSON thống nhất.
6. Audit/usage được ghi ở các điểm nhạy cảm.

### 2.2 Command pipeline

```text
/command args
  → parser.ts: tách tên + args, strip --confirm
  → registry.ts: tìm CommandInfo { capability, action, reason? }
  → nếu capability = unsupported → trả status=unsupported + reason (không giả lập)
  → executor.ts: dispatch theo action
       core/project/provider/git/network/agent/terminal...
  → CommandRunResult { ok, status, message, data, command }
```

`status` đầy đủ: `ok | queued | needs_config | needs_project | needs_confirm |
unsupported | error`. UI dùng `status` để hiển thị badge và nút "chạy lại với
--confirm".

Catalog JSON trên iOS (`iOS/AntigravityAI/Resources/commands.json`) được sinh từ
registry bằng `scripts/gen-commands.mjs`; tài liệu `docs/COMMANDS.md` sinh bằng
`scripts/gen-command-docs.mjs`. Không được sửa tay hai file này.

### 2.3 Agent loop

- `POST /api/agents/tasks` tạo task `queued` với goal/role/projectId.
- `POST /api/agents/tasks/:id/run` chạy coordinator: sinh steps (plan → implement →
  review → report), mỗi step gọi provider thật qua `manager`.
- Bước nguy hiểm (terminal risky, git push…) → `awaiting_approval`, ghi event.
- `POST .../approve` tiếp tục; `.../cancel` huỷ. UI poll mỗi 4 s khi task đang chạy.
- Mọi step/event được lưu DB để xem lại trong `AgentDetailView`.

---

## 3. iOS (`iOS/`)

### 3.1 Package `AntigravityCore`

SwiftPM local package, iOS 16/macOS 13, không dependency ngoài:

| File | Vai trò |
| --- | --- |
| `APIClient.swift` | Mọi endpoint gateway, `normalizeBaseURL`, SSE stream, decode lỗi có cấu trúc |
| `Models.swift` | `Codable` models + `JSONValue` (giữ payload lạ không mất dữ liệu) + `TimeFormat` |
| `SSE.swift` | Parser frame SSE chịu CRLF, comment, multi-line data, chunk bị cắt |
| `DirectAI.swift` | Stream trực tiếp Gemini / Anthropic / OpenAI-compatible |
| `KeychainStore.swift` | Lưu token + cấu hình Direct AI, `AfterFirstUnlockThisDeviceOnly` |
| `CommandCatalog.swift` | Đọc catalog nhúng, fallback 7 lệnh nếu thiếu file |
| `CoreTests.swift` | XCTest cho parser, model, normalize URL và catalog |

### 3.2 App target

- `AntigravityAIApp.swift`: `@main`, `AppState` làm `@StateObject`, dark mode.
- `AppState.swift`: boot 3 s (splash), auth, project/provider/settings state,
  Direct AI toggle, command runner, toast/error.
- `Theme.swift` + `Components.swift`: design system purple, cards, badges, console,
  markdown tối giản, share sheet.
- `Views/`:
  - `SplashView` — đúng 3 s, logo phát sáng + progress bar; chỉ hiện lúc cold start.
  - `LoginView` / `DirectAISettingsView` — hai chế độ.
  - `MainTabView` — 5 tab (Direct AI chỉ còn Chat + Settings).
  - `HomeView`, `ChatView`, `AgentsView`, `WorkspaceView`.
  - `WorkspaceView` → `FilesView` (+ `FileEditorView`), `TerminalView`, `GitView`,
    `BrowserView`.
  - `SettingsView` (+ Gateway/Usage/Audit/Artifacts/About), `CommandPaletteView`.
- Dữ liệu UI luôn đi qua `AppState` (`ObservableObject`); API client không lưu secret.

### 3.3 Build

- `iOS/project.yml` → XcodeGen, target iOS 16, bundle `com.dvamod2k15.antigravity`.
- Local package `AntigravityCore` được khai báo trong `packages:` + `dependencies:`.
- `commands.json` và `Assets.xcassets` nằm trong sources → tự vào Resources.
- Buckets IPA do GitHub Actions tạo (`ios-unsigned.yml`); máy Linux không có Xcode.

---

## 4. CI/CD (`.github/workflows/`)

| Workflow | Mục đích |
| --- | --- |
| `backend.yml` | `node --test test/*.test.ts` + smoke test boot/register |
| `ios-unsigned.yml` | `swift test` Core → xcodegen → xcodebuild `CODE_SIGNING_ALLOWED=NO` → zip Payload thành IPA → upload artifact |
| `ios-signed.yml` | Tuỳ chọn: import `.p12`/profile từ GitHub Secrets, archive + export IPA đã ký |
| `import-source.yml` | Bootstrapping từ iPhone: giải nén source zip, commit vào repo |

---

## 5. Dữ liệu & luồng chéo

- **Timestamp** thống nhất epoch **milliseconds** (Int64).
- **Settings** là map `key → JSONValue`; client đọc/ghi qua `/api/settings`.
- **Project** là đơn vị sandbox: mọi file/terminal/git/export đều có `projectId`.
- **Chat** lưu trên gateway khi dùng gateway; Direct AI không lưu lịch sử.
- **Artifact** là zip nằm trong `DATA_DIR/artifacts`, download qua
  `/api/artifacts/:name`.
- **Provider key** chỉ đi một chiều: app gửi key → gateway mã hoá → app nhận hint.

---

## 6. Quy tắc sửa mã

1. Sửa backend route/model → cập nhật `APIClient.swift` + `Models.swift`.
2. Sửa registry lệnh → chạy `scripts/gen-commands.mjs` **và**
   `scripts/gen-command-docs.mjs`, commit cả 3 file.
3. Sửa UI → giữ iOS 16 API; không dùng iOS 17+ (`@Observable`,
   `ContentUnavailableView`, `onChange` 0-arg là an toàn nhưng không lạm dụng).
4. Sau mỗi thay đổi: `cd Backend && node --test test/*.test.ts`; iOS chỉ xác nhận
   được trên GitHub Actions macOS runner.
