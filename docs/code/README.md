# Giải thích code — đọc từ đâu, hiểu theo thứ tự nào

> Bộ tài liệu này mô tả **code đang có** trên nhánh `develop` (cập nhật 2026-11-22), không phải thiết kế đích. Khi tài
> liệu thiết kế trong `docs/architecture/`, `docs/firmware/` khác với code, tin code và các file ở đây.
> Sơ đồ kiến trúc + luồng bảo mật dạng hình: [SO_DO_KIEN_TRUC](../SO_DO_KIEN_TRUC.md). Các file ở đây đi sâu vào
> **thư mục nào, file nào, đoạn code nào làm gì và vì sao**.

| File | Nội dung |
|---|---|
| [README.md](README.md) (file này) | Bức tranh toàn hệ thống, thuật ngữ, lộ trình đọc, hợp đồng giữa các tầng, một lệnh "bật đèn" đi qua mọi tầng |
| [BACKEND.md](BACKEND.md) | Express: khởi động, module, xác thực (JWT, refresh xoay vòng, CSRF), RBAC trong nhà, nhận số đo (8 bước kiểm, bộ đếm), gửi lệnh (sổ ack), mã hoá secret, event bus, WebSocket, automation/hẹn giờ/gợi ý, luật Trợ lý AI, DB |
| [AGENT.md](AGENT.md) | FastAPI: một lượt hội thoại, ngữ cảnh gửi LLM, vòng planner, 2 tool, guard, backend quyết định, bảo mật |
| [WEB.md](WEB.md) | Next.js: 1 app 3 cổng + module `@shh/*`, slot, gọi API, phiên, nhà đang chọn, SWR, điều khiển lạc quan, camera, Trợ lý |
| [MOBILE.md](MOBILE.md) | Flutter: Riverpod, API client + refresh single-flight, remote/mock, realtime, camera, Trợ lý giữ-để-nói |
| [FIRMWARE.md](FIRMWARE.md) | ESP-IDF: 3 board, tầng, thư viện chung, ký số đo, kiểm ở Gateway, bộ đếm, camera, 3 luồng đầu-cuối |
| [../guides/DEPLOY_VPS.md](../guides/DEPLOY_VPS.md) | Phương án đưa hệ thống lên VPS |

Mỗi file có mục **"Câu hỏi dễ gặp"** ở cuối — câu hỏi hội đồng hay hỏi kèm chỗ chỉ vào code.

## 1. Hệ thống gồm những gì

```
┌──────────── Trong nhà ────────────┐      ┌───────────────── Máy chủ (Docker Compose) ─────────────────┐
│ Node phòng khách (ESP32-S3)       │      │  mqtt-broker (Mosquitto, :8883, mTLS + ACL)                │
│   SHT31, relay đèn/quạt,          │      │        │                                                    │
│   IR điều hoà, màn hình cảm ứng   │      │  backend (Express, :5000 nội bộ) ── postgres (PostgreSQL 16)│
│        │ ESP-NOW (mã hoá LMK)     │      │        ▲            ▲                                       │
│        ▼                          │ MQTT │        │            │ /api/service (Bearer nội bộ)          │
│ Gateway (ESP32-S3 + LCD 4.3") ────┼─────►│  nginx (:80→301, :443) ── agent (FastAPI, :8000 nội bộ) ──► OpenAI
│        ▲ Wi-Fi Local AP (WPA2)    │ HTTPS│        │                                                    │
│        │                          │─────►│  frontend (Next.js, 1 app 3 cổng, :3000 nội bộ)            │
│ ESP32-CAM (PIR + OV2640)          │      └────────────────────────────────────────────────────────────┘
└───────────────────────────────────┘                ▲ HTTPS (cookie / Bearer) + WebSocket
                                          Trình duyệt (3 cổng web: khách · /admin · /operator)   ·   App Flutter (khách hàng)
```

