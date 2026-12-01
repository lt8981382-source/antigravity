# BỘ NHỚ CỦA AGENT — dự án `/root/anti`

> File này là bộ nhớ dài hạn của agent. Được OpenCode tự động nạp qua symlink `AGENTS.md`
> ở đầu mỗi session. Khi context bị nén/mất (hết token), **đọc file này trước tiên**,
> rồi mới tiếp tục công việc.

---

## 1. Quy tắc làm việc do người dùng (user) đặt ra — BẮT BUỘC

### Trước khi viết/sửa code
1. Đọc và phân tích toàn bộ dự án.
2. Hỏi user những câu cần thiết để hiểu chính xác yêu cầu.
3. Nếu yêu cầu còn mơ hồ, tiếp tục hỏi cho đến khi đủ thông tin.
4. Đề xuất phương án và kế hoạch thực hiện.
5. **Chờ user xác nhận kế hoạch rồi mới triển khai.**

### Sau khi được xác nhận
1. Chuyển sang triển khai (Build).
2. Tạo/sửa code đúng yêu cầu.
3. Chạy các bài kiểm tra phù hợp.
4. Nếu có lỗi: đọc log, xác định nguyên nhân, sửa, chạy lại.
5. Kiểm tra lại các phần bị ảnh hưởng sau mỗi lần sửa.
6. Tối đa **5 vòng sửa lỗi**; nếu vẫn chưa đạt thì báo rõ lỗi còn lại + nguyên nhân,
   **không được giả vờ đã hoàn thành**.
7. Không xóa/ghi đè dữ liệu quan trọng khi chưa được user cho phép.

### Điều kiện hoàn thành
- Build thành công.
- Các bài test phù hợp đều đạt.
- Không còn lỗi đã biết trong phạm vi yêu cầu.
- Báo cáo: file đã sửa, kết quả test, việc chưa hoàn thành.

### Khác
- Luôn hỏi trước những thay đổi lớn hoặc có nguy cơ mất dữ liệu.
- Vai trò: chuyên gia phân tích & phát triển phần mềm.
- Ngôn ngữ trao đổi với user: tiếng Việt.

---

## 2. Quy tắc ghi nhớ (memory protocol) — agent tự thực hiện

Cập nhật file này (mục 4, 5, 6) ngay sau các mốc sau:
- Sau khi chốt yêu cầu / chốt kế hoạch.
- Sau khi tạo hoặc sửa file quan trọng.
- Sau mỗi vòng chạy build/test (kèm kết quả + lỗi).
- Trước khi kết thúc lượt trả lời dài, hoặc khi thấy context sắp đầy.
- Khi user đổi yêu cầu.

Quy ước:
- Ghi ngắn gọn, có ngày giờ, dạng bullet; mục "Việc tiếp theo" luôn là bước kế tiếp cụ thể.
- **Không ghi secret/token/mật khẩu** vào file này.
- Không xóa lịch sử cũ; chỉ thêm mới (trừ khi user cho phép dọn dẹp).

Quy trình khôi phục khi mất context:
1. Đọc toàn bộ file này.
2. Đọc mục 6 "Việc tiếp theo" để biết đang dừng ở đâu.
3. Kiểm tra lại trạng thái thật trên đĩa (`ls`, `git status`, đọc file liên quan) —
   không tin tuyệt đối vào bộ nhớ nếu đĩa đã thay đổi.
4. Xác nhận với user nếu có mâu thuẫn giữa bộ nhớ và thực tế.

---

## 3. Thông tin dự án

- Đường dẫn workspace: `/root/anti`
- Trạng thái ban đầu (2026-11-30): **thư mục trống hoàn toàn**, không có `.git`, không có mã nguồn.
- Loại dự án: **dự án mới, xây từ đầu**.
- Mục tiêu user chọn: **xây tính năng mới**.
- Tech stack / sản phẩm cụ thể: **CHƯA XÁC ĐỊNH** (xem mục 5).
- Ràng buộc: không đụng vào các thư mục ngoài `/root/anti` (ví dụ `/root/cnc`, `/root/c2`,
  `/root/phish_all`, ...) khi chưa được phép; chúng có thể chứa dữ liệu quan trọng.

---

## 4. Nhật ký quyết định & công việc

- **2026-11-30**: Khảo sát `/root/anti` → trống. Đã hỏi user về vị trí dự án và mục tiêu.
  - User chọn: tạo dự án mới trong `/root/anti`, mục tiêu xây tính năng mới.
  - Đã hỏi tiếp 7 câu về sản phẩm, stack, UI, lưu trữ, phạm vi MVP, auth/Docker/CI, môi trường & test.
    → **Đang chờ user trả lời.**
- **2026-11-30**: User yêu cầu tự động lưu bộ nhớ vào `agent.md`.
  - Đã tạo `/root/anti/agent.md` (file này) + symlink `/root/anti/AGENTS.md` → `agent.md`.
  - Lý do: OpenCode V2 chỉ tự nạp `AGENTS.md` (đã xác nhận theo docs), symlink giúp cả
    `agent.md` và `AGENTS.md` trỏ cùng một nội dung.

---

- **2026-11-30 (lần 2)**: User gửi lại nguyên văn quy trình làm việc (không kèm yêu cầu tính năng mới).
  → Đã ghi nhận, quy tắc đã có ở mục 1. Vẫn **chưa có mô tả sản phẩm** → tiếp tục hỏi.

---

