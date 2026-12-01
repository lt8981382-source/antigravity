# Bảo mật — Antigravity AI Mobile Full Edition

Tài liệu mô tả **threat model**, những gì đã làm được và những gì **không** làm được.
Đọc cùng [`BUILD-IOS.md`](BUILD-IOS.md) và [`ARCHITECTURE.md`](ARCHITECTURE.md).

---

## 1. Nguyên tắc thiết kế

1. **Không secret trong mã nguồn / IPA.** Không API key, không certificate, không
   private key, không token được hardcode. App chỉ chứa bundle id, URL gateway mặc
   định và catalog lệnh.
2. **Không giả lập.** Lệnh không hỗ trợ trả `status = unsupported` + `reason`;
   provider lỗi trả lỗi thật; traffic AI đi tới provider của người dùng.
3. **Không vượt quota.** Mọi lượt gọi đều dùng key của người dùng và được ghi vào
   bảng `usage`; fallback chỉ chuyển provider khác khi provider hiện tại lỗi.
4. **Tối thiểu quyền.** App iOS không xin camera/mic/danh bạ; chỉ mạng nội bộ,
   Keychain và file importer do người dùng chọn.

---

## 2. Threat model

| Tác nhân | Họ có thể làm gì | Giảm thiểu |
| --- | --- | --- |
| Người dùng khác trên cùng gateway | Đăng nhập, dùng project/API key của người khác | Session bearer + mọi route (trừ health/register/login) yêu cầu auth; session lưu dạng hash |
| Kẻ đọc được file SQLite | Thấy key provider, mật khẩu, token | Mật khẩu scrypt; provider key AES-256-GCM; session chỉ lưu SHA-256(token) |
| Kẻ điều khiển nội dung file/project | Path traversal `../`, ghi ra ngoài sandbox | `safeResolve()` chuẩn hoá và kiểm tra mọi path nằm trong `DATA_DIR/projects/<id>` |
| Người dùng gõ lệnh terminal | Xoá/đổi hệ thống, cài package, dùng mạng | Danh sách BLOCKED luôn từ chối; RISKY cần `confirm`; env cô lập (`HOME`=cwd, `TMPDIR`=cwd/.tmp, `GIT_TERMINAL_PROMPT=0`); timeout + giới hạn output |
| Trang web độc hại qua `/browser` | SSRF tới localhost/169.254.169.254/mạng nội bộ | `assertPublicUrl()` chặn scheme lạ, credential trong URL, hostname local, mọi IP private/link-local; chỉ redirect tới URL công khai; strip HTML/script |
| Kẻ đọc IPA chưa ký | Thấy key người dùng | Không có key trong IPA. Key chỉ nhập trên thiết bị và lưu Keychain (`AfterFirstUnlockThisDeviceOnly`, không sync iCloud) |
| Brute force login/API | Thử password/token liên tục | Rate limit theo IP (xem `Backend/src/security/rateLimit.ts`) + token có hạn |

---

## 3. Gateway

### 3.1 Xác thực

- `POST /api/auth/register` / `/api/auth/login` trả token opaque 32 byte (base64url).
- Cơ sở dữ liệu **không lưu token**, chỉ lưu `sha256(token)` trong bảng `sessions`
  cùng `expires_at` và IP.
- Mật khẩu: `scrypt(N=16384, r=8, p=1)` + salt 16 byte ngẫu nhiên; so sánh bằng
  `timingSafeEqual`. Login luôn chạy một phép hash dù user không tồn tại để giảm
  user enumeration.
- `logout` xoá session tương ứng; app iOS xoá token khỏi Keychain.

### 3.2 Bảo vệ secret

- Master key đọc từ `ANTIGRAVITY_MASTER_KEY` (hoặc sinh lần đầu và ghi vào
  `DATA_DIR/master.key`, **không bao giờ đưa vào zip/IPA/git**).
- Provider API key mã hoá `AES-256-GCM` (`v1:iv|tag|ciphertext`) trước khi lưu DB.
- API response chỉ trả `keyHint` (vài ký tự cuối), không trả key.
- Chế độ Direct AI trên iOS gửi key **trực tiếp tới provider**, không qua gateway.

