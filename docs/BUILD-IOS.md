# Build & cài Antigravity AI lên iPhone

Tài liệu này dành cho trường hợp bạn **chỉ có iPhone** và đã có chứng chỉ ký
(.p12 + .mobileprovision, hoặc app ký như ESign/Feather đã import cert).

> **Sự thật cần biết trước**
> - Repo này **không chứa IPA làm sẵn** và **không chứa certificate/private key**.
> - IPA do GitHub Actions tạo ra là **IPA chưa ký**. iOS **không cài trực tiếp**
>   IPA chưa ký. Bạn phải ký bằng chứng chỉ của mình (bước 3).
> - Việc build chỉ chạy được trên macOS (GitHub Actions). Máy Linux dùng để viết
>   code không thể tạo IPA thật.

---

## 0. Chuẩn bị

- iPhone + Safari (hoặc app GitHub).
- Tài khoản GitHub.
- Chứng chỉ ký còn hạn + provisioning profile có UDID của iPhone (nếu là
  development/ad-hoc), **hoặc** một app ký trên iPhone (ESign / Feather /
  Scarlet / GBox) đã import cert.
- Source code: file `AntigravityAI-Source.zip` (tạo bằng
  `bash scripts/source-zip.sh`) hoặc quyền truy cập repo.

---

## 1. Đưa source lên GitHub

### Cách A — có máy tính / terminal

```bash
cd /root/anti
git add -A
git commit -m "Antigravity AI Mobile – Full Edition"
git branch -M main
git remote add origin https://github.com/<tài-khoản>/antigravity-ai.git
git push -u origin main
```

### Cách B — chỉ có iPhone, dùng zip + workflow import

1. Trên GitHub, tạo repository mới (public hoặc private), **không** thêm README.
2. Trong repo, bấm **Add file → Upload files**, chọn `AntigravityAI-Source.zip`,
   commit vào nhánh `main`.
3. Bấm **Add file → Create new file**, đặt tên:
   `.github/workflows/import-source.yml`
   rồi dán nội dung file
   [`.github/workflows/import-source.yml`](../.github/workflows/import-source.yml)
   trong repo này (hoặc upload chính file đó), commit.
4. Vào tab **Actions** → chọn **Import source zip (one-time, iPhone friendly)**
   → **Run workflow** → chọn `main` → **Run**.
5. Đợi job xanh. Nó sẽ giải nén zip, xoá zip và commit toàn bộ source.
6. Kiểm tra repo đã có `Backend/`, `iOS/`, `README.md`, `.github/workflows/`.

> Nếu repo của bạn đã có source (push từ máy tính) thì bỏ qua bước 1.

---

## 2. Build IPA chưa ký bằng GitHub Actions

1. Mở repo trên Safari → tab **Actions**.
2. Nếu GitHub hỏi, bấm **I understand my workflows, go ahead and enable them**.
3. Chọn workflow **iOS · Tests + Unsigned IPA**.
4. Bấm **Run workflow** → giữ nhánh `main` → **Run workflow**.
5. Job gồm 2 phần:
   - **Swift Package tests** — chạy test cho `AntigravityCore`.
   - **Build unsigned IPA** — `xcodegen` + `xcodebuild` với
     `CODE_SIGNING_ALLOWED=NO`.
6. Đợi 10–20 phút. Khi xong, mở run → mục **Artifacts** →
   tải `AntigravityAI-unsigned-<số>`.

Artifact là một file `.zip` chứa:

```text
AntigravityAI-unsigned.ipa
AntigravityAI-unsigned.ipa.sha256
binary-info.txt
```

Trên iPhone: tải artifact → mở app **Files** → chạm file zip để giải nén → có
`.ipa`.

### Nếu build lỗi

- Mở job đỏ → bước lỗi → đọc log. Log build cũng được upload thành artifact
  `ios-build-log-*`.
- Lỗi thường gặp:
  - `xcodegen: command not found` → workflow đã cài bằng Homebrew; thử chạy lại.
  - `The operation couldn’t be completed. Unable to locate a Java Runtime` →
    không liên quan; bỏ qua.
  - `No such module 'AntigravityCore'` → kiểm tra `iOS/project.yml` còn package
    local `AntigravityCore` và thư mục `iOS/AntigravityCore` tồn tại.
  - Swift test fail → sửa theo log, chạy lại workflow.
