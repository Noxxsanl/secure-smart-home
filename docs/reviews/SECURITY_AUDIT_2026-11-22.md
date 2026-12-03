# Security Audit — Secure Smart Home IoT (2026-11-22)

> Phạm vi: toàn bộ workspace tại commit `90eadaa` (nhánh `develop`, kèm thay đổi chưa commit ở `CLAUDE.md`, `docs/code/`, `docs/guides/DEPLOY_VPS.md`).
> Phương pháp: đọc code + cấu hình, truy vết luồng, chạy các bộ test chạy được không cần stack. **Không sửa source/cấu hình.**
> Giới hạn: Docker không chạy trên máy audit (`docker ps` → không kết nối được daemon), không có phần cứng, không có broker → **mọi kịch bản tấn công trên hệ thống đang chạy là NOT TESTED trong lần audit này**. Không đọc `backend/.env`, `*/nvs_dev.csv`, `infra/mosquitto/certs/*.key`, `firmware/**/config_*.h` (bất biến 3) nên không đánh giá được độ mạnh của secret thật.

---

## PHẦN 1. Tổng quan bảo mật

### 1.1 Kiến trúc thực tế (theo code)

```
Node ESP32-S3 ──ESP-NOW (CCMP, LMK riêng/peer)──► Gateway ESP32-S3 ──MQTT/TLS 8883 (mTLS, ACL theo CN)──► Mosquitto ──► Backend (4 client cert)
ESP32-CAM ──HTTP trên Local AP WPA2 của Gateway──┘        │                                                              │
                                                          └──HTTPS 443 (ảnh, fallback /api/device/data, WSS live)──► nginx ─┤
Web (3 app Next.js) / Mobile Flutter ──HTTPS 443──► nginx ──► Backend Express ──► PostgreSQL (127.0.0.1:5433, role không superuser)
                                                     └──► AI Agent (FastAPI) ──Bearer SERVICE_API_TOKEN + credential người dùng──► /api/service
```

### 1.2 Các lớp bảo mật hiện có (đã thấy trong code)

| Lớp | Cơ chế | Vị trí |
|---|---|---|
| Truyền tải thiết bị → cloud | MQTT mTLS bắt buộc, TLS ≥ 1.2, CRL, `allow_anonymous false` | `infra/mosquitto/mosquitto.conf:13-25` |
| Phân quyền topic | ACL theo CN (`pattern … %u`), 4 danh tính backend tách quyền | `infra/mosquitto/acl:7-29` |
| Toàn vẹn + xác thực dữ liệu | HMAC-SHA256 2 lớp v2 (Node ký nội dung + bộ đếm, Gateway ký đè), chống phát lại bằng `last_ctr` | `backend/src/modules/devices/domain/signature-v2.ts:85-104`, `telemetry/domain/ingest-auth.ts:127-239` |
| Lưu secret thiết bị | AES-256-GCM, AAD gắn `device_id` | `devices/domain/secret-box.ts:26-57`, `config/env.ts:120-135` |
| Người dùng | bcrypt cost 12, JWT HS256 pin thuật toán + `typ` + `tv` (thu hồi), refresh token xoay vòng phát hiện dùng lại | `identity/domain/session-tokens.ts:26-69`, `identity/features/refresh-session/` |
| Phân quyền | RBAC 2 tầng (role hệ thống → kênh; role trong nhà → quyền), 404/403, grant Operator | `identity/guards/auth.guards.ts:69-126`, `homes/domain/access-policy.ts:23-89`, `homes/domain/permissions.ts` |
| Web | Cookie HttpOnly + SameSite=Strict, header `X-Portal` chống CSRF, kiểm Origin cho WebSocket cookie | `identity/guards/session-cookies.ts:39-41`, `auth.guards.ts:36-46`, `camera/features/live-relay/live-relay.dto.ts:113-124` |
| Hạ tầng | nginx chỉ HTTPS (80 → 301), chặn `/api/service` từ ngoài, Postgres chỉ bind localhost, prod không publish backend | `infra/nginx/nginx.conf:44-65`, `compose.yaml:16`, `compose.prod.yaml:86` |
| Firmware | Kiểm CA broker + client cert, so chữ ký thời gian hằng, bộ đếm lưu NVS, từ chối plaintext trừ khi bật cờ DEV | `gw_mqtt.c:352-379`, `gw_tls.c:18-43`, `common/security_manager/security_manager.c:166-186` |

### 1.3 Đánh giá tổng thể

Hệ thống đã đi qua một đợt hardening lớn (commit `f5004c8`, 2026-11-17): những lỗ hổng nghiêm trọng của lần phản biện 2026-11-16 (broker ẩn danh, HMAC không ký nội dung, `/api/device/sensors` lộ secret, HTTP thuần) **đã được sửa trong code**. Lần audit này **không tìm thấy lỗ hổng Critical** cho phép kẻ tấn công từ xa, không có thông tin xác thực, chiếm quyền điều khiển thiết bị.

Rủi ro còn lại tập trung ở 3 chỗ:
1. **Route legacy của Prototype** vẫn mount trên mọi môi trường và vượt qua cơ chế grant của Operator (đã nêu ở lần phản biện trước, chưa sửa).
2. **Thiết bị không có bảo vệ vật lý** (không Secure Boot / Flash Encryption / NVS Encryption): ai cầm được board là lấy được toàn bộ secret.
3. **Thiếu bằng chứng kiểm thử trên hệ thống chạy thật** được lưu trong repo: phần lớn cơ chế ở trạng thái *IMPLEMENTED, NOT VERIFIED* với lần audit này (chỉ có mô tả kết quả trong `docs/guides/MQTT_TLS.md §3`, không có log/ảnh chụp).

### 1.4 Điểm bảo mật: **70 / 100**

| Hạng mục | Tối đa | Điểm | Lý do chính |
|---|---:|---:|---|
| Device Authentication | 15 | 11 | HMAC v2 2 lớp + bộ đếm + secret mã hoá khi lưu, có test vector; trừ điểm: secret trên chip không được bảo vệ (V-02), ack/sự kiện/ảnh không có bộ đếm (V-12), Operator đặt lại được secret thiết bị (V-03), chưa có bằng chứng chạy trên phần cứng |
| MQTT Security | 15 | 12 | mTLS bắt buộc, ACL theo CN, CRL, kiểm CA + hostname ở gateway; trừ điểm: thu hồi chưa tự động / cần restart (V-11), `ca.key` mặc định không passphrase, chưa kiểm đầu-cuối với ESP32 lưu trong repo |
| Backend & API Security | 15 | 11 | JWT chặt, SQL tham số hoá, rate limit, body limit, helmet; trừ điểm: route legacy (V-01), chữ ký OTA không phủ checksum (V-06), dev mở cổng HTTP (V-07) |
| Authentication & RBAC | 15 | 10 | RBAC 2 tầng cưỡng chế ở backend, 404/403 đúng; trừ điểm: legacy vượt grant (V-01), Operator tự cấp quyền tức thì (V-03), Log Center đọc chéo nhà (V-04), không MFA cho admin |
| Database Security | 10 | 7 | Bind localhost, role không superuser, secret/token/mã kích hoạt đều băm/mã hoá; trừ điểm: role app sở hữu DB, audit log xoá được (V-05), không RLS |
| Firmware Security | 10 | 5 | Không hardcode credential, kiểm TLS đúng, không log secret, rollback app; trừ điểm lớn: không Secure Boot/Flash Enc/NVS Enc, console UART/USB-JTAG mở (V-02), OTA chưa có (V-06), PMK mặc định + cửa sổ chống lặp ESP-NOW nhỏ (V-09) |
| Web & Mobile Security | 10 | 8 | Không token trong localStorage, cookie HttpOnly/Strict + X-Portal, secure storage trên mobile, không tắt kiểm TLS; trừ điểm: không CSP/X-Frame-Options/HSTS (V-08), mobile mặc định `http://`, chưa chạy trên máy thật (V-15) |
| Deployment & Infrastructure | 10 | 6 | HTTPS-only, chặn kênh nội bộ, prod không publish backend, CI chặn commit secret; trừ điểm: compose dev publish 5000/3001-3003 HTTP trên mọi interface (V-07), console admin là `default_server` trên IP công khai, prod chưa từng triển khai thử |
| **Tổng** | **100** | **70** | |

