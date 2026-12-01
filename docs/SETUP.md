# Cài đặt & vận hành Gateway

Gateway là một process Node.js **không dependency runtime**, dùng SQLite tích hợp
(`node:sqlite`). Không cần `npm install`.

---

## 1. Yêu cầu

- Node.js **>= 22.6** (khuyến nghị 24 hoặc 26). Kiểm tra: `node --version`.
- ~200 MB đĩa cho DB, workspace, artifact (tuỳ project).
- Linux/macOS/Windows WSL. Không cần Docker.

```bash
cd Backend
node src/server.ts
# Antigravity AI backend listening on http://127.0.0.1:8787
```

Lần đầu chạy sẽ tạo:

```text
Backend/data/
  antigravity.sqlite     # users, providers, projects, messages, agents, audit…
  master.key             # 32-byte base64, quyền 0600
  workspaces/            # thư mục project sandbox
  artifacts/             # file export zip
```

**Backup**: copy cả `antigravity.sqlite` và `master.key`. Nếu mất `master.key`,
các API key provider đã lưu sẽ không giải mã được (phải nhập lại).

---

## 2. Biến môi trường

| Biến | Mặc định | Ý nghĩa |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | Đặt `0.0.0.0` để iPhone trong LAN truy cập |
| `PORT` | `8787` | Cổng HTTP |
| `DATA_DIR` | `Backend/data` | Nơi chứa DB, key, workspace, artifact |
| `ANTIGRAVITY_MASTER_KEY` | *(trống)* | 32 byte base64; nếu có sẽ dùng thay file `master.key` |
| `ALLOW_REGISTRATION` | `true` | Cho phép tự đăng ký; đặt `false` sau khi tạo tài khoản |
| `TOKEN_TTL_DAYS` | `30` | Hạn token phiên |
| `MAX_BODY_BYTES` | `1048576` | Giới hạn request body |
| `TERMINAL_TIMEOUT_MS` | `30000` | Timeout lệnh terminal |
| `TERMINAL_MAX_OUTPUT_BYTES` | `262144` | Cắt output terminal |
| `CHAT_TIMEOUT_MS` | `120000` | Timeout gọi provider |
| `CORS_ORIGIN` | *(trống)* | Origin được phép CORS; trống = tắt CORS |
| `TRUST_PROXY` | `false` | Bật khi chạy sau reverse proxy |
| `LOG_LEVEL` | `info` | Mức log |

Ví dụ production tối thiểu:

```bash
HOST=127.0.0.1 PORT=8787 \
DATA_DIR=/var/lib/antigravity \
ALLOW_REGISTRATION=false \
TRUST_PROXY=1 \
node src/server.ts
```

Tạo master key cố định (khuyến nghị khi chạy nhiều instance/container):

```bash
node -e "console.log(require('crypto').randomBytes(32).toString('base64'))"
export ANTIGRAVITY_MASTER_KEY="<chuỗi-vừa-tạo>"
```

Không commit key vào git.

---

## 3. Tạo tài khoản đầu tiên

```bash
curl -s http://127.0.0.1:8787/api/auth/register \
  -H 'Content-Type: application/json' \
  -d '{"email":"admin@example.com","password":"doi-mat-khau-nay-ngay"}'
```

Response chứa `token` và `user`. App cũng có màn hình **Tạo tài khoản**.
Sau khi tạo xong, nên đặt `ALLOW_REGISTRATION=false` và khởi động lại.

Đăng nhập:

```bash
curl -s http://127.0.0.1:8787/api/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"admin@example.com","password":"…"}'
```

Dùng token:

```bash
TOKEN="…"
curl -s http://127.0.0.1:8787/api/providers -H "Authorization: Bearer $TOKEN"
```

---

## 4. Thêm provider

Có hai cách: qua app (**Settings → Providers**) hoặc API.

Ví dụ Gemini:

```bash
curl -s -X PUT http://127.0.0.1:8787/api/providers/gemini \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"apiKey":"AIza…","defaultModel":"gemini-2.0-flash"}'
```

Test:

```bash
curl -s -X POST http://127.0.0.1:8787/api/providers/gemini/test \
  -H "Authorization: Bearer $TOKEN"
```

