# Hướng Dẫn Chạy Local (Không Dùng Docker)

> Chạy toàn bộ hệ thống trực tiếp trên máy Windows, không cần Docker Desktop.
> Mỗi service chạy trong **một terminal riêng**.
>
> **Cập nhật 2026-11-24** — đối chiếu lại code: sửa đường dẫn schema (`infra\postgres\migrations\001_schema.sql`), mảng
> migration runtime (41 entry, không còn rỗng), log khởi động và đáp ứng `/api/health` thật, thêm biến `SERVICE_API_TOKEN` /
> ảnh camera / `AGENT_URL`, mục "Cách nhanh: Docker".
>
> **Cập nhật 2026-12-05** — web gộp 3 app thành **1 app** `frontend/apps/web` (dev `http://localhost:3000`, 3 cổng `/`,
> `/admin`, `/operator`; Docker: 1 container `frontend`, nginx vẫn tách host). Kiểm tra mới ở mức tĩnh, chưa chạy lại Docker.
> Nối phần cứng thật: [LEN_SERVER](LEN_SERVER.md); MQTT TLS: [MQTT_TLS](MQTT_TLS.md).

---

## Cách nhanh: chạy cả hệ thống bằng Docker

Nếu có Docker Desktop, cách gọn nhất là chạy toàn bộ stack dev bằng compose (các bước không-Docker ở dưới dùng khi cần debug
từng service):

```bash
bash scripts/setup.sh <IP-LAN>               # lần đầu (Windows: scripts\setup.bat): tạo .env gốc (mật khẩu PostgreSQL ngẫu nhiên,
                                             # DEVICE_SECRET_KEY), backend/.env + agent/.env từ mẫu, sinh chứng chỉ theo IP nếu chưa có,
                                             # rồi docker compose up --build -d
make dev                                     # các lần sau: docker compose up --build --renew-anon-volumes (chạy nổi, xem log)
bash infra/pki/gen_mqtt_certs.sh <IP-LAN>    # khi đổi IP LAN (hoặc make certs IP=<IP-LAN>); CA giữ nguyên
```

| Service | Cổng trên máy | Ghi chú |
|---|---|---|
| `nginx` | 80 (chỉ 301 → https), **443** | Cửa vào chính, tách host: `https://localhost` (cổng khách; cũng `https://<IP>` cho Mobile/thiết bị, và `https://user.localhost`), `https://admin.localhost` (chỉ `/admin/*`), `https://operator.localhost` (chỉ `/operator/*`); gõ sai host → 302 sang host đúng; `/api/agent/` → agent |
| `backend` | 5000 | Publish để dev/attack demo gọi thẳng — **HTTP thường, đừng mở trên LAN lạ** (audit V-07) |
| `frontend` | 3000 | Next dev server (HTTP) — 1 app, 3 cổng `/`, `/admin`, `/operator` |
| `mqtt-broker` | 8883 | mTLS + ACL |
| `postgres` | `127.0.0.1:5433` | Chỉ localhost |
| `agent` | `127.0.0.1:8000` | Trợ lý AI (cần `OPENAI_API_KEY` trong `agent/.env`) |

Trình duyệt phải tin CA nội bộ (`infra/mosquitto/certs/ca.crt`) để mở HTTPS — xem mục "Truy cập ứng dụng" ở Bước 6.

---

## Tổng quan — 4 service cần chạy

```
Terminal 1: PostgreSQL 16         (database, port 5433 nếu chạy bằng Docker / 5432 nếu cài trực tiếp)
Terminal 2: Mosquitto broker      (Gateway ↔ Backend, chỉ mTLS port 8883)
Terminal 3: Backend Express       (API,      port 5000)
Terminal 4: Frontend Next.js      (1 app web :3000 với 3 cổng: khách `/`, Admin `/admin`, Operator `/operator`)
(tuỳ chọn) Agent Python           (Trợ lý AI, port 8000, xem Bước 6c)
(tuỳ chọn) Mobile Flutter         (app khách hàng, xem Bước 7)
```

---

## Bước 1 — Cài phần mềm cần thiết

### 1.1 Node.js (>= 20)

Tải tại: https://nodejs.org → chọn **LTS** → cài mặc định

Kiểm tra sau khi cài:
```powershell
node --version   # v20.x.x trở lên
npm --version    # 10.x.x trở lên
```

### 1.2 PostgreSQL 16

Có hai cách, chọn một:

**Cách A — PostgreSQL trong Docker (khuyến nghị, không cần cài gì thêm ngoài Docker Desktop).** Chỉ chạy service `postgres` của `compose.yaml` (image `postgres:16`, container `iot-postgres`, volume `pg_data`), cổng mở ra máy chủ là `127.0.0.1:5433`. Bước 2 hướng dẫn chi tiết.

**Cách B — Cài PostgreSQL trực tiếp trên Windows.** Tải tại: https://www.postgresql.org/download/windows/ (EDB installer, bản **16**):
- Đặt mật khẩu cho tài khoản superuser `postgres` (nhớ lại để dùng ở Bước 2)
- Port giữ nguyên: **5432**
- Cài xong, PostgreSQL tự chạy như Windows Service

Kiểm tra:
```powershell
psql --version
# psql (PostgreSQL) 16.x
```

Nếu lệnh `psql` không nhận dạng, thêm vào PATH:
```powershell
# Thêm vào PATH (thay 16 bằng version thực tế)
$env:PATH += ";C:\Program Files\PostgreSQL\16\bin"
```

### 1.3 Mosquitto MQTT Broker

Tải tại: https://mosquitto.org/download/ → chọn **Windows** → file `.exe`