---

## PHẦN 2. Security Audit chi tiết

| ID | Thành phần | Phát hiện | Bằng chứng (file/function) | Trạng thái | Rủi ro |
|---|---|---|---|---|---|
| A1 | Device auth | Mỗi thiết bị một secret 32 byte CSPRNG, trả 1 lần | `shared/crypto.ts` `randomSecretHex`; legacy `devices.routes.ts:46-49,85-97` | IMPLEMENTED, NOT VERIFIED | — |
| A2 | Device auth | Telemetry ký 2 lớp v2, Node phủ `sha256(data_raw)` + `sn_ctr`; Gateway không giữ secret Node | `signature-v2.ts:98-104`, `ingest-auth.ts:146-170` | IMPLEMENTED & VERIFIED (unit test vector, `npm test` 74/74; `lib_v2.sh --selftest` PASS) | — |
| A3 | Device auth | Chống phát lại: `ctr > last_ctr` (UPDATE nguyên tử), chặn ctr > now + 1 ngày | `ingest-auth.ts:210-225`, `signature-v2.ts:21-24` | IMPLEMENTED, NOT VERIFIED (logic DB chưa có test tích hợp) | — |
| A4 | Device auth | Node phải thuộc đúng gateway; MQTT: `gateway_id` payload = topic | `ingest-auth.ts:132-139,192-198` | IMPLEMENTED, NOT VERIFIED | — |
| A5 | Device auth | Chỉ lỗi HMAC trên MQTT (đã qua mTLS) mới tăng `fail_count` → chống khoá-DoS | `ingest-auth.ts:12-16,72-74,153,167` | IMPLEMENTED, NOT VERIFIED | — |
| A6 | Device auth | Secret lưu AES-256-GCM; bản rõ cũ vẫn đọc được để chuyển đổi | `secret-box.ts:26-57`, `device-secret.repository.ts:23-51` | IMPLEMENTED & VERIFIED (unit test `secret-box.test.ts`) | Low (dev không có khoá → bản rõ) |
| A7 | Device auth | Ack / sự kiện camera / ảnh không có bộ đếm | `signature-v2.ts:58-96`, `camera/features/ingest-snapshot/` | PARTIAL | Low (V-12) |
| A8 | Device auth | Xoay vòng secret: `npm run hw:rotate` | `backend/src/scripts/rotate-secrets.ts` | IMPLEMENTED, NOT VERIFIED | — |
| B1 | MQTT | `allow_anonymous false`, `require_certificate true`, CN = username = client id | `mosquitto.conf:14,23-25` | IMPLEMENTED, NOT VERIFIED (lần này); tài liệu ghi đã thử trên container tạm 2026-11-16 (`docs/guides/MQTT_TLS.md:10, §3`) | — |
| B2 | MQTT | ACL: gateway chỉ đọc/ghi topic có `%u`; backend tách 4 cert | `infra/mosquitto/acl:7-29`, `infrastructure/mqtt/broker.ts` | IMPLEMENTED, NOT VERIFIED (lần này) | — |
| B3 | MQTT | Gateway kiểm CA nhúng + hostname (esp-mqtt mặc định), không có `skip_cert_common_name_check` | `gw_mqtt.c:371-379`, `gw_tls.c:13-16` | IMPLEMENTED, NOT VERIFIED | — |
| B4 | MQTT | Plaintext `mqtt://` chỉ khi bật `CONFIG_GW_DEV_ALLOW_PLAINTEXT` (mặc định n, sdkconfig hiện không bật) | `gw_tls.c:32-39`, `components/services/Kconfig.projbuild:113-115` | IMPLEMENTED | — |
| B5 | MQTT | Thu hồi: CRL cần restart broker; khoá thiết bị trong DB không thu hồi cert; `--force` cấp lại không thu hồi bản cũ | `mosquitto.conf:21`, `infra/pki/gen_mqtt_client.sh:56-67` | PARTIAL | Low (V-11) |
| B6 | MQTT | ACL heartbeat `home/+/gateway/%u/heartbeat` — gateway ghi được dưới home_id bất kỳ, backend kiểm lại | `acl:8` | IMPLEMENTED (bù ở backend) | Info |
| C1 | Backend | JWT: `algorithms: ["HS256"]`, kiểm `typ`, `exp`, `tv`; nạp lại user mỗi request | `session-tokens.ts:58-69`, `session.service.ts` `loadSessionUser` | IMPLEMENTED, NOT VERIFIED (không có test) | — |
| C2 | Backend | `JWT_SECRET` ≥ 32 ký tự bắt buộc; khoá Mobile/QR dẫn xuất riêng | `config/env.ts:22-26,64-71` | IMPLEMENTED | — |
| C3 | Backend | bcrypt cost 12, so sánh với hash giả hợp lệ chống dò tài khoản | `login.handler.ts:26,39-65` | IMPLEMENTED | — |
| C4 | Backend | Rate limit đăng nhập theo IP + theo định danh, refresh, claim, lệnh | `core/http/rate-limit.ts:117-138` | IMPLEMENTED, NOT VERIFIED | — |
| C5 | Backend | SQL dùng placeholder `?`; chỗ nội suy chỉ là hằng/số đã kẹp | `grep` toàn `backend/src` (vd `ai-usage/.../usage-stats.repository.ts:92-104`, `legacy/.../devices.routes.ts:149`) | IMPLEMENTED | — |
| C6 | Backend | **Route legacy** `/api/auth`, `/api/devices`, `/api/users`, `/api/audit-log` mount ở mọi môi trường | `app.module.ts:54` (`legacyModule` đứng đầu), `modules/legacy/legacy.module.ts:12-18` | INSECURE | **High (V-01)** |
| C7 | Backend | Chữ ký lệnh OTA chỉ phủ `job_id:version:ts`, không phủ `checksum_sha256`, `target_type` | `control/features/publish-ota-command/publish-ota-command.handler.ts:20-27` | INSECURE (chưa khai thác được vì gateway chưa làm OTA) | Medium (V-06) |
| C8 | Backend | Lệnh thiết bị ký `<command_id>:<device>:<action>:<ts>`, gateway kiểm ts + chữ ký + `seen_before` | `send-device-command.handler.ts:58-63`, `gw_mqtt.c:40,71,104-115` | IMPLEMENTED, NOT VERIFIED | — |
| D1 | RBAC | Dashboard chỉ ADMIN/OPERATOR; USER → 403 `USE_MOBILE_APP`; nhân viên vào portal/mobile → 403 | `auth.guards.ts:69-126`, `login.handler.ts:82-90,145-156` | IMPLEMENTED, NOT VERIFIED | — |
| D2 | RBAC | Nhà không thuộc quyền → 404, sai role → 403; GUEST chỉ thiết bị được phép | `access-policy.ts:23-41`, `devices/domain/device-access.ts:19-29`, `permissions.ts:139-176` | IMPLEMENTED, NOT VERIFIED | — |
| D3 | RBAC | Route theo id tài nguyên (`/snapshots/:id`, `/automations/:id`, `/schedules/:id`, `/agent/requests/:id`, `/rooms/:id`, `/members/:id`) đều tra nhà rồi gọi `requireHomeMember`/`requireDeviceAccess` | `automation/domain/rule-access.ts:11-14`, `agent/domain/request-access.ts:14-17`, `camera/features/get-snapshot-image/` | IMPLEMENTED, NOT VERIFIED | — |
| D4 | RBAC | Console có kiểm grant Operator ở device detail/status/update/telemetry/gateway command/OTA | `devices/domain/console-access.ts:51-54`, `homes/domain/staff-scope.ts` | IMPLEMENTED | — |
| D5 | RBAC | Operator tự cấp grant "break-glass" có hiệu lực ngay (≤ 24 h, 5 lần/ngày), chủ nhà không được hỏi/báo | `homes/features/request-home-access/request-home-access.handler.ts`, `…controller.ts:15` | PARTIAL (có audit + báo admin) | Medium (V-03) |
| D6 | RBAC | Log Center: Operator đọc category device/gateway/automation/ota/provision của **mọi nhà**; danh sách gateway không lọc theo grant | `audit/features/list-logs/list-logs.handler.ts:16`, `audit/domain/log-categories.ts:5`, `devices/features/list-gateways/list-gateways.handler.ts` | INSECURE | Medium (V-04) |
| D7 | RBAC | Rule tự động hoá của thành viên đã bị xoá vẫn chạy | `automation/features/run-automation-engine/` (không kiểm người tạo); `homes/` không đụng `automation_rules` | PARTIAL | Low (V-13) |
| E1 | DB | Postgres bind `127.0.0.1:5433`, prod không publish | `compose.yaml:16`, `compose.prod.yaml` (không có `ports`) | IMPLEMENTED | — |
| E2 | DB | Role app không superuser nhưng **sở hữu database** | `infra/postgres/init/00_init.sh:33` | PARTIAL | Low (V-05) |
| E3 | DB | Mật khẩu bcrypt, refresh token/mã kích hoạt lưu SHA-256, mã kích hoạt 12 ký tự Crockford (60 bit) | `001_schema.sql:51,255,396,449`, `homes/domain/activation-code.ts:9-18` | IMPLEMENTED | — |
| E4 | DB | Audit log xoá được bởi admin (V2 + legacy), không append-only | `audit/features/delete-logs/delete-logs.handler.ts:10`, `legacy/routes/audit-log.routes.ts:30-63` | INSECURE (repudiation) | Medium (V-05) |
| E5 | DB | Log không chứa secret: grep log dev 0 kết quả; code không log token/secret | `backend/dev-server.*.log` (0 khớp `password|secret_key|Bearer|refresh_token`), `ingest-auth.ts`, `device-secret.repository.ts:21-31` | IMPLEMENTED & VERIFIED (tĩnh) | — |
| F1 | Firmware | Không file credential nào từng được commit (`.key`, `.env`, `config_*.h`, `nvs_dev.csv`) | `git log --all --diff-filter=A` → rỗng | VERIFIED | — |
| F2 | Firmware | Secret (secret gateway, khoá client MQTT, WiFi, LMK, secret camera) nằm **bản rõ** trong NVS; không Secure Boot / Flash Encryption / NVS Encryption | `08_lvgl_Porting/nvs_dev.csv.example`, 3 file `sdkconfig` (không có `CONFIG_SECURE_BOOT=y`, `CONFIG_SECURE_FLASH_ENC_ENABLED=y`, `CONFIG_NVS_ENCRYPTION=y`) | NOT IMPLEMENTED | **High (V-02)** (điều kiện: truy cập vật lý) |
| F3 | Firmware | Console UART/USB-Serial-JTAG bật, JTAG không bị khoá eFuse | gateway `sdkconfig.defaults:23`, node `sdkconfig.defaults:21`, cam `sdkconfig` `CONFIG_ESP_CONSOLE_UART=y` | NOT IMPLEMENTED | thuộc V-02 |
| F4 | Firmware | OTA: chỉ `TODO`; app rollback bật | `gw_app.c:269`, `sdkconfig.defaults` `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y` | NOT IMPLEMENTED | Medium (V-06) |
| F5 | Firmware | ESP-NOW: CCMP với LMK riêng, từ chối peer không mã hoá; PMK mặc định; node chỉ nhớ 8 seq gần nhất | `node_link.c:45,277-290,554-592`, `gw_espnow.c:408-440` | PARTIAL | Medium (V-09, chưa xác minh) |
| F6 | Firmware | Camera ↔ Gateway: HTTP trên Local AP; chữ ký `cam-up` không phủ ảnh (quyết định có chủ đích 2026-11-16); gateway chỉ nhận trên interface AP + kiểm ctr | `gw_local_http.c:91-117,167-179`, `security_manager.c:151` | PARTIAL | Low (V-10) |
| F7 | Firmware | Không log secret (chỉ in `lmk=set/none`) | `cam_config.c:120-121`, `node_config.c:124-125` | IMPLEMENTED | — |
| G1 | Web | Không token trong localStorage, không `dangerouslySetInnerHTML` | `grep` `frontend/apps`, `frontend/packages` | IMPLEMENTED | — |
| G2 | Web | Không CSP / X-Frame-Options / HSTS cho trang Next (helmet chỉ áp `/api`, nginx bỏ HSTS) | `apps/*/next.config.ts` (không có `headers()`), `nginx.conf:58` | NOT IMPLEMENTED | Low (V-08) |
| G3 | Web | Cookie `Secure` phụ thuộc `NODE_ENV=production` | `config/env.ts:208`, `backend/Dockerfile` (`ENV NODE_ENV=production`) | IMPLEMENTED (prod) / tắt ở dev | thuộc V-07 |
| G4 | Mobile | Token trong `FlutterSecureStorage`; thêm CA nội bộ, không tắt kiểm TLS | `mobile/lib/core/storage/session_storage.dart:48-51`, `core/config/trusted_ca_io.dart` | IMPLEMENTED, NOT VERIFIED (chưa chạy máy thật) | — |
| G5 | Mobile | URL mặc định `http://…:5000`, không ép HTTPS, không pinning | `mobile/lib/core/config/app_config.dart:55-61` | PARTIAL | Low (V-15) |
| G6 | Agent | Agent không tự xác thực người dùng: chuyển credential cho backend (`requireActingUser`); kênh service cần Bearer, so sánh thời gian hằng | `agent/src/smarthome_agent/api/deps.py:32-47`, `core/auth/service-token.ts:68-81`, `auth.guards.ts:137-147` | IMPLEMENTED & VERIFIED (pytest 216/216, phần agent) | — |
| H1 | Hạ tầng | nginx: 80 → 301 HTTPS, TLS 1.2/1.3, chặn `/api/service` không phân biệt hoa/thường | `nginx.conf:36-48,63-65` | IMPLEMENTED, NOT VERIFIED | — |
| H2 | Hạ tầng | Compose dev publish backend `5000`, web `3001-3003` trên mọi interface, HTTP thuần, không qua nginx | `compose.yaml:86,144,167,190` | INSECURE (nếu dùng khi demo trên LAN) | Medium (V-07) |
| H3 | Hạ tầng | Console admin là `default_server` trên mọi Host (kể cả IP LAN/IP công khai) | `nginx.conf:51-53` | PARTIAL | Low (V-08) |
| H4 | Hạ tầng | Prod: `FRONTEND_URL=https://localhost` cứng, chưa từng deploy thử | `compose.prod.yaml:83`, `docs/guides/DEPLOY_VPS.md` | NOT VERIFIED | Info |
| H5 | CI | Job "Bảo mật repo" chặn commit file bí mật và tắt TLS | `.github/workflows/ci.yml` | IMPLEMENTED (chưa xem kết quả chạy CI) | — |