Ba nguyên tắc định hình toàn bộ code:

1. **Chỉ Gateway ra Internet.** Node và Camera không có Wi-Fi của nhà, không biết server. Gateway kết nối **ra** server
   (MQTT 8883, HTTPS 443) nên router nhà không cần mở cổng.
2. **Mọi thứ đi qua backend.** Người dùng không nói chuyện trực tiếp với thiết bị; Mobile không có MQTT. Backend là nơi duy
   nhất kiểm quyền, nên không có "đường vòng".
3. **Không tin bên nào một mình.** Node ký số đo, Gateway ký thêm lớp 2, backend kiểm cả hai; broker kiểm chứng chỉ, backend
   kiểm lại topic; LLM chỉ đề xuất, backend quyết định từ câu gốc; web/mobile ẩn nút theo quyền nhưng backend mới cưỡng chế.

## 2. Thuật ngữ dùng trong code

| Thuật ngữ | Nghĩa trong dự án |
|---|---|
| **Gateway** | Board ESP32-S3 có màn hình, cầu nối giữa thiết bị trong nhà và server |
| **Node** | Board ESP32-S3 ở phòng khách: cảm biến + tải (đèn, quạt, điều hoà) |
| **Thiết bị con / appliance** | Tải do Node điều khiển, mỗi cái một dòng `devices` trên server, UID `<node_id>-lamp|fan|ac`; trường `appliance` = `lamp`/`fan`/`ac` |
| **ESP-NOW** | Giao thức không dây của Espressif, gửi khung ≤ 250 byte trực tiếp giữa 2 board, không cần router |
| **LMK** | Local Master Key — khoá 16 byte mã hoá ESP-NOW cho từng cặp Gateway–Node |
| **Local AP** | Mạng Wi-Fi riêng do Gateway phát cho Camera |
| **mTLS** | TLS hai chiều: client cũng trình chứng chỉ; broker dùng CN của chứng chỉ làm danh tính |
| **CA nội bộ** | Cơ quan cấp chứng chỉ do dự án tự tạo (`infra/pki/`), ký chứng chỉ broker, nginx, backend, từng gateway |
| **ACL** | Danh sách quyền topic trên broker (`infra/mosquitto/acl`) |
| **CRL** | Danh sách chứng chỉ bị thu hồi (`ca.crl`) |
| **HMAC / chữ ký v2** | HMAC-SHA256 trên chuỗi `v2|<loại>|…`, hex thường, cửa sổ ±300 s |
| **`ctr`** | Bộ đếm tăng ngặt trong mỗi gói (≈ unix ms) để chống gửi lại gói cũ |
| **Envelope** | Gói JSON Gateway gửi lên: phần của gateway + `sensor_payload` của Node |
| **Kênh (channel)** | Nhóm API theo cách xác thực: `device`, `dashboard`, `portal`, `mobile`, `service` |
| **RBAC 2 tầng** | Role hệ thống (admin/operator/user) chọn kênh; role trong nhà (OWNER/MEMBER) chọn hành động |
| **Claim** | Khách nhập mã kích hoạt để trở thành chủ một nhà |
| **Module / feature** | Module = một miền nghiệp vụ (devices, homes…); feature = một ca sử dụng trong module |
| **Facade / barrel / `index.ts`** | Cửa ra công khai duy nhất của một module |
| **Slot (`render*`)** | Prop nhận hàm vẽ, để trang ghép hai module web mà module không import nhau |
| **Event bus** | `EventEmitter` trong backend để module phản ứng với sự kiện của module khác |
| **Optimistic update** | Giao diện đổi ngay khi bấm, hoàn tác nếu thiết bị không xác nhận |
| **Evidence span** | Đoạn trích nguyên văn câu người dùng mà LLM phải kèm mỗi bước, để backend kiểm "đã nói rõ" |

## 3. Repo chia thế nào