Cài mặc định vào: `C:\Program Files\mosquitto\`

Kiểm tra:
```powershell
& "C:\Program Files\mosquitto\mosquitto.exe" --help
```

---

## Bước 2 — Tạo Database PostgreSQL

> **Đã chuyển từ MySQL sang PostgreSQL 16 (2026-10-27).** Dữ liệu cũ **không** được chuyển (reset; dữ liệu demo được seed lại khi backend khởi động). Volume `mysql_data` cũ trong Docker không bị xoá nhưng không còn được dùng.

### Cách A — PostgreSQL trong Docker (khuyến nghị)

Tạo file `.env` ở thư mục gốc (gitignored; `scripts/setup.sh` / `setup.bat` tạo sẵn với mật khẩu ngẫu nhiên), có các biến:

| Biến (file `.env` gốc) | Ý nghĩa |
|---|---|
| `POSTGRES_PASSWORD` | Mật khẩu superuser `postgres` — chỉ dùng để khởi tạo container |
| `POSTGRES_DB` | Tên database (`secure_smart_home_iot`) |
| `POSTGRES_APP_USER` | Role ứng dụng (không phải superuser, ví dụ `secure_smart_home_app`) |
| `POSTGRES_APP_PASSWORD` | Mật khẩu role ứng dụng |

```powershell
cd e:\WorkSpace\secure-smart-home-iot
docker compose up -d postgres
docker compose ps postgres   # đợi trạng thái healthy
```

Lần đầu (volume `pg_data` còn trống), `infra/postgres/init/00_init.sh` (mount vào `/docker-entrypoint-initdb.d`) tự tạo role ứng dụng và chạy `infra/postgres/migrations/001_schema.sql` bằng role đó — **không cần import tay**. Cổng chỉ mở trên `127.0.0.1:5433`.

Kiểm tra bảng đã tạo:
```powershell
docker exec -it iot-postgres psql -U <POSTGRES_APP_USER> -d secure_smart_home_iot -c "\dt"
```

Muốn làm lại từ đầu (xoá sạch dữ liệu DB): `docker compose stop postgres`, rồi `docker compose rm -f postgres` và `docker volume rm <tên-project>_pg_data` (xem tên đúng bằng `docker volume ls`), sau đó `docker compose up -d postgres`. Script khởi tạo chỉ chạy khi volume trống.

### Cách B — PostgreSQL cài trực tiếp (port 5432)

Mở **PowerShell**, kết nối bằng tài khoản `postgres`:

```powershell
psql -U postgres
# Nhập mật khẩu đã đặt lúc cài
```

Sau khi vào shell (`postgres=#`), chạy lần lượt:

```sql
-- Tạo role riêng cho ứng dụng (không phải superuser)
CREATE ROLE secure_smart_home_app LOGIN PASSWORD 'change_me';

-- Tạo database thuộc role đó
CREATE DATABASE secure_smart_home_iot OWNER secure_smart_home_app ENCODING 'UTF8';

-- Kiểm tra
\l
-- phải thấy: secure_smart_home_iot

\q
```

Import schema (baseline PostgreSQL đầy đủ), từ thư mục gốc dự án:

```powershell
cd e:\WorkSpace\secure-smart-home-iot

psql -v ON_ERROR_STOP=1 -U secure_smart_home_app -d secure_smart_home_iot `
     -f infra\postgres\migrations\001_schema.sql
```

Kiểm tra bảng đã tạo:
```powershell
psql -U secure_smart_home_app -d secure_smart_home_iot -c "\dt"
```

Kết quả mong đợi: **30 bảng** (`users`, `customers`, `smart_homes`, `rooms`, `smart_home_members`, `devices`, `sensor_data`,
`telemetry_history`, `device_commands`, `user_behavior_logs`, `automation_rules`, `scheduled_actions`, `agent_requests`,
`camera_snapshots`, `audit_log`, `notifications`, `firmware`, `ota_jobs`, `ai_usage_logs`, …) và view `v_behavior_training`.
Danh sách đầy đủ theo module: [Database](../architecture/DATABASE_REFACTOR_SMARTHOME.md) §1.2.

> `001_schema.sql` là baseline PostgreSQL đầy đủ (đã gộp toàn bộ migration MySQL cũ). Mảng `migrations` trong
> `backend/src/infrastructure/database/migrate.ts` (append-only, 1 câu SQL/entry) hiện có **55 entry**; backend chạy nó mỗi
> lần khởi động (bảng `_migrations` ghi entry đã chạy). DB tạo từ baseline mới thì các entry gặp đối tượng đã tồn tại được ghi
> nhận là đã áp dụng. Seed demo chỉ tạo **tài khoản** khi `SEED_DEMO_DATA` bật — xem "Dữ liệu demo" bên dưới.

---

## Bước 3 — Cấu hình và chạy Mosquitto

### Sinh chứng chỉ cho Broker MQTT (mTLS)

Broker MQTT chỉ nhận MQTT over **mTLS** (FR-12.3, FR-12.4): cả broker lẫn client (backend, gateway) trình chứng chỉ do CA nội bộ ký. Mở **Git Bash** ở thư mục gốc repo, truyền IP LAN của máy này (host trong NVS `cloud/mqtt_uri` của gateway):

```bash
bash infra/pki/gen_mqtt_certs.sh 192.168.1.100
```

Script tạo `infra\mosquitto\certs\` (CA, `ca.crl`, cert broker `server.crt`, cert nginx `web.crt`, 4 cert client của backend trong `clients\`) và chép CA vào `certs\mqtt_ca.crt` của project gateway ESP-IDF. Chỉ cần chạy lại khi đổi IP LAN — CA giữ nguyên nên không phải nạp lại firmware. Mỗi gateway cần thêm chứng chỉ client riêng: `bash infra/pki/gen_mqtt_client.sh <gateway_id>` (2 dòng NVS `cloud/mqtt_cert`, `cloud/mqtt_key` — xem [`LEN_SERVER.md`](LEN_SERVER.md) Bước 3, 5). Chi tiết: [`MQTT_TLS.md`](MQTT_TLS.md).

### Tạo file config cho broker (Gateway ↔ Backend, mTLS port 8883)

Tạo file `infra\mosquitto\broker_local.conf` (đường dẫn tuyệt đối tới `acl` và `certs`; tên file này là bản chạy ngoài Docker, **không** commit):

```powershell
# Tạo thư mục data nếu chưa có
New-Item -ItemType Directory -Force -Path "e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\data"

# Tạo file config broker — chỉ listener mTLS + ACL, không còn cổng plaintext, không cho kết nối ẩn danh
@'
per_listener_settings false
allow_anonymous false
acl_file e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\acl

listener 8883
cafile   e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\certs\ca.crt
certfile e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\certs\server.crt
keyfile  e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\certs\server.key
crlfile  e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\certs\ca.crl
tls_version tlsv1.2
require_certificate true
use_identity_as_username true
use_username_as_clientid true

