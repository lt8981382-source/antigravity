# Báo cáo build & kiểm tra (trung thực)

Cập nhật: **2026-12-01**. Người viết: agent phát triển trên môi trường Linux.

## 1. Môi trường hiện có

| Thành phần | Trạng thái |
| --- | --- |
| Hệ điều hành | Ubuntu/Linux, filesystem `/root/anti` |
| Node | v26.13.1 (native TypeScript, `node:sqlite`) |
| npm | 11.20.0 |
| git / zip / sqlite3 / Python PIL | có |
| Xcode / Swift / xcodebuild / codesign | **KHÔNG CÓ** |
| macOS runner | **KHÔNG CÓ locally**; chỉ dùng được qua GitHub Actions |
| Đĩa | ~586 MB trống (đã tránh cài toolchain nặng) |
| GitHub remote/token | **chưa có**, không thể tự trigger CI từ máy này |

## 2. Những gì đã kiểm tra được ở máy Linux

### 2.1 Backend

```bash
cd /root/anti/Backend
node --test test/*.test.ts
```

Kết quả lần cuối: **60 tests / 60 pass / 0 fail** (~7.4 s). Bao gồm:

- auth: register/login/session/hash mật khẩu;
- provider: upsert key, test, models, chat SSE qua mock OpenAI-compatible server;
- command: catalog 111 lệnh, parser, executor, unsupported cần reason;
- project lifecycle: create → write → read → export zip;
- terminal: chặn lệnh destructive, `needs_confirm` cho lệnh risky, timeout,
  cắt output, tách stdout/stderr;
- git: subcommand an toàn, từ chối cấu hình global/unknown;
- browser SSRF: chặn localhost/private link-local, chấp nhận public HTTPS;
- agent: task không provider → `blocked` (không giả lập thành công), destructive
  goal cần approve.

### 2.2 Đồng bộ dữ liệu

- `node scripts/gen-commands.mjs` → `iOS/.../commands.json`: **111 lệnh, 8 nhóm**.
- `node scripts/gen-command-docs.mjs` → `docs/COMMANDS.md`: **111 lệnh**.
- Kiểm tra tĩnh Swift: brace balance OK cho mọi file; rà soát tay imports,
  method signatures, model fields, iOS 16 API. Đã sửa:
  - `SettingsView`: thiếu `}` trong section Đăng xuất.
  - `HomeView`: `ForEach` dùng tuple không Identifiable → struct `QuickAction`.
  - `AgentsView`: unwrap sai `approve` response.
  - `LoginView`: thiếu `import UIKit` (dùng `UIKeyboardType`).
  - Các view dùng `UIPasteboard`/`UIApplication` đã có `import UIKit`;
    `AgentsView` có `import Combine`.

### 2.3 CI config

- `backend.yml`, `ios-unsigned.yml`, `ios-signed.yml`, `import-source.yml` đã được
  viết và rà soát cú pháp YAML cơ bản.
- Workflow unsigned: macOS 14 + Xcode 15.4 → xcodegen → xcodebuild
  `CODE_SIGNING_ALLOWED=NO` → verify Mach-O → zip `Payload/` → artifact + SHA-256.

## 3. Những gì CHƯA kiểm tra được

| Hạng mục | Lý do | Cách xác nhận |
| --- | --- | --- |
| `swift test` (AntigravityCore XCTest) | không có Swift trên Linux | job `core-tests` trong `ios-unsigned.yml` |
| Biên dịch app / lỗi SwiftUI | không có Xcode | job `build-ipa` trong `ios-unsigned.yml` |
| IPA thật | không có macOS/codesign | tải artifact từ GitHub Actions |
| Cài & mở app trên iPhone | không có thiết bị ở đây | làm theo `docs/BUILD-IOS.md` mục 3 & 6 |
| Ký bằng chứng chỉ của bạn | cert không thuộc repo | ESign/Feather hoặc `ios-signed.yml` |
| Chat provider thật | không có API key | nút "Gửi thử một câu" trong app |

> **Không có file IPA nào được tạo ra trên máy này.** Repo không chứa IPA giả,
> file IPA rỗng hay cert. Bước tiếp theo bắt buộc là chạy GitHub Actions.

## 4. Tiêu chí coi là hoàn thành

- [x] Backend build/test xanh locally (60/60).
- [x] 111 lệnh có catalog + docs, lệnh unsupported có lý do.
- [x] Mã iOS, package, asset, workflow, script, docs đã committed.
- [ ] `swift test` xanh trên GitHub Actions.
- [ ] `Build unsigned IPA` xanh, artifact có `.ipa` > 200 KB + Mach-O arm64.
- [ ] Đã ký bằng cert của người dùng, cài được và mở được app trên iPhone.
- [ ] Splash đúng 3 giây, chat trả lời thật (Direct AI hoặc gateway + provider).

Chưa xong các ô cuối ⇒ **chưa được báo là "đã có IPA chạy được"**. Xem
[`BUILD-IOS.md`](BUILD-IOS.md) để làm từng bước trên iPhone.

## 5. Cách tạo lại source zip

```bash
cd /root/anti
bash scripts/source-zip.sh
# → dist/AntigravityAI-Source.zip (đã loại .git, data, build, cert, key)
```

Sau đó upload zip lên GitHub và chạy `Import source zip` → `iOS · Tests + Unsigned
IPA` như hướng dẫn.