---

## PHẦN 3. Danh sách lỗ hổng

### V-01 — Route legacy vượt qua phạm vi Operator và cơ chế thu hồi phiên · **High**

- **Vị trí:** `backend/src/app.module.ts:54` (mount `legacyModule`), `backend/src/modules/legacy/routes/devices.routes.ts:102-122` (`GET /api/devices`), `:125-162` (`GET /api/devices/:id/data`), `:206-275` (`PATCH /api/devices/:id/status`), `legacy/middleware/verify-jwt.ts:34,50-62`, `legacy/routes/auth.routes.ts:58-77`.
- **Nguyên nhân:** route Prototype giữ lại cho `attack_demo*.sh` nhưng mount ở mọi môi trường, đi qua nginx `location /api/`. Các route này chỉ kiểm "là nhân viên", không gọi `loadStaffScope`/`ensureHomeAccess` như route V2. JWT legacy không có `tv` nên không bị thu hồi khi đổi mật khẩu/đăng xuất; cookie `token` không có cờ `Secure`; `POST /api/users` cho mật khẩu ≥ 6 ký tự (V2 yêu cầu ≥ 8); IP trong audit lấy từ `X-Forwarded-For` thô (giả mạo được).
- **Kịch bản khai thác:** Operator (không có grant nhà nào) → `POST /api/auth/login {username,password}` → nhận cookie `token` → `GET /api/devices` (mọi thiết bị mọi nhà) → `GET /api/devices/<id>/data?limit=200` (telemetry, trạng thái cửa/đèn của nhà khách) → `PATCH /api/devices/<gateway_id>/status {"status":"blocked"}` (khoá gateway nhà khách, nhà mất điều khiển).
- **Tác động:** vô hiệu FR-9.6 (Operator chỉ xem nhà có grant), lộ dữ liệu hành vi của khách, DoS thiết bị nhà khách; mọi hành động không qua `OPERATOR_HOME_VIEWED`.
- **Khắc phục:** (1) chỉ mount `legacyModule` khi `LEGACY_ROUTES=true` và `NODE_ENV !== "production"`; (2) cập nhật `tests/security/attack_demo*.sh` sang route V2 (`/api/dashboard/devices…`) rồi gỡ hẳn module; (3) nếu bắt buộc giữ: thêm `loadStaffScope` + `canSeeCustomerData` vào 3 route, kiểm `tv`, cờ `Secure`, dùng `getClientIp(req)`.
- **Ưu tiên:** P0. Lưu ý: đây là phát hiện **đã có trong phản biện 2026-11-16, chưa sửa**.