log_type all
log_dest stdout
persistence true
persistence_location e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\data\
'@ | Out-File -Encoding ascii "e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\broker_local.conf"
```

Nội dung khớp `infra/mosquitto/mosquitto.conf` (bản Docker); đổi `ca.crl` hay `acl` thì khởi động lại broker. Không dùng `allow_anonymous true`: backend và gateway đều phải có chứng chỉ client.

### Mở Terminal 2 — chạy broker (TLS port 8883)

```powershell
& "C:\Program Files\mosquitto\mosquitto.exe" `
    -c "e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\broker_local.conf" `
    -v
```

Output mong đợi:
```
1749383000: mosquitto version 2.x.x starting
1749383000: Opening ipv4 listen socket on port 8883.
1749383000: mosquitto version 2.x.x running
```

> Để **cả hai terminal** này **mở suốt** trong quá trình dùng hệ thống. Đừng đóng.

---

## Bước 4 — Cấu hình và chạy Backend

### Mở Terminal 3 — dành riêng cho Backend

```powershell
cd e:\WorkSpace\secure-smart-home-iot\backend
```

### Tạo file `.env`

Kiểm tra file đã tồn tại chưa:
```powershell
Test-Path .env
```

Nếu chưa có (kết quả `False`), tạo mới:
```powershell
@'
PORT=5000

# Database
DB_HOST=localhost
# 5433 nếu PostgreSQL chạy bằng Docker (cách A); 5432 nếu cài trực tiếp (cách B)
DB_PORT=5433
DB_USER=secure_smart_home_app
# Phải trùng POSTGRES_APP_PASSWORD (cách A) hoặc mật khẩu role đã tạo ở cách B
DB_PASS=change_me
DB_NAME=secure_smart_home_iot

# JWT (phải >= 32 ký tự)
JWT_SECRET=local_dev_secret_key_change_in_production_32chars

# MQTT broker (Gateway → Backend layer) — MQTT over TLS
MQTT_HOST=localhost
MQTT_PORT=8883
MQTT_CA_FILE=../infra/mosquitto/certs/ca.crt
# Thư mục chứng chỉ client của 4 kết nối MQTT (iot-backend-*.crt/.key, do gen_mqtt_certs.sh sinh) — bắt buộc cả khi chạy ngoài Docker
MQTT_CLIENT_CERT_DIR=../infra/mosquitto/certs/clients

# Khoá mã hoá secret thiết bị (FR-12.8): 64 ký tự hex — openssl rand -hex 32. Dev để trống = lưu dạng rõ (có cảnh báo);
# PHẢI trùng DEVICE_SECRET_KEY của .env gốc nếu backend và Docker dùng chung DB
# DEVICE_SECRET_KEY=

# CORS + kiểm Origin của WebSocket camera (web gọi cùng origin qua rewrites nên chủ yếu dùng khi gọi thẳng backend);
# danh sách phân cách bằng dấu phẩy (mặc định dev: https://localhost qua nginx + http://localhost:3000 chạy thẳng next dev)
FRONTEND_URL=https://localhost,http://localhost:3000

# Kênh dịch vụ cho AI Agent (Bước 6c) — để trống = tắt /api/service (503). Chuỗi ngẫu nhiên >= 32 ký tự,
# phải trùng BACKEND_SERVICE_TOKEN trong agent/.env
# SERVICE_API_TOKEN=