| Thư mục | Ngôn ngữ / stack | Vai trò | Tài liệu |
|---|---|---|---|
| `backend/` | TypeScript, Express 5, `pg`, `mqtt`, `ws` | API 5 kênh, nhận dữ liệu thiết bị, gửi lệnh, worker nền | [BACKEND.md](BACKEND.md), `backend/src/modules/README.md` |
| `agent/` | Python 3.12, FastAPI, OpenAI SDK | Trợ lý AI: STT + LLM, gọi backend thay mặt người dùng | [AGENT.md](AGENT.md), `agent/README.md` |
| `frontend/` | Next.js 16, React 19, Tailwind v4, SWR | 1 app web 3 cổng theo role + 11 module nghiệp vụ | [WEB.md](WEB.md), `frontend/README.md` |
| `mobile/` | Flutter, Riverpod | App khách hàng | [MOBILE.md](MOBILE.md), `mobile/README.md` |
| `firmware/` | C, ESP-IDF 5.4, LVGL 8.4 | Gateway, Node, Camera + `common/` (HMAC, khung ESP-NOW) | [FIRMWARE.md](FIRMWARE.md) |
| `infra/` | nginx, Mosquitto, PostgreSQL, OpenSSL | Cấu hình dịch vụ, CA nội bộ, schema SQL gốc | [BACKEND.md §15](BACKEND.md#15-database), `infra/pki/README.md` |
| `tests/security/` | bash + curl + openssl | Kịch bản tấn công demo (giả chữ ký, phát lại, ACL…) | `tests/security/*.md` |
| `compose.yaml`, `compose.prod.yaml`, `Makefile` | Docker Compose | Dev (bind-mount, hot reload) và prod | [DEPLOY_VPS](../guides/DEPLOY_VPS.md) |
| `contracts/` | — | **Bản tạm, chưa code nào đọc.** Hợp đồng thật: `docs/API_DESIGN.md` | — |

### "Module → feature" ở mọi tầng

Backend, web, mobile chia theo **cùng ranh giới nghiệp vụ** (identity/auth, homes, devices, telemetry, control, automation,
schedules, notifications, agent/ai…). Mỗi tầng có script tự kiểm luật phụ thuộc, chạy trong CI:

| Tầng | Lệnh kiểm | Luật chính |
|---|---|---|
| Backend | `npm run check:arch` | Module khác chỉ qua `index.ts`; chỉ module chủ ghi bảng của mình; feature không import feature |
| Web | `npm run check:arch` | App chỉ ghép trang, không gọi API; module không import module (trừ `@shh/auth`) |
| Mobile | `dart run tool/check_architecture.dart` | Module khác chỉ qua barrel `<m>.dart`; không có package MQTT |
| Firmware | `REQUIRES`/`PRIV_REQUIRES` trong CMake | `main → application → services/ui/board → drivers`; include sai tầng không biên dịch được |

## 4. Lộ trình đọc code

Nếu chỉ có vài giờ, đọc theo thứ tự này (mỗi bước ~15–30 phút):

1. **Luồng dữ liệu một trang**: mục 6 bên dưới.
2. **Chữ ký**: `backend/src/modules/devices/domain/signature-v2.ts` (hàm thuần, comment đầu file giải thích mọi chuỗi) →
   `firmware/common/security_manager/include/security_manager.h`.
3. **Nhận số đo**: `backend/src/modules/telemetry/domain/ingest-auth.ts` (comment đầu file liệt kê 8 bước) →
   [BACKEND.md §8](BACKEND.md#8-nhận-dữ-liệu-thiết-bị-ingest).
4. **Gửi lệnh**: `backend/src/modules/control/features/send-device-command/send-device-command.handler.ts` +
   `control/domain/pending-acks.ts` → [BACKEND.md §9](BACKEND.md#9-gửi-lệnh-xuống-thiết-bị).
5. **Quyền**: `backend/src/modules/homes/domain/permissions.ts`, `devices/domain/device-access.ts`,
   `identity/guards/auth.guards.ts`.
6. **Firmware**: `…/08_lvgl_Porting/components/services/src/gw_espnow.c` (`handle_telemetry_v2`),
   `esp32_s3_firmware_node/components/services/src/node_telemetry.c`, `common/security_manager/sm_counter.c`.
7. **Trợ lý AI**: `agent/src/smarthome_agent/service.py` → `planner/orchestrator.py` →
   `backend/src/modules/agent/domain/step-rules.ts` + đầu file `explicit-step.ts`.
8. **Client**: `frontend/packages/api-client/src/http.ts`, `packages/modules/devices/src/api/useDevicePower.ts`;
   `mobile/lib/core/network/api_client.dart`, `mobile/lib/app/realtime_controller.dart`.
9. **Hạ tầng**: `compose.yaml`, `infra/nginx/nginx.conf`, `infra/mosquitto/{mosquitto.conf,acl}`.

Code trong repo có **comment đầu file** giải thích vai trò, thứ tự kiểm và lý do — đọc comment đầu file trước khi đọc thân hàm.

## 5. Hợp đồng giữa các tầng

### 5.1 MQTT (Gateway ↔ Backend, broker 8883, mTLS)

| Topic | Hướng | Payload | Chữ ký | Xử lý ở backend |
|---|---|---|---|---|
| `gateway/<gw>/data` | GW → S | envelope v2 (mục 8.1 của BACKEND) | `v2\|gw` + `v2\|sn` | `telemetry/features/ingest-mqtt` |
| `home/<h>/gateway/<gw>/heartbeat` | GW → S | `{v:2, ts, ctr, hmac, body_raw}` mỗi 30 s | `v2\|hb` | `devices/features/gateway-heartbeat` |
| `home/<h>/gateway/<gw>/device/<dev>/command` | S → GW | `{command_id, action, ts, hmac}` | `<cmd>:<dev>:<action>:<ts>` | `control/features/send-device-command` |
| `home/<h>/gateway/<gw>/device/<dev>/command/ack` | GW → S | `{v:2, command_id, status, power?, ts, hmac}` | `v2\|ack` | `control/features/command-ack` |
| `home/<h>/gateway/<gw>/device/<cam>/camera/event` | GW → S | `{v:2, type:"motion", ts, snapshot_id?, hmac}` | `v2\|evt` | `camera/features/camera-event` |
| `home/<h>/gateway/<gw>/command` | S → GW | `restart`, `factory_reset` (chưa làm) | như lệnh | `control/features/send-gateway-command` |
| `home/<h>/gateway/<gw>/ota/command` | S → GW | OTA (chỉ log) | như lệnh | `control/features/publish-ota-command` |

### 5.2 HTTP / WebSocket

| Đường | Ai gọi | Xác thực |
|---|---|---|
| `POST /api/device/data` | Gateway (dự phòng khi MQTT rớt) | envelope v2 |
| `POST /api/device/camera/snapshot` | Gateway | header `X-Signature` phủ sha256 ảnh |
| `WS /api/device/camera/live` | Gateway (đẩy khung) | header ký HMAC |
| `/api/dashboard/**` | Admin, Operator | cookie `sh_admin`/`sh_operator` + `X-Portal` |
| `/api/portal/**`, `WS /api/portal/cameras/:id/live` | Web khách hàng | cookie `sh_user` + `X-Portal` (WS: kiểm Origin) |
| `/api/mobile/**`, `WS /api/mobile/ws`, `WS /api/mobile/cameras/:id/live` | App Mobile | Bearer (WS: khung `auth` đầu tiên) |
| `/api/agent/**` → agent `/v1/**` | Web khách hàng, Mobile | cookie `sh_user` hoặc Bearer, agent chuyển cho backend |
| `/api/service/**` | Agent (trong mạng Docker) | Bearer `SERVICE_API_TOKEN` + credential người dùng; nginx chặn từ ngoài |

### 5.3 Trong nhà (backend không tham gia)

| Chặng | Kênh | Chữ ký |
|---|---|---|
| Node ↔ Gateway | ESP-NOW (LMK) | số đo `v2\|sn` (Gateway chuyển nguyên) |
| Camera → Gateway ảnh | `POST /local/camera/snapshot` trên Local AP | `v2\|cam-up` |
| Gateway → Camera luồng | `GET /stream` trên Local AP | `v2\|cam-stream` |

Hợp đồng đầy đủ: [API_DESIGN](../API_DESIGN.md).

## 6. Một lệnh "bật đèn" đi qua mọi tầng

| # | Tầng | Chuyện gì xảy ra | File |
|---|---|---|---|
| 1 | Web user | Bấm công tắc → công tắc đổi ngay (lạc quan) → `POST /api/portal/devices/:deviceId/commands {action:"turn_on"}` kèm cookie `sh_user` + `X-Portal: user` | `frontend/packages/modules/devices/src/api/useDevicePower.ts`, `packages/api-client/src/http.ts` |
| 2 | nginx | `user.<domain>/api/*` → `backend:5000` | `infra/nginx/nginx.conf` |
| 3 | Backend | `requirePortalUser`: đọc cookie, kiểm JWT, nạp lại user (khoá → 403) | `backend/src/modules/identity/guards/auth.guards.ts` |
| 4 | Backend | `requireDeviceAccess(auth, id, "control_device")`: nhà không thuộc quyền → **404**, sai role → **403** | `backend/src/modules/devices/domain/device-access.ts` |
| 5 | Backend | `sendDeviceCommand`: kiểm relay, online, không khoá, nhà không tạm ngưng; ghi `device_commands` | `backend/src/modules/control/features/send-device-command/` |
| 6 | Backend | Đăng ký chờ ack **trước**, rồi ký `HMAC(secret gw, "<command_id>:<device_id>:<action>:<ts>")` và publish | như trên + `control/domain/pending-acks.ts` |
| 7 | Broker | Kiểm chứng chỉ backend (CN `iot-backend-commands`), ACL cho phép ghi topic lệnh | `infra/mosquitto/{mosquitto.conf,acl}` |
| 8 | Gateway | Kiểm HMAC + `ts` ±300 s + `command_id` chưa gặp → ESP-NOW `CMD` (0x20) | `…/services/src/gw_mqtt.c`, `application/src/gw_app.c` |
| 9 | Node | `command_id` mới → relay GPIO41 → `CMD_ACK` (0x21), lưu đệm ack | `esp32_s3_firmware_node/components/services/src/node_link.c`, `application/src/node_switches.c` |
| 10 | Gateway | Ký ack `v2\|ack\|…`, publish `…/command/ack` | `…/services/src/gw_envelope.c` |
| 11 | Backend | Ack đúng topic + chữ ký → resolve sổ chờ → cập nhật `power_state`, `device_commands = acked`, `user_behavior_logs`, audit, bus `device_state` | `control/features/command-ack/`, `control/features/record-behavior/` |
| 12 | Client | Web nhận HTTP 200, làm mới SWR rồi bỏ giá trị tạm; Mobile nhận `device_state` qua WebSocket | `realtime/features/mobile-ws/`, `mobile/lib/app/realtime_controller.dart` |

Không ack trong 5 s → 504 `TIMEOUT` → web/mobile hoàn tác công tắc + báo lỗi tiếng Việt.

Số đo đi ngược lại: Node ký → Gateway ký thêm lớp 2 → MQTT `gateway/<gw>/data` → backend kiểm **cả hai** chữ ký + bộ đếm →
`sensor_data` ([BACKEND.md §8](BACKEND.md#8-nhận-dữ-liệu-thiết-bị-ingest), [FIRMWARE.md §8](FIRMWARE.md#8-ba-luồng-đầu-cuối-trong-firmware)).

## 7. Bất biến của dự án — đọc code để thấy chúng

| # | Bất biến (`CLAUDE.md`) | Cưỡng chế ở đâu |
|---|---|---|
| 1 | Secret thiết bị chỉ trả 1 lần | `devices/infrastructure/device-secret.repository.ts` (chỉ nơi SELECT), `getGatewaySigner` trả closure |
| 2 | Không log password/token/secret | `SecretStr` ở agent, comment "không log" ở mọi file nhạy cảm, `logEvent` che khoá nhạy cảm |
| 3 | Không tắt kiểm chứng TLS | `rejectUnauthorized: true` ở `broker.ts`; firmware không có tuỳ chọn bỏ kiểm; CI chặn chuỗi `rejectUnauthorized: false` |
| 4 | HTTP và MQTT ingest chung logic | Cả hai gọi `telemetry/domain/ingest-auth.ts` |
| 5 | Chữ ký v2 khớp từng byte 3 nơi | `signature-v2.ts` ↔ `security_manager.c` ↔ `tests/security/lib_v2.sh`, có test |
| 6 | Không thuộc quyền → 404, sai role → 403 | `requireHomeMember`, `requireDeviceAccess` |
| 7 | Mobile không MQTT | luật A6 của `tool/check_architecture.dart` |
| 8 | AI không tự điều khiển khi lệnh chưa rõ | Agent không có tool thực thi; `agent/domain/step-rules.ts` + `explicit-step.ts` |
| 9 | Ghi nhiều bảng trong 1 transaction | `withTransaction`, facade nhận `db?: Queryable` |
| 10 | UI tiếng Việt, lỗi có hướng dẫn | `errorMessage`/`portalErrorMessage` (web), `userMessageFor` (mobile), `AgentError` (agent) |

## 8. Chạy và kiểm

| Việc | Lệnh |
|---|---|
| Chạy cả hệ thống (dev) | `bash infra/pki/gen_mqtt_certs.sh <IP LAN>` một lần, rồi `make dev` |
| Backend | `cd backend && npx tsc --noEmit && npm run check:arch && npm test` |
| Web | `cd frontend && npm run typecheck && npm run check:arch && npm run lint` |
| Mobile | `cd mobile && flutter analyze && dart run tool/check_architecture.dart && flutter test` |
| Agent | `make agent-test` |
| Firmware | `idf.py build` trong thư mục từng project |
| Kịch bản tấn công | `bash tests/security/attack_demo.sh <url> <gw> <gw_secret> <node> <node_secret>` |

Hướng dẫn chạy local: [CHAY_LOCAL](../guides/CHAY_LOCAL.md). Nối phần cứng thật: [LEN_SERVER](../guides/LEN_SERVER.md).

## 9. Tài liệu đang lệch code

| File | Lệch | Code hiện tại |
|---|---|---|
| `README.md` (gốc repo) | "dual MQTT brokers", mTLS/ACL "chưa làm", AI "chưa làm", "8 services" | 1 broker, mTLS + ACL có (2026-11-16), Trợ lý AI có, compose 9 service |
| `agent/README.md` (Luồng một lượt) | Mobile gọi Trợ lý qua "cổng 80 `http://<IP>/api/agent/`" | nginx chỉ HTTPS: cổng 80 trả 301, Mobile gọi `https://<IP>/api/agent/` |
| `mobile/README.md` §6 | `API_BASE_URL=http://<LAN-IP>` "qua nginx cổng 80" | Phải dùng `https://<IP>` + `API_CA_PEM_BASE64` (đúng như `CLAUDE.md`) |
| `firmware/…/08_lvgl_Porting/README.md` | Đầu file ghi "chưa nạp lên board" nhưng bảng có mục đã chạy trên board | Theo `CLAUDE.md`: chữ ký v2 build đạt, chưa nạp lại |