### 3.3 Sandbox terminal & git

- Làm việc trong `DATA_DIR/projects/<id>`; mọi đường dẫn đi qua `safeResolve()`.
- `classifyCommand()` xếp lệnh thành `safe | normal | risky | blocked`:
  - `blocked` (từ chối): `rm -rf /`, `mkfs`, `dd of=/dev/...`, fork bomb, `chmod 777 /`,
    `shutdown/reboot`, `iptables/ufw`, `mount`, `useradd/passwd`, `sudo`, `curl | sh`.
  - `risky` (cần `--confirm`): `rm`, `mv`, `chmod/chown`, `kill`, cài package,
    `git push/reset/clean/rebase/merge`, `docker/kubectl/terraform`, `curl/wget/ssh`.
- UI gửi lại request kèm `confirm: true` sau khi người dùng đọc lý do.
- Timeout tối đa 120 s, output tối đa 1 MB (cắt bớt và báo `truncated`).
- Git chỉ cho phép subcommand an toàn; subcommand nguy hiểm trả HTTP 400
  `needs_confirm`. `HOME`/`TMPDIR` bị cô lập, `GIT_TERMINAL_PROMPT=0`.

### 3.4 Browser reader

- Chỉ `http`/`https`, cấm userinfo trong URL.
- DNS resolve tất cả địa chỉ; từ chối nếu **bất kỳ** address nào thuộc
  loopback/private/link-local/multicast/IPv6 tương đương.
- Redirect tối đa 3 lần, mỗi lần kiểm tra lại; giới hạn 2 MB; bỏ `script/style`,
  trả text thuần. Không chạy JavaScript (đây không phải browser automation).

### 3.5 Audit & usage

- `audit` ghi action, IP, chi tiết (đã sanitize) cho auth, provider/cấu hình,
  terminal, git, import/export và agent approve.
- `usage` ghi provider/model, tokens in/out, số lượt gọi — phục vụ kiểm soát chi phí.

---

## 4. iOS

- Session token và cấu hình Direct AI (kể cả API key) lưu trong Keychain với
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` → không sync iCloud, không
  backup sang máy khác.
- App không viết secret vào `UserDefaults`; `UserDefaults` chỉ chứa URL gateway,
  cờ chế độ Direct AI và các tuỳ chọn UI.
- `Info.plist` bật `NSAllowsLocalNetworking` để nói chuyện với gateway LAN qua
  HTTP; khi dùng qua Internet hãy đặt reverse proxy HTTPS.
- Không nhúng certificate/private key vào bundle; IPA luôn build unsigned trên CI.

---

## 5. Giới hạn đã biết (không che giấu)

- Gateway mặc định là **single-user/self-host**: nếu bạn public expose mà không có
  reverse proxy + firewall, hãy coi là tự chịu rủi ro.
- `DATA_DIR/master.key` nếu bị mất thì không giải mã được key provider cũ; nếu bị
  lộ thì kẻ đó giải mã được key. Hãy dùng biến môi trường và permission 0600.
- Sandbox terminal không phải container/hardware isolation: nó là chặn mẫu lệnh +
  path jail + env cô lập. Không chạy gateway dưới user root.
- `/browser` không phải headless browser; các lệnh cần JavaScript/render
  (ví dụ `/screenshot`) bị đánh dấu `unsupported` kèm lý do.
- Direct AI chỉ có chat. Workspace/terminal/git/agent/command palette (thực thi)
  cần gateway; app hiển thị rõ điều đó.
- App chưa có certificate pinning cho HTTPS; dùng domain/proxy của chính bạn.

---

## 6. Xử lý sự cố bảo mật

1. Xoá token/session: đổi master key → rotate provider key → xoá bảng `sessions`.
2. Lỡ đưa key vào repo: revoke key tại provider trước, sau đó sửa lịch sử git nếu cần.
3. Lỡ đưa cert vào repo: revoke cert tại Apple/CA và tạo profile mới.
4. Báo lỗi bảo mật: mở issue riêng, **không** đăng key/logs thật lên issue công khai.