### V-02 — Secret trên thiết bị không được bảo vệ khi bị truy cập vật lý · **High** (điều kiện: cầm được board)

- **Vị trí:** `firmware/*/sdkconfig(.defaults)` (không bật Secure Boot v2, Flash Encryption, NVS Encryption); `08_lvgl_Porting/nvs_dev.csv.example` (namespace `identity/device_secret`, `wifi/password`, `cloud/mqtt_key`, `nodes/<i>_lmk`, `nodes/<i>_secret`); console `CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y` / `CONFIG_ESP_CONSOLE_UART=y`.
- **Nguyên nhân:** hardening eFuse là thao tác không đảo ngược, đã được tách sang `docs/firmware/PRODUCTION_HARDENING.md` và **chưa hiện thực**.
- **Kịch bản:** tháo gateway (hoặc chỉ cắm USB) → `esptool.py read_flash` → giải NVS (`nvs_partition_tool`) → có secret gateway + khoá riêng client MQTT + CA → dựng gateway giả qua mTLS + HMAC hợp lệ, gửi lệnh/ack/heartbeat thay gateway thật, đọc lệnh của nhà đó; có LMK → giải mã ESP-NOW; có WiFi password → vào LAN nhà. Lấy từ Node → có secret Node → giả telemetry Node đó. Ghi đè firmware độc hại (không Secure Boot) cũng khả thi.
- **Tác động:** chiếm hoàn toàn danh tính một nhà (phạm vi: thiết bị bị lấy; không lan sang nhà khác nhờ secret/cert riêng từng thiết bị và ACL theo CN).
- **Khắc phục:** board production: Secure Boot v2 + Flash Encryption (release mode) + NVS Encryption (khoá HMAC eFuse trên ESP32-S3), khoá JTAG/ROM download (`DIS_USB_JTAG`, `DIS_PAD_JTAG`, `SECURE_DOWNLOAD`); nếu không dám đốt eFuse trên board demo, làm trên 1 board dự phòng để có bằng chứng; thu hồi cert + xoay secret khi mất thiết bị (đã có `--revoke`, `hw:rotate`).
- **Ưu tiên:** P2 (với board demo: thừa nhận + trình bày kế hoạch), P0 nếu là sản phẩm thật.

### V-03 — Operator tự cấp quyền vào nhà khách tức thì và có thể đặt lại secret thiết bị · **Medium** (insider)

- **Vị trí:** `homes/features/request-home-access/request-home-access.handler.ts` (grant có hiệu lực ngay, `grantedBy = auth.userId`), `…controller.ts:15` (`duration_hours` 1–24), `homes/features/register-gateway/register-gateway.handler.ts:6-11,92` ("upsert theo device_id (cập nhật secret, mở khoá)").
- **Nguyên nhân:** mô hình "break-glass" chỉ có kiểm soát sau (audit warning + báo admin), không có phê duyệt, không báo chủ nhà; đăng ký gateway của Operator vào nhà đã có chỉ cần grant.
- **Kịch bản:** Operator xin grant 24 h → đọc dữ liệu nhà → `POST /api/dashboard/smart-homes/register-gateway` với `device_id` gateway thật của nhà đó + secret do mình chọn → gateway thật mất xác thực (DoS), Operator nắm secret mới để giả dữ liệu HTTP fallback (cần thêm cert MQTT cho đường MQTT).
- **Khắc phục:** grant tự cấp cần admin hoặc OWNER duyệt (hoặc chỉ cho đọc); thông báo OWNER khi có grant; register-gateway của Operator không được cập nhật secret của thiết bị đã `active` (chỉ ADMIN, có xác nhận); ghi audit `DEVICE_SECRET_RESET`.
- **Ưu tiên:** P1.

### V-04 — Log Center và danh sách gateway lộ dữ liệu chéo nhà cho Operator · **Medium**

- **Vị trí:** `audit/features/list-logs/list-logs.handler.ts:16-19` (chỉ lọc category, không lọc `home_id` theo grant), `audit/domain/log-categories.ts:5`; `devices/features/list-gateways/list-gateways.handler.ts` (không `loadStaffScope`; `toGateway` trả `home_name`, `wifi_ssid`, `last_ip` — `device.read-model.ts:253-275`).
- **Kịch bản:** Operator không grant → `GET /api/dashboard/logs?category=automation` → đọc thông điệp kiểu "`<tên khách>` cập nhật quy tắc `<tên rule>`" của mọi nhà; `GET /api/dashboard/gateways` → tên nhà + SSID + IP của mọi khách.
- **Khắc phục:** với Operator, thêm điều kiện `home_id IS NULL OR home_id = ANY(grantedHomeIds)` trong `listLogs`; lọc/che trường khách ở `listGateways` bằng `canSeeCustomerData`.
- **Ưu tiên:** P1.

### V-05 — Nhật ký kiểm toán không chống chối bỏ · **Medium**

- **Vị trí:** `audit/features/delete-logs/delete-logs.handler.ts:10` (admin xoá log), `legacy/routes/audit-log.routes.ts:30-63` (`DELETE /by-type`, `/bulk`, `/data-recv`), `infra/postgres/init/00_init.sh:33` (role app là owner DB).
- **Kịch bản:** admin (hoặc kẻ chiếm phiên admin, hoặc lỗi SQL trong app) xoá `PRIVILEGE_ESCALATION`/`LOGIN_SUCCESS` để xoá dấu vết.
- **Khắc phục:** bỏ xoá thủ công (chỉ job retention theo thời gian); tách role: owner (migration) ≠ role app (chỉ `INSERT/SELECT` trên `audit_log`, `REVOKE UPDATE, DELETE`); tuỳ chọn hash chain (`prev_hash`) hoặc đẩy log ra syslog/WORM.
- **Ưu tiên:** P1.

### V-06 — OTA chưa có và hợp đồng OTA chưa an toàn · **Medium** (tiềm ẩn)

- **Vị trí:** `gw_app.c:267-270` (`TODO`), `publish-ota-command.handler.ts:20-27` (HMAC chỉ phủ `job_id:version:ts`), `ota/features/upload-firmware/` (chỉ admin upload, không ký mã).
- **Đánh giá:** hiện **không khai thác được** vì gateway bỏ qua OTA; nhưng nếu hiện thực theo hợp đồng này: ai sửa được `checksum_sha256`/`target_type` trên đường đi (ở đây chỉ backend có quyền ghi topic) hoặc admin bị chiếm → nạp firmware tuỳ ý; không có chống hạ cấp.
- **Khắc phục:** chữ ký phủ toàn bộ manifest (`v2|ota|<gw>|<job>|<version>|<target>|<sha256>|<size>|<ts>`); ký mã bằng ECDSA (khoá ký offline, gateway giữ public key) độc lập với HMAC; kiểm `version > current` (anti-rollback, kết hợp `CONFIG_BOOTLOADER_APP_ANTI_ROLLBACK` khi có Secure Boot); tải qua HTTPS với CA nhúng.
- **Ưu tiên:** P2 (ghi rõ "future work" khi bảo vệ).