# Chỉ dùng cho `npm run seed:dev` (dev đã có admin từ seed demo; production cần mật khẩu ≥ 12 ký tự)
ADMIN_USERNAME=admin
ADMIN_PASSWORD=admin123
'@ | Out-File -Encoding utf8 .env
```

### Biến môi trường V2 (tuỳ chọn)

Tất cả có mặc định an toàn (mẫu đầy đủ: `backend/.env.example`). Chỉ thêm vào `.env` khi cần đổi:

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `MOBILE_JWT_SECRET` | dẫn xuất từ `JWT_SECRET` | Secret ký access token Mobile (≥ 32 ký tự) |
| `ACTIVATION_QR_SECRET` | dẫn xuất từ `JWT_SECRET` | Secret ký payload QR kích hoạt (≥ 32 ký tự) |
| `COOKIE_SECURE` | `true` khi `NODE_ENV=production` | Cờ `Secure` cho cookie phiên. Chạy HTTP local để trống/`false` |
| `DEVICE_SIMULATOR` | `true` khi `NODE_ENV` khác `production` | Bật simulator thiết bị ảo (`is_simulated=1`) |
| `SEED_DEMO_DATA` | `true` khi `NODE_ENV` khác `production` | Seed dữ liệu demo một lần sau migration |
| `ACTIVATION_CODE_TTL_DAYS` | `180` | Hạn Activation Code (ngày) |
| `FIRMWARE_STORAGE_DIR` | `storage/firmware` | Thư mục lưu file firmware upload |
| `TELEMETRY_RETENTION_DAYS` | `8` | Số ngày giữ `sensor_data` (job dọn mỗi giờ) |
| `DEVICE_SECRET_KEY` | để trống (dev: dạng rõ + cảnh báo) | Khoá AES-256-GCM mã hoá `devices.secret_key` (`enc1:…`); 64 hex; bắt buộc ở production; mất khoá = đăng ký lại thiết bị. `setup.sh`/`setup.bat` tự sinh vào `.env` gốc |
| `DEVICE_HMAC_V1` | `false` | `true` = nhận lại chữ ký v1 cũ của telemetry, heartbeat, ack lệnh và sự kiện camera (chỉ để chuyển tiếp; không áp dụng cho Camera ↔ Gateway); mặc định telemetry `401 PROTOCOL_V1_DISABLED`, các loại còn lại bị bỏ |
| `MQTT_CLIENT_CERT_DIR` | `../infra/mosquitto/certs/clients` | Thư mục chứa `iot-backend-{data,commands,heartbeat,camera}.crt/.key` |
| `TRUST_PROXY` | không đặt (không tin `X-Forwarded-For`) | Số hop proxy tin cậy (1–10) hoặc danh sách subnet. Đặt `1` khi backend chạy **chỉ** sau nginx (prod) để lấy đúng IP client cho rate limit/audit. `true` bị bỏ qua (cho phép ai cũng giả IP) |
| `SERVICE_API_TOKEN` | trống = tắt `/api/service` (503) | Token dịch vụ của AI Agent (Bước 6c) |
| `SNAPSHOT_STORAGE_DIR` | `storage/snapshots` | Thư mục lưu ảnh camera (JPEG) |
| `CAMERA_SNAPSHOT_RETENTION_DAYS` | `7` | Số ngày giữ ảnh camera (thêm trần 500 ảnh/camera) |
| `AI_PRICING_SOURCE_URL` | kho giá LiteLLM | Nguồn cho nút "Đồng bộ giá" ở tab AI Usage |

> Không commit `.env`. Production: tắt `DEVICE_SIMULATOR` và `SEED_DEMO_DATA`.

> **Quan trọng:** Khi chạy local, `DB_HOST=localhost` (`DB_PORT=5433` với PostgreSQL trong Docker) và `MQTT_HOST=localhost` với `MQTT_PORT=8883` (Broker MQTT, TLS). `MQTT_HOST` phải nằm trong SAN của cert broker (`localhost` luôn có sẵn).
> Khác với Docker: `DB_HOST=postgres`, `DB_PORT=5432`, `MQTT_HOST=mqtt-broker`, `MQTT_PORT=8883`, `MQTT_CA_FILE=/certs/mqtt-ca.crt` (compose tự đặt).
> Thiếu file CA hoặc chứng chỉ client thì backend dừng ngay khi khởi động với lỗi `[startup] Cannot read … at …` (chạy `gen_mqtt_certs.sh`); chạy ngoài Docker cần `MQTT_CLIENT_CERT_DIR` trỏ đúng thư mục `clients`.

### Cài dependencies

```powershell
npm install
```

Lần đầu sẽ tải khoảng 1–2 phút.

### (Tùy chọn) Seed admin user

`001_schema.sql` không seed tài khoản nào. Ở dev, seed demo của backend (`SEED_DEMO_DATA`, mặc định bật) tạo sẵn admin khi khởi động. Chỉ chạy lệnh dưới khi tắt seed demo hoặc bảng `users` trống — script đọc `ADMIN_USERNAME`/`ADMIN_PASSWORD` trong `.env` (bắt buộc có `ADMIN_PASSWORD`):
```powershell
npm run seed:dev
# [seed] Admin user 'admin' already exists, skipped.
```

### Chạy Backend

```powershell
npm run dev
```

Output mong đợi (thứ tự có thể khác; worker MQTT chạy sau khi server listen):
```
[INFO] ts-node-dev ver. … (using ts-node ver. …, typescript ver. …)
Server is running on port 5000
[mqttData] connected, subscribing to gateway/+/data
```

> **Lần chạy đầu — đọc log backend:** migration V2 và seed chạy ngay lúc khởi động. Tìm dòng `[migrate] FAILED <tên>: …` — nếu có, migration dừng, server vẫn chạy nhưng **seed bị bỏ qua** (sửa lỗi DB rồi khởi động lại). Seed thành công in dòng `[seed] created users=…` (không in mật khẩu). Seed chạy một lần (đánh dấu `seed_demo_v3` trong `_migrations`) và idempotent; DB còn dữ liệu của seed cũ (`seed_demo_v2`) được dọn một lần, in `[seed] removed legacy demo data: …`.

Kiểm tra nhanh backend đang chạy:
```powershell
# Mở tab PowerShell khác
curl http://localhost:5000/api/health
# {"status":"ok","message":"Backend running"}
```

`/api/health` chỉ cho biết tiến trình đang chạy (liveness) — **không** kiểm DB hay MQTT. Xem DB/MQTT ở log: lỗi DB thì có
`[migrate] FAILED …`, lỗi MQTT thì có `[mqttData] error: …` (hoặc `[startup] Cannot read MQTT …` khi thiếu chứng chỉ).

> Để terminal này **mở suốt**. `ts-node-dev` tự restart khi bạn sửa code backend.

---

## Bước 5 — Cấu hình và chạy Frontend (1 app web, 3 cổng)

### Mở Terminal 4 — dành riêng cho Frontend

```powershell
cd e:\WorkSpace\secure-smart-home-iot\frontend
```

### Tạo file `.env.local`

Kiểm tra:
```powershell
Test-Path .env.local
```

Nếu chưa có, tạo mới:
```powershell
@'
BACKEND_URL=http://localhost:5000
# Cổng khách: rewrite /api/agent/* → ${AGENT_URL}/v1/* (Trợ lý AI, Bước 6c); mặc định http://localhost:8000
AGENT_URL=http://localhost:8000
'@ | Out-File -Encoding utf8 .env.local
```

> Xem camera trực tiếp khi chạy `next dev` thẳng: Next rewrites có thể không chuyển tiếp WebSocket, khi đó đặt thêm
> `NEXT_PUBLIC_LIVE_WS_ORIGIN=ws://localhost:5000` và thêm origin web (vd `http://localhost:3000`) vào `FRONTEND_URL` của
> backend — nếu không backend trả 403 Origin.

> `BACKEND_URL` (chỉ gốc URL, không kèm `/api`; mặc định `http://localhost:5000`) được `next.config.ts` của app web dùng cho `rewrites` `/api/:path*` → `${BACKEND_URL}/api/:path*`. Trình duyệt chỉ gọi `/api/*` cùng origin nên cookie đi kèm tự động, không cần CORS. Không còn route `/api/[...path]`. Cũng có thể đặt trực tiếp: `$env:BACKEND_URL="http://192.168.1.10:5000"; npm run dev`. Chi tiết: [`frontend/README.md`](../../frontend/README.md).

### Cài dependencies

```powershell
npm install
```

Lần đầu khoảng 2–3 phút (npm workspaces, cài chung cho cả workspace).

### Chạy Frontend

```powershell
npm run dev
```

Lệnh này khởi động **một** app Next.js (`apps/web`) ở cổng 3000, chứa 3 cổng phân biệt bằng tiền tố đường dẫn:

| Cổng | Địa chỉ (dev) | Role |
|---|---|---|
| Khách hàng | `http://localhost:3000/` (`/login`, `/home`…) | USER (cổng web khách hàng) |
| Admin | `http://localhost:3000/admin/login` | ADMIN |
| Operator | `http://localhost:3000/operator/login` | OPERATOR |

Chạy thẳng `next dev` thì 3 cổng **chung một origin** `localhost:3000` (cách ly origin theo host chỉ có khi qua nginx
Docker, xem Bước 6) — chỉ dùng cho phát triển.

Output mong đợi:
```
  ▲ Next.js 16.2.5
  - Local:        http://localhost:3000
 ✓ Ready in 2.1s
```

> Để terminal này **mở suốt**.

---

## Bước 6 — Kiểm tra toàn bộ hệ thống

