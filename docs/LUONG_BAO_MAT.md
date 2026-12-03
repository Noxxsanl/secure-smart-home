# Luồng bảo mật — Hệ thống nhà thông minh an toàn dựa trên IoT

> Mô tả **các luồng bảo mật đang chạy trong code** (nhánh `develop`, 2026-11-22). Đọc từ trên xuống: mục 1 là bức tranh một trang, mỗi mục sau là một luồng, mở đầu bằng sơ đồ đơn giản rồi mới tới chi tiết. Dòng **Code:** ở cuối mỗi mục chỉ nơi hiện thực.
> Đánh giá lỗ hổng và kế hoạch khắc phục: [`reviews/SECURITY_AUDIT_2026-11-22.md`](reviews/SECURITY_AUDIT_2026-11-22.md). Sơ đồ kiến trúc chung: [`SO_DO_KIEN_TRUC.md`](SO_DO_KIEN_TRUC.md). Giải thích thuật ngữ (HMAC, mTLS, CRL, JWT, IDOR…): [`THUAT_NGU_BAO_MAT.md`](THUAT_NGU_BAO_MAT.md).

## Mục lục

1. [Bức tranh một trang](#1-bức-tranh-một-trang)
2. [Danh tính và khoá: ai giữ gì](#2-danh-tính-và-khoá-ai-giữ-gì)
3. [Luồng 1 — Gửi số đo: Node → Server](#3-luồng-1--gửi-số-đo-node--server)
4. [Luồng 2 — Điều khiển thiết bị: Người dùng → Đèn/Quạt](#4-luồng-2--điều-khiển-thiết-bị-người-dùng--đènquạt)
5. [Luồng 3 — Heartbeat Gateway](#5-luồng-3--heartbeat-gateway)
6. [Luồng 4 — Camera: ảnh chụp và xem trực tiếp](#6-luồng-4--camera-ảnh-chụp-và-xem-trực-tiếp)
7. [Luồng 5 — Đăng nhập người dùng](#7-luồng-5--đăng-nhập-người-dùng)
8. [Luồng 6 — Phân quyền mỗi request (RBAC 2 tầng)](#8-luồng-6--phân-quyền-mỗi-request-rbac-2-tầng)
9. [Luồng 7 — Kích hoạt nhà bằng mã/QR](#9-luồng-7--kích-hoạt-nhà-bằng-mãqr)
10. [Luồng 8 — Trợ lý AI](#10-luồng-8--trợ-lý-ai)
11. [Luồng 9 — Đường vào hệ thống (nginx, cổng mạng)](#11-luồng-9--đường-vào-hệ-thống-nginx-cổng-mạng)
12. [Giám sát: phát hiện và phản ứng](#12-giám-sát-phát-hiện-và-phản-ứng)
13. [Tổng hợp: tấn công nào bị chặn ở đâu](#13-tổng-hợp-tấn-công-nào-bị-chặn-ở-đâu)
14. [Giới hạn hiện tại](#14-giới-hạn-hiện-tại)

---

## 1. Bức tranh một trang

### 1.1 Mỗi chặng được bảo vệ bằng gì

```mermaid
flowchart LR
  NODE["Node cảm biến"] -->|"ESP-NOW<br/>CCMP + chữ ký Node"| GW["Gateway"]
  CAM["Camera"] -->|"WiFi WPA2 riêng<br/>chữ ký Camera"| GW
  GW -->|"MQTT TLS 2 chiều<br/>+ chữ ký Gateway"| MQ["MQTT Broker"]
  GW -->|"HTTPS<br/>+ chữ ký Gateway"| NG["nginx"]
  MQ -->|"mTLS"| BE["Backend"]
  NG --> BE
  WEB["Web"] -->|"HTTPS + cookie"| NG
  APP["App Mobile"] -->|"HTTPS + Bearer"| NG
  BE --> DB[("PostgreSQL<br/>secret mã hoá")]
```

| Chặng | Mã hoá đường truyền | Xác thực bên gửi | Chống phát lại |
|---|---|---|---|
| Node → Gateway | ESP-NOW CCMP, khoá LMK riêng từng Node | Chữ ký HMAC của Node (Gateway không giữ khoá này) | Bộ đếm `ctr` tăng ngặt |
| Camera → Gateway | WPA2 của mạng WiFi riêng do Gateway phát | Chữ ký HMAC của Camera | Bộ đếm `ctr` + ±300 s |
| Gateway → Broker | TLS 1.2+, cả hai bên trình chứng chỉ (mTLS) | Chứng chỉ client (tên = mã gateway) + chữ ký HMAC của Gateway | `ctr` (số đo, heartbeat), `command_id` dùng 1 lần (ack) |
| Gateway → nginx | HTTPS, Gateway kiểm chứng chỉ server bằng CA nhúng | Chữ ký HMAC của Gateway (có `sha256` ảnh) | ±300 s + giới hạn tốc độ |
| Server → Gateway (lệnh) | Qua MQTT TLS ở trên | Chữ ký HMAC bằng secret Gateway | ±300 s + nhớ `command_id` đã thấy |
| Web/App → Server | HTTPS (cổng 80 chỉ chuyển hướng sang 443) | Cookie phiên (web) / access token (app) | Token có hạn, thu hồi được |
| Backend → Database | Mạng nội bộ Docker, DB chỉ nghe `127.0.0.1` | Tài khoản DB riêng, không phải superuser | — |

### 1.2 Năm nguyên tắc xuyên suốt

1. **Mỗi thiết bị một danh tính riêng** — một secret 32 byte và (với Gateway) một chứng chỉ riêng; mất một thiết bị không ảnh hưởng nhà khác.
2. **Hai lớp độc lập** — TLS bảo vệ *đường truyền*, chữ ký HMAC bảo vệ *bản thân dữ liệu* qua mọi chặng. Mất một lớp chưa mất tất cả.
3. **Không tin chặng giữa** — Node ký đầu-cuối tới Server; Gateway chỉ chuyển tiếp, không sửa được số đo.
4. **Server quyết định quyền** — giao diện chỉ ẩn/hiện nút; mọi request đều kiểm lại ở backend.
5. **Mọi lần thử đều để lại dấu vết** — lỗi xác thực, phát lại, vượt quyền đều ghi vào nhật ký (Log Center).

---

## 2. Danh tính và khoá: ai giữ gì

| Khoá / danh tính | Sinh ở đâu | Ai giữ | Dùng để | Thu hồi / thay |
|---|---|---|---|---|
| Secret Node (32 byte) | Backend, lúc đăng ký thiết bị | Node + Backend | Node ký số đo | `npm run hw:rotate` / đăng ký lại |
| Secret Gateway (32 byte) | Backend | Gateway + Backend | Ký số đo lớp ngoài, heartbeat, ack, ảnh; Server ký lệnh xuống | như trên |
| Secret Camera | Backend | Camera + Gateway | Camera ↔ Gateway (Backend không tham gia) | như trên |
| LMK ESP-NOW (16 byte) | Lúc ghép nối | Node/Camera + Gateway | Mã hoá khung ESP-NOW | nạp lại NVS |
| Chứng chỉ client MQTT | CA nội bộ (`infra/pki/gen_mqtt_client.sh`) | Gateway (khoá riêng trong NVS) | Đăng nhập Broker (mTLS) | `gen_mqtt_client.sh --revoke` → CRL |
| 4 chứng chỉ client backend | CA nội bộ (`gen_mqtt_certs.sh`) | Backend | 4 kết nối MQTT tách quyền | như trên |
| CA nội bộ | `gen_mqtt_certs.sh` | Máy quản trị (`ca.key` không mount vào container nào) | Ký mọi chứng chỉ | — |
| `JWT_SECRET` (≥ 32 ký tự) | Người triển khai | Backend | Ký cookie phiên | đổi biến → mọi phiên hết hiệu lực |
| `DEVICE_SECRET_KEY` (32 byte) | Người triển khai | Backend | Mã hoá AES-256-GCM cột `devices.secret_key` | mất khoá = đăng ký lại thiết bị |
| `SERVICE_API_TOKEN` (≥ 32 ký tự) | Người triển khai | Backend + AI Agent | Kênh nội bộ `/api/service` | đổi biến ở 2 nơi |

Quy tắc: secret thiết bị chỉ trả **một lần** lúc tạo, không hiện trên Dashboard, không ghi log ở bất kỳ tầng nào; trong DB chỉ lưu bản mã. Mật khẩu người dùng lưu bcrypt; refresh token và mã kích hoạt chỉ lưu SHA-256.

**Code:** `backend/src/shared/crypto.ts`, `modules/devices/domain/secret-box.ts`, `modules/devices/infrastructure/device-secret.repository.ts`, `infra/pki/`, `backend/src/scripts/rotate-secrets.ts`

---

## 3. Luồng 1 — Gửi số đo: Node → Server

### 3.1 Đơn giản

```mermaid
flowchart LR
  N["Node<br/>ký bằng secret Node"] -->|"ESP-NOW mã hoá"| G["Gateway<br/>kiểm MAC, ctr<br/>ký thêm lớp ngoài"]
  G -->|"MQTT mTLS<br/>gateway/GW/data"| B["Broker<br/>kiểm chứng chỉ + ACL"]
  B --> S["Backend<br/>kiểm 2 chữ ký + ctr"]
  S --> D[("sensor_data")]
```

Một gói số đo mang **hai chữ ký lồng nhau**:

| Lớp | Ai ký | Chuỗi được ký | Ý nghĩa |
|---|---|---|---|
| Trong | Node (secret Node) | `v2\|sn\|<sensor_id>\|<ts>\|<ctr>\|<sha256(data_raw)>` | Cam kết đúng nội dung số đo + bộ đếm |
| Ngoài | Gateway (secret Gateway) | `v2\|gw\|<gateway_id>\|<ts>\|<gateway_ip>\|<sensor_id>\|<ctr>\|<chữ ký Node>` | Gateway "bảo lãnh" đúng gói đó |

`data_raw` là chuỗi JSON Node đã ký, được chuyển **nguyên văn** — sửa một ký tự là sai chữ ký. `ctr` ≈ thời gian Unix tính bằng mili giây, tăng ngặt, lưu sàn trong NVS nên khởi động lại không lùi.

### 3.2 Chi tiết

```mermaid
sequenceDiagram
  participant N as Node
  participant G as Gateway
  participant B as Broker
  participant S as Backend
  N->>N: đo, dựng data_raw, ctr = sm_counter_next()
  N->>N: sn_hmac = HMAC(secret Node, "v2|sn|…")
  N->>G: khung TELEMETRY_V2 (ESP-NOW, CCMP/LMK)
  G->>G: MAC nguồn đúng peer? ts ±300 s? ctr > ctr cuối?
  G->>G: gw_hmac = HMAC(secret GW, "v2|gw|…|sn_hmac")
  G->>B: PUBLISH gateway/GW/data (TLS, chứng chỉ GW)
  B->>B: CN chứng chỉ = GW? ACL cho ghi gateway/GW/data?
  B->>S: chuyển gói (kết nối iot-backend-data)
  S->>S: ① gateway_id trong gói = GW trên topic
  S->>S: ② chữ ký Gateway  ③ chữ ký Node
  S->>S: ④ đúng loại, Node thuộc Gateway này
  S->>S: ⑤ ctr > last_ctr (UPDATE nguyên tử)
  S->>S: ⑥ thiết bị đang active → lưu
```

| Bước kiểm ở Backend | Sai thì | Ghi nhật ký |
|---|---|---|
| ① `gateway_id` ≠ topic | 401 `TOPIC_MISMATCH` | `GATEWAY_AUTH_FAIL` |
| Gói dạng v1 cũ (khi `DEVICE_HMAC_V1=false`) | 401 `PROTOCOL_V1_DISABLED` | cảnh báo 10 phút/lần |
| `ts` lệch quá ±300 s | 401 `TIMESTAMP_EXPIRED` | `REPLAY_ATTACK` |
| ② Chữ ký Gateway sai | 401 `GATEWAY_AUTH_FAIL` | `GATEWAY_AUTH_FAIL` (+1 lần sai) |
| ③ Chữ ký Node sai | 401 `SENSOR_AUTH_FAIL` | `SENSOR_AUTH_FAIL` (+1 lần sai nếu Node thuộc Gateway này) |
| ④ Node không thuộc Gateway | 403 `SENSOR_GATEWAY_MISMATCH` | `SENSOR_GATEWAY_MISMATCH` |
| ⑤ `ctr` không tăng | 401 `REPLAYED` | `REPLAY_ATTACK` |
| ⑥ Thiết bị bị khoá / chưa kích hoạt | bỏ gói (MQTT) / 403 (HTTP) | — |

**Khoá thiết bị tự động:** sai chữ ký 5 lần → `status = blocked`, ghi `DEVICE_BLOCKED`. Chỉ tính lỗi tới qua MQTT, vì người gửi đã qua mTLS nên lỗi đó quy được cho đúng gateway. Trên đường HTTP dự phòng, ai cũng POST được, nên lỗi chữ ký **không** khoá thiết bị (tránh việc kẻ xấu gửi 5 gói rác để khoá gateway nhà khác); thay vào đó giới hạn 20 lần sai / 15 phút theo cặp `IP + gateway_id`.

**Đường dự phòng HTTP** `POST /api/device/data` (qua nginx HTTPS) dùng **cùng một hàm xác thực** với đường MQTT, trừ bước ① (không có topic).

**Code:** Node `firmware/esp32_s3_firmware_node/components/services/src/node_telemetry.c`; Gateway `…/08_lvgl_Porting/components/services/src/gw_espnow.c`, `gw_envelope.c`; chữ ký dùng chung `firmware/common/security_manager/`; Backend `modules/telemetry/domain/ingest-auth.ts`, `modules/devices/domain/signature-v2.ts`, `modules/telemetry/features/ingest-mqtt/`, `ingest-http/`

---

## 4. Luồng 2 — Điều khiển thiết bị: Người dùng → Đèn/Quạt

### 4.1 Đơn giản

```mermaid
flowchart LR
  U["Người dùng<br/>bấm Bật đèn"] -->|"HTTPS + phiên"| S["Backend<br/>kiểm quyền<br/>ký lệnh"]
  S -->|"MQTT mTLS"| G["Gateway<br/>kiểm chữ ký + ts<br/>chống lặp"]
  G -->|"ESP-NOW mã hoá"| N["Node<br/>đóng relay"]
  N -->|"ack"| G
  G -->|"ack có chữ ký"| S
  S -->|"WebSocket"| U
```

### 4.2 Chi tiết

```mermaid
sequenceDiagram
  participant U as App / Web
  participant S as Backend
  participant B as Broker
  participant G as Gateway
  participant N as Node
  U->>S: POST /devices/42/commands {action:"turn_on"}
  S->>S: phiên hợp lệ? là thành viên nhà? vai trò có control_device?
  S->>S: thiết bị active, online, nhà không tạm ngưng?
  S->>S: hmac = HMAC(secret GW, "<command_id>:<device>:<action>:<ts>")
  S->>B: home/H/gateway/GW/device/D/command (kết nối iot-backend-commands)
  B->>G: chỉ Gateway GW đọc được topic này (ACL)
  G->>G: chữ ký đúng? ts ±300 s? command_id chưa thấy?
  G->>N: CMD (ESP-NOW)
  N-->>G: CMD_ACK
  G->>B: …/command/ack, ký "v2|ack|GW|D|command_id|ok|power|ts"
  B->>S: (kết nối iot-backend-commands)
  S->>S: command_id đang chờ? chữ ký ack đúng? → cập nhật trạng thái
  S-->>U: 200 + đẩy device_state qua WebSocket
```

| Lớp chặn | Chặn được gì |
|---|---|
| Phiên + RBAC (mục 8) | Người ngoài nhà (404), VIEWER bấm điều khiển (403), GUEST bấm thiết bị không được giao (404) |
| Giới hạn 60 lệnh/phút/IP | Spam lệnh |
| ACL Broker | Gateway nhà khác hay client lạ không đọc/ghi được topic lệnh của nhà này |
| Chữ ký lệnh + ±300 s + nhớ `command_id` | Lệnh giả, lệnh bị sửa (đổi `turn_on` → `turn_off`), phát lại lệnh cũ |
| Chữ ký ack + `command_id` dùng 1 lần | Ack giả ("đã bật" trong khi chưa bật), ack của Node khác |

Tham số nằm trong `action` (`set_temp_24`, `set_pos_50`) nên cũng được ký. Không ack trong 5 s (lệnh học mã IR: 15 s) → 504, ghi `DEVICE_COMMAND_FAILED`.

**Code:** `modules/control/features/send-device-command/`, `modules/control/features/command-ack/`, `modules/devices/domain/device-access.ts`, `modules/devices/domain/gateway-signer.ts`; Gateway `gw_mqtt.c` (`parse_signed_cmd`, `ts_fresh`, `seen_before`), `gw_app.c`

---

## 5. Luồng 3 — Heartbeat Gateway

Gateway gửi heartbeat định kỳ lên `home/<H>/gateway/<GW>/heartbeat`, ký `v2|hb|<GW>|<ts>|<ctr>|<sha256(body_raw)>` bằng secret Gateway. Backend:

1. kiểm chữ ký **trước** khi đọc nội dung (`body_raw` chỉ được parse sau khi chữ ký đúng);
2. kiểm `ctr` tăng ngặt trên dòng của Gateway (chống phát lại heartbeat để "giả sống");
3. kiểm `home_id` trên topic đúng là nhà của Gateway;
4. phát hiện **gateway bị nhân bản** (hai board dùng chung chứng chỉ + secret): trong 10 phút uptime lùi ≥ 2 lần, IP đổi qua lại ≥ 3 lần, hoặc ≥ 3 heartbeat đúng chữ ký nhưng `ctr` không tăng → cảnh báo `GATEWAY_DUPLICATE_SUSPECTED` (mức warning, tối đa 1 lần/giờ — là dấu hiệu nghi, không phải bằng chứng).

**Code:** `modules/devices/features/gateway-heartbeat/`, `modules/devices/domain/heartbeat.ts`, `gateway-clone-detector.ts`

---

## 6. Luồng 4 — Camera: ảnh chụp và xem trực tiếp

### 6.1 Ảnh chụp (có chuyển động hoặc người dùng bấm chụp)

```mermaid
flowchart LR
  C["Camera"] -->|"HTTP trên WiFi riêng của Gateway<br/>chữ ký Camera + ctr"| G["Gateway<br/>chỉ nhận trên WiFi riêng<br/>kiểm chữ ký + ctr"]
  G -->|"HTTPS<br/>chữ ký Gateway có sha256 ảnh"| S["Backend<br/>kiểm chữ ký<br/>camera thuộc Gateway"]
  S --> F[("Ảnh trên đĩa<br/>+ camera_snapshots")]
```

| Chặng | Chuỗi ký | Kiểm thêm |
|---|---|---|
| Camera → Gateway | `v2\|cam-up\|<cam_id>\|<ts>\|<ctr>\|<trigger>\|<command_id>` (secret Camera) | Kết nối phải tới đúng IP của WiFi riêng (không nhận từ mạng nhà); `ctr` tăng; chỉ JPEG ≤ giới hạn |
| Gateway → Backend | `<GW>:<ts>:<cam_id>:<trigger>:<command_id>:<sha256(ảnh)>` (secret Gateway) | Ảnh ≤ 200 KB; camera thuộc đúng Gateway và đang active |

Người dùng xem ảnh qua `/snapshots/:id/image` — backend kiểm quyền với **camera chứa ảnh** (mục 8), không phải với id ảnh.

### 6.2 Xem trực tiếp

```mermaid
sequenceDiagram
  participant U as Web / App
  participant S as Backend
  participant G as Gateway
  participant C as Camera
  U->>S: mở WebSocket /cameras/:id/live
  Note over U,S: Web: cookie + kiểm Origin (chống CSWSH)<br/>App: khung đầu tiên mang access token
  S->>S: có quyền xem camera này? giới hạn số phiên
  S->>G: lệnh live_start (ký như mục 4) kèm session_id
  G->>C: GET /stream, ký "v2|cam-stream|cam|ts|ctr|fs|q"
  C-->>G: luồng MJPEG
  G->>S: WSS uplink, ký "<GW>:<ts>:<cam>:<session_id>"
  S-->>U: chuyển từng khung ảnh
```

Token không bao giờ nằm trong URL (URL hay bị proxy ghi log). Backend kiểm lại danh tính người xem 30 giây/lần: token hết hạn hoặc bị thu hồi → đóng phiên (mã 4401).

**Code:** Camera `firmware/esp32_cam/components/services/src/cam_snapshot.c`, `cam_stream.c`; Gateway `gw_local_http.c`, `gw_camera_relay.c`, `gw_camera_live.c`; Backend `modules/camera/domain/gateway-auth.ts`, `features/ingest-snapshot/`, `features/live-relay/`

---

## 7. Luồng 5 — Đăng nhập người dùng

### 7.1 Ba kênh, ba cách giữ phiên

```mermaid
flowchart LR
  A["Admin / Operator"] -->|"cookie sh_admin / sh_operator<br/>8 giờ"| D["/api/dashboard"]
  W["Khách trên web"] -->|"cookie sh_user<br/>7 ngày"| P["/api/portal"]
  M["Khách trên app"] -->|"Bearer access token 15 phút<br/>+ refresh token 30 ngày"| MB["/api/mobile"]
```

| | Dashboard | Portal (web khách) | Mobile |
|---|---|---|---|
| Ai dùng được | Chỉ ADMIN, OPERATOR (khách → 403 `USE_MOBILE_APP`) | Chỉ khách (nhân viên → 403) | Chỉ khách (nhân viên → 403) |
| Lưu ở client | Cookie HttpOnly, SameSite=Strict, Secure (prod) | như trên | Bộ nhớ an toàn của hệ điều hành (`flutter_secure_storage`) |
| Chống CSRF | SameSite=Strict + header `X-Portal` bắt buộc với POST/PUT/PATCH/DELETE | như trên | Không cần (Bearer không tự gửi) |

### 7.2 Đăng nhập và kiểm mỗi request

```mermaid
sequenceDiagram
  participant C as Client
  participant S as Backend
  participant D as DB
  C->>S: POST /auth/login {email, password}
  S->>S: giới hạn 10 lần/15 phút theo IP VÀ theo tài khoản
  S->>D: tìm user
  S->>S: bcrypt.compare (kể cả khi không có user — chống dò tài khoản)
  S-->>C: JWT {sub, role, typ, tv} ký HS256
  Note over C,S: Mỗi request sau đó
  C->>S: request + cookie/Bearer
  S->>S: chữ ký + hạn + typ đúng kênh
  S->>D: nạp lại user: role, token_version, trạng thái khoá
  S-->>C: tiếp tục, hoặc 401/403
```

- **`typ`** gắn token với kênh: cookie portal không dùng được ở dashboard và ngược lại.
- **`tv` (token_version)**: đổi mật khẩu, khoá tài khoản → tăng `tv` → mọi token cũ mất hiệu lực **ngay**, dù JWT chưa hết hạn.
- **Refresh token mobile** là chuỗi ngẫu nhiên (DB chỉ lưu SHA-256), **xoay vòng** mỗi lần dùng; dùng lại token đã thay → thu hồi **cả họ token** + ghi `REFRESH_TOKEN_REUSED` (dấu hiệu bị đánh cắp).
- Sai mật khẩu và tài khoản không tồn tại trả **cùng một lỗi**, cùng thời gian xử lý.

**Code:** `modules/identity/features/login/`, `refresh-session/`, `domain/session-tokens.ts`, `domain/session.service.ts`, `guards/auth.guards.ts`, `guards/session-cookies.ts`, `core/http/rate-limit.ts`

---

## 8. Luồng 6 — Phân quyền mỗi request (RBAC 2 tầng)

### 8.1 Hai tầng

| Tầng | Câu hỏi | Giá trị |
|---|---|---|
| 1. Vai trò hệ thống | Được vào **kênh** nào? | ADMIN, OPERATOR → Dashboard · USER → Portal/Mobile |
| 2. Vai trò trong nhà | Được làm **gì** trong nhà này? | OWNER · CONTROLLER · VIEWER · GUEST |

### 8.2 Một request đi qua những cửa nào

```mermaid
flowchart TD
  R["Request /homes/7/... hoặc /devices/42/..."] --> A{"Có phiên hợp lệ?"}
  A -->|"không"| E401["401"]
  A -->|"có"| K{"Đúng kênh<br/>theo vai trò hệ thống?"}
  K -->|"không"| E403a["403"]
  K -->|"đúng"| M{"Là thành viên<br/>của nhà chứa tài nguyên?"}
  M -->|"không"| E404["404 — không lộ là nhà có tồn tại"]
  M -->|"có"| P{"Vai trò trong nhà<br/>có quyền này?"}
  P -->|"không"| E403b["403"]
  P -->|"có"| OK["Thực hiện + ghi nhật ký"]
```

Với tài nguyên theo id (`/devices/42`, `/snapshots/9`, `/automations/3`, `/schedules/5`), backend tra **nhà chứa tài nguyên** trước rồi mới kiểm thành viên — đổi id sang thiết bị nhà khác chỉ nhận 404 (chống IDOR).

| Quyền | OWNER | CONTROLLER | VIEWER | GUEST |
|---|:---:|:---:|:---:|:---:|
| Xem | ✓ | ✓ | ✓ | chỉ thiết bị được giao |
| Điều khiển | ✓ | ✓ | — | chỉ thiết bị được giao |
| Tạo tự động hoá | ✓ | ✓ (sửa rule của mình) | — | — |
| Quản lý thành viên | ✓ | — | — | — |

### 8.3 Nhân viên xem dữ liệu khách

- **ADMIN**: không giới hạn.
- **OPERATOR**: nhà đã có chủ chỉ xem được khi có **grant còn hạn** (ADMIN cấp, hoặc Operator tự mở khẩn cấp tối đa 24 giờ, 5 lần/ngày — báo ngay cho ADMIN, ghi nhật ký mức cảnh báo). Mỗi lần xem ghi `OPERATOR_HOME_VIEWED`; không có grant thì email/điện thoại khách bị che.

**Code:** `modules/homes/domain/access-policy.ts`, `permissions.ts`, `staff-scope.ts`, `modules/devices/domain/device-access.ts`, `console-access.ts`

---

## 9. Luồng 7 — Kích hoạt nhà bằng mã/QR

```mermaid
flowchart LR
  K["Bộ KIT<br/>mã 12 ký tự + QR"] --> U["Khách nhập mã<br/>hoặc quét QR"]
  U -->|"HTTPS"| S["Backend<br/>giới hạn lượt thử<br/>kiểm mã"]
  S -->|"1 transaction"| H["Nhà thuộc khách<br/>khách là OWNER"]
```

- Mã 12 ký tự Crockford (~60 bit ngẫu nhiên), DB chỉ lưu SHA-256; QR dạng `SH1:<mã>:<chữ ký 16 hex>` để chặn QR giả.
- Giới hạn: 5 lần sai mỗi mã, 20 lần/giờ mỗi IP.
- Kiểm theo thứ tự: không tồn tại (404) → đã dùng (409) → thu hồi/hết hạn (410) → gán chủ trong **một transaction có khoá dòng** (hai người claim cùng lúc chỉ một người thắng).
- **100% lượt thử** (cả thất bại) ghi `activation_logs` + nhật ký.

**Code:** `modules/homes/features/claim-home/`, `domain/activation.ts`, `domain/activation-code.ts`

---

## 10. Luồng 8 — Trợ lý AI

```mermaid
flowchart LR
  U["Người dùng nói / gõ"] -->|"HTTPS + phiên của người dùng"| A["AI Agent<br/>STT + LLM<br/>chỉ đề xuất"]
  A -->|"token dịch vụ<br/>+ phiên người dùng chuyển tiếp"| S["Backend<br/>kiểm lại người dùng<br/>quyết định từng bước"]
  S -->|"đủ quyền + lệnh rõ"| X["Hẹn giờ / gửi lệnh<br/>như mục 4"]
  S -->|"chưa rõ"| C["Chờ người dùng xác nhận"]
```

- Agent **không tự quyết quyền**: phiên của người dùng được backend xác thực lại; kênh `/api/service` còn cần `SERVICE_API_TOKEN` và bị nginx chặn từ bên ngoài (404).
- LLM chỉ có 2 công cụ: hỏi lại hoặc đề xuất kế hoạch. Backend kiểm **câu gốc**: chỉ làm ngay khi có động từ + đúng một thiết bị (+ giờ nếu hẹn giờ) + không phủ định; còn lại tạo yêu cầu chờ xác nhận.
- Mọi việc đi qua `scheduled_actions` + cùng hàm gửi lệnh ở mục 4 → cùng kiểm quyền, cùng nhật ký. Prompt injection nhiều nhất chỉ làm được việc mà chính người đó đã có quyền.
- Giới hạn tốc độ: 30 request/phút/IP ở nginx, thêm giới hạn theo người và theo nhà trong agent. Không lưu audio/câu nói.

**Code:** `agent/src/smarthome_agent/api/deps.py`, `service.py`, `guard/`; Backend `core/auth/service-token.ts`, `identity/guards/auth.guards.ts` (`requireActingUser`), `modules/agent/domain/step-rules.ts`, `explicit-step.ts`

---

## 11. Luồng 9 — Đường vào hệ thống (nginx, cổng mạng)

```mermaid
flowchart LR
  I["Internet / LAN"] -->|":80"| R["Chuyển hướng 301"]
  I -->|":443 HTTPS"| NG["nginx"]
  I -->|":8883 MQTT mTLS"| MQ["Broker"]
  NG -->|"/api/*"| BE["Backend"]
  NG -->|"/api/agent/*"| AG["AI Agent"]
  NG -.->|"/api/service/* → 404"| X["chặn"]
  BE --- DB[("PostgreSQL<br/>chỉ 127.0.0.1")]
```

| Cổng | Mở cho ai | Bảo vệ |
|---|---|---|
| 80 | Mọi người | Chỉ trả 301 sang HTTPS |
| 443 | Web, App, Gateway | TLS 1.2/1.3, chứng chỉ `web.crt` riêng (không dùng chung khoá với Broker) |
| 8883 | Gateway, Backend | mTLS bắt buộc, ACL theo tên chứng chỉ, CRL; không có cổng MQTT không mã hoá |
| 5433 (PostgreSQL) | Chỉ máy chủ (`127.0.0.1`) | Tài khoản ứng dụng không phải superuser |
| Backend 5000, Agent 8000 | Bản production: không mở ra ngoài | Chỉ đi qua nginx |

Backend chỉ tin đúng 1 tầng proxy (`TRUST_PROXY=1`) để lấy IP thật cho giới hạn tốc độ; không bao giờ tin mọi `X-Forwarded-For`. Helmet đặt header bảo mật cho API; CORS chỉ cho các origin khai báo.

**Code:** `infra/nginx/nginx.conf`, `infra/mosquitto/mosquitto.conf`, `infra/mosquitto/acl`, `compose.prod.yaml`, `backend/src/app.ts`, `config/env.ts`

---

## 12. Giám sát: phát hiện và phản ứng

| Sự kiện (Log Center) | Phát sinh khi | Phản ứng tự động |
|---|---|---|
| `GATEWAY_AUTH_FAIL`, `SENSOR_AUTH_FAIL` | Chữ ký sai, thiết bị lạ | Đếm lỗi (MQTT) / giới hạn theo IP (HTTP) |
| `REPLAY_ATTACK` | `ts` ngoài ±300 s hoặc `ctr` không tăng | Bỏ gói |
| `DEVICE_BLOCKED` | 5 lần sai chữ ký qua MQTT | Khoá thiết bị, mở lại thủ công trên Dashboard |
| `PRIVILEGE_ESCALATION`, `SENSOR_GATEWAY_MISMATCH` | Gửi dữ liệu sai loại / Node của gateway khác | Từ chối 403 |
| `GATEWAY_DUPLICATE_SUSPECTED` | Hai thiết bị cùng xưng một gateway | Cảnh báo |
| `LOGIN_FAILED`, `LOGIN_WRONG_CHANNEL`, `ACCOUNT_LOCKED` | Sai mật khẩu, sai kênh, tài khoản khoá | Giới hạn tốc độ 10/15 phút |
| `REFRESH_TOKEN_REUSED` | Dùng lại refresh token đã thay | Thu hồi mọi phiên của họ token |
| `OPERATOR_ACCESS_GRANTED`, `OPERATOR_HOME_VIEWED` | Operator mở/xem nhà khách | Báo ADMIN |

Nhật ký không bao giờ chứa mật khẩu, token, secret hay mật khẩu WiFi; firmware chỉ in `lmk=set/none`.

**Code:** `modules/audit/`, `modules/devices/domain/auth-failure.ts`, `telemetry/domain/ingest-common.ts` (`authFailureEventType`)

---

## 13. Tổng hợp: tấn công nào bị chặn ở đâu

| Tấn công | Lớp chặn chính | Lớp chặn phụ | Kịch bản thử |
|---|---|---|---|
| Kết nối Broker không chứng chỉ / chứng chỉ tự ký (CA khác) / đã thu hồi | mTLS (`require_certificate`, `crlfile`) | — | `check_mqtt_tls.sh` (phép thử 2, 6), `check_mqtt_acl.sh` (R) |
| Gateway đọc/ghi topic nhà khác | ACL theo CN | Backend kiểm `gateway_id` = topic | `check_mqtt_acl.sh` |
| Giả Node / sửa số đo | Chữ ký Node phủ `sha256(data_raw)` | Chữ ký Gateway | `attack_demo.sh` S1–S2 |
| Gateway bị chiếm giả số đo Node | Gateway không có secret Node | Node phải thuộc Gateway | `attack_demo_extended.sh` S5 |
| Phát lại gói cũ | `ctr > last_ctr` | Cửa sổ ±300 s | `attack_demo.sh` S3–S4 |
| Node đóng vai Gateway | Kiểm loại thiết bị → 403 | Nhật ký `PRIVILEGE_ESCALATION` | `attack_demo.sh` S5 |
| Hạ cấp về chữ ký cũ v1 | Tắt v1 mặc định | — | `attack_demo.sh` S6 |
| Brute-force chữ ký / spam để khoá gateway nhà khác | Giới hạn theo `IP + gateway_id` → 429, thiết bị **không** bị khoá | Khoá thiết bị chỉ khi lỗi qua MQTT | `attack_demo.sh` S7–S8 |
| Lệnh giả tới Gateway | ACL (chỉ backend ghi topic lệnh) | Chữ ký lệnh + `command_id` | — |
| Broker giả / MITM | Gateway kiểm CA nhúng + hostname | Chữ ký HMAC | — |
| Nghe lén mật khẩu web/app | HTTPS-only | Cookie Secure | — |
| Khách vào Dashboard, token sai kênh, Operator đọc nhật ký bảo mật / dữ liệu nhà không grant | RBAC tầng 1 → 403/401 | `typ` của token theo kênh | `attack_demo_extended.sh` S9 |
| User A xem nhà User B | RBAC tầng 2 → 404 | — | `attack_demo_extended.sh` S10 |
| Đánh cắp refresh token | Xoay vòng + phát hiện dùng lại | Thu hồi theo `tv` | — |
| CSRF | SameSite=Strict | Header `X-Portal` | — |
| Lộ dump database | Secret thiết bị mã hoá AES-256-GCM | Mật khẩu bcrypt, token chỉ lưu hash | — |
| Prompt injection Trợ lý AI | Backend quyết định + kiểm quyền | Xác nhận khi lệnh chưa rõ | pytest `agent/tests` |

---

## 14. Giới hạn hiện tại

Trình bày trung thực khi bảo vệ (chi tiết và cách sửa trong [`reviews/SECURITY_AUDIT_2026-11-22.md`](reviews/SECURITY_AUDIT_2026-11-22.md)):

| Giới hạn | Ảnh hưởng |
|---|---|
| Board chưa bật Secure Boot / Flash Encryption / NVS Encryption | Người cầm được thiết bị đọc được secret của chính thiết bị đó (không lan sang nhà khác) — hướng hoàn thiện: [`firmware/PRODUCTION_HARDENING.md`](firmware/PRODUCTION_HARDENING.md) |
| Route Prototype `/api/auth`, `/api/devices`… còn mở | Operator vượt được cơ chế grant ở mục 8.3 — cần tắt trước khi bảo vệ |
| OTA chưa hiện thực trên Gateway | Chưa có cập nhật firmware từ xa có ký |
| Chặng Gateway → Node dựa vào ESP-NOW CCMP, chưa có bộ đếm riêng cho lệnh | Phát lại khung lệnh trong tầm sóng chưa được kiểm chứng |
| Ảnh Camera → Gateway không có hash ảnh trong chữ ký | Dựa vào WPA2 của WiFi riêng |
| Kịch bản tấn công đã chạy trên container tạm (2026-11-16), chưa lưu kết quả vào repo | Cần chạy lại trên stack + phần cứng thật và lưu output làm bằng chứng |