- **2026-11-30 (đổi hướng)**: User giao MASTER PROMPT: xây "Antigravity AI Mobile – Full Edition"
  (iOS SwiftUI + backend + command engine + agent system + CI build IPA). User chỉ có iPhone,
  đã có chứng chỉ ký trên máy ⇒ IPA sẽ build unsigned trên GitHub Actions, user tự ký trên iPhone.
  - Môi trường: Ubuntu, Node 26, KHÔNG có Xcode/Swift ⇒ không build IPA tại chỗ; backend test được.
  - Đã làm: backend zero-dependency (auth, SQLite, 12 provider adapters, command registry 111 lệnh,
    agent orchestrator, workspace/file jail, terminal sandbox, git, browser SSRF guard, usage/audit).
  - Test backend: 60/60 pass (`cd Backend && node --test test/*.test.ts`).
- **2026-11-30**: Tiếp theo: iOS SwiftUI app + AntigravityCore (SwiftPM) + GitHub Actions + docs + ZIP source.

---

## 5. Câu hỏi còn treo (đã bị thay thế bởi MASTER PROMPT 2026-11-30)

> Các câu dưới đây là lịch sử giai đoạn khảo sát ban đầu; user đã đổi yêu cầu sang
> "Antigravity AI Mobile – Full Edition" nên **không còn chờ trả lời**.

1. Sản phẩm làm gì? (mục đích, người dùng, luồng chính; nếu là anti-cheat/anti-bot/antivirus/anti-spam thì nêu rõ loại & phạm vi hợp pháp)
2. Nền tảng & tech stack mong muốn? (Python CLI / Node+React / Go service / mobile…)
3. Giao diện: CLI, REST API, web UI, desktop, hay SDK?
4. Lưu trữ dữ liệu: DB nào (SQLite/Postgres/…), hay chỉ file cấu hình?
5. Phạm vi MVP: 3–5 tính năng bắt buộc; tính năng để sau?
6. Auth/phân quyền, tích hợp ngoài, Docker, CI?
7. Môi trường & ràng buộc: phiên bản runtime, thư viện bị cấm, mức độ test (unit/integration/e2e)?

---

## 6. Việc tiếp theo

- [x] Backend MVP + 60 test pass (chạy lại 2026-12-01: 60/60).
- [x] iOS app (Splash/Home/Chat/Command Palette/Agents/Workspace/Editor/Terminal/Git/Browser/Settings).
- [x] AntigravityCore SwiftPM + XCTest (chưa chạy locally; để CI macOS chạy).
- [x] `.github/workflows/ios-unsigned.yml`, `ios-signed.yml`, `backend.yml`, `import-source.yml`.
- [x] scripts build/verify IPA + source ZIP, docs (README, BUILD-IOS, COMMANDS, SECURITY, ARCHITECTURE, BUILD-REPORT).
- [x] Commit `0e0a565` (54 files) + `dist/AntigravityAI-Source.zip` (385 KB, 132 files).
- [ ] **User**: upload zip lên GitHub repo mới → chạy `Import source zip` → chạy `iOS · Tests + Unsigned IPA`.
- [ ] **User**: tải artifact IPA, tự ký bằng cert trên iPhone/ESign/Feather, Trust cert, mở app.
- [ ] Nếu CI báo lỗi Swift: đọc log artifact `ios-build-log-*`, sửa tối đa 5 vòng, commit lại.

---

- **2026-12-01**: Hoàn tất toàn bộ mã nguồn + docs + CI; commit `0e0a565`.
  - Static review Swift: sửa `SettingsView` (thiếu `}`), `HomeView` (ForEach tuple),
    `AgentsView` (unwrap response), `LoginView` (thêm `import UIKit`).
  - Backend test lại: **60/60 pass**. Generators ra **111 lệnh / 8 nhóm**.
  - Tạo `dist/AntigravityAI-Source.zip` (loại `.git`, data, build, cert, key).
  - **Không có IPA thật trên máy Linux** (thiếu Xcode) — chỉ GitHub Actions tạo được.
  - Hướng dẫn đã gửi trong `docs/BUILD-IOS.md`; chờ user báo kết quả CI.

- **2026-12-01 (verify cuối)**: Chạy lại backend **60/60 pass**; 4 workflow YAML parse OK;
  `unzip -t dist/AntigravityAI-Source.zip` OK. Rà soát tĩnh 28 file Swift bởi subagent:
  **không có blocker biên dịch** (import, chữ ký API, model fields, iOS 16 API, resource
  `commands.json` đều nhất quán). Vẫn **không có IPA thật** ở máy Linux — chờ CI macOS.

- **2026-12-01 (iOS on-device + Google OAuth)**: Bổ sung chế độ chạy trực tiếp trên iOS không cần server:
  - `AntigravityCore/LocalWorkspace.swift`: lưu/đọc/sửa/xoá/tìm file thật trong `Documents/Workspaces` (có path jail, bật hiện trong app Files qua `Info.plist`).
  - `AntigravityCore/LocalTerminal.swift`: terminal on-device (lệnh file `ls/cd/pwd/cat/mkdir/touch/echo >/cp/mv/rm/find/grep/tree` + chạy JavaScript thật bằng `JavaScriptCore` với `console.log` và `fs.*` sandbox).
  - `AntigravityCore/GoogleAuth.swift` + `AntigravityAI/App/GoogleSignInPresenter.swift`: đăng nhập Google OAuth 2.0 (PKCE) dùng `ASWebAuthenticationSession` (không dependency ngoài).
  - `AntigravityCore/LocalAgent.swift`: Local Coding Agent chạy trên iOS (đọc/ghi file + chạy lệnh local).
  - Nối vào `AppState`, `MainTabView`, `LoginView`, `FilesView`, `TerminalView`, `AgentsView` và thêm unit test trong `CoreTests.swift`.
  - Lưu ý: môi trường Windows hiện tại không có `swift`/`xcodebuild` để biên dịch Swift tại chỗ; cần đẩy lên GitHub Actions (macOS) để chạy `swift test` và build IPA.