- Bạn có thể tải source về, sửa, push lại; workflow tự chạy khi `iOS/**` thay đổi.

---

## 3. Ký IPA trên iPhone

> Chỉ ký bằng chứng chỉ **bạn sở hữu**. Không tải cert lạ, không dùng tool cam
> kết "miễn phí vĩnh viễn".

### Cách A — ESign / Feather / Scarlet / GBox (khuyên dùng khi chỉ có iPhone)

1. Mở app ký (ESign/Feather…).
2. Vào phần **Certificate / Chứng chỉ** → **Import**:
   - file `.p12` + mật khẩu,
   - file `.mobileprovision`.
   Nếu cert đã cài sẵn trong app thì bỏ qua.
3. Vào **Sign / Ký ứng dụng** → chọn `AntigravityAI-unsigned.ipa` từ Files.
4. Chọn đúng certificate + profile.
5. Bấm **Sign**. App tạo `AntigravityAI-signed.ipa` (hoặc cài luôn).
6. Cài app lên máy. Nếu iOS cảnh báo chưa tin cậy:
   **Settings → General → VPN & Device Management → chọn developer/cert → Trust**.
7. Mở app.

Lưu ý:

- Certificate phải còn hạn.
- Provisioning profile phải chứa UDID của chính iPhone đó (trừ enterprise cert).
- Bundle ID trong profile phải khớp `com.dvamod2k15.antigravity` **hoặc** bạn phải
  đổi bundle ID trước khi build (xem mục 5).
- App free-sign bằng Apple ID thường hết hạn sau 7 ngày.

### Cách B — Sideloadly / AltStore (cần máy tính)

1. Cài Sideloadly/AltStore trên Windows/macOS.
2. Kết nối iPhone, kéo `.ipa` vào.
3. Nhập Apple ID (hoặc chọn certificate) và ký.
4. Trust certificate trên iPhone như trên.

### Cách C — Ký tự động bằng GitHub Actions (tuỳ chọn)

Nếu bạn có file `.p12` + `.mobileprovision` và muốn GitHub ký hộ:

1. Repo → **Settings → Secrets and variables → Actions → New repository secret**.
2. Thêm các secret:

| Secret | Nội dung |
| --- | --- |
| `IOS_CERTIFICATE_BASE64` | nội dung base64 của file `.p12` |
| `IOS_CERTIFICATE_PASSWORD` | mật khẩu `.p12` |
| `IOS_PROVISION_PROFILE_BASE64` | nội dung base64 của `.mobileprovision` |
| `IOS_TEAM_ID` | Apple Team ID (10 ký tự) |
| `IOS_BUNDLE_ID` | bundle id khớp profile, ví dụ `com.dvamod2k15.antigravity` |
| `KEYCHAIN_PASSWORD` | mật khẩu ngẫu nhiên bất kỳ cho keychain tạm |

Tạo base64 trên máy có file:

```bash
# macOS
base64 -i certificate.p12 | pbcopy
base64 -i profile.mobileprovision | pbcopy

# Linux
base64 -w0 certificate.p12
base64 -w0 profile.mobileprovision
```

3. Vào **Actions → iOS · Signed IPA (own certificate) → Run workflow**,
   chọn `development` / `ad-hoc` / `app-store` / `enterprise`.
4. Tải artifact `AntigravityAI-signed-*`, giải nén, cài qua Apple Configurator,
   Xcode Devices, hoặc app quản lý IPA.

Workflow này **không** lưu cert trong repo; keychain tạm bị xoá ở bước cuối.
Tuy nhiên secret vẫn nằm trong GitHub, hãy bật 2FA và chỉ dùng repo private.

---

## 4. Cấu hình lần đầu

Mở app → Splash 3 giây → chọn một trong hai:

### Direct AI (không cần server)

1. Bấm **Vào Direct AI**.
2. Chọn provider (Gemini/OpenAI/Anthropic/…).
3. Nhập API key + model (có gợi ý).
4. Bấm **Lưu** → **Chat** → **Gửi thử một câu**.

Key nằm trong Keychain, không sync iCloud, không gửi tới server Antigravity.
Chỉ chat hoạt động; workspace/terminal/git/agent sẽ báo cần gateway.