### Kiểm tra từng service

```powershell
# Terminal mới — kiểm tra nhanh
Write-Host "=== Kiểm tra services ===" -ForegroundColor Cyan

# PostgreSQL (cổng 5433 nếu chạy bằng Docker, 5432 nếu cài trực tiếp)
$pg = Get-NetTCPConnection -LocalPort 5433,5432 -State Listen -ErrorAction SilentlyContinue
if ($pg) {
    Write-Host "[PostgreSQL] OK — port $($pg[0].LocalPort) đang mở" -ForegroundColor Green
} else {
    Write-Host "[PostgreSQL] FAIL — port 5433/5432 chưa mở" -ForegroundColor Red
}

# Backend
try {
    $r = Invoke-RestMethod -Uri "http://localhost:5000/api/health" -Method Get
    Write-Host "[Backend]   OK — status:$($r.status) (DB/MQTT: xem log backend)" -ForegroundColor Green
} catch {
    Write-Host "[Backend]   FAIL — backend chưa chạy" -ForegroundColor Red
}

# Frontend (1 app, 3 cổng)
foreach ($p in 3000) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:$p" -UseBasicParsing -TimeoutSec 5
        Write-Host "[Frontend :$p]  OK — HTTP $($r.StatusCode)" -ForegroundColor Green
    } catch {
        Write-Host "[Frontend :$p]  FAIL" -ForegroundColor Red
    }
}

# Mosquitto broker (Gateway ↔ Backend)
$mqtt = Get-NetTCPConnection -LocalPort 8883 -ErrorAction SilentlyContinue
if ($mqtt) {
    Write-Host "[Broker MQTT]  OK — port 8883 (TLS) đang mở" -ForegroundColor Green
} else {
    Write-Host "[Broker MQTT]  FAIL — port 8883 (TLS) chưa mở" -ForegroundColor Red
}
```

### Truy cập ứng dụng

Mở trình duyệt:

| Service | URL |
|---|---|
| **Cổng khách hàng** | http://localhost:3000 |
| **Admin console** | http://localhost:3000/admin |
| **Operator console** | http://localhost:3000/operator |

(Chạy bằng Docker có nginx: HTTPS **tách host** — cổng khách `https://localhost` (cũng `https://user.localhost`), Admin `https://admin.localhost` (vào `/` → `/admin/`), Operator `https://operator.localhost`; mở nhầm host thì nginx 302 sang host đúng (vd `https://localhost/admin` → `https://admin.localhost/admin`); cổng 80 chỉ chuyển hướng 301 sang https. Chứng chỉ do CA nội bộ ký nên trình duyệt phải tin `infra/mosquitto/certs/ca.crt`: Windows `certutil -addstore -user Root infra\mosquitto\certs\ca.crt` rồi mở lại trình duyệt; Android cài làm chứng chỉ CA. Trình duyệt coi `*.localhost` là bối cảnh an toàn nên micro của Trợ lý dùng được.)
| **Backend Health** | http://localhost:5000/api/health |

Mỗi cổng chỉ nhận đúng role của nó; đăng nhập nhầm cổng sẽ được hướng dẫn sang cổng đúng. Cookie phiên tách theo cổng (`sh_admin` / `sh_operator` / `sh_user`) nên đăng nhập 3 cổng cùng lúc không ghi đè nhau; qua nginx mỗi host còn có cookie host-only riêng, nên phiên console không bao giờ đi kèm request từ origin cổng khách; nginx ở host console còn ẩn header CORS của backend và trả 403 cho `/api/` có `Origin` khác chính host.

> **Dev: đừng đăng nhập console qua `:3000` trong trình duyệt đang mở cổng khách qua nginx.** Chạy thẳng `http://localhost:3000` thì 3 cổng chung origin `localhost`; cookie `sh_admin`/`sh_operator` (không `Secure` ở dev, host-only theo `localhost`) khi đó cũng được gửi kèm request tới `https://localhost`. nginx đã chặn `/api/dashboard` ở host khách (404) nhưng để giữ đúng mô hình cô lập origin, đăng nhập Admin/Operator qua `https://admin.localhost` / `https://operator.localhost`, hoặc dùng trình duyệt/hồ sơ riêng cho `:3000`. Ngược lại host console không phục vụ `/api/portal|mobile|device`, host khách không phục vụ `/api/dashboard`: lệnh `curl` tới API Admin/Operator qua nginx phải gọi `https://admin.localhost/api/dashboard/...` (kịch bản `tests/security/attack_demo*.sh` đặt `DASH_URL=https://admin.localhost` khi `BACKEND_URL` là nginx).

> **Mở console từ máy khác trong LAN.** Console chỉ phục vụ ở `admin.localhost` / `operator.localhost`; vào `https://<IP LAN>/admin` sẽ bị nginx 302 sang `admin.localhost`, tên này chỉ tự phân giải về 127.0.0.1 trên **chính máy chạy Docker**. Cách dùng: (a) mở console ngay trên máy chạy Docker; hoặc (b) trên máy khác thêm vào file hosts (`C:\Windows\System32\drivers\etc\hosts` hoặc `/etc/hosts`) dòng `<IP LAN> admin.localhost operator.localhost` và cài CA nội bộ (`ca.crt`) làm tin cậy — SAN của `web.crt` đã có hai tên này. Cổng khách, app Mobile và Gateway dùng `https://<IP LAN>` bình thường.

### Dữ liệu demo (seed)

Khi `SEED_DEMO_DATA` bật (mặc định ở môi trường không phải production), backend chỉ seed **tài khoản** — không có nhà, thiết bị, số đo, firmware hay log giả (từ 2026-11-13). Nhà và thiết bị đến từ phần cứng thật: Admin/Operator đăng ký ở trang **Đăng ký Gateway** của console (`/gateways/register`) cho bất kỳ tài khoản khách nào, hoặc dùng công cụ dev `npm run hw:register` (xem [LEN_SERVER](LEN_SERVER.md)). DB đã chạy seed cũ được tự dọn dữ liệu mô phỏng một lần khi backend khởi động (nhà có gateway thật được giữ nguyên).

| Vai trò | Đăng nhập | Mật khẩu | Cổng |
|---|---|---|---|
| Admin | `admin` | `admin123` | `/admin` |
| Operator | `operator01` (và `operator02`) | `operator123` | `/operator` |
| Khách hàng | `user01@smarthome.local` (chủ nhà có phần cứng demo sau khi đăng ký gateway, xem [LEN_SERVER](LEN_SERVER.md)) | `user123` | gốc `/` / Mobile |