### V-07 — Cấu hình dev mở dịch vụ HTTP ra LAN, vòng qua nginx · **Medium** (trong bối cảnh demo)

- **Vị trí:** `compose.yaml:86` (`5000:5000`), `:144,167,190` (`300x:3000`), `config/env.ts:208` (`cookieSecure` = false khi không production).
- **Kịch bản:** demo chạy `make dev` trên LAN của hội đồng → người cùng mạng mở `http://<IP>:3003` hoặc `http://<IP>:5000/api/portal/auth/login`, bắt được mật khẩu/cookie bằng sniff (HTTP thuần); `/api/service` lộ qua `:5000` và rewrite `/api/*` của Next (vẫn cần `SERVICE_API_TOKEN`).
- **Khắc phục:** bind `127.0.0.1:` cho 5000/3001-3003 trong `compose.yaml` (hoặc dời sang `compose.override.yaml`), demo trên luồng nginx HTTPS; hoặc demo bằng `compose.prod.yaml`.
- **Ưu tiên:** P0 cho buổi demo (sửa 4 dòng).

### V-08 — Thiếu security header cho giao diện web, console admin mở trên mọi host · **Low**

- **Vị trí:** `infra/nginx/nginx.conf:51-53` (admin là `default_server`), `:58` (`proxy_hide_header Strict-Transport-Security`), `frontend/apps/*/next.config.ts` (không `headers()`).
- **Đánh giá:** SameSite=Strict + X-Portal giảm mạnh CSRF/clickjacking; nhưng không có CSP là không có lớp chặn thứ hai nếu sau này có XSS; HSTS không có → SSL-strip ở lần truy cập đầu.
- **Khắc phục:** thêm ở nginx: `Content-Security-Policy` (tối thiểu `frame-ancestors 'none'; object-src 'none'`), `X-Content-Type-Options`, `Referrer-Policy`, HSTS khi có tên miền thật; `server_name` mặc định trả 444, admin chỉ cho IP quản trị/VPN.
- **Ưu tiên:** P2.

### V-09 — Chặng ESP-NOW: PMK mặc định, chống lặp dựa vào cửa sổ 8 seq · **Medium** (PLAUSIBLE, chưa xác minh)

- **Vị trí:** `esp32_s3_firmware_node/components/services/src/node_link.c:45` (`SEQ_HISTORY 8`), `:277-290`, `:582` (TODO PMK), `gw_espnow.c:440`.
- **Đánh giá:** khung Gateway → Node (lệnh bật/tắt) không có chữ ký đầu-cuối từ server, chỉ dựa CCMP/LMK + seq 16 bit; Node chỉ nhớ 8 seq và quên khi reset. Nếu ESP-NOW không chặn PN cũ (chưa kiểm được trên phần cứng trong audit này), kẻ ở gần thu một khung "bật" rồi phát lại sau khi lịch sử trôi.
- **Khắc phục:** thêm bộ đếm đơn điệu 32/64 bit lưu NVS vào khung lệnh (giống `sm_counter`) hoặc ký lệnh bằng khoá Node; đặt PMK riêng; viết test phát lại bằng một ESP32 thứ ba.
- **Ưu tiên:** P2.

### V-10 — Chặng Camera ↔ Gateway trên Local AP · **Low**

- **Vị trí:** `esp32_cam/components/services/src/cam_snapshot.c:67` (`http://`), `security_manager.c:151` (`v2|cam-up|…` không có hash ảnh), `gw_local_http.c:91-117` (chỉ nhận trên interface AP).
- **Đánh giá:** bảo mật dựa vào WPA2-PSK của Local AP; ai biết PSK có thể nghe luồng MJPEG và thay nội dung ảnh trong lúc truyền (header vẫn hợp lệ). Đây là lựa chọn có chủ đích (2026-11-16) để giảm tải ESP32-CAM.
- **Khắc phục:** thêm `sha256(jpeg)` vào chuỗi `cam-up` (camera tính được trong lúc chụp); WPA3-SAE cho Local AP nếu chip hỗ trợ.

### V-11 — Thu hồi danh tính thiết bị chưa liền mạch · **Low**

- **Vị trí:** `mosquitto.conf:21` (CRL đọc lúc khởi động), `gen_mqtt_client.sh:67` (`--force` cấp lại không thu hồi bản cũ), `devices/features/set-device-status/` (khoá trong DB không thu hồi cert), `lib.sh` (`CA_DAYS` 10 năm, `ca.key` không passphrase nếu không đặt `CA_KEY_PASS` — theo `MQTT_TLS.md:497`).
- **Đánh giá:** gateway bị khoá vẫn kết nối broker và giữ quyền subscribe lệnh topic của mình (backend bỏ gói dữ liệu); cấp lại cert bằng `--force` để lại 2 cert hợp lệ.
- **Khắc phục:** `--force` tự `--revoke` bản cũ; khi khoá gateway, gọi script thu hồi + `docker kill -s HUP` (Mosquitto 2 nạp lại CRL bằng SIGHUP); bắt buộc `CA_KEY_PASS`.

### V-12 — Ack, sự kiện camera và ảnh không có bộ đếm · **Low**

- **Vị trí:** `signature-v2.ts:58-83`, `camera/features/ingest-snapshot/authenticate-gateway.middleware.ts`.
- **Đánh giá:** ack được giới hạn bởi `command_id` dùng 1 lần; sự kiện camera chống lặp 60 s; ảnh hợp lệ gửi lại trong ±300 s tạo bản ghi trùng (bị chặn bởi rate limit + trần 500 ảnh/camera). Không sửa được dữ liệu, chỉ trùng lặp.
- **Khắc phục:** thêm `ctr` vào `v2|evt` và chuỗi ảnh, dùng chung `claimDeviceCounter` của dòng gateway.

### V-13 — Rule tự động hoá của thành viên đã rời nhà vẫn chạy · **Low**

- **Vị trí:** `automation/features/run-automation-engine/run-automation-engine.handler.ts` (không kiểm `created_by` còn là thành viên), `homes/features/remove-member/` (không tắt rule).
- **Khắc phục:** khi xoá thành viên/rời nhà, tắt rule `created_by = user`; hoặc engine kiểm `getEffectiveMemberAccess(created_by, home_id)` như lịch hẹn giờ.

### V-14 — Thời gian thiết bị phụ thuộc SNTP không xác thực · **Low**

- **Vị trí:** `gw_time.c`, `node_time.c`, `cam_time.c`.
- **Đánh giá:** kẻ ở cùng mạng giả NTP làm lệch giờ → chữ ký ngoài ±300 s → thiết bị bị từ chối (DoS). Không tạo được replay vì backend kiểm `ctr`.
- **Khắc phục:** lấy giờ từ server qua kênh TLS (HTTP `Date` của nginx) làm tham chiếu chéo; NTS nếu có.

### V-15 — Mobile chưa ép HTTPS, chưa chạy thật · **Low**

- **Vị trí:** `mobile/lib/core/config/app_config.dart:55-61` (mặc định `http://10.0.2.2:5000`).
- **Khắc phục:** build release từ chối `API_BASE_URL` không phải `https://`; cân nhắc pinning CA nội bộ (đã có `API_CA_PEM_BASE64`, có thể chỉ tin CA đó thay vì cộng thêm vào CA hệ thống).

### V-16 — Không có MFA cho tài khoản quản trị · **Low / Info**

- Bảo vệ đăng nhập admin chỉ là bcrypt + rate limit 10/15 phút theo IP và theo username (`rate-limit.ts:117-124`). Khuyến nghị TOTP cho ADMIN, giới hạn IP truy cập console.

### V-17 — Tài liệu lệch hiện trạng · **Info** (rủi ro khi bảo vệ)

- `.claude/skills/security/SKILL.md` còn liệt kê "Mosquitto `allow_anonymous true`, không ACL", "`devices.secret_key` lưu plaintext", "`/api/device/sensors` trả secret" — **đã sai** so với code hiện tại. `CLAUDE.md` ghi firmware "chưa nạp lại lên board". Lệch tài liệu dễ bị hội đồng bắt lỗi; cần đồng bộ trước khi nộp.