### Gateway (đầy đủ tính năng)

1. Chạy backend trên máy/server trong cùng Wi-Fi:

   ```bash
   cd Backend
   HOST=0.0.0.0 PORT=8787 node src/server.ts
   ```

2. Trong app nhập `http://<IP-LAN-của-máy>:8787`.
3. Đăng nhập hoặc tạo tài khoản.
4. **Settings → Providers** → thêm API key → **Test**.
5. Tạo project trong **Workspace**, dùng **Terminal**, **Git**, **Agents**.

Nếu app báo gateway offline:

- iPhone và máy chủ phải cùng mạng.
- Dùng đúng IP LAN (không dùng `127.0.0.1` trên iPhone).
- Kiểm tra firewall cổng 8787.
- `HOST=0.0.0.0` khi chạy backend.
- Khuyến nghị HTTPS qua reverse proxy khi ra Internet.

---

## 5. Đổi bundle ID / tên app (tuỳ chọn)

- Bundle ID: sửa `PRODUCT_BUNDLE_IDENTIFIER` trong `iOS/project.yml`.
- Tên hiển thị: sửa `CFBundleDisplayName` trong
  `iOS/AntigravityAI/Resources/Info.plist`.
- Bundle ID phải khớp provisioning profile nếu bạn ký bằng profile có sẵn.

Sau khi sửa, chạy lại workflow.

---

## 6. Checklist trước khi báo "đã cài được"

- [ ] Workflow **Swift Package tests** xanh.
- [ ] Workflow **Build unsigned IPA** xanh.
- [ ] Artifact `.ipa` > 200 KB, mở được bằng unzip.
- [ ] Đã ký bằng certificate còn hạn.
- [ ] Profile chứa UDID của iPhone (nếu không phải enterprise).
- [ ] Đã Trust certificate trong Settings.
- [ ] App mở được, Splash hiện đúng 3 giây.
- [ ] Chat Direct AI trả lời thật **hoặc** gateway online + provider test OK.
- [ ] Lệnh unsupported hiện đúng lý do (ví dụ `/screenshot`).

Nếu bất kỳ mục nào fail, **chưa phải là thành công**. Đừng báo "IPA chạy" khi
chưa cài và mở được app trên máy thật.

---

## 7. Gỡ lỗi nhanh

| Triệu chứng | Nguyên nhân thường gặp | Cách xử lý |
| --- | --- | --- |
| `Unable to Install` | IPA chưa ký hoặc cert hết hạn | Ký lại, kiểm tra hạn cert |
| `integrity could not be verified` | Profile không khớp bundle id/UDID | Tạo profile mới đúng app + máy |
| App mở rồi văng | Log crash, thiếu quyền, build lỗi | Xem Console/Xcode Devices, build lại |
| Gateway offline | Sai IP, firewall, backend chỉ listen localhost | `HOST=0.0.0.0`, cùng Wi-Fi |
| Chat lỗi 401/403 | API key sai/hết hạn | Test lại provider trong Settings |
| Chat lỗi 429 | Hết quota provider | Nạp quota/chờ reset; app không vượt quota |
| Terminal `needs_confirm` | Lệnh bị xếp mức risky | Đọc lý do, chỉ confirm nếu chắc chắn |
| `/screenshot` báo unsupported | Chưa có headless Chromium | Dùng `/browser`; xem lý do trong app |
| Build lỗi `No such module` | Thiếu package local | Kiểm tra `iOS/AntigravityCore` + `project.yml` |

---

## 8. Ghi chú kỹ thuật

- Workflow unsigned dùng `macos-14` + Xcode 15.4, `xcodegen`, build
  `-sdk iphoneos`, sau đó đóng gói `Payload/AntigravityAI.app` thành zip `.ipa`.
- IPA chưa ký vẫn là app bundle Mach-O arm64 thật; chỉ thiếu chữ ký.
- Workflow signed dùng keychain tạm, import `.p12`, cài profile vào
  `~/Library/MobileDevice/Provisioning Profiles`, archive với manual signing,
  export theo `ExportOptions.plist`.
- App không chứa private key, cert hay token nào.
- Nếu bạn thấy repo nào bán "IPA Antigravity AI đã ký sẵn", đó không phải từ
  repo này.
