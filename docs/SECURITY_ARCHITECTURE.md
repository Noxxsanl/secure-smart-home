# SECURITY_ARCHITECTURE.md

> **Kiến trúc bảo mật của nền tảng Smart Home — hiện trạng theo code và thiết kế đích.**
> Tài liệu tổng hợp bảo mật xuyên suốt mọi tầng (thiết bị, MQTT, backend, web, mobile, Trợ lý AI, hạ tầng): mỗi cơ chế ghi
> **đang có** (kèm file code) hay **chưa làm** (thiết kế đích, ghi rõ "Đích"/"Chưa làm"). Code là nguồn sự thật cho hiện
> trạng; khi tài liệu và code lệch nhau, tin code.
>
> Cách đọc:
> - Muốn hiểu **luồng** từng chặng (ai ký gì, ai kiểm gì): [`LUONG_BAO_MAT.md`](LUONG_BAO_MAT.md); thuật ngữ (HMAC, mTLS,
>   CRL, STRIDE…): [`THUAT_NGU_BAO_MAT.md`](THUAT_NGU_BAO_MAT.md).
> - Danh sách lỗ hổng còn mở có bằng chứng `file:line`: [`reviews/SECURITY_AUDIT_2026-11-22.md`](reviews/SECURITY_AUDIT_2026-11-22.md)
>   (mã V-01…V-17 dùng trong tài liệu này).
> - Chuỗi ký từng loại gói: [API Design](API_DESIGN.md) §3. Cách dựng PKI/broker: [MQTT TLS](guides/MQTT_TLS.md).
>   Bảo vệ phần cứng khi ra sản phẩm (Secure Boot, Flash/NVS Encryption): [Production Hardening](firmware/PRODUCTION_HARDENING.md).
> - Bảo mật từng tầng: [Backend](architecture/BACKEND_REFACTOR_SMARTHOME.md) §17, [Database](architecture/DATABASE_REFACTOR_SMARTHOME.md) §12,
>   [Mobile](architecture/MOBILE_APP_ARCHITECTURE.md) §17, [Firmware](firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §19; yêu cầu: [PRD](PRD_SMART_HOME.md) NFR-S1…S6, FR-12.x.
>
> **Cập nhật 2026-11-26 — viết lại theo code.** Bản trước là đánh giá Prototype (Express + MySQL, 2 broker không TLS, Arduino)
> kèm ghi chú "đã xử lý" rải rác. Nay: §0–§1 mô tả hệ thống hiện tại; §2 giữ bảng 14 lỗ hổng Prototype (đánh số #1–#14 như cũ
> vì tài liệu khác trích) và thêm cột hiện trạng, cộng bảng V-01…V-17 của audit 2026-11-22; §3–§17 tách "đang có" và "đích";
> §18 lộ trình theo trạng thái thật.
>
> **Tóm tắt trạng thái:** 14 lỗ hổng Prototype — **6 đã xử lý, 5 một phần, 3 chưa** (§2.1). Audit 2026-11-22: **70/100, không
> có lỗ hổng Critical**, 17 mục còn mở (2 High: route legacy, không bảo vệ flash) (§2.2). Kiểm thử tự động có: 85 unit test
> backend (chữ ký v2, mã hoá secret, parse envelope, khoá lỗi, phát hiện nhân bản, luật "lệnh rõ" của Trợ lý), `lib_v2.sh --selftest`; các kịch bản tấn
> công trên hệ đang chạy (`tests/security/*.sh`) có script nhưng **chưa lưu kết quả chạy thật trong repo**.

---

## MỤC LỤC

0. [Tóm tắt điều hành](#0-tóm-tắt-điều-hành)
1. [Đánh giá bảo mật hệ thống hiện tại](#1-đánh-giá-bảo-mật-hệ-thống-hiện-tại)
2. [Bảng tổng hợp lỗ hổng](#2-bảng-tổng-hợp-lỗ-hổng)
3. [Kiến trúc Security nhiều lớp](#3-kiến-trúc-security-nhiều-lớp)
4. [MQTT Security](#4-mqtt-security)
5. [Device Authentication Flow](#5-device-authentication-flow)
6. [Gateway Authentication Flow](#6-gateway-authentication-flow)
7. [User Authentication Flow](#7-user-authentication-flow)
8. [RBAC & Permission Matrix](#8-rbac--permission-matrix)
9. [API Security](#9-api-security)
10. [Secret Management](#10-secret-management)
11. [Key Management & Rotation](#11-key-management--rotation)
12. [Database Security](#12-database-security)
13. [Firmware Security](#13-firmware-security)
14. [Logging & Security Monitoring](#14-logging--security-monitoring)
15. [Threat Model](#15-threat-model)
16. [Attack Scenarios](#16-attack-scenarios)
17. [Sequence Diagrams](#17-sequence-diagrams)
18. [Roadmap phát triển bảo mật](#18-roadmap-phát-triển-bảo-mật)

---

## 0. TÓM TẮT ĐIỀU HÀNH

**Bề mặt hệ thống.** Node ESP32-S3 —ESP-NOW (CCMP, khoá LMK riêng từng cặp)→ Gateway ESP32-S3 —MQTT/TLS 8883 (mTLS, ACL
theo CN)→ Mosquitto → Backend Express (4 chứng chỉ client tách quyền). ESP32-CAM —HTTP trong Local AP WPA2 của Gateway→
Gateway —HTTPS/WSS 443→ nginx → Backend. Web (1 app Next.js, 3 cổng; nginx tách host) và app Flutter —HTTPS 443→ nginx → Backend → PostgreSQL
(127.0.0.1:5433, role không superuser). Trợ lý AI (FastAPI) gọi backend qua `/api/service` (nginx chặn từ ngoài) bằng Bearer
dịch vụ **và** credential của chính người dùng.

**Những gì đã vững (giữ nguyên nguyên lý):**

| # | Cơ chế | Chặn được gì | Code |
|---|---|---|---|
| 1 | **Chữ ký HMAC-SHA256 v2 hai lớp** — Node ký `sha256(data_raw)` + bộ đếm `ctr`, Gateway ký phủ chữ ký Node; Gateway **không** giữ secret Node | Giả số đo, sửa số đo dọc đường, phát lại (kể cả trong cửa sổ ±300 s), Gateway bị chiếm không giả được Node | `devices/domain/signature-v2.ts`, `telemetry/domain/ingest-auth.ts`, `firmware/common/security_manager` |
| 2 | **MQTT mTLS bắt buộc + ACL theo CN + CRL**, `allow_anonymous false`, backend 4 danh tính tách quyền | Client lạ kết nối, gateway đọc/ghi topic của gateway khác, gateway gửi lệnh | `infra/mosquitto/{mosquitto.conf,acl}`, `infra/pki/` |
| 3 | **RBAC 2 tầng cưỡng chế ở backend**, nhà không thuộc quyền → 404, sai vai trò → 403; Operator chỉ thấy dữ liệu khách khi có grant | IDOR, leo quyền ngang giữa khách hàng | `identity/guards/auth.guards.ts`, `homes/domain/{access-policy,permissions,staff-scope}.ts`, `devices/domain/device-access.ts` |
| 4 | **Phiên chặt**: JWT HS256 ghim thuật toán + `typ` theo kênh + `tv` (thu hồi), refresh token xoay vòng + phát hiện dùng lại, cookie `HttpOnly` + `SameSite=Strict` (+ `Secure` ở production) + header `X-Portal` | Dùng token sai kênh, token bị đánh cắp sống mãi, CSRF | `identity/domain/session-tokens.ts`, `identity/features/refresh-session/` |
| 5 | **Secret không bao giờ nằm rõ trong DB/response/log**: `devices.secret_key` AES-256-GCM, mật khẩu bcrypt 12, refresh token + mã kích hoạt SHA-256 | Lộ DB, lộ qua API, lộ qua log | `devices/domain/secret-box.ts`, `devices/infrastructure/device-secret.repository.ts` |
| 6 | **AI không tự quyết**: LLM chỉ đề xuất, backend quyết định bằng luật tất định từ câu gốc, quyền thật của người dùng | Prompt injection điều khiển thiết bị, LLM "bịa" lệnh | `agent/domain/{step-rules,explicit-step}.ts` (§9.2) |
| 7 | **Đường vào hẹp**: nginx chỉ HTTPS (80 → 301), `/api/service` trả 404 từ ngoài, Postgres chỉ bind localhost, prod không publish backend | Gọi thẳng kênh nội bộ, sniff HTTP | `infra/nginx/nginx.conf`, `compose*.yaml` |

**Rủi ro còn lại chính** (chi tiết §2.2):

1. **Route legacy của Prototype** (`/api/auth`, `/api/devices`, `/api/users`, `/api/audit-log`) vẫn mount ở mọi môi trường,
   chỉ kiểm "là nhân viên" → Operator không có grant vẫn đọc/khoá thiết bị mọi nhà; JWT legacy không có `tv` (**V-01, High**).
2. **Thiết bị không được bảo vệ khi bị cầm vật lý**: không Secure Boot / Flash Encryption / NVS Encryption, console mở → đọc
   flash là có secret, khoá client MQTT, LMK, mật khẩu Wi-Fi (**V-02, High**, chủ đích để sau — [Production Hardening](firmware/PRODUCTION_HARDENING.md)).
3. **Lạm quyền nội bộ**: Operator tự cấp grant có hiệu lực ngay và đặt lại được secret gateway đang chạy (V-03); Log Center và
   danh sách gateway không lọc theo grant (V-04); nhật ký kiểm toán xoá được, role app sở hữu DB (V-05).
4. **Hợp đồng còn hở**: OTA ký thiếu checksum (V-06, OTA chưa làm), ack/sự kiện camera/ảnh chưa có bộ đếm (V-12), ESP-NOW dùng
   PMK mặc định và cửa sổ chống lặp 8 seq (V-09).
5. **Bằng chứng**: phần lớn cơ chế ở trạng thái "đã hiện thực, chưa lưu kết quả kiểm thử thật" — cần chạy
   `tests/security/*.sh` trên stack + phần cứng và lưu output trước khi bảo vệ (P0 ở §18).

Mô hình phòng thủ là **7 lớp** (§3): không lớp nào được coi là đủ một mình — TLS bảo vệ kênh, HMAC bảo vệ nội dung và nguồn
gốc, RBAC bảo vệ dữ liệu theo nhà, audit để truy vết.

---

## 1. ĐÁNH GIÁ BẢO MẬT HỆ THỐNG HIỆN TẠI

### 1.1. Authentication

| Thành phần | Hiện trạng (code) | Đánh giá |
|---|---|---|
| Dashboard (ADMIN/OPERATOR) | `POST /api/dashboard/auth/login` (username) → JWT `typ=dashboard` 8 giờ trong cookie `sh_admin` / `sh_operator` (chọn theo header `X-Portal`), ký `JWT_SECRET` (bắt buộc ≥ 32 ký tự) | Đúng chuẩn session nội bộ; thu hồi được ngay qua `tv` (bên dưới). Không MFA (V-16) |
| Cổng web khách (USER) | `POST /api/portal/auth/login` (email) → JWT `typ=portal` 7 ngày trong cookie `sh_user` | Như trên |
| Mobile (USER) | `POST /api/mobile/auth/login` → access token Bearer `typ=access` **15 phút** (ký `MOBILE_JWT_SECRET`, thiếu thì khoá dẫn xuất từ `JWT_SECRET`) + refresh token ngẫu nhiên **30 ngày**, xoay vòng mỗi lần dùng; app lưu cả hai trong `flutter_secure_storage`, refresh đơn luồng | Đúng thiết kế V2; chưa chạy trên máy thật (V-15) |
| Kênh dịch vụ (AI Agent) | Bearer `SERVICE_API_TOKEN` so thời gian hằng **và** `requireActingUser` (cookie `sh_user` hoặc Bearer của người dùng do agent chuyển tiếp) | Token dịch vụ một mình không làm được gì thay người dùng (§9.2) |
| Thiết bị | Gateway: chứng chỉ client X.509 (mTLS) + HMAC v2; Node/Camera: HMAC v2 (§5, §6) | Tách 2 lớp độc lập |
| Kiểm phiên mỗi request | `verify` ghim `algorithms: ["HS256"]`, kiểm `typ` đúng kênh, `exp`, rồi **nạp lại user** từ DB (`loadSessionUser`) và so `tv` với `users.token_version` | Token kênh này không dùng được ở kênh khác; khoá tài khoản có hiệu lực ngay |
| Thu hồi phiên | Đăng xuất, đổi mật khẩu, khoá tài khoản → `token_version + 1` → mọi JWT đã cấp của user hết hiệu lực (WebSocket đang mở bị đóng `4401` ở lần kiểm lại) | Thay cho thiết kế cũ "Redis blacklist `jti`" — không cần Redis |
| Tách kênh theo vai trò | USER đăng nhập Dashboard → `403 USE_MOBILE_APP`; nhân viên gọi portal/mobile → 403; audit `LOGIN_WRONG_CHANNEL` | FR-1.4 |
| Chống dò tài khoản | So bcrypt với hash giả hợp lệ khi tài khoản không tồn tại (thời gian phản hồi như nhau) | Giữ |
| Băm mật khẩu | bcrypt cost 12; mật khẩu mới ≥ 8 ký tự (route legacy chỉ ≥ 6 — V-01) | Đúng khuyến nghị OWASP |
| Biometric / MFA | Chưa có | Đích: §7.4, V-16 |

### 1.2. Authorization

RBAC 2 tầng ([Kiến trúc sản phẩm](SMART_HOME_PRODUCT_ARCHITECTURE.md), FR-6.x, FR-9.6):

- **Tầng 1 — vai trò hệ thống quyết định kênh.** `requireDashboard("admin","operator")`, `requirePortalUser`,
  `requireMobileUser`, `requireServiceToken` + `requireActingUser` gắn một lần ở `app.module.ts` cho cả nhóm route; module không
  thể "quên" guard.
- **Tầng 2 — vai trò trong nhà quyết định hành động.** `requireHomeMember(auth, homeId, permission)` (`homes/domain/access-policy.ts`):
  không là thành viên → **404** (không lộ nhà tồn tại, bất biến 6); thiếu quyền → **403**. Route theo id tài nguyên
  (`/devices/:id`, `/snapshots/:id`, `/automations/:id`, `/schedules/:id`, `/agent/requests/:id`, `/rooms/:id`, `/members/:id`) đều
  tra nhà của tài nguyên rồi gọi `requireHomeMember`/`requireDeviceAccess` — chống IDOR. Ma trận quyền ở §8.2.
- **Nhân viên.** ADMIN thấy mọi nhà. OPERATOR thấy dữ liệu khách **chỉ khi có grant** `operator_home_access` còn hạn
  (`loadStaffScope`, `homes/domain/staff-scope.ts`); mỗi lần xem ghi `OPERATOR_HOME_VIEWED`.
- **Còn hở:** route legacy chỉ kiểm vai trò tĩnh (`legacy/middleware/require-role.ts`) nên vượt grant (**V-01**); Operator tự cấp
  grant "break-glass" có hiệu lực ngay (≤ 24 giờ, ≤ 5 lần/24 giờ, có lý do + audit warning + báo ADMIN, không hỏi chủ nhà —
  **V-03**); Log Center và `GET /api/dashboard/gateways` không lọc theo grant (**V-04**); rule tự động hoá của thành viên đã rời
  nhà vẫn chạy (**V-13**).

### 1.3. MQTT

| Hạng mục | Hiện trạng | Ghi chú |
|---|---|---|
| Broker | **Một** Mosquitto `mqtt-broker`, chỉ listener TLS 8883 (không 1883), `tls_version tlsv1.2` (tối thiểu 1.2) | Prototype có 2 broker không TLS — đã gỡ |
| Xác thực client | `require_certificate true`, `use_identity_as_username true`, `use_username_as_clientid true`, `allow_anonymous false` → CN chứng chỉ = username = client id | Không có mật khẩu MQTT nào để đoán |
| Phân quyền topic | `acl_file` theo CN: gateway chỉ đụng topic chứa đúng `gateway_id` của nó (`pattern … %u`); backend 4 danh tính `iot-backend-data|heartbeat|camera|commands`, mỗi cái đúng một nhóm topic (§4.3) | FR-12.4 |
| Thu hồi | `crlfile ca.crl` (đọc lúc khởi động broker) | Thu hồi cần khởi động lại/HUP broker (V-11) |
| Log broker | `log_type error|warning|notice|information`, không `debug`, không topic `$SYS` | IP thiết bị không lấy từ log broker |
| Topic | `gateway/<gw>/data` (số đo, chưa có `home_id`); còn lại dạng `home/<home_id>/gateway/<gw>/…` | ACL chưa ràng buộc theo `home_id` — backend kiểm bù (§4.3) |
| Firmware Gateway | `esp-mqtt` + mbedTLS: kiểm CA nhúng + hostname, trình chứng chỉ client lấy từ NVS `cloud/mqtt_cert|mqtt_key`; `mqtt://` chỉ khi bật `CONFIG_GW_DEV_ALLOW_PLAINTEXT` (mặc định `n`) | Bất biến 3: không tắt kiểm chứng TLS |
| Mobile | **Không** kết nối MQTT (bất biến 7) — sự kiện qua WebSocket backend | |

### 1.4. API

| Hạng mục | Hiện trạng | Đánh giá |
|---|---|---|
| Rate limit | `express-rate-limit` trong RAM (`core/http/rate-limit.ts`): đăng nhập 10/15 phút theo IP **và** 10/15 phút theo username/email; đăng ký 10/giờ; refresh 60/15 phút; claim 20/giờ/IP (+ 5/15 phút, 20/ngày theo tài khoản, 5/giờ theo mã ở handler); lệnh thiết bị 60/phút; `/api/device/data` 60/phút + 20 lần bị từ chối xác thực/15 phút theo `ip|gateway_id`; ảnh camera 30/phút + 20 lỗi/15 phút; `/api/service` 30 lần thất bại/15 phút/IP; chung `/api` 6000/5 phút | Đủ cho 1 instance; nhiều instance cần Redis (Đích) |
| Giới hạn thân | JSON 10 kb (riêng `/api/service/agent` 32 kb); upload firmware 4 MB, kiểm ADMIN **trước** khi đọc thân; nginx `/api/device/` 512 KB, `/api/agent/` 2 MB | Chống DoS bằng payload |
| SQL injection | Mọi câu SQL dùng placeholder `?` (helper đổi sang `$n`, `infrastructure/database/db.ts`); chỗ nội suy chỉ là hằng hoặc số đã kẹp (`LIMIT`/`OFFSET` qua helper) | Pattern `LIMIT ${limit}` của Prototype đã bỏ |
| Kiểm đầu vào | Hàm kiểm tay ở controller (`requireString`, kiểu/độ dài/miền giá trị) — không dùng thư viện schema | Đủ; thư viện schema là tuỳ chọn |
| CORS | Chỉ origin trong `FRONTEND_URL` (danh sách; dev mặc định `https://localhost,http://localhost:3000`), `credentials: true`, không `*` | Web gọi cùng origin qua nginx/rewrite |
| Cô lập origin console ↔ khách | Web là 1 app Next.js, nhưng nginx **tách host**: `localhost` (cổng khách) · `admin.localhost` (chỉ `/admin/*`) · `operator.localhost` (chỉ `/operator/*`); gõ nhầm host → 302 sang host đúng. Cookie `sh_admin`/`sh_operator`/`sh_user` đều host-only (không `Domain`) nên phiên console không bao giờ đi kèm request từ origin cổng khách → XSS ở cổng khách không lấy được/không dùng được phiên console (localStorage cũng theo origin). Backend dùng chung 1 danh sách CORS `FRONTEND_URL` (có origin cổng khách, `credentials: true`) nên ở host `admin.`/`operator.` nginx **ẩn** `Access-Control-Allow-Origin`/`Access-Control-Allow-Credentials` và trả **403** cho `/api/` khi `Origin` có mà khác chính host đó (kể cả preflight; không có `Origin` — GET cùng origin — thì qua), để trang cổng khách không `fetch` chéo sang API console được (với tên miền thật `<domain>`/`admin.<domain>` là same-site nên `SameSite=Strict` không chặn). Chặn thêm theo **đường dẫn API**: host khách trả **404** cho `/api/dashboard/**` (không phân biệt hoa/thường), host console trả 404 cho `/api/portal|mobile|device/**` — nên XSS ở cổng khách dù chung `localhost` với cookie console không `Secure` (dev) cũng không gọi được `/api/dashboard` qua `https://localhost` | Dev chạy thẳng `next dev` `:3000` thì 3 cổng chung một origin `localhost` (chỉ dùng cho phát triển; cookie console đăng nhập qua `:3000` cũng đi kèm request tới `https://localhost`, nginx chỉ chặn được phần `/api/dashboard`); production nên bật thêm CSP (V-08) |
| CSRF | Cookie `SameSite=Strict` **và** header `X-Portal` bắt buộc trên POST/PUT/PATCH/DELETE kênh cookie (thiếu/sai → `403 CSRF_CHECK_FAILED`); WebSocket dùng cookie kiểm `Origin` trước upgrade | Hai lớp |
| Header bảo mật | `helmet()` cho `/api/**` | Trang Next không có CSP/X-Frame-Options, nginx ẩn HSTS (V-08) |
| Lỗi trả về | Lỗi biết trước → `{error, detail}`; lỗi bất ngờ → `500 {"error":"INTERNAL_ERROR"}` + audit `UNHANDLED_ERROR`; stack chỉ in ở dev | Không lộ SQL/stack |
| IP người gọi | `TRUST_PROXY` chỉ tin đúng số hop/subnet cấu hình (không bao giờ `true`), IP qua `getClientIp(req)` | Route legacy đọc `X-Forwarded-For` thô (V-01) |

### 1.5. Gateway / Device (Firmware)

Ba project ESP-IDF 5.4 (Gateway Waveshare ESP32-S3-Touch-LCD-4.3B-BOX, Node phòng khách ESP32-S3, ESP32-CAM) + `firmware/common`.
Chi tiết: [Firmware](firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §19, [IoT Node Network](firmware/IOT_NODE_NETWORK.md).

| Hạng mục | Hiện trạng | Mức |
|---|---|---|
| Cấu hình + credential | Không còn hard-code trong code: Wi-Fi, secret, LMK, chứng chỉ client nằm trong **NVS**, nạp từ `nvs_dev.csv` (gitignore, mẫu `nvs_dev.csv.example`); `config_*.h` cũ không còn dùng | Đã xử lý phần "compile vào binary" |
| Bảo vệ NVS/flash | NVS **bản rõ**; không Secure Boot v2, Flash Encryption, NVS Encryption; console UART/USB-Serial-JTAG mở | **High khi bị cầm board (V-02)** — để sản phẩm thật |
| Chữ ký | `security_manager`: HMAC-SHA256 hex thường, so sánh thời gian hằng, `mbedtls_platform_zeroize` | Khớp byte backend (bất biến 5) |
| Chống phát lại | `sm_counter`: `ctr = max(ctr+1, now_ms)`, sàn NVS `sec/ctr_floor` đặt trước 10 phút, trần 2^53 − 1 | Đúng |
| ESP-NOW | Chỉ peer mã hoá CCMP, LMK 16 byte riêng từng cặp (NVS `nodes/<i>_lmk` ↔ `pairing/session_key`); PMK mặc định; Node nhớ 8 seq gần nhất | V-09 |
| Camera ↔ Gateway | HTTP trong Local AP WPA2 của Gateway; mỗi ảnh Camera ký `v2|cam-up`, mỗi yêu cầu mở luồng Gateway ký `v2|cam-stream` (cùng secret camera, có `ctr`); Gateway chỉ nhận trên interface AP, kiểm rẻ trước khi đọc thân | Ảnh không có hash trong chữ ký (V-10, chủ đích) |
| Giờ | SNTP không xác thực | Lệch giờ → DoS, không tạo được replay (V-14) |
| OTA | Lệnh OTA được kiểm chữ ký rồi **chỉ ghi log** (chưa tải/ghi firmware); app rollback bật trên cả 3 board | V-06 |
| Log | Không in secret/LMK/mật khẩu (chỉ `lmk=set/none`) | Bất biến 2 |

### 1.6. Database

PostgreSQL 16 ([Database](architecture/DATABASE_REFACTOR_SMARTHOME.md) §12):

- `devices.secret_key` lưu bản mã **AES-256-GCM** `enc1:<iv>.<ct>.<tag>` khi có `DEVICE_SECRET_KEY`, AAD `device-secret|<device_id>`
  (chép bản mã sang dòng khác không mở được). Thiếu khoá (dev) → lưu bản rõ; dòng cũ bản rõ vẫn đọc được và được mã hoá dần.
  Chỉ `device-secret.repository.ts` được SELECT cột này.
- `users.password_hash` bcrypt 12; `refresh_tokens.token_hash` và mã kích hoạt (`activation_tokens.code_hash`) SHA-256; mã kích
  hoạt 12 ký tự Crockford (~60 bit), hạn mặc định 180 ngày.
- Postgres chỉ bind `127.0.0.1:5433` (dev), prod không publish; role ứng dụng **không superuser** nhưng **sở hữu database**
  (`infra/postgres/init/00_init.sh`) — V-05.
- **Không soft delete**: xoá thiết bị là xoá cứng; nhà có trạng thái `suspended`, tài khoản `locked` thay cho xoá. Không RLS.
- Lưu giữ: số đo 8 ngày (`TELEMETRY_RETENTION_DAYS`), ảnh camera 7 ngày, `DATA_RECV` giữ 150 dòng mới nhất mỗi thiết bị.

### 1.7. Mobile

App Flutter cho khách hàng ([Mobile](architecture/MOBILE_APP_ARCHITECTURE.md) §17): Bearer + refresh xoay vòng (refresh đơn
luồng để không bị coi là dùng lại), token trong keystore/keychain qua `flutter_secure_storage`, tin thêm CA nội bộ qua
`API_CA_PEM_BASE64` (không tắt kiểm chứng TLS), không MQTT, camera trực tiếp qua WSS với khung `auth` đầu tiên. **Còn thiếu:**
URL mặc định `http://10.0.2.2:5000` (dev), build release chưa từ chối `http://` (V-15); chưa chạy trên máy thật; chưa biometric.

### 1.8. Frontend (Dashboard)

- Không màn hình nào hiển thị secret thiết bị (bất biến 1). Tạo nhà KIT chỉ trả **mã kích hoạt** bản rõ đúng 1 lần; trang
  "Đăng ký Gateway" nhận secret từ CSV NVS do người vận hành nhập, response không bao giờ chứa secret.
- Phiên nằm trong cookie `HttpOnly` (không token trong `localStorage`), không `dangerouslySetInnerHTML`; `proxy.ts` chỉ kiểm cookie
  **tồn tại** để điều hướng — backend mới là nơi xác thực.
- Còn thiếu: CSP, `X-Frame-Options`, HSTS cho trang web; host cổng khách là `default_server` của nginx (cả IP LAN, Mobile/thiết bị cần) và console tách host riêng (V-08).

### 1.9. Logging / Secret Management / Key Management

| Hạng mục | Hiện trạng |
|---|---|
| Logging | Một bảng `audit_log` có `category` (10 loại: `gateway`, `device`, `provision`, `mqtt`, `security`, `auth`, `activity`, `automation`, `ota`, `error`) + `severity` (`info/success/warning/critical`) + `home_id`, `device_id`, IP, user agent, `details` JSON (không chứa secret). Danh mục sự kiện cố định ở `audit/domain/event-catalog.ts`. ADMIN có thể xoá log (V-05) |
| Secret Management | Secret thiết bị sinh bằng CSPRNG (`randomSecretHex(32)` hoặc `npm run hw:rotate` cho phần cứng thật), lưu mã hoá trong DB, bản rõ chỉ ở NVS thiết bị và file CSV gitignore của người cấp phát; `.env` gitignore; job CI "Bảo mật repo" chặn commit file bí mật. Chưa có KMS/Vault |
| Key Management | Phân lớp khoá theo mục đích (§11): secret HMAC từng thiết bị, LMK từng cặp ESP-NOW, chứng chỉ client từng gateway, `JWT_SECRET`/`MOBILE_JWT_SECRET`, `DEVICE_SECRET_KEY`, `SERVICE_API_TOKEN`, CA nội bộ. Chưa có Factory Key / Provision Key / Session Key của thiết kế provisioning |

---

## 2. BẢNG TỔNG HỢP LỖ HỔNG

### 2.1. Lỗ hổng của Prototype (#1–#14) và hiện trạng

Bảng gốc từ lần đánh giá Prototype; giữ số thứ tự vì [Kiến trúc sản phẩm](SMART_HOME_PRODUCT_ARCHITECTURE.md) và skill bảo mật
trích "§2, #n".

| # | Lỗ hổng (Prototype) | Mức gốc | Hiện trạng | Còn lại / ở đâu |
|---|---|---|---|---|
| 1 | Rò rỉ `secret_key` toàn hệ thống qua `GET /api/device/sensors` | Critical | **Đã xử lý** (2026-11-16): endpoint gỡ; Gateway không giữ secret Node; chữ ký Node chỉ backend kiểm | — |
| 2 | Secret lưu bản rõ (DB + firmware + hiển thị UI) | Critical | **Một phần**: DB AES-256-GCM (FR-12.8); UI không hiển thị; firmware dời sang NVS | NVS bản rõ (V-02); dev thiếu `DEVICE_SECRET_KEY` thì DB bản rõ |
| 3 | Không TLS toàn luồng thiết bị (MQTT + HTTP) | Critical | **Đã xử lý**: MQTT mTLS 8883; HTTPS nginx 443 (80 → 301); Gateway kiểm CA | Camera ↔ Gateway HTTP trong Local AP WPA2 (V-10, chủ đích); dev publish cổng HTTP (V-07) |
| 4 | RBAC không giới hạn phạm vi (Operator = Admin trên mọi dữ liệu) | Critical | **Một phần**: route V2 dùng `operator_home_access` + `loadStaffScope` | Route legacy (V-01), tự cấp grant (V-03), Log Center/gateway list (V-04) |
| 5 | Wi-Fi credential hard-code, compile vào binary | Critical | **Một phần**: dời sang NVS nạp từ CSV gitignore | NVS bản rõ (V-02) |
| 6 | Không refresh token, không thu hồi JWT phía server | High | **Đã xử lý**: `tv`/`token_version`, refresh xoay vòng + phát hiện dùng lại | JWT legacy không `tv` (V-01) |
| 7 | MQTT `allow_anonymous true`, không ACL | High | **Đã xử lý**: mTLS + ACL theo CN + CRL | ACL chưa theo `home_id` (backend kiểm bù) |
| 8 | Rate limit/cache trong RAM, không scale ngang | Medium | **Chưa** (chấp nhận cho 1 instance) | Redis khi scale (Phase 5) |
| 9 | Không soft delete | Medium | **Chưa** (nhà `suspended`, tài khoản `locked` thay xoá) | Phase 8 |
| 10 | Một bảng log gộp mọi loại sự kiện | Medium | **Một phần**: 1 bảng nhưng có `category` + `severity` + Log Center lọc theo loại | Không append-only (V-05) |
| 11 | Không Secure Boot / Flash Encryption | Medium (reserved) | **Chưa** — có kế hoạch [Production Hardening](firmware/PRODUCTION_HARDENING.md) | V-02 |
| 12 | Mobile chưa có Secure Storage | Low | **Đã xử lý**: `flutter_secure_storage`, Bearer + refresh | Chưa biometric, chưa chạy máy thật (V-15) |
| 13 | `LIMIT ${limit} OFFSET ${offset}` nội suy chuỗi | Low | **Đã xử lý**: placeholder `?` mọi nơi, nội suy chỉ hằng/số đã kẹp | — |
| 14 | Không KMS/Vault, không xoay vòng khoá | High | **Một phần**: `DEVICE_SECRET_KEY` (env), `npm run hw:rotate` (secret + LMK), thu hồi cert `--revoke` | Chưa KMS; chưa xoay `JWT_SECRET`/`DEVICE_SECRET_KEY` |

**Tổng:** 6 đã xử lý (#1, #3, #6, #7, #12, #13), 5 một phần (#2, #4, #5, #10, #14), 3 chưa (#8, #9, #11).

### 2.2. Lỗ hổng còn mở theo audit 2026-11-22 (V-01…V-17)

Nguồn: [Security Audit 2026-11-22](reviews/SECURITY_AUDIT_2026-11-22.md) (đọc code tại commit `90eadaa`; code thiết bị/backend
chưa đổi từ đó). Tất cả còn **mở**.

| ID | Mức | Tóm tắt | Vị trí | Hướng sửa (ưu tiên) |
|---|---|---|---|---|
| V-01 | **High** | Route legacy mount mọi môi trường, vượt grant Operator, JWT không `tv`, cookie `token` không `Secure`, IP lấy `X-Forwarded-For` thô | `app.module.ts` (`legacyModule`), `modules/legacy/` | Chỉ mount khi `LEGACY_ROUTES=true` ngoài production rồi gỡ (P0) — `attack_demo*.sh` đã chuyển sang route V2 (2026-11-28), không script nào còn dùng route legacy |
| V-02 | **High** (cần cầm board) | Không Secure Boot / Flash Enc / NVS Enc, console mở → đọc flash lấy secret, khoá MQTT, LMK, Wi-Fi | `firmware/*/sdkconfig*` | Production Hardening; thu hồi cert + `hw:rotate` khi mất thiết bị (P3; P0 nếu là sản phẩm) |
| V-03 | Medium | Operator tự cấp grant tức thì; register-gateway đặt lại secret gateway đang `active` | `homes/features/{request-home-access,register-gateway}/` | Grant tự cấp cần duyệt/báo OWNER; Operator không đổi secret thiết bị active (P1) |
| V-04 | Medium | Log Center + danh sách gateway không lọc theo grant (lộ tên nhà, SSID, IP) | `audit/features/list-logs/`, `devices/features/list-gateways/` | Lọc `home_id` theo grant, che trường khách (P1) |
| V-05 | Medium | Audit log xoá được (admin + legacy), role app sở hữu DB | `audit/features/delete-logs/`, `00_init.sh` | Bỏ API xoá, role app chỉ `INSERT/SELECT` trên `audit_log` (P1) |
| V-06 | Medium | OTA chưa có; chữ ký lệnh OTA chỉ phủ `job_id:version:ts` | `control/features/publish-ota-command/`, `gw_app.c` | Ký toàn manifest + ECDSA code-signing + chống hạ cấp (P2) |
| V-07 | Medium | Compose dev publish 5000/3000 HTTP mọi interface, cookie không `Secure` ở dev | `compose.yaml` | Bind `127.0.0.1:`; demo qua nginx HTTPS (P0) |
| V-08 | Low | Không CSP/X-Frame-Options/HSTS cho web; host cổng khách là `default_server` (phục vụ cả IP) | `infra/nginx/nginx.conf`, `apps/web/next.config.ts` | Header ở nginx; tên lạ trả 444 khi có tên miền (P2) |
| V-09 | Medium (chưa xác minh) | ESP-NOW: PMK mặc định, Node chỉ nhớ 8 seq | `node_link.c`, `gw_espnow.c` | Bộ đếm đơn điệu trong khung lệnh, PMK riêng (P2) |
| V-10 | Low | Camera ↔ Gateway HTTP trong Local AP; `cam-up` không phủ hash ảnh | `cam_snapshot.c`, `gw_local_http.c` | Thêm `sha256(jpeg)` vào `cam-up` (P2) |
| V-11 | Low | Thu hồi cert cần restart broker; `--force` không thu hồi cert cũ; khoá DB không thu hồi cert | `mosquitto.conf`, `gen_mqtt_client.sh` | `--force` tự revoke, reload CRL bằng SIGHUP, bắt buộc `CA_KEY_PASS` (P1) |
| V-12 | Low | Ack / sự kiện camera / ảnh không có `ctr` | `signature-v2.ts`, `camera/features/ingest-snapshot/` | Thêm `ctr`, dùng chung bộ đếm dòng gateway (P2) |
| V-13 | Low | Rule tự động hoá của thành viên đã rời nhà vẫn chạy | `automation/features/run-automation-engine/` | Tắt rule khi xoá thành viên (P2) |
| V-14 | Low | Giờ thiết bị theo SNTP không xác thực (DoS lệch giờ) | `gw_time.c`, `node_time.c`, `cam_time.c` | Đối chiếu giờ qua kênh TLS (P3) |
| V-15 | Low | Mobile mặc định `http://`, chưa ép HTTPS, chưa chạy máy thật | `mobile/lib/core/config/app_config.dart` | Release từ chối `http://` (P2) |
| V-16 | Low | Không MFA cho ADMIN | `core/http/rate-limit.ts` | TOTP + giới hạn IP console (P3) |
| V-17 | Info | Tài liệu lệch hiện trạng | `docs/`, skill bảo mật | Đồng bộ — tài liệu này viết lại theo code 2026-11-26 |

---

## 3. KIẾN TRÚC SECURITY NHIỀU LỚP

```mermaid
flowchart TB
    L1["Lớp 1 — Mạng<br/>nginx chỉ HTTPS, chặn /api/service, Postgres chỉ localhost"]
    L2["Lớp 2 — Truyền tải<br/>TLS 1.2+ HTTPS/WSS, MQTT mTLS 8883, ESP-NOW CCMP"]
    L3["Lớp 3 — Ứng dụng<br/>JWT theo kênh, X-Portal, rate limit, giới hạn thân, SQL tham số"]
    L4["Lớp 4 — Thiết bị<br/>HMAC v2 hai lớp + bộ đếm, secret riêng từng thiết bị"]
    L5["Lớp 5 — Dữ liệu<br/>secret AES-256-GCM, bcrypt, SHA-256 token, role DB không superuser"]
    L6["Lớp 6 — Danh tính và quyền<br/>RBAC 2 tầng, grant Operator có hạn, 404/403"]
    L7["Lớp 7 — Kiểm toán<br/>audit_log theo category, khoá thiết bị, cảnh báo nhân bản"]

    L1 --> L2 --> L3 --> L4
    L3 --> L5 --> L6 --> L7
    L4 --> L7
```

| Lớp | Mục tiêu | Đang có (code) | Chưa làm (đích) | Chi tiết |
|---|---|---|---|---|
| 1. Mạng | Chặn truy cập trái phép trước khi chạm ứng dụng | nginx 80 → 301, 443 cho web/mobile/thiết bị; `/api/service` → 404 (regex không phân biệt hoa/thường); `/api/agent/` 30 req/phút/IP; Postgres `127.0.0.1:5433`; prod không publish backend/agent | Cổng dev bind localhost (V-07); `default_server` trả 444, console admin theo IP (V-08); firewall/VLAN cho broker | §9, [Deploy VPS](guides/DEPLOY_VPS.md) |
| 2. Truyền tải | Mã hoá + xác thực kênh | HTTPS/WSS (`web.crt`), MQTT mTLS (CA nội bộ, CRL), ESP-NOW CCMP + LMK, Local AP WPA2 | HSTS khi có tên miền; WPA3 cho Local AP; Let's Encrypt cho người dùng | §4, §17.1 |
| 3. Ứng dụng | Chống lạm dụng ở logic | JWT HS256 + `typ` + `tv`, CSRF `X-Portal`, Origin cho WS, rate limit nhiều tầng, thân 10 kb, placeholder SQL, lỗi 500 không lộ chi tiết | CSP, rate limit Redis khi scale, MFA admin | §7, §9 |
| 4. Thiết bị | Xác thực từng gói, chống phát lại | Chữ ký v2 (7 loại chuỗi), `last_ctr` giành nguyên tử, khoá sau 5 lỗi HMAC qua MQTT, phát hiện gateway nhân bản | Bộ đếm cho ack/evt/ảnh (V-12), Secure Boot/Flash Enc (V-02), ghép nối ECDH | §5, §6, §13 |
| 5. Dữ liệu | Bảo vệ dữ liệu lưu trữ | AES-256-GCM có AAD, bcrypt 12, SHA-256 token/mã; chỉ 1 repository đọc secret | KMS/Vault, role app tách khỏi owner, RLS, soft delete | §10, §12 |
| 6. Danh tính và quyền | Đúng người làm đúng việc | RBAC 2 tầng (OWNER/MEMBER), grant Operator có hạn + audit | Duyệt grant tự cấp (V-03), lọc Log Center (V-04), gỡ legacy (V-01) | §8 |
| 7. Kiểm toán | Phát hiện và truy vết | `audit_log` 10 category, sự kiện `security` (HMAC sai, phát lại, leo quyền, refresh dùng lại, khoá thiết bị, nghi nhân bản) | Append-only (V-05), cảnh báo theo ngưỡng tự động, đẩy log ra ngoài | §14 |

**Nguyên tắc defense-in-depth:** dù đã có TLS, HMAC vẫn bắt buộc — TLS bảo vệ **kênh**, HMAC bảo vệ **nội dung và nguồn gốc**.
Broker hay nginx bị chiếm vẫn không giả được số đo vì không có secret thiết bị; Gateway bị chiếm vẫn không giả được Node vì
không có secret Node; token dịch vụ của agent bị lộ vẫn không điều khiển được thiết bị nếu thiếu credential người dùng.

---

## 4. MQTT SECURITY

### 4.1. Thiết kế theo broker và chặng truyền

| Chặng | Giao thức | Bảo vệ kênh | Xác thực | Trạng thái |
|---|---|---|---|---|
| Node ↔ Gateway | ESP-NOW (không phải MQTT/IP) | CCMP với LMK 16 byte riêng từng cặp; peer không mã hoá bị từ chối | Chữ ký `v2|sn` của Node (Gateway chuyển nguyên, backend kiểm); lệnh xuống Node dựa CCMP + `seq` | **Đang có**; PMK mặc định, cửa sổ 8 seq (V-09). Đích: ghép nối ECDH ([WiFi Provisioning](firmware/SMART_HOME_WIFI_PROVISIONING.md)) |
| Camera ↔ Gateway | HTTP trong Local AP WPA2 của Gateway | WPA2-PSK | Bằng secret camera, có `ctr`: Camera ký ảnh gửi lên (`v2|cam-up`), Gateway ký yêu cầu mở luồng `/stream` (`v2|cam-stream`) | **Đang có** (V-10) |
| Gateway ↔ Broker | MQTT over TLS ≥ 1.2, cổng 8883 | TLS, CA nội bộ, Gateway kiểm CA + hostname | **mTLS**: chứng chỉ client EC P-256 riêng từng gateway, CN = `gateway_id` (`infra/pki/gen_mqtt_client.sh`, nạp NVS `cloud/mqtt_cert|mqtt_key`) + HMAC v2 từng gói | **Đang có**. Đích: cấp cert bằng CSR lúc provisioning |
| Backend ↔ Broker | MQTT over TLS (mạng Docker) | TLS | mTLS 4 danh tính `iot-backend-data|heartbeat|camera|commands`, mỗi cái đúng quyền ACL (`infrastructure/mqtt/broker.ts`, client id khớp `^iot-backend-[a-z]+$`) | **Đang có** |
| Mobile / Web ↔ hệ thống | Không MQTT | — | Qua REST/WebSocket của backend (bất biến 7) | **Đang có** |

### 4.2. Vì sao chọn mTLS cho Gateway ↔ Broker (không chỉ username/password)

- **Không có gì để đoán hay dò:** danh tính là khoá riêng trong NVS gateway; broker lấy CN làm username và client id
  (`use_identity_as_username`, `use_username_as_clientid`) nên không thể tự xưng tên khác chứng chỉ.
- **Hai lớp độc lập:** mTLS xác thực ở tầng truyền tải, HMAC xác thực từng gói ở tầng ứng dụng. Vượt một lớp (vd lấy được
  chứng chỉ nhưng không có secret, hoặc ngược lại) vẫn bị lớp kia chặn.
- **Thu hồi được:** `gen_mqtt_client.sh --revoke <gateway_id>` ghi `ca.crl`; broker từ chối chứng chỉ đã thu hồi. Hiện CRL chỉ
  được đọc lúc khởi động (V-11) — cần khởi động lại hoặc gửi SIGHUP.
- **Phù hợp vòng đời thiết bị:** gateway cố định, số lượng ít, được cấp phát có kiểm soát — khác app mobile (dùng JWT).

Hướng dẫn tạo CA/chứng chỉ, chạy broker và kiểm: [MQTT TLS](guides/MQTT_TLS.md); script kiểm: `tests/security/check_mqtt_tls.sh <IP>`.

### 4.3. Topic Authorization (ACL)

**Hiện trạng** — `infra/mosquitto/acl` (rút gọn ý nghĩa; `%u` = CN chứng chỉ = `gateway_id`):

| Ai | Quyền | Topic |
|---|---|---|
| Gateway | ghi | `gateway/%u/data`, `home/+/gateway/%u/heartbeat`, `home/+/gateway/%u/device/+/command/ack`, `home/+/gateway/%u/device/+/camera/event` |
| Gateway | đọc | `home/+/gateway/%u/device/+/command`, `home/+/gateway/%u/command`, `home/+/gateway/%u/ota/command` |
| `iot-backend-data` | đọc | `gateway/+/data` |
| `iot-backend-heartbeat` | đọc | `home/+/gateway/+/heartbeat` |
| `iot-backend-camera` | đọc | `home/+/gateway/+/device/+/camera/event` |
| `iot-backend-commands` | đọc ack; ghi lệnh | đọc `…/command/ack`; ghi `…/device/+/command`, `…/gateway/+/command`, `…/ota/command` |

Hệ quả: gateway **không** đọc được dữ liệu của gateway khác, **không** gửi được lệnh (chỉ backend `commands` ghi lệnh), không
subscribe `#` hay `$SYS/#`. Một danh tính backend bị lộ chỉ mở một nhóm topic.

**Backend kiểm bù những gì ACL chưa ràng buộc:** `gateway_id` trong payload phải trùng topic (`401 TOPIC_MISMATCH`); node trong
gói phải thuộc gateway đã ký; `home_id` trong topic heartbeat phải là nhà của gateway (ACL cho phép `home/+/…`).

**Đích:**
- ACL theo `home_id` — dùng Mosquitto Dynamic Security Plugin (thêm/xoá gateway không cần khởi động lại) hoặc khi scale lớn
  chuyển EMQX/VerneMQ có HTTP auth/ACL hook (broker hỏi backend mỗi lần connect/subscribe/publish, backend là nguồn sự thật
  duy nhất về quyền).
- Chuyển topic số đo sang `home/<home_id>/gateway/<gw>/telemetry`.

### 4.4. QoS & Reconnect Strategy

| Loại message | Hướng | QoS hiện tại | Ghi chú |
|---|---|---|---|
| Số đo `gateway/<gw>/data` | Gateway → Backend | 1 | Trùng do QoS 1 bị chặn bởi `ctr` (gói lặp → `REPLAYED`, không ghi đôi) |
| Ack lệnh | Gateway → Backend | 1 | Ack hợp lệ đầu tiên xoá mục chờ; lặp lại bị bỏ |
| Sự kiện camera | Gateway → Backend | 1 | Chống lặp 60 s ở backend |
| Heartbeat | Gateway → Backend | 0 | Mất một gói không sao |
| Lệnh thiết bị / gateway / OTA | Backend → Gateway | 1, không retain | Gateway nhớ 16 `command_id` gần nhất, trùng thì bỏ |

**Nối lại:** esp-mqtt tự nối lại sau 5 s (`reconnect_timeout_ms = 5000`), backend `mqtt.js` `reconnectPeriod: 5000`. Chưa có
jitter (nên thêm ±20 % để nhiều gateway không cùng nối lại sau sự cố broker).

**Last Will (LWT): chưa cấu hình.** Trạng thái offline suy ra từ heartbeat/`last_seen`. Đích: gateway đăng ký LWT (QoS 1,
retained) để broker công bố offline ngay khi mất kết nối đột ngột.

---

## 5. DEVICE AUTHENTICATION FLOW

### 5.1. Vòng đời danh tính thiết bị — hiện tại (cấp phát thủ công)

```mermaid
flowchart LR
    A["Sinh khoá<br/>hw:rotate: secret + LMK<br/>(CSPRNG)"] --> B["Nạp NVS<br/>nvs_dev.csv → .bin<br/>+ cert client gateway"]
    B --> C["Đăng ký backend<br/>hw:register hoặc<br/>trang Đăng ký Gateway"]
    C --> D["Gắn nhà<br/>gateway + node + camera<br/>vào nhà của khách"]
    D --> E["Mỗi gói<br/>chữ ký v2 + ctr"]
    E --> F["Backend kiểm<br/>chấp nhận / từ chối / khoá"]
```

| Bước | Hiện trạng | Chống lại |
|---|---|---|
| Sinh khoá | `npm run hw:rotate` sinh secret HMAC từng thiết bị và LMK từng cặp ESP-NOW bằng CSPRNG, ghi vào CSV NVS (gitignore), giữ bản `.bak`; Node và Camera giữ secret riêng, Gateway chỉ giữ secret camera (xác thực cục bộ) | Secret do người tự đặt, secret dùng chung |
| Chứng chỉ gateway | `infra/pki/gen_mqtt_client.sh <gateway_id>`: khoá EC P-256, CN = `gateway_id`, hạn 825 ngày, ký bởi CA nội bộ | Client MQTT giả danh |
| Nạp | Tạo `nvs_dev.bin` từ CSV, nạp phân vùng NVS ([Lên server](guides/LEN_SERVER.md)) | — |
| Đăng ký backend | `npm run hw:register` hoặc `POST /api/dashboard/smart-homes/register-gateway` (ADMIN/OPERATOR): lưu secret mã hoá, đặt lại bộ đếm, mở khoá nếu thiết bị đang bị khoá vì secret cũ; response không chứa secret | Lộ secret qua API (bất biến 1) |
| Gắn nhà | Gateway + node + camera gắn vào nhà của khách trong 1 transaction; thiết bị đã thuộc nhà khác → 409 trừ khi ADMIN xác nhận chuyển | Thiết bị bị "câu" sang nhà khác |
| Mỗi gói | Chữ ký v2 theo loại gói (§5.2), cửa sổ ±300 s, bộ đếm tăng ngặt | Giả mạo, sửa nội dung, phát lại |
| Trạng thái | Backend chặn thiết bị `blocked`/`inactive` ở cả HTTP và MQTT; kiểm `device_type` đúng vai trò (node không tự xưng gateway) | Leo quyền qua loại thiết bị |

### 5.2. Chữ ký theo loại gói (bất biến 5)

Mọi chữ ký HMAC-SHA256, hex thường, `ts` ±300 s; chuỗi chi tiết ở [API Design](API_DESIGN.md) §3. Khớp từng byte giữa
`backend/src/modules/devices/domain/signature-v2.ts` ↔ `firmware/common/security_manager` ↔ `tests/security/lib_v2.sh`.

| Gói | Chuỗi ký | Secret | Bộ đếm | Ai kiểm |
|---|---|---|---|---|
| Số đo (lớp Node) | `v2|sn|<sensor_id>|<ts>|<ctr>|<sha256_hex(data_raw)>` | Node | `ctr` → `devices.last_ctr` của node | Backend |
| Số đo (lớp Gateway) | `v2|gw|<gateway_id>|<ts>|<gateway_ip>|<sensor_id>|<ctr>|<sn_hmac>` | Gateway | dùng `ctr` của node | Backend |
| Heartbeat | `v2|hb|<gateway_id>|<ts>|<ctr>|<sha256_hex(body_raw)>` | Gateway | `last_ctr` dòng gateway | Backend |
| Ack lệnh | `v2|ack|<gateway_id>|<device_uid>|<command_id>|<status>|<power>|<ts>` | Gateway | không (`command_id` dùng 1 lần) — V-12 | Backend |
| Sự kiện camera | `v2|evt|<gateway_id>|<camera_id>|<type>|<ts>|<snapshot_id>` | Gateway | không (chống lặp 60 s) — V-12 | Backend |
| Ảnh Camera → Gateway | `v2|cam-up|<cam_id>|<ts>|<ctr>|<trigger>|<command_id>` | Camera | `ctr` (RAM Gateway) | Gateway |
| Yêu cầu mở luồng Gateway → Camera (`/stream`) | `v2|cam-stream|<cam_id>|<ts>|<ctr>|<fs>|<q>` | Camera (Gateway giữ) | `ctr` | Camera |
| Lệnh Server → Gateway | `<command_id>:<device_id>:<action>:<ts>` | Gateway | `command_id` (Gateway nhớ 16) | Gateway |
| Lệnh OTA | `<job_id>:<version>:<ts>` | Gateway | — | Gateway (chưa phủ checksum — V-06) |
| Ảnh Gateway → Server | `<gateway_id>:<ts>:<device_id>:<trigger>:<command_id>:<sha256_hex(body)>` | Gateway | không — V-12 | Backend |
| Uplink camera trực tiếp (WSS) | `<gateway_id>:<ts>:<device_id>:<session_id>` | Gateway | `session_id` do backend cấp | Backend |

Dạng v1 (`"<device_id>:<ts>"`) chỉ được nhận khi `DEVICE_HMAC_V1=true` (mặc định tắt → `PROTOCOL_V1_DISABLED`).

### 5.3. Đích: cấp phát và ghép nối không cần thao tác tay

Thiết kế ở [WiFi Provisioning](firmware/SMART_HOME_WIFI_PROVISIONING.md) và [Production Hardening](firmware/PRODUCTION_HARDENING.md) §6 — **chưa làm**:

| Bước | Cơ chế đích | Chống lại |
|---|---|---|
| Factory | Factory key duy nhất/thiết bị (hoặc khoá trong Digital Signature peripheral), flash mã hoá | Thiết bị giả xưng hàng chính hãng, đọc flash |
| Provision | BLE/SoftAP + ECDH (X25519), mật khẩu Wi-Fi mã hoá bằng khoá phiên ~10 phút | Nghe lén Wi-Fi lúc cài đặt |
| Activation | Whitelist node theo `home_id`, challenge–response bằng secret node | Node lạ ghép vào gateway nhà khác |
| Ghép ESP-NOW | Khung `PAIR_*` (0x30–0x33, đã dành chỗ trong `espnow_proto`), LMK sinh qua ECDH thay vì nạp tay | Lộ LMK qua CSV |

Nguyên tắc giữ cho cả đích: mỗi bước một loại khoá với vòng đời riêng (factory vĩnh viễn, khoá phiên provisioning vài phút,
secret thiết bị theo vòng đời thiết bị, chữ ký theo từng gói) — không dùng một khoá cho mọi mục đích.

---

## 6. GATEWAY AUTHENTICATION FLOW

```mermaid
sequenceDiagram
    participant GW as Gateway
    participant BK as Broker Mosquitto
    participant BE as Backend

    Note over GW,BK: Lớp truyền tải
    GW->>BK: TLS handshake + chứng chỉ client (CN = gateway_id)
    BK->>BK: Kiểm CA nội bộ, CRL, CN làm username/client id
    BK-->>GW: Kênh mTLS

    Note over GW,BE: Lớp ứng dụng (mỗi gói số đo)
    GW->>BK: publish gateway/{gw}/data (v2: sn_hmac, gw_hmac, ctr, data_raw)
    BK->>BK: ACL: CN có được ghi topic gateway/%u/data?
    BK->>BE: chuyển cho iot-backend-data
    BE->>BE: gateway_id payload = topic? v1 bị tắt?
    BE->>BE: Kiểm chữ ký gateway (secret giải mã trong RAM, so thời gian hằng)
    BE->>BE: Kiểm chữ ký node, node thuộc gateway, data_raw hợp lệ
    BE->>BE: UPDATE last_ctr nếu ctr lớn hơn (giành nguyên tử)
    alt Hợp lệ
        BE->>BE: Ghi sensor_data, phát sự kiện telemetry, cập nhật last_seen
    else Sai HMAC qua MQTT
        BE->>BE: Audit GATEWAY_AUTH_FAIL hoặc SENSOR_AUTH_FAIL, fail_count + 1
        alt fail_count đạt 5
            BE->>BE: Khoá thiết bị, audit DEVICE_BLOCKED (critical)
        end
    else Lệch giờ, phát lại, v1
        BE->>BE: Audit (REPLAY_ATTACK...), bỏ gói, KHÔNG tăng fail_count
    end
```

Code: `telemetry/features/ingest-mqtt/`, `telemetry/domain/ingest-auth.ts` (`authenticateTelemetry` — dùng chung với HTTP,
bất biến 4), `devices/domain/{signature-v2,gateway-signer,auth-failure}.ts`.

**Chính sách khoá (FR-12.2):** để kẻ ngoài không khoá được gateway thật bằng gói giả, chỉ lỗi `HMAC_MISMATCH` tới qua **MQTT**
(người gửi đã qua mTLS + ACL) mới tăng `fail_count` (ngưỡng 5, `devices/domain/auth-failure.ts`). Lỗi qua HTTP
(`POST /api/device/data`, ảnh camera, uplink WSS) chỉ audit và bị giới hạn theo `ip|gateway_id` (20 lần bị từ chối/15 phút →
429). Lệch giờ, phát lại, giao thức v1 không bao giờ khoá. Khoá trong DB **không** thu hồi chứng chỉ MQTT (V-11): gateway bị
khoá vẫn nối được broker nhưng mọi gói bị bỏ.

**Chiều xuống (lệnh):** backend ký `<command_id>:<device_id>:<action>:<ts>` bằng secret gateway (qua `getGatewaySigner`, secret
không rời module `devices`), publish QoS 1; Gateway kiểm `ts` ±300 s + chữ ký + `command_id` chưa thấy (nhớ 16) rồi mới
chuyển xuống Node; Node trả `CMD_ACK`, Gateway ký `v2|ack`; backend chỉ nhận ack khớp `command_id` đang chờ (5 s, học IR 15 s).

**Heartbeat và phát hiện nhân bản:** heartbeat ký `v2|hb` phủ `sha256(body_raw)` (gồm `nodes[]`, `ip`) + `ctr`. Heartbeat
**đúng chữ ký** nhưng uptime lùi, IP đổi qua lại hoặc `ctr` phát lại lặp lại trong 10 phút → audit `GATEWAY_DUPLICATE_SUSPECTED`
+ báo nhân viên (tối đa 1 lần/gateway/giờ), **không** tự khoá vì có thể báo nhầm (`devices/domain/gateway-clone-detector.ts`).

**Hai lớp độc lập:** mTLS chứng minh "kết nối đến từ thiết bị được cấp chứng chỉ"; HMAC chứng minh "gói này do chủ secret tạo,
chưa bị phát lại". Mất một lớp không làm sập lớp còn lại.

---

## 7. USER AUTHENTICATION FLOW

### 7.1. Dashboard (Admin/Operator)

```mermaid
sequenceDiagram
    actor U as Admin hoặc Operator
    participant FE as Console web
    participant BE as Backend

    U->>FE: Nhập username + mật khẩu
    FE->>BE: POST /api/dashboard/auth/login (X-Portal: admin hoặc operator)
    BE->>BE: Rate limit 10/15 phút theo IP và theo username
    BE->>BE: Tra user, so bcrypt (hash giả nếu không tồn tại)
    alt Hợp lệ, đúng vai trò nhân viên
        BE-->>FE: Set-Cookie sh_admin hoặc sh_operator (JWT typ=dashboard, tv, 8 giờ, HttpOnly, SameSite=Strict)
    else USER đăng nhập console
        BE-->>FE: 403 USE_MOBILE_APP + audit LOGIN_WRONG_CHANNEL
    else Sai
        BE-->>FE: 401 + audit LOGIN_FAILED
    end
    Note over FE,BE: Mỗi request: verify HS256 + typ + exp, nạp lại user, so tv với token_version
```

Thu hồi phía server **đã có** bằng `token_version` (đăng xuất, đổi mật khẩu, khoá tài khoản) — không cần danh sách `jti` trong
Redis như thiết kế cũ. Đích: MFA (TOTP) cho ADMIN, giới hạn IP truy cập console (V-16).

### 7.2. Mobile (User) — JWT + Refresh Token

```mermaid
sequenceDiagram
    actor U as Khách hàng
    participant APP as App Mobile
    participant BE as Backend

    U->>APP: Đăng nhập (email hoặc mã người dùng + mật khẩu)
    APP->>BE: POST /api/mobile/auth/login
    BE-->>APP: access_token (15 phút) + refresh_token (30 ngày, family mới)
    APP->>APP: Lưu cả hai trong flutter_secure_storage

    Note over APP,BE: Access token hết hạn (401) — refresh đơn luồng
    APP->>BE: POST /api/mobile/auth/refresh
    alt Token còn hiệu lực, chưa dùng
        BE->>BE: Thu hồi token cũ, trỏ replaced_by sang token mới (cùng family)
        BE-->>APP: Cặp token mới
    else Token đã bị thu hồi (dùng lại)
        BE->>BE: Thu hồi cả family + audit REFRESH_TOKEN_REUSED (critical)
        BE-->>APP: 401 REFRESH_TOKEN_REUSED — đăng nhập lại
    end
```

Code: `identity/features/refresh-session/refresh-session.handler.ts`, `mobile/lib/core/network/api_client.dart` (single-flight).
Dùng lại token chỉ thu hồi **family** đó (chuỗi phiên của lần đăng nhập đó, gồm cả token kẻ trộm lẫn token người dùng); access
token đang lưu hành tự hết hạn trong ≤ 15 phút. Tài khoản bị khoá khi refresh → thu hồi family.

### 7.3. Session Management

| Kênh | Thời hạn | Lưu trữ | Thu hồi |
|---|---|---|---|
| Console (ADMIN/OPERATOR) | 8 giờ | Cookie `sh_admin` / `sh_operator` (`HttpOnly`, `SameSite=Strict`, `Secure` khi production) | `token_version` |
| Cổng web khách | 7 ngày | Cookie `sh_user` | `token_version` |
| Mobile access token | 15 phút | Keystore/Keychain | `token_version` (WebSocket kiểm lại định kỳ) |
| Mobile refresh token | 30 ngày, xoay mỗi lần dùng | Keystore/Keychain; DB chỉ giữ SHA-256 | Dùng lại → thu hồi family; dọn token hết hạn định kỳ |
| WebSocket mobile `/api/mobile/ws` | Theo access token | — | Khung `auth` đầu tiên trong 10 s, ≤ 20 kết nối chưa xác thực/IP, lệch `token_version` → đóng `4401` |
| WebSocket camera (cookie) | Theo cookie | — | Kiểm `Origin` trước upgrade; kiểm lại phiên + quyền mỗi 30 s (§9.1) |
| Route legacy `/api/auth` | Cookie `token` | Không `Secure`, JWT không `tv` | **Không thu hồi được** (V-01) |

### 7.4. Biometric (chưa làm)

FaceID/vân tay (`local_auth`) **không thay** bước đăng nhập bằng mật khẩu đầu tiên — chỉ dùng mở khoá lại phiên đã có (mở
refresh token đã lưu) khi app bị khoá ([Mobile](architecture/MOBILE_APP_ARCHITECTURE.md) §17).

### 7.5. Kênh dịch vụ (AI Agent)

`/api/service/**` chỉ dành cho dịch vụ `agent/` trong mạng Docker: nginx trả 404 từ ngoài; backend yêu cầu Bearer
`SERVICE_API_TOKEN` (so thời gian hằng; chưa cấu hình → kênh tắt) **và** `requireActingUser` — credential của người dùng mà
agent thay mặt (cookie `sh_user` của web hoặc Bearer của mobile, chỉ vai trò USER). Quyền thật luôn là quyền của người dùng.
Chi tiết mô hình đe doạ: §9.2.

---

## 8. RBAC & PERMISSION MATRIX

### 8.1. Mô hình 2 tầng

```mermaid
flowchart TD
    SYS["Vai trò hệ thống<br/>quyết định vào kênh nào"] --> ADMIN["ADMIN<br/>/api/dashboard"]
    SYS --> OPERATOR["OPERATOR<br/>/api/dashboard + grant theo nhà"]
    SYS --> USER["USER<br/>/api/portal, /api/mobile"]
    USER --> HOME["Vai trò trong nhà<br/>quyết định làm gì"]
    HOME --> OWNER["OWNER"]
    HOME --> MEMBER["MEMBER"]
```

Cưỡng chế: tầng 1 ở guard của kênh (`app.module.ts`), tầng 2 ở `requireHomeMember` / `requireRoomAccess` /
`requireDeviceAccess` + ma trận `ROLE_PERMISSIONS` (`homes/domain/permissions.ts`). Client chỉ phản chiếu ma trận để ẩn nút —
backend vẫn từ chối.

### 8.2. Ma trận quyền hợp nhất

Quyền trong nhà (`ROLE_PERMISSIONS`): OWNER `view, control_device, rename, view_automation, create_automation, manage_any_rule,
manage_members`; MEMBER `view, control_device, rename, view_automation, create_automation, leave` (đổi 2026-12-04: trước có thêm
CONTROLLER/VIEWER/GUEST; bỏ hạn truy cập thành viên và bảng `member_device_access`).

| Hành động | ADMIN | OPERATOR (có grant) | OWNER | MEMBER |
|---|:---:|:---:|:---:|:---:|
| Quản lý nhân viên (`/team`) | ✅ | ❌ | ❌ | ❌ |
| Tạo nhà KIT, đăng ký Gateway thật, phát/thu hồi mã kích hoạt, gán chủ | ✅ | ✅ (đăng ký vào nhà đã có cần grant — V-03) | ❌ | ❌ |
| Tạm ngưng / mở lại nhà | ✅ | ❌ | ❌ | ❌ |
| Claim nhà bằng mã/QR | — | — | ✅ (tài khoản USER) | — |
| Đổi tên nhà (console) | ✅ | ⚠️ chỉ nhà chưa claim | — | — |
| Đổi tên nhà, phòng, thiết bị (app/web khách) | — | — | ✅ | ✅ |
| Điều khiển thiết bị (tay, hẹn giờ, Trợ lý AI) | ❌ (không có route) | ❌ | ✅ | ✅ |
| Khởi động lại gateway | ✅ | ✅ (không cần grant — thao tác vận hành) | ❌ | ❌ |
| Factory reset gateway | ✅ | ⚠️ cần grant (`403 ACCESS_GRANT_REQUIRED`) | ❌ | ❌ |
| Khoá / mở khoá, đổi tên, gán nhà cho thiết bị (console) | ✅ | ⚠️ cần grant nếu nhà đã claim | ❌ | ❌ |
| Xoá thiết bị (console) | ✅ | ❌ | ❌ | ❌ |
| Xem ảnh camera | ❌ (không có route) | ❌ | ✅ | ✅ |
| Xem camera trực tiếp | ❌ (quyền riêng tư) | ❌ | ✅ | ✅ |
| Xem thiết bị, số đo | ✅ | ✅ | ✅ | ✅ |
| Xem automation | ✅ (console) | ✅ | ✅ | ✅ |
| Tạo automation / sửa rule của mình | ❌ | ❌ | ✅ | ✅ |
| Sửa/xoá rule của người khác | ❌ | ❌ | ✅ | ❌ |
| Bật/tắt rule từ console | ✅ | ❌ | — | — |
| Mời / xoá thành viên | ❌ | ❌ | ✅ | ❌ |
| Rời nhà | — | — | ❌ (không có quyền `leave`) | ✅ |
| Upload firmware | ✅ | ❌ | ❌ | ❌ |
| Triển khai / rollback OTA | ✅ (mọi phạm vi) | ⚠️ chỉ phạm vi một nhà có grant | ❌ | ❌ |
| Log Center | ✅ 10 category, xoá được (V-05) | ⚠️ 5 category `gateway/device/provision/automation/ota`, chưa lọc theo grant (V-04) | ❌ | ❌ |
| Cấp / thu hồi grant Operator | ✅ | ⚠️ tự cấp break-glass ≤ 24 giờ, tự thu hồi grant của mình (V-03) | ❌ | ❌ |
| AI Usage (chi phí LLM) | ✅ xem + sửa bảng giá, ngân sách | ⚠️ chỉ xem | ❌ | ❌ |

Ký hiệu: ⚠️ = được nhưng có giới hạn ghi kèm. Nhà bị tạm ngưng: đọc được, mọi thao tác ghi → `409 HOME_SUSPENDED`.

### 8.3. Nguyên tắc thực thi

1. **Operator không có quyền ngầm định trên nhà nào** — dữ liệu khách chỉ hiện khi có grant còn hạn (`expires_at > now`, chưa
   `revoked_at`) qua `loadStaffScope`; mỗi lần xem ghi `OPERATOR_HOME_VIEWED`. **Đã làm** cho route V2; legacy vượt qua (V-01).
2. **Grant có thời hạn và lý do** — ADMIN cấp (`OPERATOR_ACCESS_GRANTED`) hoặc Operator tự cấp break-glass (≤ 24 giờ, ≤ 5 lần/24
   giờ, lý do ≥ 5 ký tự, audit warning + báo ADMIN). Đích: grant tự cấp phải được duyệt và báo OWNER (V-03).
3. **Thành viên thấy mọi thiết bị của nhà, không có hạn truy cập** — không còn danh sách thiết bị riêng theo người (đã bỏ 2026-12-04); không phải thành viên → 404, MEMBER làm việc của OWNER → 403.
4. **Mọi thay đổi quyền đều có audit**: `MEMBER_INVITED/JOINED/REMOVED/LEFT` (`MEMBER_ROLE_CHANGED` chỉ còn trong log cũ), `OPERATOR_ACCESS_GRANTED/REVOKED`,
   `OWNER_ASSIGNED`, `STAFF_CREATED/UPDATED/DELETED`.
5. **Mọi đường điều khiển dùng cùng kiểm tra** — bấm tay, hẹn giờ, automation, Trợ lý AI đều qua `requireDeviceAccess(control_device)`
   rồi `sendDeviceCommand`. Ngoại lệ còn mở: rule của thành viên đã rời nhà (V-13).

---

## 9. API SECURITY

| Hạng mục | Hiện trạng | Đích / còn thiếu |
|---|---|---|
| **HTTPS** | nginx chỉ HTTPS: 80 → 301, 443 TLS 1.2/1.3 với `web.crt` (CA nội bộ) cho web, mobile, thiết bị (`/api/device/**`, WSS camera) | Dev publish 5000/3000 HTTP (V-07); Let's Encrypt khi có tên miền ([Deploy VPS](guides/DEPLOY_VPS.md)) |
| **JWT** | HS256 ghim thuật toán, `typ` theo kênh (`dashboard`/`portal`/`access`), `tv`, `exp`; `JWT_SECRET` ≥ 32 ký tự bắt buộc, access mobile ký khoá riêng `MOBILE_JWT_SECRET` (hoặc dẫn xuất) | Xoay vòng secret có grace period |
| **Rate limit** | Nhiều tầng trong RAM (§1.4); đăng nhập theo cả IP và định danh; endpoint thiết bị đếm riêng lần bị từ chối | Redis khi chạy nhiều instance |
| **Input validation** | Kiểm tay ở controller; thân JSON 10 kb | Thư viện schema (tuỳ chọn) |
| **CORS** | Danh sách `FRONTEND_URL`, `credentials`, không `*` | — |
| **CSRF** | `SameSite=Strict` + `X-Portal` bắt buộc (`403 CSRF_CHECK_FAILED`); WS cookie kiểm `Origin`; POST vào agent cần `X-Portal: user` | — |
| **XSS** | React tự escape, không `dangerouslySetInnerHTML`, `helmet` cho `/api` | CSP, `X-Frame-Options`, `Referrer-Policy` ở nginx (V-08) |
| **SQL Injection** | Placeholder `?` 100 %, nội suy chỉ hằng/số đã kẹp | RLS theo `home_id` (P3) |
| **Response** | Lỗi biết trước có mã ổn định; 500 chỉ `{"error":"INTERNAL_ERROR"}`; UI map mã lỗi sang câu tiếng Việt (bất biến 10) | — |
| **Kênh nội bộ** | `/api/service` 404 từ ngoài (nginx), Bearer + `requireActingUser`, 30 lần thất bại/15 phút/IP | — |
| **Route legacy** | `/api/auth`, `/api/devices`, `/api/users`, `/api/audit-log`, `/api/notifications` còn mount | Gỡ hoặc chỉ bật ở dev (V-01, P0) |

### 9.1. Xem trực tiếp camera (live view)

Luồng: Camera —HTTP MJPEG trong Local AP (WPA2, mỗi yêu cầu `/stream` ký `v2|cam-stream`)→ Gateway —WSS
`/api/device/camera/live` (HMAC gateway)→ Backend → người xem: web `WSS /api/portal/cameras/:deviceId/live` (cookie `sh_user`)
hoặc mobile `WSS /api/mobile/cameras/:id/live` (khung `auth` đầu tiên mang access token). Hợp đồng: [API](API_DESIGN.md) §5.1,
§8, §9.1. Code: `backend/src/modules/camera/features/live-relay/`, `camera/domain/live-session.ts` (`LIVE_LIMITS`),
`core/ws/upgrade-router.ts`.

| Mối đe doạ | Kiểm soát đã có |
|---|---|
| Chiếm phiên xem qua trang web lạ (CSWSH — trình duyệt tự gửi cookie) | Bắt buộc header `Origin`: host phải trùng `Host`/`X-Forwarded-Host` hoặc nằm trong `FRONTEND_URL`; sai/thiếu → 403 trước upgrade. Cookie `HttpOnly`, `SameSite=Strict`. Kênh mobile không dùng cookie |
| Xem camera nhà khác / leo quyền | `requireDeviceAccess(view)` sau upgrade, báo bằng mã đóng: không thuộc nhà → `4404` (không lộ tồn tại, bất biến 6); mất quyền giữa chừng → `4403`; Admin/Operator không có endpoint xem trực tiếp (quyền riêng tư). Kiểm lại `token_version` + khoá tài khoản + quyền nhà mỗi 30 s (`4401`/`4403`) |
| Giả gateway đẩy hình | HMAC gateway trên `<gateway_id>:<ts>:<device_id>:<session_id>`, `ts` ±300 s, **và** `session_id` (UUID v4 do backend tạo) phải khớp camera + gateway; sai → audit, **không** khoá gateway, giới hạn 20 lỗi/15 phút theo `ip|gateway_id` → 429 |
| Phát lại yêu cầu upgrade trong ±300 s | Giảm nhẹ: uplink thứ hai của cùng phiên chỉ thay được uplink đang chạy khi uplink đó đã im ≥ 3 s (`409 LIVE_UPLINK_BUSY`); cần `session_id` đang sống (404 nếu không) |
| Dò / làm nghẽn upgrade (upgrade không qua rate limit Express) | Giới hạn theo IP đếm **trước** mọi truy vấn DB: uplink 30/phút/IP, người xem 60/phút/IP; mỗi user ≤ 2 luồng và ≤ 10 lần mở/phút (`4429`); mỗi camera ≤ 4 người xem (`4409`) |
| Lộ hình | Backend chỉ chuyển tiếp trong RAM, không ghi khung xuống đĩa/DB; khung > 200 KB bị bỏ; người xem chậm (đệm > 256 KB) bị bỏ khung |
| Chối bỏ | Audit `CAMERA_LIVE_VIEW_START` / `CAMERA_LIVE_VIEW_END` (`{duration_s, reason}`); log không chứa chữ ký, secret, `session_id` |
| Nghe lén chặng trong nhà | Camera → Gateway chạy trong WPA2 Local AP, yêu cầu luồng có chữ ký + `ctr` tăng ngặt; Gateway → Backend TLS với CA nội bộ, không tắt kiểm chứng (bất biến 3) |

**Rủi ro còn lại:**
- Lệnh `live_start` giả: broker đã mTLS + ACL nên chỉ danh tính `iot-backend-commands` publish được lệnh; nếu backend/broker bị
  chiếm, lệnh giả vẫn phải qua kiểm HMAC + `ts` của Gateway, và Gateway chỉ mở uplink tới **backend thật** — backend từ chối
  (`404 LIVE_SESSION_NOT_FOUND`) khi không có phiên khớp.
- Bộ đếm giới hạn, sổ phiên nằm trong RAM của **1 process** — nhiều instance cần Redis/định tuyến theo camera.
- Phát lại trong ±300 s chỉ giảm nhẹ; chặn hẳn cần nonce một lần cho chữ ký uplink.

### 9.2. Trợ lý AI (giọng nói/chữ) — mô hình đe doạ

Luồng: web khách (host khách `https://localhost/api/agent/*`, không Bearer → nginx chỉ chuyển cookie `sh_user` — lọc bỏ cookie khác —, kèm `X-Portal: user`; không có cookie → agent trả 401 `NO_TOKEN`, nginx không chặn 404) hoặc
mobile (`https://<IP>/api/agent/*`, có `Authorization: Bearer` → nginx bỏ Cookie; `admin.localhost`/`operator.localhost` → 404) → agent Python (STT + LLM, `agent/`) —
`/api/service/agent/**` → Backend. Hợp đồng và luật: [API](API_DESIGN.md) §5.1 "Trợ lý AI"; tổng quan: [AI Agent](AI_AGENT.md).
Đã chạy với OpenAI thật (2026-11-17); chưa red-team có hệ thống.

| Mối đe doạ | Kiểm soát |
|---|---|
| Agent giữ credential người dùng (chuyển tiếp) — agent bị chiếm = lộ phiên | Chỉ chuyển **đúng** cookie `sh_user` hoặc Bearer, giữ bằng `SecretStr`, không log, không đưa vào thông điệp lỗi, không lưu. Agent không publish cổng ở prod; đường vào duy nhất là nginx, chỉ ở host khách (`localhost`/`user.localhost`/IP): request có Bearer (mobile) bị bỏ Cookie, request không Bearer (web khách) chỉ được chuyển cookie `sh_user` (nginx lọc cookie khác bằng `map $agent_user_cookie`) và agent kiểm `X-Portal: user` cho POST; `admin.localhost`/`operator.localhost` trả 404; 30 req/phút/IP |
| Kênh service bị lạm dụng để hành động thay người khác | **Xác thực 2 lớp:** Bearer `SERVICE_API_TOKEN` **và** credential người dùng (`requireActingUser`, chỉ USER). Quyền thật là của người dùng: `requireDeviceAccess(control_device)` từng bước; nhà không thuộc quyền → 404; kênh `web`/`mobile` lấy từ phiên, không từ body |
| Prompt injection (tên thiết bị/phòng chứa "lệnh", câu nói cố ép LLM) | LLM **không có công cụ thực thi** — chỉ `ask_clarification`/`propose_plan` (strict schema). Tên là dữ liệu JSON, prompt dặn bỏ qua "lệnh" trong dữ liệu. Danh mục hành động cố định (đèn/quạt/điều hoà: `turn_on/off`, `set_temp`), không có khoá cửa; nhãn hành động do backend sinh |
| LLM "bịa" hoặc làm sai rồi tự chạy | Một bước chỉ chạy ngay/tự hẹn giờ khi là **lệnh rõ** — đủ **R1–R5 và C1–C5** kiểm tất định từ câu gốc (`agent/domain/explicit-step.ts`, `step-rules.ts`; chi tiết [API](API_DESIGN.md) §5.1): **R1** không phải câu điều kiện; **R2** không phải câu hỏi/kể lại; **R3** không phủ định/quá khứ/ý định trong 3 token trước động từ; **R4** bước chạy ngay không kèm giờ/dấu hiệu hoãn, dấu hiệu lặp ("mỗi ngày…") buộc xác nhận; **R5** bước hẹn giờ có biểu thức giờ khớp giá trị ("8h" trần là mơ hồ); **C1** `evidence_span` là cụm nguyên vẹn của câu sau chuẩn hoá; **C2** có từ chỉ đúng loại tải; **C3** động từ đúng hướng (đặt nhiệt độ phải có đúng số đó); **C5** đúng **một** thiết bị. Không đủ → chờ xác nhận. Lệnh rõ ghi `scheduled_actions` (`origin = ai_agent`) + `device_commands` + `user_behavior_logs` + audit `AGENT_REQUEST_CREATED`; lịch huỷ được tới lúc chạy, trần 50 lịch/nhà. Bước chờ xác nhận gắn `request_hash`, hết hạn 5 phút, chỉ người tạo xác nhận (khác → 404), `UPDATE … WHERE status='pending'` chống xác nhận 2 lần (bất biến 8) |
| Dữ liệu gửi OpenAI | LLM nhận giờ nhà, vai trò, tên phòng/thiết bị, trạng thái, khí hậu, **mã tạm** (`r1`, `d1`) và lịch sử hội thoại hiện tại. **Không** nhận ID thật, tên nhà, tên/email thành viên, secret, ảnh. Audio/câu nói gửi OpenAI để STT/LLM (web báo ở lần mở đầu); **không** lưu audio, câu nói gốc hay transcript ở bất kỳ tầng nào (`agent_requests` chỉ có `summary` ≤ 200 ký tự) |
| Tốn tiền / DoS qua STT, LLM | Backend xác thực người dùng + nhà (`context`) **trước** khi gọi STT; agent giới hạn 10 yêu cầu/phút/người + 200/ngày/nhà (RAM); nginx 30 req/phút/IP (`limit_req`, burst 10); tổng ~40 s/yêu cầu; audio ≤ 1 MiB, nginx chặn thân > 2 MB; chi phí theo dõi ở tab AI Usage |
| Rò thông tin qua log | Không log cookie/token/audio/câu nói; audit `AGENT_REQUEST_*` chỉ id, số bước, mã lỗi; số liệu AI Usage không có nội dung |

**Rủi ro còn lại (chấp nhận — người dùng chốt 2026-11-15):** STT nghe sai mà câu sai vẫn đủ R1–R5, C1–C5 thì lệnh **vẫn chạy
ngay**; không giới hạn số bước chạy ngay ngoài trần 10 bước/yêu cầu của schema; không có nút hoàn tác (người dùng tự bật/tắt
lại). Thiệt hại bị giới hạn bởi danh mục hành động cố định, quyền thật của người dùng, audit + `user_behavior_logs` để truy vết.
**Giới hạn đã biết của luật "lệnh rõ"** (luật nghiêng về hỏi lại nên thường chỉ làm phải xác nhận thêm): "tắt cả đèn lẫn quạt"
mất động từ; người gõ không dấu bị xét bảo thủ ("da bat den" bị coi là "đã"); hai thiết bị cùng loại cùng phòng trong một câu;
"12 giờ tối", "8 giờ kém 15" coi là mơ hồ; hai mệnh đề cùng đoạn có thể lẫn phạm vi giờ; tên thiết bị trùng chữ tên phòng chấm
điểm theo độ dài; ký tự vô hình (ZWSP) chưa xử lý riêng; danh sách từ khoá là tĩnh nên diễn đạt lạ vẫn có thể lọt. Ngoài ra:
giới hạn tần suất của agent nằm trong RAM 1 process; kẻ chạy được lệnh trong mạng Docker và biết `SERVICE_API_TOKEN` vẫn cần
credential người dùng hợp lệ; agent bị chiếm gửi được câu gốc tuỳ ý để qua luật "lệnh rõ" — ngoài mô hình đe doạ vì vẫn cần
credential người dùng + token dịch vụ; audit `AGENT_REQUEST_CREATED` ghi IP/UA của container agent; agent tắt chỉ làm
`/api/agent/` trả 502.

---

## 10. SECRET MANAGEMENT

| Loại secret | Sinh ra khi nào | Lưu ở đâu (hiện tại) | Ai đọc được | Đích |
|---|---|---|---|---|
| **Secret HMAC thiết bị** (gateway, node, camera) | `npm run hw:rotate` (phần cứng thật) hoặc `randomSecretHex(32)` (thiết bị mô phỏng KIT) | Thiết bị: NVS `identity/device_secret` (bản rõ); Gateway giữ thêm secret camera `nodes/<i>_secret`; Cloud: `devices.secret_key` AES-256-GCM | Chỉ `device-secret.repository.ts`; module khác dùng `getGatewaySigner()` (`{sign, verify}`, không nhận secret) | NVS Encryption; khoá trong DS peripheral |
| **LMK ESP-NOW** | `hw:rotate --what lmk` | NVS node/camera `pairing/session_key` ↔ gateway `nodes/<i>_lmk` | Thiết bị | Sinh qua ECDH lúc ghép nối |
| **Chứng chỉ + khoá client MQTT** | `infra/pki/gen_mqtt_client.sh <gateway_id>` | Gateway NVS `cloud/mqtt_cert|mqtt_key`; máy cấp phát `infra/mosquitto/certs/issued/` (gitignore) | Broker kiểm; không ai cần đọc lại khoá riêng | CSR sinh trên thiết bị, khoá không rời chip |
| **CA nội bộ** (`ca.key`) | `infra/pki/gen_mqtt_certs.sh <IP>` | Máy cấp phát, gitignore; mã hoá AES-256 nếu đặt `CA_KEY_PASS` (không bắt buộc) | Người vận hành | Bắt buộc passphrase, CA offline/HSM |
| **`DEVICE_SECRET_KEY`** | Lúc triển khai | `backend/.env` (gitignore) | Backend | KMS/Vault, envelope encryption |
| **`JWT_SECRET`, `MOBILE_JWT_SECRET`** | Lúc triển khai (≥ 32 ký tự; thiếu khoá mobile thì dẫn xuất) | `backend/.env` | Backend | Secret manager + xoay vòng |
| **`SERVICE_API_TOKEN`** | Lúc triển khai | `backend/.env` + `agent/.env` | Backend, agent | — |
| **`OPENAI_API_KEY`** | Lúc cấu hình agent | `agent/.env` | Agent | — |
| **Mã kích hoạt** | Tạo nhà KIT / phát lại mã | DB chỉ lưu SHA-256 (`code_hash`); bản rõ trả đúng 1 lần | Không ai đọc lại được | — |
| **Refresh token** | Đăng nhập / refresh | DB chỉ lưu SHA-256; app lưu keystore | — | — |
| **Mật khẩu Wi-Fi nhà** | Người cấp phát nhập | NVS gateway `wifi/password` (bản rõ) | Thiết bị | Provisioning BLE/SoftAP + NVS Encryption |
| **Chứng chỉ web** (`web.crt/key`) | `gen_mqtt_certs.sh` | `infra/mosquitto/certs/` (gitignore) | nginx | Let's Encrypt cho tên miền thật |

**Nguyên tắc bất biến (đang giữ):** mỗi secret chỉ có bản đọc được ở **đúng nơi cần dùng** (thiết bị sở hữu nó) và **một bản mã
hoá** ở Cloud để kiểm chữ ký; Gateway **không** giữ secret Node (khác Prototype `KNOWN_SENSORS[]`); không secret nào xuất hiện
trong response, log hay git (bất biến 1–3). Job CI "Bảo mật repo" chặn commit file bí mật (`*.key`, `.env`, `config_*.h`,
`nvs_dev.csv`) và chuỗi tắt kiểm chứng TLS.

---

## 11. KEY MANAGEMENT & ROTATION

| Loại khoá | Hiện trạng xoay vòng | Kích hoạt bởi |
|---|---|---|
| Secret HMAC thiết bị | `npm run hw:rotate -- --what secrets [--only <id>]` sinh mới, sửa CSV NVS (có `.bak`), rồi nạp lại NVS + `npm run hw:register` (đặt lại bộ đếm). Không xoay định kỳ | Thay gateway, factory reset, nghi lộ (khoá vì HMAC sai nhiều lần, `GATEWAY_DUPLICATE_SUSPECTED`), mất thiết bị |
| LMK ESP-NOW | `hw:rotate -- --what lmk` | Như trên |
| Chứng chỉ client gateway | Hạn 825 ngày; cấp lại `gen_mqtt_client.sh <id> --force` (**không** tự thu hồi bản cũ — V-11); thu hồi `--revoke` + khởi động lại/HUP broker | Hết hạn, mất thiết bị |
| CA nội bộ | RSA-2048, hạn 3650 ngày; thay CA = cấp lại mọi chứng chỉ | Lộ `ca.key` |
| Refresh token | Xoay **mỗi lần dùng**; dùng lại → thu hồi family | Mỗi `POST /api/mobile/auth/refresh` |
| Phiên JWT | Không xoay secret; thu hồi theo người dùng bằng `token_version` | Đăng xuất, đổi mật khẩu, khoá tài khoản |
| `JWT_SECRET` / `MOBILE_JWT_SECRET` | **Chưa hỗ trợ** — đổi là mọi phiên mất hiệu lực | Đích: 6–12 tháng, chấp nhận secret cũ + mới trong thời gian ngắn |
| `DEVICE_SECRET_KEY` | **Chưa hỗ trợ** xoay (mất khoá = đăng ký lại thiết bị) | Đích: KMS envelope encryption (khoá dữ liệu tự xoay, không giải mã lại toàn bộ) |

**Nguyên tắc:** khoá càng gần người dùng (refresh token) càng xoay nhanh và tự động; khoá càng gần phần cứng/hạ tầng (secret
thiết bị, CA) xoay chậm nhưng **phải có quy trình** — hiện có script cho secret, LMK, chứng chỉ; còn thiếu cho secret phía server.

---

## 12. DATABASE SECURITY

| Hạng mục | Hiện trạng | Đích |
|---|---|---|
| **Mã hoá secret khi lưu** | AES-256-GCM `enc1:` + AAD `device-secret|<device_id>` (`devices/domain/secret-box.ts`), khoá `DEVICE_SECRET_KEY`; dev thiếu khoá → bản rõ | KMS/Vault; mã hoá đĩa/volume cho toàn DB (PostgreSQL gốc không có TDE) |
| **Băm** | bcrypt 12 cho mật khẩu; SHA-256 cho refresh token, mã kích hoạt | — |
| **Truy cập cột nhạy cảm** | Chỉ `device-secret.repository.ts` SELECT `secret_key`; read model/DTO không có cột này; `check:arch` giữ ranh giới module | Tách bảng secret, role DB riêng chỉ đọc bảng đó |
| **Role DB** | Role app `LOGIN`, không superuser, nhưng **owner database** (`00_init.sh`) | Role migration (owner) ≠ role app (chỉ DML cần thiết) — V-05 |
| **Audit log** | `audit_log` ghi qua module `audit`; ADMIN xoá được theo category (ghi `LOGS_DELETED`, dòng đó không xoá được); `DATA_RECV` tự cắt còn 150/thiết bị | Append-only: `REVOKE UPDATE, DELETE` cho role app, bỏ API xoá, hash chain hoặc đẩy ra syslog/WORM (V-05) |
| **Soft delete** | Chưa — xoá thiết bị là xoá cứng; nhà `suspended`, tài khoản `locked` | `deleted_at` + job dọn có kiểm soát |
| **Cô lập theo nhà** | Ở tầng ứng dụng (`requireHomeMember`, read model lọc `home_id`) | RLS PostgreSQL theo `home_id` (P3) |
| **Mạng** | `127.0.0.1:5433` (dev), prod không publish; backend ↔ Postgres trong mạng Docker | TLS tới DB nếu tách máy |
| **Transaction** | Ghi nhiều bảng (tạo nhà, claim, đăng ký gateway) trong 1 transaction, khoá `FOR UPDATE` chống chạy song song (bất biến 9) | — |
| **Lưu giữ** | Số đo 8 ngày, ảnh 7 ngày, refresh token hết hạn được dọn | Chính sách xoá/ẩn danh khi xoá tài khoản (NFR-S5) |

---

## 13. FIRMWARE SECURITY

| Hạng mục | Hiện trạng | Đích |
|---|---|---|
| **TLS** | Gateway kiểm CA nhúng + hostname cho MQTT và HTTPS, không có `skip_cert_common_name_check`/`setInsecure()`; plaintext chỉ với cờ DEV mặc định `n` | — |
| **Credential** | Trong NVS, không trong code/git; không log | NVS Encryption (khoá HMAC eFuse trên ESP32-S3) |
| **Chữ ký + bộ đếm** | `firmware/common/security_manager` dùng chung 3 project; `sm_counter` có sàn NVS | Bộ đếm cho khung lệnh ESP-NOW (V-09) |
| **Firmware Signature** | Chưa có | ECDSA code-signing, khoá ký offline, gateway giữ public key |
| **Checksum** | Hợp đồng OTA có `checksum_sha256` nhưng chữ ký lệnh không phủ nó (V-06) | Chữ ký phủ toàn manifest `v2|ota|<gw>|<job>|<version>|<target>|<sha256>|<size>|<ts>` |
| **OTA** | Lệnh được kiểm chữ ký rồi **chỉ ghi log**; `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y` trên 3 board | Tải HTTPS, kiểm hash + chữ ký, chống hạ cấp (`APP_ANTI_ROLLBACK`), self-test rồi mới đánh dấu hợp lệ ([Firmware](firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §14) |
| **Secure Boot v2** | Chưa | Bật trên bản production, khoá ký tách khỏi máy build ([Production Hardening](firmware/PRODUCTION_HARDENING.md)) |
| **Flash Encryption** | Chưa | Release mode — chống dump flash (quan trọng với camera đặt ngoài cửa) |
| **Cổng debug** | Console UART/USB-Serial-JTAG mở, JTAG chưa khoá eFuse | `DIS_USB_JTAG`, `DIS_PAD_JTAG`, `SECURE_DOWNLOAD` |
| **Đầu vào cục bộ** | HTTP cục bộ của Gateway kiểm rẻ trước (IP Local AP → camera đã ghép → có giờ → chữ ký → `ctr` → kích thước) rồi mới đọc thân ảnh | — |

Ba cờ eFuse là thao tác **không đảo ngược** — chỉ thử trên board dự phòng trước ([Production Hardening](firmware/PRODUCTION_HARDENING.md) §8).

---

## 14. LOGGING & SECURITY MONITORING

### 14.1. Phân loại log

Một bảng `audit_log`, phân loại bằng `category` + `severity` (danh mục `audit/domain/event-catalog.ts`); Log Center
`GET /api/dashboard/logs/:category`.

| Category | Sự kiện tiêu biểu (severity) | Ai đọc |
|---|---|---|
| `security` | `GATEWAY_AUTH_FAIL`, `SENSOR_AUTH_FAIL`, `REPLAY_ATTACK`, `PRIVILEGE_ESCALATION`, `SENSOR_GATEWAY_MISMATCH`, `CLAIM_RATE_LIMITED`, `LOGIN_WRONG_CHANNEL`, `GATEWAY_DUPLICATE_SUSPECTED` (warning); `REFRESH_TOKEN_REUSED`, `DEVICE_BLOCKED` (critical) | ADMIN |
| `auth` | `LOGIN_SUCCESS`, `LOGIN_FAILED`, `LOGOUT`, `REGISTER`, `PASSWORD_CHANGED`, `ACCOUNT_LOCKED` | ADMIN |
| `provision` | `HOME_CREATED`, `ACTIVATION_CODE_CREATED/REVOKED`, `ACTIVATION_SUCCESS/FAILED`, `OWNER_ASSIGNED`, `HOME_STATUS_CHANGED` | ADMIN, Operator |
| `gateway` / `device` | `GATEWAY_ONLINE/OFFLINE/RESTART/FACTORY_RESET`, `DEVICE_REGISTER`, `DEVICE_STATUS_CHANGE`, `DEVICE_COMMAND(_FAILED)`, `DEVICE_DELETE` | ADMIN, Operator |
| `mqtt` | `DATA_RECV` (giữ 150/thiết bị), `MQTT_CONNECTED/DISCONNECTED` | ADMIN |
| `activity` | Thành viên, hẹn giờ, Trợ lý AI (`AGENT_REQUEST_*`), camera live (`CAMERA_LIVE_VIEW_*`), `OPERATOR_HOME_VIEWED`, grant | ADMIN |
| `automation` / `ota` / `error` | Rule, OTA, `UNHANDLED_ERROR` | ADMIN (Operator: `automation`, `ota`) |

Mỗi dòng có IP (`getClientIp`), user agent, `home_id`, `device_id`, `details` JSON — **không** có mật khẩu, token, secret, chữ
ký (bất biến 2). Còn thiếu: append-only (V-05), lọc theo grant cho Operator (V-04), đẩy log ra hệ thống ngoài.

### 14.2. Phát hiện và phản ứng

| Điều kiện | Phản ứng hiện tại | Đích |
|---|---|---|
| 5 lỗi `HMAC_MISMATCH` qua MQTT của một thiết bị | Khoá thiết bị (`blocked`) + `DEVICE_BLOCKED` (critical); lỗi qua HTTP/ảnh/WS chỉ giới hạn theo `ip|gateway_id` | Thu hồi luôn chứng chỉ khi khoá gateway (V-11) |
| Gói phát lại (`ctr` ≤ `last_ctr`) | `401 REPLAYED` + `REPLAY_ATTACK` | — |
| Heartbeat đúng chữ ký nhưng uptime lùi / IP đổi qua lại / `ctr` phát lại trong 10 phút | `GATEWAY_DUPLICATE_SUSPECTED` + thông báo nhân viên (≤ 1 lần/gateway/giờ), không tự khoá | — |
| Đăng nhập sai | Rate limit 10/15 phút theo IP và theo tài khoản, `LOGIN_FAILED` | Cảnh báo khi nhiều IP cùng mẫu (botnet), khoá tạm tài khoản |
| Thử mã kích hoạt | 5/giờ/mã, 5/15 phút + 20/ngày/tài khoản, 20/giờ/IP; mọi lượt ghi `activation_logs`; vượt → `CLAIM_RATE_LIMITED` | — |
| Refresh token dùng lại | Thu hồi family + `REFRESH_TOKEN_REUSED` (critical) | Cảnh báo tức thời tới ADMIN |
| Operator tự cấp grant | Audit warning + thông báo ADMIN | Duyệt trước, báo OWNER (V-03) |

---

## 15. THREAT MODEL

> STRIDE (Spoofing, Tampering, Repudiation, Information Disclosure, Denial of Service, Elevation of Privilege) cho từng thành
> phần. Mỗi ô: **kiểm soát đang có** → *rủi ro còn lại*. Kịch bản demo chọn từ bảng này: `tests/security/DEMO_THREAT_MODEL.md`.

| Thành phần | Spoofing | Tampering | Repudiation | Info Disclosure | DoS | Elevation of Privilege |
|---|---|---|---|---|---|---|
| **Gateway** | mTLS (CN = `gateway_id`) + HMAC v2 → *cầm board là lấy được cả hai (V-02)* | TLS + chữ ký phủ nội dung | Audit mọi lỗi xác thực, heartbeat ký → *không LWT* | Không giữ secret Node, log không in secret → *NVS bản rõ (V-02)* | Rate limit HTTP theo `ip|gateway_id`, khoá chỉ khi lỗi qua MQTT → *SNTP giả gây lệch giờ (V-14)* | ACL theo CN: không gửi được lệnh, không đọc topic gateway khác |
| **Node** | Chữ ký `v2|sn` bằng secret riêng; Gateway không giả được | Chữ ký phủ `sha256(data_raw)` | `source` của mọi lần bật/tắt ghi `user_behavior_logs` | ESP-NOW CCMP → *PMK mặc định (V-09)* | Ít rủi ro (không nhận request từ Internet) | Không có quyền hệ thống |
| **Camera** | `v2|cam-up` / `v2|cam-stream` bằng secret camera + `ctr` | WPA2 Local AP → *ảnh không có hash trong chữ ký (V-10)* | Audit `CAMERA_LIVE_VIEW_*` | Ảnh chỉ qua API có kiểm quyền; live không ghi đĩa | Giới hạn upgrade/luồng/người xem | — |
| **MQTT Broker** | mTLS bắt buộc, không anonymous | TLS ≥ 1.2 | Log broker (không debug) | Không `$SYS`, gateway không đọc dữ liệu gateway khác | *Flood kết nối TLS từ client có cert* | ACL theo CN, 4 danh tính backend → *ACL chưa theo `home_id`* |
| **Backend API** | JWT HS256 + `typ` + `tv`, Bearer dịch vụ + acting user → *JWT legacy (V-01)* | SQL tham số, kiểm đầu vào, thân 10 kb | Audit 10 category → *xoá được (V-05)* | 404 cho nhà không thuộc quyền, DTO không có secret → *Log Center/gateway list (V-04)* | Rate limit nhiều tầng (RAM, 1 instance) | RBAC 2 tầng, grant Operator → *legacy (V-01), tự cấp grant (V-03)* |
| **Web** | Cookie HttpOnly/Strict/Secure + `X-Portal` → *dev HTTP (V-07)* | React escape | — | Không hiển thị secret | — | Ẩn nút chỉ là UX; backend quyết định → *không CSP (V-08)* |
| **Mobile** | Bearer + refresh xoay vòng, keystore | TLS với CA nội bộ → *chưa ép `https://` (V-15)* | — | Token trong keystore | — | Như backend |
| **AI Agent** | Bearer dịch vụ + credential người dùng | Chỉ đề xuất; backend luật tất định | `agent_requests`, audit `AGENT_REQUEST_*` | Không gửi ID thật/tên người cho LLM, không lưu audio/câu nói | Rate limit agent + nginx, timeout 40 s | Không có công cụ thực thi; quyền của chính người dùng |
| **Database** | Role riêng, chỉ localhost | Chỉ backend ghi | *Audit xoá được (V-05)* | Secret AES-GCM, hash token/mã | — | *Role app là owner (V-05), không RLS* |

---

## 16. ATTACK SCENARIOS

Mỗi kịch bản: mô tả → **hiện trạng** → kiểm bằng gì. Script trong `tests/security/` cần stack đang chạy và ID/secret thiết bị
test (không tự đọc từ DB); hướng dẫn: `tests/security/ATTACK_SIMULATION_GUIDE.md`, `LINUX_ATTACK_GUIDE.md`.

### 16.1. Giả mạo Gateway (Gateway Spoofing)

**Kịch bản:** dựng một ESP32 tự xưng gateway của khách khác để gửi dữ liệu giả hoặc đọc trộm topic không thuộc mình.
**Prototype:** khả thi — broker ẩn danh, topic không ACL, secret từng lộ qua `/api/device/sensors`.
**Hiện trạng:** **thấp** — cần chứng chỉ client do CA nội bộ ký (chưa thu hồi) với CN đúng `gateway_id`; ACL chỉ cho topic của
chính CN đó; `gateway_id` trong payload phải khớp topic; vẫn phải có secret gateway để ký HMAC. Kẻ tấn công phải vượt **cả 3
lớp**. Đường duy nhất còn lại là lấy cả chứng chỉ lẫn secret từ flash của gateway thật (V-02, §16.10).
**Kiểm:** `bash tests/security/check_mqtt_tls.sh <IP>` (không cert / cert do CA khác ký bị từ chối),
`bash tests/security/check_mqtt_acl.sh <gateway_id>` (ACL theo CN; cert đã thu hồi — phép thử R).

### 16.2. Giả mạo Device/Node (Device Spoofing)

**Kịch bản:** Node giả chèn số đo hoặc nhận lệnh.
**Hiện trạng:** chèn số đo giả cần secret của đúng node đó (chữ ký `v2|sn` do backend kiểm; Gateway không có secret Node nên
Gateway bị chiếm cũng không giả được). Gói của node không thuộc gateway đã ký → `SENSOR_GATEWAY_MISMATCH`. Ở chặng radio, Gateway
chỉ nhận khung từ peer đã đăng ký với LMK riêng (CCMP). Ghép nối tự động (whitelist + challenge–response) **chưa làm** — node
được ghép thủ công bằng NVS.
**Kiểm:** `attack_demo_extended.sh` S5 (gateway bị chiếm giả Node → 401).

### 16.3. Replay Attack

**Kịch bản:** bắt một gói hợp lệ rồi gửi lại.
**Hiện trạng:** **rất thấp** với số đo và heartbeat — ngoài cửa sổ ±300 s (`TIMESTAMP_EXPIRED`), bộ đếm `ctr` tăng ngặt được
giành bằng `UPDATE devices SET last_ctr = ? WHERE … last_ctr < ?` → gói lặp trong cửa sổ bị `401 REPLAYED` + `REPLAY_ATTACK`;
`ctr` quá xa tương lai (> now + 1 ngày) bị chặn. Camera ↔ Gateway có `ctr` (RAM gateway). **Còn mở:** ack (`command_id` dùng
một lần), sự kiện camera (chống lặp 60 s), ảnh lên server (trùng bản ghi trong ±300 s, bị rate limit + trần ảnh) chưa có `ctr`
(V-12); khung lệnh ESP-NOW chỉ có cửa sổ 8 seq (V-09).
**Kiểm:** `attack_demo.sh` (phát lại trong/ngoài cửa sổ), `lib_v2.sh --selftest`.

### 16.4. MITM (Man-in-the-Middle)

**Kịch bản:** kẻ trên cùng LAN/kiểm soát router chặn và sửa lưu lượng Gateway ↔ Server hoặc người dùng ↔ Server.
**Hiện trạng:** **thấp** — MQTT mTLS (gateway kiểm CA + hostname), HTTPS/WSS với CA nội bộ, không tắt kiểm chứng ở bất kỳ tầng
nào (bất biến 3); chữ ký HMAC vẫn chặn sửa nội dung ngay cả khi TLS bị phá. **Còn lại:** dev publish cổng HTTP 5000/3000
(V-07); không HSTS nên lần truy cập đầu có thể bị SSL-strip (V-08); chặng Camera ↔ Gateway chỉ WPA2 (V-10).

### 16.5. MQTT Sniffing

**Kịch bản:** nghe lén payload MQTT để biết thói quen sinh hoạt (nhiệt độ, đèn bật/tắt).
**Hiện trạng:** **thấp** — chỉ có listener TLS 8883; client không cert không vào được broker; gateway có cert cũng không subscribe
được `#`, `gateway/+/data` hay `$SYS/#`. Dữ liệu hành vi được coi là nhạy cảm ([Backend](architecture/BACKEND_REFACTOR_SMARTHOME.md) §18,
[Database](architecture/DATABASE_REFACTOR_SMARTHOME.md) §7.12).

### 16.6. Credential Leak (rò rỉ secret)

**Kịch bản:** secret lộ qua (a) API thiết kế sai, (b) dump firmware, (c) commit nhầm vào git, (d) hiển thị trên UI.
**Prototype:** đã xảy ra ở cả 4 điểm.
**Hiện trạng:** (a) `/api/device/sensors` đã gỡ, response không chứa secret, chỉ một repository đọc cột secret; (c) không file bí
mật nào từng được commit (kiểm `git log --all --diff-filter=A`), CI chặn; tài liệu Firmware từng lộ Wi-Fi thật ở commit `407eb1d`
(còn trong lịch sử git — nên đổi mật khẩu Wi-Fi đó); (d) UI không hiển thị secret. **Còn mở:** (b) NVS bản rõ, chưa Flash
Encryption/Secure Boot (V-02); mất `DEVICE_SECRET_KEY` = phải đăng ký lại thiết bị.

### 16.7. API Abuse

**Kịch bản:** gọi API liên tục để dò mã kích hoạt, quét id, làm quá tải.
**Hiện trạng:** **thấp** cho 1 instance — mã kích hoạt ~60 bit, giới hạn theo mã + tài khoản + IP, mọi lượt thử ghi
`activation_logs`; id tài nguyên không thuộc quyền trả 404 giống id không tồn tại; rate limit chung 6000/5 phút/IP. **Còn lại:**
rate limit trong RAM (phân tán qua nhiều instance sẽ vượt được — cần Redis trước khi scale).

### 16.8. Privilege Escalation

**Kịch bản:** Operator (hoặc tài khoản Operator bị chiếm) thao tác dữ liệu/thiết bị của khách ngoài phạm vi được giao; thành
viên `MEMBER` cố làm việc của OWNER (mời/xoá thành viên, sửa rule người khác).
**Hiện trạng:** route V2 chặn — Operator không grant → `403 ACCESS_GRANT_REQUIRED`; `MEMBER` mời/xoá thành viên → 403; không phải thành viên → 404. **Còn mở (Medium–High):** route legacy (`POST /api/auth/login` → `GET /api/devices/<id>/data`,
`PATCH /api/devices/<id>/status`) cho Operator không grant đọc và khoá thiết bị mọi nhà (**V-01**); Operator tự cấp grant 24 giờ
rồi đặt lại secret gateway qua register-gateway (**V-03**); Log Center/gateway list (**V-04**).
**Kiểm:** `attack_demo.sh` S5 (Node đóng vai Gateway), `attack_demo_extended.sh` S9 (khách vào Dashboard, token sai kênh,
Operator đọc nhật ký bảo mật / quản lý nhân viên, Operator không grant → `403 ACCESS_GRANT_REQUIRED`; S9g báo route legacy còn
mount — V-01) và S10 (khách B đọc/điều khiển nhà A → 404).

### 16.9. Brute Force

**Kịch bản:** dò mật khẩu console/app hoặc mã kích hoạt.
**Hiện trạng:** **thấp** — 10 lần/15 phút theo IP **và** theo tài khoản, bcrypt 12 làm chậm mỗi lần thử, phản hồi đồng thời gian
cho tài khoản không tồn tại; mã kích hoạt như §16.7. **Còn lại:** không MFA cho ADMIN (V-16); rate limit trong RAM.

### 16.10. Chiếm thiết bị vật lý

**Kịch bản:** tháo gateway (hoặc chỉ cắm USB) → `esptool.py read_flash` → giải NVS → có secret gateway, khoá riêng MQTT, LMK,
mật khẩu Wi-Fi → dựng gateway giả hợp lệ, giải mã ESP-NOW, vào LAN nhà; ghi đè firmware độc hại.
**Hiện trạng:** **khả thi (V-02, High khi cầm được board)**. Phạm vi thiệt hại giới hạn ở **một nhà** nhờ secret và chứng chỉ
riêng từng thiết bị + ACL theo CN. Phản ứng hiện có: thu hồi chứng chỉ (`--revoke`), `hw:rotate` + `hw:register`, phát hiện
nhân bản nếu board thật vẫn chạy song song.
**Giảm thiểu đích:** Secure Boot v2 + Flash Encryption + NVS Encryption + khoá JTAG/ROM download; khoá riêng trong Digital
Signature peripheral ([Production Hardening](firmware/PRODUCTION_HARDENING.md)).

---

## 17. SEQUENCE DIAGRAMS

### 17.1. MQTT TLS Handshake (Gateway ↔ Broker, mTLS)

```mermaid
sequenceDiagram
    participant GW as Gateway (esp-mqtt + mbedTLS)
    participant BK as Mosquitto :8883

    GW->>BK: ClientHello (TLS 1.2 hoặc 1.3)
    BK-->>GW: ServerHello + server.crt + CertificateRequest (require_certificate true)
    GW->>GW: Kiểm server.crt bằng CA nhúng + hostname/IP trong SAN
    GW->>BK: Chứng chỉ client (CN = gateway_id) + CertificateVerify (chứng minh sở hữu khoá riêng)
    BK->>BK: Kiểm chứng chỉ client: đúng CA, còn hạn, không nằm trong ca.crl
    BK-->>GW: Finished — kênh mã hoá, xác thực 2 chiều
    GW->>BK: CONNECT (client id bị thay bằng CN)
    Note over GW,BK: Từ đây mọi publish/subscribe qua kênh mã hoá, bị ACL kiểm theo CN
```

Kiểm bằng `bash tests/security/check_mqtt_tls.sh <IP>`; cách dựng: [MQTT TLS](guides/MQTT_TLS.md).

### 17.2. Full Chain: Node → Gateway → Backend (HMAC 2 lớp + TLS)

```mermaid
sequenceDiagram
    participant N as Node
    participant GW as Gateway
    participant BK as Broker (mTLS)
    participant BE as Backend

    N->>N: Ký v2|sn (secret node) phủ sha256(data_raw) + ctr
    N->>GW: ESP-NOW TELEMETRY_V2 (CCMP, LMK riêng)
    GW->>GW: Lọc MAC peer, chống trùng seq, kiểm ts và ctr (không có secret node)
    GW->>GW: Ký v2|gw (secret gateway) phủ sn_hmac + sensor_id + ctr + gateway_ip
    GW->>BK: publish gateway/{gw}/data
    BK->>BE: chuyển cho iot-backend-data (ACL)
    BE->>BE: Kiểm chữ ký gateway rồi chữ ký node (2 lớp độc lập)
    BE->>BE: Node thuộc gateway, trạng thái active, giành last_ctr
    alt Hợp lệ
        BE->>BE: Lưu sensor_data, phát sự kiện telemetry (automation, realtime)
    else Thất bại
        BE->>BE: Audit security, tăng fail_count nếu HMAC sai qua MQTT
    end
```

Chi tiết từng bước: [LUONG_BAO_MAT](LUONG_BAO_MAT.md) §3.

### 17.3. Phát hiện & phản ứng Refresh Token Reuse

```mermaid
sequenceDiagram
    actor Attacker as Kẻ tấn công (đánh cắp R1)
    participant APP as App của người dùng thật
    participant BE as Backend

    APP->>BE: refresh bằng R1
    BE-->>APP: R2 (R1 bị thu hồi, replaced_by = R2, cùng family)
    Attacker->>BE: refresh bằng R1 (đã thu hồi)
    BE->>BE: Phát hiện dùng lại, thu hồi cả family (gồm R2)
    BE->>BE: Audit REFRESH_TOKEN_REUSED (critical)
    BE-->>Attacker: 401 REFRESH_TOKEN_REUSED
    APP->>BE: refresh bằng R2
    BE-->>APP: 401 — đăng nhập lại (an toàn hơn để lọt kẻ tấn công)
```

---

## 18. ROADMAP PHÁT TRIỂN BẢO MẬT

### 18.1. Các phase của thiết kế gốc — trạng thái

| Phase | Nội dung | Trạng thái |
|---|---|---|
| **0 — Vá khẩn cấp** | Gỡ `/api/device/sensors`, bỏ hiển thị secret trên UI, bỏ Wi-Fi/secret hard-code | **Xong** (2026-11-16/17); secret trên flash còn bản rõ (V-02) |
| **1 — TLS toàn diện** | HTTPS mọi API, MQTT TLS, mTLS gateway | **Xong**; còn cổng HTTP dev (V-07), HSTS (V-08) |
| **2 — RBAC theo phạm vi** | `operator_home_access` cho mọi hành động Operator | **Một phần** — V2 xong; legacy (V-01), V-03, V-04 |
| **3 — Secret management** | Mã hoá khi lưu, tách bảng secret, DB least-privilege | **Một phần** — AES-256-GCM xong; KMS, role tách (V-05) chưa |
| **4 — Mobile auth** | Bearer + refresh xoay vòng, secure storage, biometric | **Một phần** — biometric chưa; chưa chạy máy thật |
| **5 — Rate limit Redis** | Chuyển in-memory sang Redis | **Chưa** (chỉ cần khi scale ngang) |
| **6 — Logging & monitoring** | Phân loại log, cảnh báo theo ngưỡng | **Một phần** — category/severity, khoá tự động, phát hiện nhân bản; cảnh báo ngưỡng tổng hợp chưa |
| **7 — Firmware nâng cao** | Ký firmware, OTA kiểm tra + rollback | **Chưa** — rollback bật, OTA chưa làm (V-06) |
| **8 — Soft delete & audit bất biến** | `deleted_at`, audit append-only | **Chưa** (V-05) |
| **9 — Secure Boot & Flash Encryption** | Bật ở dây chuyền production | **Chưa** — có kế hoạch [Production Hardening](firmware/PRODUCTION_HARDENING.md) |
| **10 — Chứng nhận** | ioXt / Matter Security / SOC2 khi đủ quy mô | Dài hạn |

### 18.2. Việc tiếp theo (theo audit 2026-11-22)

| Ưu tiên | Việc | Tiêu chí xác nhận |
|---|---|---|
| **P0** (trước bảo vệ) | Chỉ mount route legacy khi `LEGACY_ROUTES=true` ngoài production (V-01; `attack_demo*.sh` đã chuyển sang route V2 — 2026-11-28) | `curl -k https://localhost/api/devices` → 404 (= `attack_demo_extended.sh` S9g PASS); Operator không grant gọi route V2 → 403 (S9f) |
| **P0** | Bind `127.0.0.1:` cho 5000/3000 trong `compose.yaml` (V-07) | Từ máy khác `http://<IP>:5000` không kết nối được; `https://<IP>` vẫn chạy |
| **P0** | Chạy `check_mqtt_tls.sh`, `check_mqtt_acl.sh`, `attack_demo.sh`, `attack_demo_extended.sh` trên stack + phần cứng, lưu output (che secret) vào `tests/security/results/` | File kết quả có PASS/FAIL, ngày giờ, commit |
| **P1** | Log Center + danh sách gateway lọc theo grant (V-04); grant tự cấp cần duyệt + báo OWNER, Operator không đặt lại secret thiết bị active (V-03) | Operator không grant không thấy dữ liệu nhà khách |
| **P1** | Audit append-only + tách role owner/app (V-05) | `DELETE FROM audit_log` bằng role app → permission denied |
| **P1** | `--force` tự thu hồi cert cũ, reload CRL bằng SIGHUP, bắt buộc `CA_KEY_PASS` (V-11) | Cert cũ bị từ chối ngay sau cấp lại |
| **P2** | Hợp đồng OTA an toàn (V-06), bộ đếm cho ack/evt/ảnh (V-12), chống lặp ESP-NOW + PMK riêng (V-09), hash ảnh trong `cam-up` (V-10), header web (V-08), rule của thành viên rời nhà (V-13), mobile ép HTTPS (V-15) | Theo từng mục ở [audit](reviews/SECURITY_AUDIT_2026-11-22.md) Phần 6 |
| **P3** | Secure Boot + Flash/NVS Encryption + khoá JTAG (V-02), khoá trong DS peripheral, MFA admin (V-16), RLS theo `home_id`, test tích hợp RBAC/IDOR trong CI, giờ thiết bị đối chiếu qua TLS (V-14) | `esptool read_flash` chỉ ra dữ liệu mã hoá; CI chạy kịch bản IDOR |

**Nguyên tắc xuyên suốt:** P0 không trì hoãn trước buổi bảo vệ hoặc trước khi có khách hàng thứ hai — đó là ranh giới giữa "đồ
án chạy được" và "sản phẩm có trách nhiệm với dữ liệu riêng tư của khách thật". P1 hoàn tất trước lô thương mại đầu; P2–P3 làm
song song các chu kỳ phát hành sau, không chặn ra mắt nhưng phải có lộ trình rõ.