---

## PHẦN 4. Kịch bản kiểm thử bảo mật

**Đã chạy trong lần audit này (kết quả thật):**

| Kiểm tra | Lệnh | Kết quả |
|---|---|---|
| Unit test backend (chữ ký v2, mã hoá secret, parse envelope, fail-limiter key, heartbeat, clone detector) | `cd backend && npm test` | **74/74 pass** |
| Unit test agent | `cd agent && .venv/Scripts/python -m pytest -q` | **216 passed** |
| Vector chữ ký bash ↔ backend | `bash tests/security/lib_v2.sh --selftest` | **PASS** 6/6 (hb, ack ×3, evt ×2) |
| Lịch sử git có file bí mật | `git log --all --diff-filter=A --name-only` lọc `.key/.env/config_*.h/nvs_dev.csv/.pem` | Không có |
| Log dev chứa secret | grep `password|secret_key|Bearer|refresh_token` trong `backend/dev-server.*.log` | 0 dòng |
| Chứng chỉ công khai | `openssl x509 -noout -text` trên `ca.crt`, `server.crt`, `web.crt`; `openssl crl` | CA RSA-2048 `pathlen:0`, 10 năm; leaf `serverAuth`, SAN đúng IP/hostname; CRL rỗng |

**12 kịch bản yêu cầu** (không có stack/phần cứng → không thực thi; "Bằng chứng" là phân tích tĩnh, kèm bằng chứng cũ nếu có):

| # | Mục tiêu | Tiền đề | Bước thực hiện | Kết quả mong đợi | Bằng chứng tĩnh / lịch sử | Đánh giá |
|---|---|---|---|---|---|---|
| 1 | Client không cert kết nối MQTT | stack chạy | `mosquitto_sub -h <IP> -p 8883 --cafile ca.crt -t '#'` (không `--cert`) | Bắt tay TLS thất bại | `mosquitto.conf:23`; `MQTT_TLS.md §3` ghi đã thử 2026-11-16 | NOT TESTED (lần này) |
| 2 | Giả Device ID gateway khác | có cert gateway A | publish `gateway/<B>/data`; hoặc payload `gateway_id=B` trên topic A | Broker từ chối topic B; backend 401 `TOPIC_MISMATCH` | `acl:7`, `ingest-auth.ts:132-139` | NOT TESTED |
| 3 | Client trái phép publish lệnh | cert gateway | `mosquitto_pub -t home/1/gateway/<gw>/device/x/command` | `Not authorized` (gateway chỉ `read` command) | `acl:11-13` | NOT TESTED |
| 4 | Subscribe trái phép dữ liệu cảm biến | cert gateway A | `mosquitto_sub -t 'gateway/+/data' -t '#' -t '$SYS/#'` | Không nhận gói nào | `acl:1-13` (không có `read gateway/...data` cho gateway) | NOT TESTED |
| 5 | User A truy cập Home/Device của B | 2 tài khoản khách | `GET /api/mobile/homes/<homeB>/overview`, `/devices/<devB>`, `/snapshots/<snapB>/image` | 404 | `access-policy.ts:23-28`, `device-access.ts:19-29` | NOT TESTED |
| 6 | User thường gọi API admin | cookie `sh_user` | `GET /api/dashboard/devices` (cookie `sh_user`) | 401 (không có cookie dashboard); nếu dùng token user trên dashboard → 403 `USE_MOBILE_APP` | `auth.guards.ts:69-84` | NOT TESTED |
| 6b | **Operator không grant đọc nhà khách qua legacy** | tài khoản operator | `POST /api/auth/login` → `GET /api/devices/<id>/data` | Mong đợi 403; **thực tế theo code: 200 + dữ liệu** | `devices.routes.ts:125-162` | **FAIL (tĩnh)** — V-01 |
| 7 | JWT hết hạn / sai chữ ký / `alg:none` / đổi `typ` | 1 token hợp lệ | sửa `exp`, ký bằng khoá sai, `alg:none`, dùng token portal ở mobile | 401 `TOKEN_EXPIRED` / `INVALID_TOKEN` | `session-tokens.ts:58-69` (`algorithms:["HS256"]`, kiểm `typ`,`tv`); legacy `verify-jwt.ts:34` không pin alg nhưng jsonwebtoken 9 từ chối `none` | NOT TESTED (không có test tự động) |
| 8 | Đổi Device ID / Home ID trong request | thành viên VIEWER nhà 1 | `POST /api/mobile/homes/1/schedules {device_id:<thiết bị nhà 2>}`; `POST /devices/<id>/commands` với VIEWER | 404 / 403 | `create-schedule.handler.ts:33-34`, `permissions.ts:139-145` | NOT TESTED |
| 9 | Gọi API khi chưa đăng nhập | — | `GET /api/portal/homes`, `/api/mobile/homes`, `/api/dashboard/devices`, `/api/service/agent/...` | 401 / 401 / 401 / 503 hoặc 401 (qua nginx: 404) | `app.module.ts:89-103`, `nginx.conf:63-65` | NOT TESTED |
| 10 | Lộ credential trong firmware/log/cấu hình | repo | grep + lịch sử git | Không có | Đã chạy: không file bí mật trong git; firmware chỉ log `set/none`. Còn tồn tại: secret bản rõ trong flash (V-02); theo ghi chú dự án, commit `407eb1d` từng chứa WiFi thật trong tài liệu (không mở lại để tránh in secret) | **PARTIAL PASS** |
| 11 | MQTT khi TLS tắt / cert sai | broker chạy | `mosquitto_pub -p 1883`; cert do CA khác ký; cert đã `--revoke`; gateway trỏ `mqtt://` | Cổng 1883 không mở; bắt tay lỗi; firmware từ chối `mqtt://` | `mosquitto.conf:17` (chỉ 8883), `gw_tls.c:32-39`; `check_mqtt_tls.sh` có phép thử ngược (`MQTT_TLS.md:339`) | NOT TESTED (lần này) |
| 12 | OTA | — | publish OTA command có chữ ký đúng | — | Gateway chưa hiện thực (`gw_app.c:269`) | **NOT APPLICABLE / NOT IMPLEMENTED** |

**Bổ sung nên chạy khi có stack** (đã có script): `bash tests/security/attack_demo.sh https://localhost <gw> <gw_secret> <sn> <sn_secret>` (spoofing, tamper, replay trong/ngoài cửa sổ, hạ cấp v1, brute-force), `attack_demo_extended.sh` (gateway bị chiếm giả Node, thiết bị khoá/chưa đăng ký, RBAC REST), `check_mqtt_tls.sh <IP>`, `check_mqtt_acl.sh <gw>`. **Lưu output vào repo** (vd `tests/security/results/2026-11-xx.txt`) để có bằng chứng — hiện repo chỉ có mô tả kết quả.

---

## PHẦN 5. Đánh giá theo mục tiêu đồ án

| Mục tiêu | Kết luận | Bằng chứng | Hạn chế phải thừa nhận |
|---|---|---|---|
| **1. Device Authentication** | **Đạt (phần mềm), đạt một phần (tổng thể)** | Secret riêng từng thiết bị; HMAC v2 2 lớp phủ nội dung + bộ đếm; Node độc lập với Gateway; gateway xác thực thêm bằng cert X.509 riêng; test vector khớp backend ↔ bash | Secret nằm bản rõ trong flash (V-02); chưa có log kiểm thử tấn công trên phần cứng trong repo; ESP-NOW dựa CCMP + cửa sổ seq nhỏ (V-09) |
| **2. MQTT TLS Encryption** | **Đạt** (vượt yêu cầu: mTLS + ACL) | `mosquitto.conf:13-25`, `acl`, firmware kiểm CA + hostname, backend 4 cert tách quyền | Kiểm đầu-cuối mới trên container tạm (theo tài liệu); thu hồi cần restart; CA tự ký (chấp nhận được cho hệ khép kín) |
| **3. User Authentication** | **Đạt** | bcrypt 12, JWT pin HS256 + `typ` + `tv` + nạp lại user mỗi request, refresh token xoay vòng + phát hiện dùng lại, cookie HttpOnly/Strict/Secure (prod), rate limit 2 chiều | Route legacy cấp JWT không thu hồi được (V-01); không MFA admin; không có test tự động cho luồng JWT |
| **4. Authorization / RBAC** | **Đạt một phần** | RBAC 2 tầng cưỡng chế ở backend (không chỉ ẩn nút), 404/403 nhất quán, GUEST theo thiết bị, grant Operator có hạn + audit | Legacy vượt grant (V-01); Operator tự cấp grant không cần duyệt (V-03); Log Center/gateway list chéo nhà (V-04) |