| Kind | Ghi chú |
| --- | --- |
| `gemini` | Google AI Studio key |
| `openai`, `deepseek`, `groq`, `openrouter`, `mistral`, `qwen` | OpenAI-compatible |
| `anthropic` | Messages API + streaming |
| `huggingface` | Inference router |
| `cloudflare` | Cần `accountId` |
| `ollama` | Base URL tới Ollama, thường không cần key |
| `custom` | Bất kỳ endpoint OpenAI-compatible |

Key được mã hoá **AES-256-GCM** bằng master key. API danh sách provider chỉ trả
`keyHint` (ví dụ `AIza••••abcd`), **không bao giờ trả key**.

Fallback: bật trong **Settings → Gateway settings**. Khi provider hiện tại lỗi,
gateway thử provider kế tiếp đã cấu hình. Không có cơ chế vượt quota.

---

## 5. Đưa ra LAN cho iPhone

```bash
HOST=0.0.0.0 PORT=8787 node src/server.ts
ip addr   # Linux: tìm IP 192.168.x.x
```

Trong app nhập `http://192.168.x.x:8787`.

- iPhone và máy chủ cùng Wi-Fi.
- Mở firewall cổng 8787 cho subnet LAN.
- **Không** dùng `localhost`/`127.0.0.1` trên iPhone.
- Khi ra Internet, dùng HTTPS + reverse proxy, không mở HTTP trần.

### Reverse proxy HTTPS (Caddy)

```caddyfile
ai.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

Chạy gateway với `TRUST_PROXY=1`, thêm header `X-Forwarded-For` do Caddy tự gửi.

### Nginx

```nginx
server {
    listen 443 ssl;
    server_name ai.example.com;
    client_max_body_size 2m;

    location / {
        proxy_pass http://127.0.0.1:8787;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

---

## 6. Chạy nền (systemd)

```ini
# /etc/systemd/system/antigravity.service
[Unit]
Description=Antigravity AI gateway
After=network.target

[Service]
Type=simple
User=antigravity
WorkingDirectory=/opt/antigravity/Backend
Environment=HOST=127.0.0.1
Environment=PORT=8787
Environment=DATA_DIR=/var/lib/antigravity
Environment=ALLOW_REGISTRATION=false
Environment=TRUST_PROXY=1
ExecStart=/usr/bin/node src/server.ts
Restart=on-failure
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now antigravity
sudo journalctl -u antigravity -f
```

---

## 7. Kiểm tra sức khoẻ & vận hành

```bash
curl -s http://127.0.0.1:8787/api/health
# {"status":"ok", ...}

# Usage 30 ngày
curl -s "http://127.0.0.1:8787/api/usage?days=30" -H "Authorization: Bearer $TOKEN"

# Audit log
curl -s "http://127.0.0.1:8787/api/audit?limit=50" -H "Authorization: Bearer $TOKEN"
```

- Audit ghi lại login, đổi provider, chạy terminal/git, command, agent.
- Usage ghi token vào/ra theo provider/model.
- Artifact nằm trong `DATA_DIR/artifacts`, tải qua `/api/artifacts/:name`.

---

## 8. Nâng cấp & khôi phục

```bash
# Dừng service, backup
sudo systemctl stop antigravity
cp -a /var/lib/antigravity /var/lib/antigravity.bak

# Cập nhật source rồi chạy lại
sudo systemctl start antigravity
```

Nếu mất `master.key`:

1. Khôi phục từ backup, hoặc
2. Xoá provider key cũ và nhập lại (không thể giải mã nếu thiếu key).

---

## 9. Xử lý sự cố

| Lỗi | Nguyên nhân | Cách sửa |
| --- | --- | --- |
| `EADDRINUSE` | Cổng bận | Đổi `PORT` hoặc dừng process cũ |
| `node:sqlite` not found | Node quá cũ | Nâng lên >= 22.6 (khuyến nghị 24/26) |
| iPhone không kết nối | `HOST=127.0.0.1`, firewall | `HOST=0.0.0.0`, mở cổng, cùng Wi-Fi |
| Provider test 401 | Key sai/hết hạn | Nhập lại key |
| Provider test 429 | Hết quota | Chờ/nạp quota; không vượt quota |
| Command `needs_config` | Chưa có provider | Settings → Providers |
| Command `needs_project` | Chưa mở project | Tạo/chọn project |
| Terminal `needs_confirm` | Lệnh risky | Đọc lý do, thêm `--confirm` nếu chắc |
| Browser SSRF blocked | URL nội bộ/metadata | Chỉ dùng URL public |
| `master.key is corrupt` | File key hỏng | Khôi phục backup key |