Tài khoản khách khác: tự tạo ở cổng khách hàng (http://localhost:3000/register) rồi Admin/Operator đăng ký gateway cho tài khoản đó. Seed không còn tạo mã kích hoạt (Activation Code) — nhà đăng ký từ console đã có chủ ngay.

> Mật khẩu trên chỉ là dữ liệu demo local — không dùng ở production.

---

## Tóm tắt thứ tự khởi động

```
Mỗi lần mở máy muốn chạy hệ thống, làm theo thứ tự này:

[Terminal 2] Mosquitto broker (Gateway ↔ Backend, mTLS port 8883)
  & "C:\Program Files\mosquitto\mosquitto.exe" -c "e:\WorkSpace\secure-smart-home-iot\infra\mosquitto\broker_local.conf" -v

[Terminal 3] Backend
  cd e:\WorkSpace\secure-smart-home-iot\backend
  npm run dev

[Terminal 4] Frontend (1 app :3000, 3 cổng)
  cd e:\WorkSpace\secure-smart-home-iot\frontend
  npm run dev

→ Mở http://localhost:3000 (Khách hàng), /admin (Admin), /operator (Operator)
```

> PostgreSQL cài trực tiếp tự chạy như Windows Service khi khởi động máy; nếu dùng Docker thì chạy `docker compose up -d postgres` trước khi chạy backend. Không cần mở thêm terminal.

---

## Bước 6b — Simulator thiết bị (không cần phần cứng)

Với `DEVICE_SIMULATOR` bật, backend tự mô phỏng các thiết bị `is_simulated=1`: heartbeat 20 s giữ `last_seen` mới (online
trong cửa sổ 90 s), số đo nhiệt/ẩm mỗi 60 s (đi bộ ngẫu nhiên quanh 25–31 °C, 55–75 %), ack lệnh bật/tắt sau 300–900 ms, tiến
độ OTA mỗi 5 s. Thiết bị mô phỏng chỉ sinh ra khi tạo **nhà KIT** bằng API `POST /api/dashboard/smart-homes` (nút tạo nhà KIT
đã gỡ khỏi console bản cơ bản 2026-11-13); seed demo không tạo thiết bị nào. Phần cứng thật đăng ký qua trang **Đăng ký
Gateway** luôn là thiết bị thật (cả 3 tải của Node phòng khách) và simulator không đụng tới.

Giả lập sự cố từ console (đăng nhập Admin/Operator), trong chi tiết thiết bị mô phỏng:
- **Mất điện:** tắt "nguồn" thiết bị (`POST /api/dashboard/simulator/devices/:id/power` `{ "online": false }`) — thiết bị chuyển offline sau khoảng 90 s, khách hàng nhận thông báo "offline". Bật lại để online.
- **Mở cửa:** với cảm biến cửa mô phỏng, bật trạng thái mở (`POST …/simulator/devices/:id/door` `{ "open": true }`) — khách hàng nhận thông báo cửa mở.

Chỉ áp dụng cho thiết bị mô phỏng (thiết bị thật → `409 NOT_SIMULATED`).

---

## Bước 6c — Trợ lý AI giọng nói/chữ (tuỳ chọn, cần OpenAI key)

Nút mic ở web khách hàng (cổng gốc `/`) gửi câu tiếng Việt tới dịch vụ Python `agent/`, agent gọi backend qua `/api/service/agent/**`. Không có agent thì web báo "Trợ lý đang tạm bận", hẹn giờ thủ công vẫn chạy. Gọi OpenAI **tốn phí**.

**Biến cần đặt** (không commit, không dán vào chat):

| File | Biến | Giá trị |
|---|---|---|
| `backend/.env` | `SERVICE_API_TOKEN` | Chuỗi ngẫu nhiên ≥ 32 ký tự |
| `agent/.env` | `OPENAI_API_KEY` | Key OpenAI |
| `agent/.env` | `BACKEND_SERVICE_TOKEN` | **Cùng giá trị** với `SERVICE_API_TOKEN` của backend |
| `agent/.env` | `STT_PROVIDER` | `openai` |
| `agent/.env` | `STT_OPENAI_MODEL` | `gpt-4o-mini-transcribe` |
| `agent/.env` | `BACKEND_URL` | `http://localhost:5000` |
| `agent/.env` | `OPENAI_REASONING_EFFORT` | Mức suy luận của model planner (gpt-5-mini): `low` (mặc định, nhanh), `none`/`minimal`/`medium`/`high`; `default` = không gửi tham số, dùng mặc định của model (chậm hơn). Không đặt thì dùng `low` |

**Hành vi (từ 2026-11-15):** câu nói/gõ **rõ** ("bật đèn phòng khách", "8h tối tắt quạt") thì Trợ lý **làm ngay** hoặc **tự hẹn giờ** rồi báo kết quả, không cần bấm xác nhận; câu chưa rõ (nhà có nhiều đèn mà chỉ nói "bật đèn", thiếu động từ, phủ định "đừng tắt đèn", câu hỏi "bật đèn được không", điều kiện "nếu trời tối thì bật đèn", giờ mơ hồ "8h bật đèn" không nói sáng hay tối) thì Trợ lý hỏi lại hoặc hiện thẻ "Cần xác nhận". Luật chi tiết: [API](../API_DESIGN.md) §5.1 "Trợ lý AI".

**Đo thời gian phản hồi:** mỗi request, agent ghi **một** dòng log INFO có thời gian từng chặng (chỉ số đo, không có nội dung câu nói), dạng `Trợ lý <8 ký tự đầu request_id>: kênh=voice|text context=…ms stt=…ms planner=…ms backend=…ms tổng=…ms kết quả=…` (chặng không chạy tới ghi `-`). Dùng để so sánh các mức `OPENAI_REASONING_EFFORT`: đổi giá trị trong `agent/.env`, restart agent, thử cùng một câu và đọc dòng log.

> Ai đã có `agent/.env` tạo từ mẫu cũ (`setup.sh` chỉ tạo khi chưa có) phải tự đổi `STT_PROVIDER` / `STT_OPENAI_MODEL` theo bảng trên; đối chiếu với `agent/.env.example`. Đổi `SERVICE_API_TOKEN` thì restart backend.

**Chạy local (Windows)** — terminal riêng, venv tạo bằng `make agent-venv` (hoặc xem `agent/README.md`):

```powershell
cd e:\WorkSpace\secure-smart-home-iot\agent
.venv\Scripts\python -m uvicorn smarthome_agent.main:app --app-dir src --port 8000

# Terminal khác — 3 cờ phải đều true
curl http://localhost:8000/health
# {"status":"ok","llm_configured":true,"stt_ready":true,"backend_configured":true}
```

Mở web `http://localhost:3000` (dùng `localhost` để trình duyệt cho phép micro; Next rewrite `/api/agent/*` → `localhost:8000`). Đăng nhập tài khoản khách hàng, bấm nút mic ở header, nói hoặc gõ "8h tối bật đèn". Nút mic không chạy được trên `http://<IP-LAN>` vì trình duyệt chỉ cho micro ở HTTPS hoặc `localhost`.

**Chạy bằng Docker:** `docker compose up -d --build` có service `agent`; vào web qua nginx `https://localhost` (host khách; nginx chuyển `/api/agent/` → `agent:8000`; agent lỗi chỉ làm tính năng này trả 502).

**Đánh giá chất lượng câu lệnh** (cần key, tốn phí, không chạy trong CI):

```powershell
cd e:\WorkSpace\secure-smart-home-iot\agent
.venv\Scripts\python eval/run_eval.py
```

---

## Bước 7 — Chạy Mobile (Flutter, tuỳ chọn)

```powershell
cd e:\WorkSpace\secure-smart-home-iot\mobile
flutter pub get

# Gọi backend thật — thay <LAN-IP> bằng IP máy chạy backend
flutter run --dart-define=API_BASE_URL=http://<LAN-IP>:5000

# Có Trợ lý AI (Bước 6c) / chạy như production: đi qua nginx HTTPS cổng 443 của Docker — origin không kèm cổng :5000.
# Cert của nginx do CA nội bộ ký nên app phải nạp CA: API_CA_PEM_BASE64 = base64 của infra/mosquitto/certs/ca.crt
# (mobile/lib/core/config/trusted_ca_io.dart; không tắt kiểm chứng TLS)
flutter run --dart-define=API_BASE_URL=https://<LAN-IP> --dart-define=API_CA_PEM_BASE64=<base64 của ca.crt>

# Hoặc chạy hoàn toàn bằng dữ liệu giả, không cần backend (Trợ lý trả lời bằng dữ liệu giả;
# tài khoản user01@smarthome.local có đúng nhà demo như trên web: "Nhà của Nguyễn Hoàng Đạt" với Phòng khách + Camera)
flutter run --dart-define=USE_MOCK=true
```

- Android emulator: mặc định `API_BASE_URL=http://10.0.2.2:5000` (alias tới localhost của máy host), không cần truyền.
- Thiết bị thật: điện thoại và máy chạy backend cùng mạng LAN; dùng IP LAN của máy, không dùng `localhost`.
- Đăng nhập bằng **email hoặc mã người dùng** (dạng `ten#1234`) của tài khoản khách hàng ở bảng seed (ví dụ `user01@smarthome.local` / `user123`). Màn "Quên mật khẩu?" giống web (chưa tự đặt lại được). Realtime qua WebSocket `/api/mobile/ws`.
- **Trợ lý AI** (nút mic giữa thanh điều hướng): Mobile gọi agent tại `AGENT_BASE_URL`, mặc định `<API_BASE_URL>/api/agent`. nginx (chỉ HTTPS 443; cổng 80 chỉ 301 sang https) (`docker compose up`) chuyển `/api/agent/` sang agent ở host khách (`https://localhost`, `https://<IP>`): có `Authorization: Bearer …` (Mobile) thì bỏ Cookie; không Bearer (web) thì chỉ chuyển cookie `sh_user`; không có credential nào thì agent trả 401 `NO_TOKEN`; host console (`admin.localhost`, `operator.localhost`) trả 404; gọi thẳng backend `:5000` thì Trợ lý báo "chưa sẵn sàng trên máy chủ này". Muốn dùng Trợ lý khi chạy backend `:5000` + agent trên máy (Bước 6c): máy ảo Android thêm `--dart-define=AGENT_BASE_URL=http://10.0.2.2:8000/v1` (gọi thẳng agent dev). Cần `OPENAI_API_KEY` ở `agent/.env`, nếu không agent báo chưa bật.
- **Micro:** lần đầu giữ nút mic app xin quyền ghi âm (Android `RECORD_AUDIO`, iOS `NSMicrophoneUsageDescription`). Âm thanh ghi tối đa 30 giây, giữ trong RAM, gửi agent rồi bỏ, không lưu file. Cách dùng: giữ nút mic để nói, thả tay để gửi, kéo ngón tay ra xa rồi thả để huỷ; chạm nhanh chỉ mở Trợ lý. Lần đầu hộp thoại quyền làm tay nhả ra thì giữ lại lần nữa.
- **Camera xem trực tiếp:** chi tiết thiết bị camera có khung "Xem trực tiếp" (WebSocket `/api/mobile/cameras/:id/live`); cần camera thật đã gán Gateway (camera mô phỏng báo không hỗ trợ). Trang chủ có mục **Camera** (ảnh mới nhất + nút "Xem trực tiếp" mở thẳng và tự phát). Ở chế độ dữ liệu giả (`USE_MOCK=true`) camera là camera giả: có vài ảnh chụp mẫu và "Xem trực tiếp" phát hình mô phỏng (~5 hình/giây), không phải hình từ camera thật.
- Kiểm tra: `flutter analyze && dart run tool/check_architecture.dart && flutter test` (229 test).

---

## Xử lý lỗi thường gặp

### Lỗi: `ECONNREFUSED 127.0.0.1:5433` (hoặc `:5432`)

Backend không kết nối được PostgreSQL. Kiểm tra `DB_PORT` khớp cách chạy (5433 = Docker, 5432 = cài trực tiếp).

```powershell
# Docker: container đã chạy và healthy chưa?
docker compose ps postgres
# Nếu chưa chạy
docker compose up -d postgres

# Cài trực tiếp: service đang chạy chưa?
Get-Service -Name "postgresql*"
# Status phải là "Running"; nếu Stopped thì
Start-Service -Name "postgresql-x64-16"   # tên service có thể khác, kiểm tra ở trên
```

### Lỗi: `password authentication failed for user "secure_smart_home_app"` (SQLSTATE `28P01`)

Sai username hoặc password trong `.env` (`DB_USER` / `DB_PASS`).

```powershell
# Docker
docker exec -it iot-postgres psql -U <POSTGRES_APP_USER> -d secure_smart_home_iot -c "SELECT 1;"

# Cài trực tiếp
psql -U secure_smart_home_app -d secure_smart_home_iot -c "SELECT 1;"
```

Nếu lỗi, đặt lại mật khẩu role (cách B; kết nối bằng `postgres`):
```sql
-- psql -U postgres
ALTER ROLE secure_smart_home_app WITH PASSWORD 'change_me';
\q
```
Với Docker: mật khẩu role ứng dụng được đặt **một lần** lúc khởi tạo volume. Đổi `POSTGRES_APP_PASSWORD` trong `.env` sau đó không có tác dụng — dùng `ALTER ROLE` trong container, hoặc tạo lại volume `pg_data` (mất dữ liệu).

### Lỗi: `JWT_SECRET must be at least 32 characters`

Backend crash do JWT_SECRET trong `.env` quá ngắn. Sửa:
```
JWT_SECRET=local_dev_secret_key_change_in_production_32chars
```
Phải đủ **32 ký tự trở lên**.

### Lỗi: `Cannot connect to MQTT broker`

Mosquitto chưa chạy hoặc sai port.

```powershell
# Kiểm tra port 8883 (broker, TLS) có mở không
Get-NetTCPConnection -LocalPort 8883 -ErrorAction SilentlyContinue
# Nếu không thấy gì → Mosquitto chưa chạy → chạy lại Terminal 2
```

Port mở nhưng backend log `[mqttData] error: ...` → lỗi TLS/chứng chỉ. Kiểm tra bằng Git Bash: `bash tests/security/check_mqtt_tls.sh localhost 8883` (6 phép thử mTLS; cần cert client backend). Kiểm ACL của broker chạy trong Docker: `bash tests/security/check_mqtt_acl.sh <gateway_id>`.

| Lỗi backend | Nguyên nhân | Cách sửa |
|---|---|---|
| `self-signed certificate in certificate chain` | `MQTT_CA_FILE` trỏ tới CA khác CA đã ký cert broker | Trỏ về `infra/mosquitto/certs/ca.crt` hiện tại; khởi động lại broker sau khi sinh cert |
| `Hostname/IP does not match certificate's altnames` | `MQTT_HOST` không có trong SAN của cert | Chạy lại `gen_mqtt_certs.sh` kèm host đó, hoặc dùng `localhost` |
| `alert certificate required` / `bad certificate` / `Cannot read … clients/…` | Thiếu hoặc sai chứng chỉ client của backend (`MQTT_CLIENT_CERT_DIR`) | Chạy `gen_mqtt_certs.sh <IP>`; đặt `MQTT_CLIENT_CERT_DIR=../infra/mosquitto/certs/clients` |
| `connect ECONNREFUSED ...:1884` | `.env` cũ còn `MQTT_PORT=1884` (cổng plaintext đã bỏ) | `MQTT_PORT=8883` |

### Lỗi Frontend: `Failed to fetch` / API trả về 500

Frontend không gọi được Backend.

Kiểm tra file `frontend/.env.local`:
```
BACKEND_URL=http://localhost:5000
```
Sau khi sửa `.env.local`, cần **restart** `npm run dev` của frontend (Next.js không hot-reload env).

### Lỗi: `Port 3000 already in use`

```powershell
# Tìm process đang dùng cổng 3000
Get-NetTCPConnection -LocalPort 3000 | Select-Object OwningProcess
# Lấy PID rồi kill
Stop-Process -Id <PID> -Force
```

### Lỗi: `relation "..." does not exist` (SQLSTATE `42P01`)

Schema chưa được áp. Với Docker, `infra/postgres/init/00_init.sh` chỉ chạy khi volume `pg_data` còn trống — nếu volume đã tồn tại mà thiếu bảng, hãy tạo lại volume (mất dữ liệu) hoặc áp tay như cách B. Áp tay:
```powershell
cd e:\WorkSpace\secure-smart-home-iot
psql -v ON_ERROR_STOP=1 -U secure_smart_home_app -d secure_smart_home_iot `
     -f infra\postgres\migrations\001_schema.sql
```
(Với Docker, thêm `-h 127.0.0.1 -p 5433` nếu có `psql` trên máy, hoặc dùng `docker exec -i iot-postgres psql … < file`.)

---

## Lệnh hữu ích trong quá trình phát triển

Với PostgreSQL trong Docker, thêm tiền tố `docker exec -it iot-postgres` trước `psql` và dùng `<POSTGRES_APP_USER>`; với bản cài trực tiếp, dùng `psql` như dưới (tự hỏi mật khẩu).

```powershell
# Xem dữ liệu sensor mới nhất trong DB
psql -U secure_smart_home_app -d secure_smart_home_iot `
     -c "SELECT * FROM sensor_data ORDER BY received_at DESC LIMIT 5;"

# Xem audit log
psql -U secure_smart_home_app -d secure_smart_home_iot `
     -c "SELECT event_type, ip_address, details, created_at FROM audit_log ORDER BY created_at DESC LIMIT 10;"

# Xem trạng thái thiết bị
psql -U secure_smart_home_app -d secure_smart_home_iot `
     -c "SELECT device_id, device_type, status, fail_count, last_seen FROM devices;"

# Reset fail_count và mở khoá thiết bị bằng SQL (thay cho nút Khoá/Mở khoá ở chi tiết thiết bị trên console)
psql -U secure_smart_home_app -d secure_smart_home_iot `
     -c "UPDATE devices SET status='active', fail_count=0 WHERE device_id='gw-s3-demo-01';"

# Đặt lại bộ đếm chống phát lại sau khi nạp lại NVS thiết bị (hoặc đăng ký lại trên console — tự đặt lại)
psql -U secure_smart_home_app -d secure_smart_home_iot `
     -c "UPDATE devices SET last_ctr=NULL WHERE device_id IN ('gw-s3-demo-01','node-living-01');"

# Lịch hẹn giờ sắp chạy và kết quả gần đây
psql -U secure_smart_home_app -d secure_smart_home_iot `
     -c "SELECT id, device_id, action, run_at, status, origin, error_code FROM scheduled_actions ORDER BY run_at DESC LIMIT 10;"
```