---

## PHẦN 6. Kế hoạch khắc phục

### P0 — trước buổi bảo vệ

| Việc | File | Hướng xử lý | Tiêu chí xác nhận |
|---|---|---|---|
| Tắt route legacy ở môi trường không phải dev | `backend/src/app.module.ts`, `config/env.ts`, `tests/security/attack_demo*.sh` | Mount `legacyModule` chỉ khi `LEGACY_ROUTES=true`; chuyển script tấn công sang route V2 | `curl -k https://localhost/api/devices` → 404; Operator không grant gọi route V2 tương ứng → 403 `ACCESS_GRANT_REQUIRED` |
| Không mở cổng HTTP dev ra LAN | `compose.yaml:86,144,167,190` | `127.0.0.1:5000:5000`, `127.0.0.1:300x:3000` | Từ máy khác: `curl http://<IP>:5000/api/health` timeout; `https://<IP>` vẫn chạy |
| Lưu bằng chứng kiểm thử thật | `tests/security/results/` (mới) | Chạy `check_mqtt_tls.sh`, `check_mqtt_acl.sh`, `attack_demo.sh`, `attack_demo_extended.sh` trên stack + gateway thật, lưu output (che secret) | File kết quả có PASS/FAIL từng bước, ngày giờ, commit |
| Đồng bộ tài liệu | `.claude/skills/security/SKILL.md`, `CLAUDE.md` | Bỏ các lỗ hổng đã sửa, cập nhật trạng thái nạp firmware | Không còn câu mô tả `allow_anonymous true`/secret plaintext/`/api/device/sensors` như hiện trạng |

### P1 — lỗ hổng quan trọng

| Việc | File | Hướng xử lý | Tiêu chí |
|---|---|---|---|
| Log Center theo grant | `audit/infrastructure/logs.read-model.ts`, `list-logs.handler.ts` | Operator: `home_id IS NULL OR home_id = ANY($granted)` | Operator không grant không thấy log có `home_id` của nhà khách |
| Danh sách gateway theo grant | `devices/features/list-gateways/` | `loadStaffScope` + che `home_name`, `wifi_ssid`, `last_ip` | Như trên |
| Break-glass có duyệt/báo chủ nhà | `homes/features/request-home-access/`, `notifications` | Trạng thái `pending` tới khi admin duyệt, hoặc chỉ đọc; `notifyUser` OWNER | Grant tự cấp không có hiệu lực trước khi duyệt; OWNER nhận thông báo |
| Operator không đặt lại secret thiết bị active | `homes/features/register-gateway/register-gateway.handler.ts` | Nếu thiết bị đã tồn tại và `active` → 403 với Operator | Test: Operator đăng ký lại `device_id` đang active → 403, secret không đổi |
| Audit log append-only | `00_init.sh`, `001_schema.sql`, `audit/features/delete-logs/`, legacy audit routes | Role migration riêng; role app `REVOKE UPDATE, DELETE ON audit_log`; bỏ API xoá | `DELETE FROM audit_log` bằng role app → permission denied |
| Thu hồi cert liền mạch | `infra/pki/gen_mqtt_client.sh`, `set-device-status` | `--force` tự revoke; tài liệu dùng `SIGHUP` reload CRL; bắt buộc `CA_KEY_PASS` | Cert cũ bị từ chối ngay sau cấp lại |

### P2 — cải thiện bảo mật

| Việc | File | Hướng xử lý | Tiêu chí |
|---|---|---|---|
| Hợp đồng OTA an toàn (khi làm OTA) | `publish-ota-command.handler.ts`, `gw_app.c`, `ota/` | Ký toàn manifest + ECDSA code-signing + anti-rollback | Gateway từ chối ảnh sai hash / chữ ký / version thấp hơn |
| Chống lặp ESP-NOW | `node_link.c`, `gw_espnow.c`, `espnow_proto` | Bộ đếm đơn điệu lưu NVS trong khung lệnh; PMK riêng | Phát lại khung đã bắt → bị bỏ (test bằng ESP32 thứ 3) |
| Ảnh camera có hash trong chữ ký | `security_manager.c`, `cam_snapshot.c`, `gw_local_http.c` | Thêm `sha256(jpeg)` vào `v2|cam-up` | Sửa 1 byte ảnh → gateway 401 |
| Security header + giới hạn console | `infra/nginx/nginx.conf` | CSP, `X-Content-Type-Options`, `Referrer-Policy`, HSTS (tên miền thật); `default_server` trả 444; admin theo IP | `curl -I` thấy header; Host lạ → đóng kết nối |
| Rule của thành viên rời nhà | `automation/`, `homes/features/remove-member/` | Tắt rule hoặc kiểm người tạo khi chạy | Rule không chạy sau khi xoá thành viên |
| Mobile ép HTTPS | `mobile/lib/core/config/app_config.dart` | Release: từ chối `http://` | Build release với `http://` báo lỗi cấu hình |
| Ack/sự kiện/ảnh có `ctr` | `signature-v2.ts`, firmware, `lib_v2.sh` | Thêm `ctr`, dùng `claimDeviceCounter` | Gửi lại gói hợp lệ → 401 `REPLAYED` |

### P3 — hardening dài hạn

| Việc | Hướng xử lý | Tiêu chí |
|---|---|---|
| Secure Boot v2 + Flash Encryption + NVS Encryption + khoá JTAG/ROM download | Theo `docs/firmware/PRODUCTION_HARDENING.md`, thử trên board dự phòng trước | `esptool read_flash` chỉ ra dữ liệu mã hoá; firmware không ký → không boot |
| Định danh thiết bị bằng khoá phần cứng (Digital Signature peripheral) thay secret chia sẻ | DS peripheral ESP32-S3 giữ khoá riêng client TLS | Không trích được khoá riêng kể cả khi đọc flash |
| MFA cho ADMIN, IP allowlist console | TOTP; nginx `allow/deny` | Đăng nhập admin cần mã TOTP |
| RLS PostgreSQL theo `home_id` cho bảng dữ liệu khách | Policy RLS + `SET app.user_id` | Truy vấn thiếu điều kiện vẫn không lộ nhà khác |
| Test tích hợp tự động cho RBAC/IDOR | Bộ test node:test + Postgres container trong CI | CI chạy kịch bản 5–9 mỗi lần đổi code |

---

## PHẦN 7. Đánh giá khả năng bảo vệ trước hội đồng

**Q1. "Kẻ tấn công bắt được một gói telemetry hợp lệ rồi gửi lại ngay lập tức (trong 300 s). Hệ thống chặn bằng gì?"**
- *Mục đích:* phân biệt "cửa sổ thời gian" với "chống phát lại thật".
- *Trả lời:* Node ký `v2|sn|<id>|<ts>|<ctr>|sha256(data_raw)`; backend cập nhật nguyên tử `devices.last_ctr` và từ chối `ctr ≤ last_ctr` → 401 `REPLAYED`, ghi `REPLAY_ATTACK` (`ingest-auth.ts:210-225`). Cửa sổ ±300 s chỉ là lớp phụ.
- *Hạn chế:* ack/sự kiện camera/ảnh chưa có `ctr` (V-12); bằng chứng chạy thật chưa lưu trong repo.

**Q2. "Gateway bị chiếm. Kẻ tấn công có giả được số đo của Node không?"**
- *Mục đích:* kiểm hiểu mô hình tin cậy nhiều chặng.
- *Trả lời:* Không với Node: Gateway không giữ secret Node, chữ ký Node phủ nội dung nên không tạo/sửa được (kịch bản S5 của `attack_demo_extended.sh`). Nhưng giả được mọi thứ của chính gateway đó (heartbeat, ack, ảnh camera) và ra lệnh xuống Node qua ESP-NOW.
- *Hạn chế:* lệnh xuống Node không có chữ ký đầu-cuối từ server (V-09); nếu kẻ tấn công lấy được flash Node thì có secret Node (V-02).

**Q3. "Vì sao dùng HMAC khi đã có mTLS? Có thừa không?"**
- *Mục đích:* defense-in-depth vs. trùng lặp.
- *Trả lời:* mTLS bảo vệ chặng Gateway → Broker và gắn danh tính kết nối; HMAC đi theo dữ liệu qua nhiều chặng (Node → Gateway → Broker → Backend, cả đường HTTP fallback không có mTLS) và tách được Node khỏi Gateway. Mất một lớp không mất tất cả.
- *Hạn chế:* hai lớp đều dựa secret lưu bản rõ trên chip.

**Q4. "Nếu ai đó tháo thiết bị khỏi nhà khách thì sao?"**
- *Mục đích:* bảo mật vật lý.
- *Trả lời:* Phải thừa nhận: board demo không bật Secure Boot/Flash Encryption → đọc được secret và khoá client MQTT. Phạm vi bị giới hạn ở thiết bị đó (secret/cert riêng, ACL theo CN), có quy trình thu hồi (`gen_mqtt_client.sh --revoke`, `npm run hw:rotate`). Kế hoạch production ở `docs/firmware/PRODUCTION_HARDENING.md`.
- *Hạn chế:* chưa thử trên board nào; thu hồi cần restart broker.

**Q5. "Ẩn nút trên giao diện có phải là phân quyền không? Chứng minh backend chặn được."**
- *Mục đích:* phân biệt UI-hiding với enforcement.
- *Trả lời:* Mọi route khách đi qua `requireHomeMember`/`requireDeviceAccess` ở backend (404 nhà không thuộc quyền, 403 sai vai trò) — `access-policy.ts:23-41`, `permissions.ts`; client chỉ phản chiếu ma trận. Demo bằng curl với token VIEWER gửi lệnh → 403.
- *Hạn chế:* **phải sửa V-01 trước**; nếu hội đồng thử `/api/devices` bằng tài khoản Operator thì hiện vẫn đọc được mọi nhà. Chưa có test tự động cho RBAC.

**Q6. "Operator có xem được dữ liệu nhà khách không? Ai kiểm soát?"**
- *Mục đích:* least privilege cho nhân viên.
- *Trả lời:* Theo thiết kế: chỉ khi có grant còn hạn (admin cấp hoặc break-glass tự cấp tối đa 24 h, 5 lần/ngày), mỗi lần xem ghi `OPERATOR_HOME_VIEWED`, admin được báo; liên hệ khách bị che khi không có grant.
- *Hạn chế:* break-glass không cần duyệt, chủ nhà không biết (V-03); Log Center và danh sách gateway chưa lọc theo grant (V-04); legacy vượt hoàn toàn (V-01).

**Q7. "JWT bị đánh cắp thì thu hồi thế nào khi JWT là stateless?"**
- *Mục đích:* hiểu giới hạn JWT.
- *Trả lời:* JWT mang `tv` = `users.token_version`; mỗi request nạp lại user và so `tv`, role, trạng thái khoá (`session.service.ts` `loadSessionUser`). Đổi mật khẩu/khoá tài khoản tăng `tv` → mọi token cũ mất hiệu lực ngay. Access token mobile 15 phút; refresh token xoay vòng, dùng lại token cũ → thu hồi cả họ.
- *Hạn chế:* cookie portal sống 7 ngày; JWT legacy không có `tv`.

**Q8. "MQTT broker có kiểm hostname không? Nếu ai đó dựng broker giả trong LAN?"**
- *Mục đích:* MITM chặng MQTT.
- *Trả lời:* Gateway chỉ tin CA nội bộ nhúng trong firmware và esp-mqtt so tên host/IP trong URI với SAN của `server.crt` (SAN gồm `mqtt-broker`, IP LAN); broker giả không có cert do CA ký → bắt tay thất bại. `mqtt://` bị firmware từ chối trừ khi bật cờ DEV (mặc định tắt).
- *Hạn chế:* cert broker gắn IP LAN cố định; `ca.key` nằm trên máy dev (có thể không passphrase).

**Q9. "Secret thiết bị lưu thế nào trong DB? Lộ DB thì sao?"**
- *Mục đích:* data-at-rest.
- *Trả lời:* AES-256-GCM với AAD `device-secret|<device_id>` (`secret-box.ts`), khoá ở biến môi trường `DEVICE_SECRET_KEY`, prod bắt buộc; mật khẩu bcrypt; refresh token/mã kích hoạt chỉ lưu SHA-256. Lộ dump DB không đủ giả thiết bị nếu không lộ cả `.env`.
- *Hạn chế:* dev không đặt khoá thì lưu bản rõ; role app sở hữu DB; audit log xoá được (V-05).

**Q10. "Trợ lý AI có thể bị prompt injection để điều khiển thiết bị trái phép không?"**
- *Mục đích:* an toàn tích hợp LLM.
- *Trả lời:* LLM chỉ đề xuất (2 công cụ `ask_clarification`/`propose_plan`); quyết định ở backend: credential người dùng được backend xác thực lại (`requireActingUser`), mọi bước qua `requireDeviceAccess` + `scheduled_actions` + `sendDeviceCommand`, chỉ làm ngay khi câu gốc rõ ràng (kiểm ở backend), còn lại chờ xác nhận. Injection nhiều nhất làm được những gì chính người đó đã có quyền.
- *Hạn chế:* chưa có test đối kháng prompt injection có hệ thống; câu nói gửi lên OpenAI (dịch vụ bên ngoài).

**Q11. "OTA có ký firmware không? Chống hạ cấp thế nào?"**
- *Mục đích:* chuỗi cung ứng firmware.
- *Trả lời trung thực:* Chưa hiện thực trên gateway (`gw_app.c:269`), backend đã có luồng upload/deploy và lệnh có HMAC. Đây là hướng phát triển: ký toàn manifest, code-signing ECDSA, anti-rollback cùng Secure Boot.
- *Hạn chế:* HMAC lệnh OTA hiện không phủ checksum (V-06) — phải sửa trước khi làm OTA.

**Q12. "Bằng chứng nào cho thấy các cơ chế này thật sự chạy, không chỉ có code?"**
- *Mục đích:* kiểm tính xác thực của kết quả.
- *Trả lời:* 74 unit test backend (vector chữ ký, mã hoá), 216 test agent, `lib_v2.sh --selftest` khớp từng byte backend ↔ bash, script `check_mqtt_tls.sh`/`check_mqtt_acl.sh`/`attack_demo*.sh` có phép thử ngược (script không phải lúc nào cũng PASS — `MQTT_TLS.md:339`).
- *Hạn chế:* chưa có test tích hợp với DB, chưa lưu output chạy tấn công thật, firmware chưa có test tự động → cần làm việc P0 "lưu bằng chứng".

**Q13. "Đường HTTP fallback `/api/device/data` ai cũng POST được — có bị DoS khoá thiết bị không?"**
- *Mục đích:* phát hiện lỗi thiết kế khoá thiết bị.
- *Trả lời:* Lỗi chữ ký trên HTTP không tăng `fail_count` (không có danh tính transport), chỉ ghi audit; giới hạn 20 lỗi / 15 phút theo khoá `ip|gateway_id` (`rate-limit.ts`, `fail-limiter-key.ts`). Chỉ lỗi HMAC trên MQTT (đã qua mTLS) mới khoá thiết bị.
- *Hạn chế:* ở dev (không `TRUST_PROXY`) mọi client sau nginx chung 1 IP.

---

*Báo cáo dựa trên đọc code tại thời điểm audit; mọi kết luận "NOT TESTED" cần được xác nhận bằng chạy thật trước khi trình bày như kết quả kiểm thử.*
