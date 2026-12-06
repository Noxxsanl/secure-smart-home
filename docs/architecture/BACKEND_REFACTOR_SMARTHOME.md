
# BACKEND_REFACTOR_SMARTHOME.md — Kiến trúc Backend

> **Phạm vi.** Kiến trúc backend **đang chạy** trên nhánh `develop` (đọc lại toàn bộ `backend/src/`, `infra/`, `agent/`
> ngày 2026-11-24) và phần thiết kế đích **chưa làm** — ghi "**Chưa làm**" ngay tại chỗ và gom lại ở §19. Code là nguồn
> sự thật cho hiện trạng; khi tài liệu này lệch code, tin code.
>
> **Đọc kèm.** Hợp đồng từng endpoint/payload: [API_DESIGN](../API_DESIGN.md) · bảng và cột: [Database](DATABASE_REFACTOR_SMARTHOME.md)
> · giải thích từng đoạn code: [docs/code/BACKEND.md](../code/BACKEND.md) · bảng module → feature: `backend/src/modules/README.md`
> · bảo mật tổng thể: [SECURITY_ARCHITECTURE](../SECURITY_ARCHITECTURE.md) · Trợ lý AI: [AI_AGENT](../AI_AGENT.md)
> · lỗ hổng đã biết: [SECURITY_AUDIT_2026-11-22](../reviews/SECURITY_AUDIT_2026-11-22.md).
>
> **Lịch sử.** Bản 2026-10 của file này là bản review code Prototype (Express phẳng, `mysql2`, 22 file, route = toàn bộ
> nghiệp vụ) kèm thiết kế đích "22 service". Từ 2026-10-27 đến 2026-11-17 backend được viết lại thành *modular monolith*
> trên PostgreSQL 16. Bản này mô tả kiến trúc đó; §2 đối chiếu 22 vấn đề của Prototype với hiện trạng. Nội dung review
> cũ xem lịch sử git.

---

## MỤC LỤC

0. [Tóm tắt](#0-tóm-tắt)
1. [Hiện trạng backend](#1-hiện-trạng-backend)
2. [Đối chiếu 22 vấn đề của Prototype](#2-đối-chiếu-22-vấn-đề-của-prototype)
3. [Nguyên tắc kiến trúc](#3-nguyên-tắc-kiến-trúc)
4. [Kiến trúc tổng thể & sơ đồ module](#4-kiến-trúc-tổng-thể--sơ-đồ-module)
5. [Domain design](#5-domain-design)
6. [Module — trách nhiệm, feature, worker](#6-module--trách-nhiệm-feature-worker)
7. [Xác thực](#7-xác-thực)
8. [Phân quyền (RBAC 2 tầng)](#8-phân-quyền-rbac-2-tầng)
9. [API](#9-api)
10. [MQTT](#10-mqtt)
11. [OTA](#11-ota)
12. [Tự động hoá, hẹn giờ, scene](#12-tự-động-hoá-hẹn-giờ-scene)
13. [Thông báo](#13-thông-báo)
14. [Nhật ký (audit log)](#14-nhật-ký-audit-log)
15. [Giám sát thiết bị](#15-giám-sát-thiết-bị)
16. [Luồng sự kiện (sequence)](#16-luồng-sự-kiện-sequence)
17. [Bảo mật](#17-bảo-mật)
18. [AI — dữ liệu hành vi, gợi ý, Trợ lý](#18-ai--dữ-liệu-hành-vi-gợi-ý-trợ-lý)
19. [Việc còn lại](#19-việc-còn-lại)

---

## 0. TÓM TẮT

| Khía cạnh | Hiện trạng |
|---|---|
| Kiểu kiến trúc | *Modular monolith*: 1 tiến trình Node.js 20, Express 5, TypeScript strict. 18 thư mục module (17 khai trong `APP_MODULES` + `realtime` gắn ở `main.ts`); mỗi module chia thành *feature* (một ca sử dụng). Luật phụ thuộc kiểm tự động bằng `npm run check:arch` |
| Dữ liệu | PostgreSQL 16 qua driver `pg`, SQL viết tay (không ORM), 30 bảng + 1 view, session ép UTC. Baseline `infra/postgres/migrations/001_schema.sql` + mảng migration append-only `migrate.ts` |
| Kênh API | 5 kênh theo cách xác thực: `/api/device` (HMAC v2), `/api/dashboard` (cookie Admin/Operator), `/api/portal` (cookie khách web), `/api/mobile` (Bearer + refresh token), `/api/service` (token dịch vụ cho AI Agent). Cộng route legacy của Prototype cho kịch bản tấn công demo |
| Realtime | WebSocket `/api/mobile/ws` (sự kiện cho app); camera trực tiếp `/api/portal|mobile/cameras/:id/live` nhận khung từ uplink gateway `/api/device/camera/live` |
| Thiết bị | 1 broker Mosquitto chỉ TLS 8883, mTLS bắt buộc, ACL theo CN chứng chỉ; backend giữ **4 kết nối tách quyền**. Số đo ký 2 lớp (Node + Gateway, chữ ký v2) + bộ đếm chống phát lại; HTTP và MQTT dùng chung một hàm xác thực |
| Điều khiển | Một cửa duy nhất `sendDeviceCommand` (bấm tay, automation, hẹn giờ, Trợ lý AI); lệnh ký HMAC bằng secret gateway, chờ ack 5 s qua sổ trong RAM |
| Việc nền | 15 worker: 4 MQTT consumer, presence 15 s, automation 30 s, hẹn giờ 5 s, gợi ý thói quen 6 h, rollup/dọn dữ liệu 1 h, mã hoá dần secret 10 phút… (§1.6) |
| AI | Mọi lần bật/tắt (kể cả bấm tại chỗ) ghi `user_behavior_logs` kèm khí hậu phòng; khí hậu theo giờ vào `telemetry_history`; gợi ý thói quen thống kê; module `agent` giữ **luật tất định** cho Trợ lý AI (LLM chạy ở dịch vụ Python riêng); module `ai-usage` đo chi phí LLM |
| Giới hạn chính | Trạng thái trong RAM (sổ ack, phiên camera, kết nối WebSocket, rate limit) → chỉ chạy **1 instance**. Chưa có: scene, OTA tải/flash thật, push FCM/APNs, event store, log tách bảng, topic `status` retained. Lỗ hổng mở lớn nhất: route legacy bỏ qua phạm vi Operator (V-01, §17) |

Bức tranh ở mức "ai nói chuyện với ai":

```mermaid
flowchart LR
  GW["Gateway"] -- "MQTT 8883, mTLS" --> BR["Mosquitto"]
  BR -- "4 kết nối mTLS" --> BE["Backend (Express)"]
  GW -- "HTTPS /api/device" --> NG["nginx 443"]
  WEB["Web: admin, operator, user"] -- "HTTPS, cookie" --> NG
  APP["App Flutter"] -- "HTTPS Bearer + WebSocket" --> NG
  NG --> BE
  NG -- "/api/agent" --> AG["Agent (FastAPI)"]
  AG -- "/api/service" --> BE
  BE --> DB[("PostgreSQL 16")]
```

---

## 1. HIỆN TRẠNG BACKEND

### 1.1. Stack

| Thành phần | Thư viện / phiên bản (`backend/package.json`) | Dùng cho |
|---|---|---|
| Runtime | Node.js 20, TypeScript strict | — |
| HTTP | `express` 5.2, `helmet` 7, `cors`, `express-rate-limit` 7, `morgan` | API, header bảo mật, CORS, giới hạn tần suất, log request |
| Database | `pg` 8 | PostgreSQL 16, SQL tay, placeholder `?` tự đổi sang `$n` |
| MQTT | `mqtt` 5 | 4 kết nối mTLS tới broker |
| WebSocket | `ws` 8 | realtime Mobile, camera trực tiếp |
| Xác thực | `jsonwebtoken` 9 (HS256), `bcrypt` 5 (cost 12) | JWT phiên, băm mật khẩu |
| Khác | `dotenv`, `uuid` | biến môi trường, `command_id`/`event_id` |
| Kiểm tra | `node:test` (113 test đơn vị), `tools/check-architecture.mjs` | chữ ký v2, mã hoá secret, envelope, heartbeat, clone detector, luật "lệnh rõ" của Trợ lý, quyền theo role trong nhà; luật kiến trúc |

Không dùng NestJS, ORM hay DI container: `app.module.ts` + interface `AppModule` thay `@Module`, `eventBus` thay
`@nestjs/event-emitter`, script `check:arch` thay dependency-cruiser (lý do ở [DESIGN_PATTERNS](../DESIGN_PATTERNS.md) §7).

### 1.2. Cấu trúc thư mục

```
backend/
├── Dockerfile / Dockerfile.dev     image production (tsc → node dist/main.js, user node) / dev (ts-node-dev)
├── tools/check-architecture.mjs    luật phụ thuộc L1–L4, T1–T3, C1 (npm run check:arch)
└── src/
    ├── main.ts                     điểm vào: migrate → demo seed → listen → WebSocket → worker
    ├── app.ts                      helmet → cors → json 10 KB → request log → rate limit → /api → 404 → error filter
    ├── app.module.ts               composition root: APP_MODULES + gắn module vào từng kênh API
    ├── config/env.ts               nạp .env, kiểm biến bắt buộc, chuẩn hoá (TRUST_PROXY, FRONTEND_URL…)
    ├── core/                       cross-cutting, không phụ thuộc module
    │   ├── auth/                   auth-context.ts (AuthContext, getAuth), roles.ts (requireAdmin), service-token.ts
    │   ├── http/                   rate-limit.ts, fail-limiter-key.ts, request-meta.ts (IP, UA), request-logger.ts
    │   ├── ws/upgrade-router.ts    MỘT listener 'upgrade', module đăng ký WebSocket theo pathname
    │   ├── filters/error.filter.ts HttpError → {error, detail?}; lỗi lạ → 500 INTERNAL_ERROR + audit UNHANDLED_ERROR
    │   └── health/                 GET /api/health
    ├── shared/                     shared kernel: errors/, validation/, types/domain.ts, crypto.ts, time.ts,
    │                               privacy.ts, events/{event-bus,event-payloads}.ts, module.ts (interface AppModule)
    ├── infrastructure/
    │   ├── database/               pool.ts (max 10, UTC), db.ts (queryRows/queryOne/runSql/withTransaction), migrate.ts
    │   ├── mqtt/broker.ts          connectBroker(tên) — mTLS, rejectUnauthorized: true, clientId = CN
    │   └── storage/                SnapshotStore (port) + LocalDiskSnapshotStore (adapter đĩa)
    ├── modules/<m>/                18 module nghiệp vụ (§6)
    ├── seed/                       demo-seed.ts (chỉ tài khoản demo), legacy-demo-cleanup.ts
    └── scripts/                    seed.ts, register-hardware.ts, rotate-secrets.ts, export-behavior.ts
```

Bên trong một module (ví dụ `control`):

```
modules/control/
├── index.ts                        cửa ra DUY NHẤT (danh sách export tường minh)
├── control.module.ts               bảng route theo kênh + worker (AppModule)
├── control.facade.ts               hàm module khác được gọi
├── domain/                         pending-acks.ts, command-topics.ts, behavior-derive.ts, simulated-command.ts, kiểu
├── infrastructure/                 command-mqtt.client.ts, device-command.repository.ts, behavior-log.repository.ts
└── features/<feature>/             <f>.controller.ts (HTTP) · <f>.handler.ts (nghiệp vụ) · <f>.dto.ts
                                    · <f>.consumer.ts (MQTT) · <f>.job.ts (timer hoặc listener eventBus)
```

Quy ước vai trò file: `controller` chỉ đọc request, gọi handler, trả response; `handler` chứa nghiệp vụ, không biết
Express; `repository` là SQL trên bảng của chính module; `read-model` là SQL chỉ-đọc JOIN bảng module khác.

### 1.3. Khởi động (`main.ts`)

```mermaid
flowchart LR
  A["import config/env<br/>(kiểm biến, thiếu → exit 1)"] --> B["runMigrations()"]
  B -- "thành công" --> C["runDemoSeed()"]
  B -- "lỗi" --> D["bỏ seed, vẫn chạy"]
  C --> E["app.listen(PORT)"]
  D --> E
  E --> F["createUpgradeRouter"]
  F --> G["attachWsHub + attachCameraLive"]
  G --> H["start 15 worker (safeStart)"]
```

1. `import "./config/env"` đứng đầu: kiểm `JWT_SECRET` ≥ 32 ký tự; production bắt buộc `DEVICE_SECRET_KEY` (64 hex)…
   thiếu là `process.exit(1)` trước khi module nào kịp đọc biến chưa kiểm.
2. Migration chạy trước khi nhận request; lỗi migration không làm sập server (còn xem được log, health) nhưng bỏ seed.
3. WebSocket và worker chỉ chạy **sau** `listen` thành công; `safeStart` bọc từng bước — thiếu chứng chỉ MQTT chỉ làm
   hỏng worker MQTT, không làm sập API.
4. Một listener `upgrade` duy nhất (`core/ws/upgrade-router.ts`); đường WebSocket lạ bị huỷ ngay.

### 1.4. Một request HTTP đi qua đâu

```
nginx (TLS) ─► helmet ─► cors(FRONTEND_URL, credentials) ─► express.json(10 KB; /api/service/agent 32 KB)
            ─► requestLogger ─► rate limit (§17) ─► /api router (app.module.ts)
                 ├─ guard của kênh (requireDashboard / requirePortalUser / requireMobileUser / requireServiceToken)
                 ├─ controller: parse + validate (shared/validation/validate.ts)
                 ├─ handler: kiểm quyền (requireHomeMember / requireDeviceAccess), nghiệp vụ, withTransaction
                 └─ repository: SQL tham số hoá
            lỗi ở bất kỳ đâu ─► error.filter.ts ─► {"error": "UPPER_SNAKE", "detail"?: "..."}
```

- Nghiệp vụ không tự viết `res.status(4xx)`, chỉ `throw new HttpError(status, "CODE", detail?)`. Express 5 tự chuyển
  lỗi của hàm `async` vào filter. Client (web/mobile) đổi `error` thành câu tiếng Việt; `detail` bằng tiếng Anh cho lập
  trình viên.
- Validate: `requireString/Int/Enum/Id/IdList/Email/IsoDate`, `parseLimit`, `parsePage`. Thiếu trường → 400
  `MISSING_FIELDS`; sai → 400 `INVALID_INPUT`; id rác trong URL → **404** (không phân biệt "sai dạng" với "không tồn tại").
- Ảnh camera (`image/jpeg` ≤ 200 KB) và firmware (`application/octet-stream` ≤ 4 MB) dùng `express.raw` gắn riêng trên
  đúng route đó; phần còn lại giữ giới hạn JSON 10 KB.

### 1.5. Cấu hình (biến môi trường)

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `PORT` | 5000 | Cổng HTTP nội bộ (nginx đứng trước) |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASS`, `DB_NAME` | — | PostgreSQL; role ứng dụng không phải superuser (`infra/postgres/init/00_init.sh`) |
| `JWT_SECRET` | **bắt buộc**, ≥ 32 ký tự | Ký JWT `dashboard`/`portal` |
| `MOBILE_JWT_SECRET` | dẫn xuất từ `JWT_SECRET` (nhãn `mobile-access-v1`) | Ký access token Mobile — khoá riêng cho từng kênh |
| `ACTIVATION_QR_SECRET` | dẫn xuất từ `JWT_SECRET` (nhãn `activation-qr-v1`) | Ký payload QR kích hoạt |
| `DEVICE_SECRET_KEY` | bắt buộc ở production (64 hex = 32 byte) | Khoá AES-256-GCM mã hoá `devices.secret_key` |
| `DEVICE_HMAC_V1` | `false` | Nhận gói chữ ký v1 (chỉ để chuyển tiếp firmware cũ) |
| `SERVICE_API_TOKEN` | trống = kênh `/api/service` tắt (503) | Token dịch vụ của AI Agent |
| `FRONTEND_URL` | — | Danh sách origin CORS + kiểm Origin WebSocket camera (phân cách dấu phẩy; mặc định dev trong compose: `https://localhost,http://localhost:3000`) |
| `TRUST_PROXY` | không đặt | Số hop hoặc subnet tin `X-Forwarded-For`; **không** nhận `true` (chống giả IP né rate limit) |
| `COOKIE_SECURE` | = production | Cờ `Secure` của cookie phiên |
| `MQTT_HOST`, `MQTT_PORT`, `MQTT_CA_FILE`, `MQTT_CLIENT_CERT_DIR` | — | Broker + CA + thư mục 4 chứng chỉ client của backend |
| `TELEMETRY_RETENTION_DAYS` | 8 | Giữ `sensor_data` |
| `CAMERA_SNAPSHOT_RETENTION_DAYS` | 7 | Giữ ảnh camera (cộng trần 500 ảnh/camera) |
| `SNAPSHOT_STORAGE_DIR`, `FIRMWARE_STORAGE_DIR` | thư mục trong `backend/storage` | Nơi lưu file JPEG, file firmware |
| `ACTIVATION_CODE_TTL_DAYS` | 180 | Hạn mã kích hoạt nhà |
| `DEVICE_SIMULATOR` | `true` khi không production | Bật simulator cho thiết bị `is_simulated = 1` |
| `SEED_DEMO_DATA` | `true` khi không production | Seed tài khoản demo lúc khởi động |
| `AI_PRICING_SOURCE_URL` | kho giá LiteLLM | Nguồn đồng bộ bảng giá model (tab AI Usage) |
| `ADMIN_USERNAME`, `ADMIN_PASSWORD` | — | `npm run seed` tạo Admin (production: ≥ 12 ký tự, không dùng mật khẩu demo) |

### 1.6. Worker (việc nền)

| Worker | Module | Chu kỳ / kích hoạt | Việc |
|---|---|---|---|
| `mqttDataService` | telemetry | MQTT `gateway/+/data` (kết nối `iot-backend-data`) | Xác thực + lưu số đo |
| `retentionJob` | telemetry | 1 h (lần đầu sau 30 s) | Xoá `sensor_data` cũ hơn `TELEMETRY_RETENTION_DAYS` |
| `telemetryRollup` | telemetry | 1 h (lần đầu backfill 7 ngày, sau đó 3 h gần nhất) | Gộp nhiệt độ/độ ẩm theo giờ → `telemetry_history` |
| `gatewayHeartbeat` | devices | MQTT `home/+/gateway/+/heartbeat` | Kiểm chữ ký v2 + bộ đếm, đánh dấu gateway/node online, dò nhân bản |
| `deviceMonitor` | devices | 15 s | So `last_seen` với cửa sổ 90 s → phát `device_state` online/offline, audit |
| `secretSealer` | devices | 10 phút (lần đầu sau 10 s) | Mã hoá dần `secret_key` còn dạng rõ khi đã có `DEVICE_SECRET_KEY` |
| `commandAckListener` | control | MQTT `…/command/ack` | Kiểm ack, resolve sổ chờ |
| `behaviorRecorder` | control | sự kiện `appliance_changed` | Ghi `user_behavior_logs` cho thao tác tại chỗ (bấm trên Node/Gateway) |
| `cameraEventConsumer` | camera | MQTT `…/camera/event` | Kiểm chữ ký, thông báo `CAMERA_MOTION` (chống lặp 60 s/camera) |
| `snapshotRetention` | camera | 1 h (lần đầu sau 45 s) | Xoá ảnh quá hạn và vượt trần 500 ảnh/camera |
| `automationEngine` | automation | 30 s (luật giờ) + sự kiện `telemetry` (luật ngưỡng) | Chạy luật tự động hoá |
| `scheduleRunner` | schedules | 5 s | Thực thi lịch hẹn giờ một lần đến hạn |
| `habitSuggestionJob` | recommendations | 6 h (lần đầu sau 60 s) | Tìm thói quen → tạo gợi ý `pending` |
| `refreshTokenRetention` | identity | 1 h (lần đầu sau 30 s) | Dọn refresh token hết hạn/đã thu hồi |
| `simulator` | simulator | heartbeat 20 s, số đo 60 s, tiến độ OTA 5 s | Đóng vai firmware cho thiết bị `is_simulated = 1` (tắt ở production) |

Worker MQTT tự kết nối lại sau 5 s khi broker rớt. Mọi worker chạy trong cùng tiến trình với API.

### 1.7. Kiểm tra tự động

| Lệnh | Kiểm gì | Ở CI |
|---|---|---|
| `npx tsc --noEmit` | Kiểu TypeScript strict | Có (job backend) |
| `npm run check:arch` | Luật L1–L4, T1–T3, C1 (§3); bảng mới thiếu chủ trong `TABLE_OWNERS` → lỗi | Có |
| `npm test` | 113 test `node:test`: chữ ký v2 (đối chiếu vector với firmware), `secret-box`, parse envelope, heartbeat, clone detector, khoá rate limit, luật "lệnh rõ" của Trợ lý, quyền theo role trong nhà | Có |
| `tests/security/*.sh` | Kịch bản tấn công (giả chữ ký, phát lại, ACL, TLS) — cần stack đang chạy | Không |

**Chưa có**: test tích hợp với DB, test API end-to-end tự động.

### 1.8. Đánh giá theo tiêu chí kiến trúc

| Tiêu chí | Đạt | Còn hạn chế |
|---|---|---|
| Phân lớp (Clean Architecture) | controller → handler → repository; `domain/` thuần (chữ ký, quyền, luật Trợ lý) test được không cần DB/HTTP | Không có interface repository tách rời (handler import repository cụ thể); chấp nhận vì không cần thay DB |
| Ranh giới domain | 1 bảng 1 chủ (T1), đọc chéo gom vào `*.read-model.ts` (T2), module chỉ lộ `index.ts` (L2) | Vòng import homes ↔ devices tồn tại (hợp lệ nhờ C1) |
| SRP | 1 feature = 1 ca sử dụng; ingest, gửi lệnh, kiểm quyền mỗi thứ một hàm dùng chung | Vài handler dài (register-gateway, create-agent-request) |
| Open/Closed | Thêm kênh/feature chỉ khai trong `<m>.module.ts`; thêm loại tải: cột `appliance` + bảng hành động | Loại tải/hành động vẫn là CHECK constraint + hằng TS, chưa là bảng danh mục |
| Dependency Inversion | Port `SnapshotStore` (đĩa ↔ object storage), `GatewaySigner` (không lộ secret) | DB và MQTT client là module cụ thể |
| Mở rộng ngang | — | Sổ ack, phiên camera, kết nối WS, rate limit trong RAM → **1 instance** (§19) |
| Khả năng kiểm thử | 113 test thuần cho phần nhạy cảm nhất | Không có test tích hợp DB |

---

## 2. ĐỐI CHIẾU 22 VẤN ĐỀ CỦA PROTOTYPE

Bản review 2026-10 liệt kê 22 vấn đề của backend Prototype. Trạng thái theo code ngày 2026-11-24:

| # | Vấn đề của Prototype | Trạng thái | Hiện trạng (bằng chứng) |
|---|---|---|---|
| 1 | `GET /api/device/sensors` trả `secret_key` của mọi node cho mọi gateway | **Đã xử lý** (2026-11-16) | Endpoint đã gỡ (`devices/devices.module.ts`); Gateway không còn giữ secret Node, chữ ký Node chỉ backend kiểm |
| 2 | Không có domain Customer/SmartHome/Room | **Đã xử lý** | Module `identity` (`customers`), `homes` (`smart_homes`, `rooms`, thành viên, mã kích hoạt) |
| 3 | RBAC 2 role, Operator ngang Admin trên mọi nhà | **Một phần** | Route V2: role `user` + 2 role trong nhà (OWNER/MEMBER, đổi 2026-12-04) + grant Operator có hạn (`operator_home_access`, `loadStaffScope`). Route legacy `/api/devices…` vẫn chỉ kiểm "là nhân viên" (V-01, §17) |
| 4 | Không có lớp Service/Repository | **Đã xử lý** | Module → feature (controller → handler → repository), kiểm bằng `check:arch` |
| 5 | Xác thực ingest chép ở 2 nơi (HTTP, MQTT) | **Đã xử lý** | Cả hai gọi `telemetry/domain/ingest-auth.ts` (`authenticateTelemetry`), chỉ khác tham số `source` |
| 6 | `secret_key` lưu dạng rõ | **Đã xử lý** | AES-256-GCM `enc1:…` (`devices/domain/secret-box.ts`), AAD gắn `device_id`; production bắt buộc `DEVICE_SECRET_KEY`. **Chưa làm**: KMS/Vault, xoay khoá chủ |
| 7 | Không có refresh token / auth Mobile | **Đã xử lý** | `/api/mobile/auth`: access 15 phút + refresh 30 ngày xoay vòng, phát hiện dùng lại → thu hồi cả họ |
| 8 | Không có Provision/Activation/Pairing | **Một phần** | Có: mã kích hoạt + claim, Đăng ký Gateway trên console, `npm run hw:register`. **Chưa làm**: provision Wi-Fi qua app, ghép Node qua ESP-NOW (NVS nạp tay) |
| 9 | MQTT 1 chiều, không TLS, không ACL | **Đã xử lý** | Broker mTLS bắt buộc + ACL theo CN + CRL; topic lệnh/ack/heartbeat/sự kiện camera/OTA (§10) |
| 10 | Không có OTA/Firmware | **Một phần** | Module `ota` (upload, triển khai, rollback, tiến độ mô phỏng); lệnh MQTT ký HMAC. Gateway chỉ kiểm chữ ký rồi log, **chưa tải/flash** (§11) |
| 11 | Không có Automation/Scene/Schedule | **Một phần** | `automation` (luật giờ + ngưỡng), `schedules` (hẹn giờ một lần). **Chưa làm**: scene |
| 12 | Thông báo hard-code `target_role='admin'` | **Đã xử lý** | `notifyUser` / `notifyHomeMembers` / `notifyStaff` theo `user_id`/role (§13). **Chưa làm**: push FCM/APNs, email |
| 13 | Một bảng `audit_log` gộp mọi loại log | **Một phần** | Vẫn 1 bảng, nhưng có danh mục 10 category + severity (`audit/domain/event-catalog.ts`), Log Center theo category. **Chưa làm**: tách bảng theo vòng đời |
| 14 | Rate limit + cache online trong RAM, sai khi nhiều instance | **Chưa** | Vẫn 1 instance (rate limit, sổ ack, phiên camera, kết nối WS trong RAM). Redis chưa có |
| 15 | Không có Monitoring | **Một phần** | Heartbeat v2 (uptime, IP, phiên bản firmware, danh sách node), presence 15 s/90 s, dò nhân bản gateway, thống kê console. **Chưa làm**: RSSI/heap theo thời gian, cảnh báo offline cho khách |
| 16 | `ws` là dependency chết | **Đã xử lý** | `ws` chạy `/api/mobile/ws` và camera trực tiếp. Web console vẫn poll SWR |
| 17 | `connectionLimit: 10` cứng | **Chưa** | `pool.ts` `max: 10` hằng số |
| 18 | Không tách namespace API theo kênh | **Đã xử lý** | 5 kênh, guard gắn ở kênh (`app.module.ts`) |
| 19 | Không có Camera module | **Đã xử lý** | Ảnh chụp, sự kiện chuyển động, xem trực tiếp (module `camera`) |
| 20 | `mqttTracker.ts` đoán IP từ log `$SYS` | **Đã xử lý** | Đã gỡ; IP gateway lấy từ `gateway_ip` (số đo) và `ip` (heartbeat). Broker không publish log ra topic |
| 21 | Không có lệnh điều khiển cloud → thiết bị | **Đã xử lý** | `device_commands` + MQTT `…/command` + `…/command/ack` |
| 22 | Không có event bus, không ghi nguồn hành động/trạng thái trước-sau | **Một phần** | Event bus trong tiến trình (6 sự kiện, §18.2); `user_behavior_logs` có `source`, `previous_state`/`new_state`, `level_before/after`. **Chưa làm**: event store append-only |

Tổng: 13 đã xử lý · 7 một phần · 2 chưa.

---

## 3. NGUYÊN TẮC KIẾN TRÚC

Các nguyên tắc dưới đây **đang được thực thi trong code** (cột cuối chỉ nơi cưỡng chế). Reviewer dùng bảng này khi xét diff.

| # | Nguyên tắc | Cưỡng chế ở đâu |
|---|---|---|
| 1 | **Module = miền nghiệp vụ, feature = một ca sử dụng.** Feature gồm controller (HTTP) → handler (nghiệp vụ) → repository (SQL); consumer (MQTT) và job (timer/listener) thay controller khi không phải HTTP | Bố cục thư mục; L3 cấm feature import feature khác |
| 2 | **Module chỉ lộ `index.ts`.** Module khác gọi hàm facade, không import file bên trong | L2 của `check:arch` |
| 3 | **Một bảng một chủ.** Chỉ module chủ INSERT/UPDATE/DELETE; module khác cần ghi thì gọi facade có tham số `db?: Queryable` để chạy trong transaction của người gọi. Đọc chéo chỉ trong `*.read-model.ts` | T1, T2, T3 + `TABLE_OWNERS` |
| 4 | **Kênh API theo cách xác thực, không theo tài nguyên.** Module khai route trong móc `device`/`dashboard`/`customer`/`service`; guard gắn ở router của kênh nên module không thể quên | `app.module.ts`, `shared/module.ts` |
| 5 | **Một route khách hàng, hai kênh.** `customer(router, channel)` gọi 2 lần → cùng handler phục vụ `/api/portal` (cookie) và `/api/mobile` (Bearer) | `buildCustomerRouter` |
| 6 | **Cô lập dữ liệu theo nhà ở hàm kiểm quyền dùng chung**: nhà không thuộc quyền → 404, sai role → 403; mọi đường điều khiển (tay, automation, hẹn giờ, Trợ lý) đi qua cùng `requireDeviceAccess` | `homes/domain/access-policy.ts`, `devices/domain/device-access.ts` |
| 7 | **Một nguồn logic xác thực thiết bị** cho HTTP và MQTT (bất biến 4) | `telemetry/domain/ingest-auth.ts`, `ingest-common.ts` |
| 8 | **Một cửa gửi lệnh** `sendDeviceCommand`: kiểm loại tải, khoá, nhà tạm ngưng, online; ghi `device_commands`; chờ ack | `control/features/send-device-command/` |
| 9 | **Ghi ≥ 2 bảng trong 1 transaction** (bất biến 9); việc chờ thiết bị (ack 5 s) để **ngoài** transaction | `withTransaction`, facade nhận `db?` |
| 10 | **Secret không rời module `devices` dưới dạng giá trị**: module khác nhận closure `sign`/`verify` | `devices/domain/gateway-signer.ts`, `device-secret.repository.ts` là nơi duy nhất SELECT `secret_key` |
| 11 | **Lỗi là mã ổn định**: `HttpError(status, "UPPER_SNAKE")`; client dịch sang tiếng Việt | `core/filters/error.filter.ts` |
| 12 | **Không tin client và không tin LLM**: web/mobile chỉ ẩn nút; backend cưỡng chế quyền; Trợ lý AI chỉ đề xuất, backend quyết định từ câu gốc | `agent/domain/step-rules.ts`, `explicit-step.ts` |
| 13 | **Phản ứng chéo module không đồng bộ qua `eventBus`**; việc cần kết quả ngay (quyền, audit) gọi đồng bộ qua facade | `shared/events/event-bus.ts` |
| 14 | **Giành quyền nguyên tử bằng UPDATE có điều kiện** rồi kiểm số dòng (bộ đếm chống phát lại, claim, automation, lịch hẹn) thay vì khoá ứng dụng | `claimDeviceCounter`, `assignOwner`, engine automation |

**Ngoại lệ có chủ đích:** module `legacy` (route Prototype) và `simulator` (đóng vai thiết bị) bỏ qua T1/T2; `seed/`,
`scripts/` là composition nên được import mọi module.

**Chưa làm so với thiết kế đích 2026-10:** danh mục (`device_type`, `sensor_type`, loại sự kiện, permission) vẫn là CHECK
constraint + hằng TypeScript, chưa thành bảng dữ liệu; envelope response `{data, meta}` chưa thống nhất (mỗi route trả
object riêng, lỗi thì thống nhất `{error, detail}`).

---

## 4. KIẾN TRÚC TỔNG THỂ & SƠ ĐỒ MODULE

### 4.1. Tầng và hướng phụ thuộc

```mermaid
flowchart TB
  subgraph COMP["Composition: main.ts, app.ts, app.module.ts, seed/, scripts/"]
  end
  subgraph MOD["modules/ (18 module)"]
  end
  subgraph CORE["core/ (auth context, http, ws, filters, health)"]
  end
  subgraph INFRA["infrastructure/ (database, mqtt, storage)"]
  end
  subgraph SHARED["shared/ (errors, validation, crypto, time, events, module)"]
  end
  subgraph CONF["config/env.ts"]
  end
  COMP --> MOD
  MOD --> CORE
  MOD --> INFRA
  MOD --> SHARED
  CORE --> INFRA
  CORE --> SHARED
  INFRA --> SHARED
  INFRA --> CONF
  CORE --> CONF
```

Luật L1: `config` không import gì; `shared` chỉ import `shared`; `infrastructure` → `config`, `shared`; `core` →
`config`, `shared`, `infrastructure`; `modules` → mọi tầng trên + `index.ts` của module khác; không ai import
`app.module.ts`. Phần lõi (`shared`, `core`) không bao giờ biết nghiệp vụ.

### 4.2. Kênh → module

```mermaid
flowchart LR
  subgraph CH["Kênh"]
    DEV["/api/device<br/>(HMAC)"]
    DASH["/api/dashboard<br/>(cookie nhân viên)"]
    CUS["/api/portal + /api/mobile<br/>(khách)"]
    SVC["/api/service<br/>(token dịch vụ)"]
    WS["WebSocket"]
  end
  DEV --> telemetry & camera
  DASH --> identity & homes & devices & control & automation & ota & audit & stats & notifications & recommendations & simulator & aiusage["ai-usage"]
  CUS --> identity & homes & devices & telemetry & camera & control & automation & schedules & recommendations & notifications & agent
  SVC --> agent & aiusage
  WS --> realtime & camera
```

### 4.3. Phụ thuộc giữa module (import qua `index.ts`, đếm từ code)

| Module | Gọi tới | Ví dụ |
|---|---|---|
| `agent` | `schedules`, `devices`, `homes`, `identity`, `telemetry`, `notifications`, `audit` | `insertAgentSchedules` + `executeScheduleNow`; `requireDeviceAccess`; `requireActingUser` |
| `automation` | `control`, `devices`, `homes`, `notifications`, `audit` | Thực thi luật bằng `sendDeviceCommand`; thông báo `AUTOMATION_TRIGGERED/FAILED` |
| `schedules` | `control`, `devices`, `homes`, `identity`, `notifications`, `audit` | Chạy lịch bằng `sendDeviceCommand`, kiểm lại quyền người tạo; thông báo `SCHEDULE_*` |
| `camera` | `control`, `devices`, `identity`, `telemetry`, `notifications`, `audit` | `publishSessionCommand` (`live_start/stop`), signer gateway, xác thực người xem WS |
| `control` | `devices`, `homes`, `telemetry`, `audit` | Signer gateway, `assertHomeWritable`, `getRoomClimate` cho dòng hành vi |
| `telemetry` | `devices`, `homes`, `notifications`, `audit` | HMAC + bộ đếm + `last_seen` (devices) |
| `devices` | `homes`, `notifications`, `audit` | `requireHomeMember` trong `requireDeviceAccess` |
| `homes` | `devices`, `automation`, `identity`, `notifications`, `audit` | Đăng ký gateway tạo thiết bị; tìm khách |
| `identity` | `homes`, `notifications`, `audit` | Operator đăng nhập → báo Admin |
| `recommendations` | `automation`, `homes`, `identity`, `notifications`, `audit` | Chấp nhận gợi ý → tạo `automation_rule` |
| `ota` | `control`, `homes`, `notifications`, `audit` | `publishOtaCommand`; phạm vi Operator |
| `stats` | `homes`, `identity`, `ota`, `notifications`, `audit` | Đếm cho console |
| `realtime` | `homes`, `identity` | Lọc sự kiện theo nhà được phép |
| `notifications` | `homes` | Danh sách thành viên để báo cả nhà |
| `simulator` | `control`, `devices`, `telemetry`, `notifications`, `audit` | Đóng vai firmware |
| `ai-usage` | `audit` | — |
| `legacy` | `devices`, `identity`, `audit` | Route cũ |

`audit` không gọi module nào (lá). Vòng import có tồn tại (vd `homes` ↔ `devices`) và hợp lệ nhờ luật C1.

Phản ứng không đồng bộ (event bus): `telemetry` → `automation` (luật ngưỡng), `realtime` (Mobile); `appliance_changed` →
`control/record-behavior`; `notification`, `home_changed`, `camera_snapshot`, `device_state` → `realtime`.

### 4.4. Triển khai (Docker Compose)

| Service | Image / cổng | Vai trò |
|---|---|---|
| `nginx` | 80 → 301, 443 (TLS, `web.crt`) | Cửa vào duy nhất cho web, mobile, thiết bị HTTPS; chặn `/api/service` từ ngoài |
| `backend` | `:5000` nội bộ (dev publish 5000) | API + worker + WebSocket |
| `postgres` | PostgreSQL 16, host 5433 | Dữ liệu |
| `mqtt-broker` | Mosquitto, 8883 | Broker mTLS + ACL |
| `agent` | FastAPI `:8000` nội bộ | Trợ lý AI (STT + LLM) |
| `frontend` | Next.js `:3000` (dev publish 3000) | MỘT app web, 3 cổng theo tiền tố (`/`, `/admin`, `/operator`); nginx tách host `localhost` / `admin.localhost` / `operator.localhost` |

Dev: `compose.yaml` (bind-mount, hot reload). Prod: `compose.prod.yaml` (không publish cổng nội bộ, volume `firmware_data`,
`snapshot_data`). Phương án VPS: [DEPLOY_VPS](../guides/DEPLOY_VPS.md).

---

## 5. DOMAIN DESIGN

### 5.1. Mô hình domain hiện tại

```mermaid
erDiagram
  USERS ||--o| CUSTOMERS : "role=user có hồ sơ"
  USERS ||--o{ SMART_HOME_MEMBERS : "là thành viên"
  SMART_HOMES ||--o{ SMART_HOME_MEMBERS : ""
  SMART_HOMES ||--o{ ROOMS : "có"
  SMART_HOMES ||--o{ DEVICES : "chứa"
  ROOMS ||--o{ DEVICES : "đặt trong"
  DEVICES ||--o{ DEVICES : "gateway_device_id"
  DEVICES ||--o{ SENSOR_DATA : "số đo"
  DEVICES ||--o{ DEVICE_COMMANDS : "nhận lệnh"
  SMART_HOMES ||--o{ ACTIVATION_TOKENS : "mã claim"
  SMART_HOMES ||--o{ AUTOMATION_RULES : ""
  SMART_HOMES ||--o{ SCHEDULED_ACTIONS : ""
  SMART_HOMES ||--o{ USER_BEHAVIOR_LOGS : ""
  USERS ||--o{ OPERATOR_HOME_ACCESS : "grant Operator"
```

**Một bảng `devices` cho mọi loại thiết bị**, phân biệt bằng 3 cột:

| Cột | Giá trị | Ý nghĩa |
|---|---|---|
| `device_type` | `gateway` · `sensor` | Danh tính giao thức: ai ký gói (secret gateway hay secret node) |
| `category` | `gateway` · `sensor` · `relay` · `camera` · `door_contact` | Vai trò sản phẩm, hiển thị |
| `appliance` | `lamp` · `fan` · `ac` (chỉ `relay`) | Loại tải Node điều khiển |

Một Node phòng khách thật = 1 dòng `sensor` (`node-living-01`, ký số đo) + 3 dòng `relay` (`node-living-01-lamp|fan|ac`,
gắn với node theo tiền tố UID; relay không tự ký — lệnh ký bằng secret gateway). Relay và camera trỏ về gateway qua
`gateway_device_id`. Cột `node_uid` chỉ dùng cho nhà KIT tạo trên console (thiết bị logic cùng phòng chung một node). Trạng thái tải nằm ngay trên dòng:
`power_state`, `ac_setpoint` (16–30), `ac_codes` (bitmask ô mã IR đã học).

### 5.2. Ranh giới domain → module → bảng

| Domain | Module | Bảng sở hữu | Ranh giới |
|---|---|---|---|
| Danh tính | `identity` | `users`, `customers`, `refresh_tokens` | Không biết về nhà; chỉ danh tính, phiên, hồ sơ, nhân viên |
| Nhà & quyền | `homes` | `smart_homes`, `rooms`, `smart_home_members`, `operator_home_access`, `activation_tokens`, `activation_logs` | Nguồn sự thật "ai làm được gì ở nhà nào"; claim; đăng ký gateway |
| Thiết bị | `devices` | `devices`, `device_tokens` | Sổ thiết bị, secret, bộ đếm chống phát lại, online/offline, heartbeat |
| Số đo | `telemetry` | `sensor_data`, `telemetry_history` | Ingest + lưu + rollup; không quyết định quyền |
| Camera | `camera` | `camera_snapshots` (+ file JPEG trên đĩa) | Ảnh, sự kiện chuyển động, relay khung trực tiếp |
| Điều khiển | `control` | `device_commands`, `user_behavior_logs` | Lệnh, ack, dữ liệu hành vi |
| Tự động hoá | `automation` | `automation_rules`, `automation_history` | Luật lặp lại |
| Hẹn giờ | `schedules` | `scheduled_actions` | Lịch một lần (người dùng + Trợ lý) |
| Trợ lý AI | `agent` | `agent_requests` | Luật tất định, bước chờ xác nhận |
| Gợi ý | `recommendations` | `recommendation_history`, `user_feedback` | Gợi ý thói quen, không điều khiển |
| Thông báo | `notifications` | `notifications` | Ghi + phát sự kiện |
| OTA | `ota` | `firmware`, `ota_jobs`, `ota_history` | Phiên bản, đợt triển khai |
| Nhật ký | `audit` | `audit_log` | `logEvent` cho mọi module, Log Center |
| Chi phí LLM | `ai-usage` | `ai_usage_logs`, `ai_model_prices`, `ai_usage_settings` | Số liệu, không lưu prompt |
| — | `stats`, `realtime`, `simulator`, `legacy` | không sở hữu bảng | Đọc tổng hợp / phát sự kiện / mô phỏng / route cũ |

Chi tiết cột, ràng buộc, index: [Database](DATABASE_REFACTOR_SMARTHOME.md) §7.

---

## 6. MODULE — TRÁCH NHIỆM, FEATURE, WORKER

### 6.1. Bảng 18 module

| # | Module | Trách nhiệm | Feature chính | Worker |
|---|---|---|---|---|
| 1 | `identity` | Tài khoản, đăng nhập 3 kênh, refresh token, hồ sơ khách, nhân viên, guard | login, register, logout, refresh-session, get-me, get/update-profile, change-password, list/create/update/delete-staff, search-customers, get-customer-detail · `guards/` | refreshTokenRetention |
| 2 | `homes` | Nhà, phòng, thành viên/lời mời, quyền trong nhà, grant Operator, mã kích hoạt, claim, đăng ký gateway | list-my-homes, get-home-overview, update-home, get-room, rename-room, list/invite/update/remove-member, leave-home, list/accept/decline-invitation, claim-home, list/create/get/update-smart-home, register-gateway, assign-owner, issue/revoke-activation-code, request-home-access, list/grant/revoke-operator-grant | — |
| 3 | `devices` | Sổ thiết bị, secret + HMAC, bộ đếm, online/offline, heartbeat, quyền theo thiết bị | get-device-detail, rename-device, list-console-devices, get-console-device-detail, set-device-status, update-device, remove-device, list-gateways, get-gateway-detail, gateway-heartbeat, presence-monitor, seal-secrets | deviceMonitor, gatewayHeartbeat, secretSealer |
| 4 | `telemetry` | Nhận số đo (MQTT + HTTP dự phòng), lưu, dọn, rollup, đọc chuỗi số đo | ingest-mqtt, ingest-http, get-device-telemetry, purge-old-telemetry, rollup-telemetry · facade `getRoomClimate` | mqttDataService, retentionJob, telemetryRollup |
| 5 | `camera` | Ảnh chụp, sự kiện chuyển động, xem trực tiếp | ingest-snapshot, list-camera-snapshots, get-snapshot-image, camera-event, purge-old-snapshots, live-relay | cameraEventConsumer, snapshotRetention |
| 6 | `control` | Lệnh thiết bị/gateway, ack, lệnh OTA, lệnh phiên camera, dữ liệu hành vi | send-device-command, send-gateway-command, publish-ota-command, publish-session-command, command-ack, record-behavior | commandAckListener, behaviorRecorder |
| 7 | `automation` | Luật IF/THEN (giờ, ngưỡng), engine, màn quản trị | list/create/update/delete-automation, get-automation-history, list-console-automations, toggle-automation, run-automation-engine | automationEngine |
| 8 | `schedules` | Hẹn giờ một lần (≤ 7 ngày, ≤ 50 lịch chờ/nhà) | list-schedules, create-schedule, cancel-schedule, run-schedules · facade `resolveWhen`, `insertAgentSchedules`, `executeScheduleNow` | scheduleRunner |
| 9 | `recommendations` | Gợi ý thói quen thống kê | list-suggestions, accept-suggestion, dismiss-suggestion, run-habit-suggestions | habitSuggestionJob |
| 10 | `notifications` | Thông báo khách (theo user) và nhân viên (theo role) | list-notifications, mark-notifications-read, list-staff-notifications, mark-staff-notifications-read · facade `notifyUser/notifyHomeMembers/notifyStaff` | — |
| 11 | `ota` | Firmware, đợt triển khai, rollback | list/upload/update-firmware, list/create/rollback-deployment | — |
| 12 | `audit` | Ghi + tra cứu nhật ký | list-logs, delete-logs · `logEvent` | — |
| 13 | `stats` | Số liệu console | get-badges, get-operator-stats, get-admin-stats | — |
| 14 | `ai-usage` | Token, độ trễ, lỗi, chi phí LLM/STT của Agent; bảng giá; ngân sách ngày | ingest-usage, get-usage-summary, list-usage-calls, list/save/delete-model-price, sync-model-prices, update-usage-settings | — |
| 15 | `agent` | Luật tất định của Trợ lý AI, bước chờ xác nhận | get-agent-context, create-agent-request, get/confirm/reject-agent-request | — |
| 16 | `realtime` | WebSocket `/api/mobile/ws`, lọc sự kiện theo nhà | mobile-ws | — |
| 17 | `simulator` | Thiết bị ảo `is_simulated = 1` khi demo không có phần cứng | get-simulator-status, simulate-device-power, simulate-door, simulator-engine | simulator |
| 18 | `legacy` | Route Prototype cho `tests/security/attack_demo*.sh` | `/api/{auth,devices,audit-log,users,notifications}` (không tách feature) | — |

### 6.2. Thiết kế đích "22 service" (2026-10) → hiện trạng

| Service đích | Hiện thực ở | Trạng thái |
|---|---|---|
| Auth, RBAC | `identity` (guard, phiên), `homes/domain/permissions.ts` + `access-policy.ts` | Có |
| Customer | `identity` (search-customers, get-customer-detail) | Có (chỉ đọc trên console) |
| Smart Home, Room | `homes` | Có |
| Gateway, Device | `devices` (+ register-gateway ở `homes`) | Có |
| Provision | `homes/register-gateway`, `scripts/register-hardware.ts` | Một phần — chưa provision Wi-Fi qua app |
| Activation | `homes` (issue/revoke-activation-code, claim-home) | Có |
| Pairing | — | **Chưa làm** (ghép Node bằng NVS nạp tay) |
| Telemetry | `telemetry` | Có |
| Notification | `notifications` | Có (in-app + WS); push/email **chưa làm** |
| Automation | `automation` | Có (1 điều kiện, 1 hành động/luật) |
| Scene | — | **Chưa làm** |
| Schedule | `schedules` (một lần) + luật giờ trong `automation` | Có |
| OTA, Firmware | `ota` + `control/publish-ota-command` | Một phần (firmware chưa tải/flash) |
| Camera | `camera` | Có |
| Monitoring | `devices` (heartbeat, presence, clone detector) + `stats` | Một phần |
| Audit, Log | `audit` | Có (1 bảng, 10 category) |
| AI | `control/record-behavior`, `telemetry/rollup`, `recommendations`, `agent`, `ai-usage` + dịch vụ `agent/` | Có phần dữ liệu + gợi ý thống kê + Trợ lý; mô hình học máy **chưa làm** |

---

## 7. XÁC THỰC

### 7.1. Sáu cơ chế độc lập

```mermaid
flowchart LR
  subgraph S["Người dùng"]
    D["Nhân viên → cookie sh_admin / sh_operator (JWT dashboard, 8 h)"]
    P["Khách web → cookie sh_user (JWT portal, 7 ngày)"]
    M["Khách app → Bearer access (15 phút) + refresh (30 ngày, xoay vòng)"]
  end
  subgraph T["Máy"]
    G["Gateway → HMAC v2 (secret gateway) + mTLS ở MQTT"]
    N["Node → HMAC v2 (secret node), Gateway chuyển nguyên"]
    A["AI Agent → Bearer SERVICE_API_TOKEN + credential người đang chat"]
  end
  K["Mã kích hoạt → claim nhà (không cấp phiên)"]
```

### 7.2. Bảng so sánh

| Kênh | Định danh | Cơ chế | Thời hạn | Phía client lưu | Thu hồi |
|---|---|---|---|---|---|
| Dashboard | `username` (+ role khớp cổng) | JWT `typ=dashboard` trong cookie HttpOnly `sh_admin` / `sh_operator`, SameSite=Strict, `X-Portal` | 8 h | Cookie (JS không đọc được) | Tăng `users.token_version`, khoá tài khoản (có hiệu lực ngay ở request kế tiếp) |
| Portal (web khách) | email **hoặc** mã người dùng `user_tag` | JWT `typ=portal` trong cookie `sh_user` | 7 ngày | Cookie | Như trên |
| Mobile | email hoặc `user_tag` | Access JWT `typ=access` (khoá `MOBILE_JWT_SECRET`) + refresh token ngẫu nhiên 32 byte, DB chỉ lưu SHA-256 | 15 phút / 30 ngày | `flutter_secure_storage` | Xoay vòng mỗi lần dùng; dùng lại token đã thu hồi → thu hồi **cả họ** (`family_id`), audit `REFRESH_TOKEN_REUSED` (critical) |
| Thiết bị | `gateway_id`, `sensor_id` | HMAC-SHA256 trên chuỗi `v2|<loại>|…`, hex thường, ±300 s, bộ đếm `ctr` tăng ngặt; MQTT thêm mTLS (CN = `gateway_id`) | Mỗi gói | NVS (chưa mã hoá — xem [Production hardening](../firmware/PRODUCTION_HARDENING.md)) | Khoá thiết bị (`status = blocked`), `npm run hw:rotate`, thu hồi cert (`gen_mqtt_client.sh --revoke`) |
| Dịch vụ | AI Agent | `Authorization: Bearer <SERVICE_API_TOKEN>` (so thời gian hằng) **và** credential người dùng (`Cookie: sh_user` hoặc `X-User-Authorization: Bearer`) | Theo phiên người dùng | Biến môi trường agent | Đổi token; nginx trả 404 cho `/api/service` từ ngoài |
| Kích hoạt | mã in trên tem / QR | Chỉ lưu `code_hash` (CHAR 64), 1 lần dùng, hạn 180 ngày | 180 ngày | Không lưu | `revoked_at` do nhân viên đặt; giới hạn sai 5/15 phút + 20/ngày theo tài khoản, 5/giờ theo mã → 429 `RATE_LIMITED` |

### 7.3. Nguyên tắc thiết kế xác thực (đã hiện thực)

1. **Ba loại JWT, kiểm `typ`**: token `portal` đưa vào kênh `dashboard` bị từ chối dù chữ ký đúng
   (`identity/domain/session-tokens.ts`). Thuật toán ghim `HS256` khi verify (chặn đổi `alg`).
2. **Khoá ký tách theo kênh**: Mobile dùng `MOBILE_JWT_SECRET` (mặc định dẫn xuất riêng từ `JWT_SECRET`), lộ khoá
   một kênh không giả được token kênh kia.
3. **`tv` (token version) trong JWT + guard nạp lại user mỗi request** (`loadSessionUser`): user bị xoá, đổi role, lệch
   `token_version` → 401 `INVALID_TOKEN`; bị khoá → 403 `ACCOUNT_LOCKED`. Đổi mật khẩu/đăng xuất mọi nơi tăng
   `token_version` → mọi phiên cũ chết ngay, dù JWT là stateless.
4. **Chống dò tài khoản**: luôn chạy bcrypt (so với `DUMMY_HASH` cost 12 khi không có user); kiểm mật khẩu trước khi tiết
   lộ khoá/vai trò; audit lần sai không chứa chuỗi người dùng gõ.
5. **Chống CSRF kênh cookie**: SameSite=Strict + header `X-Portal` bắt buộc cho request ghi (thiếu → 403
   `CSRF_CHECK_FAILED`). `X-Portal` còn chọn đúng cookie khi dev chạy thẳng `next dev` (`localhost:3000`, 3 cổng chung origin).
6. **Chặn nhầm cổng**: khách cầm phiên dashboard → 403 `USE_MOBILE_APP`; nhân viên vào portal/mobile → 403
   `USE_DASHBOARD`; Admin đăng nhập cổng Operator → 403 `WRONG_PORTAL`.
7. **Refresh đơn luồng**: quyết định thu hồi cả họ nằm trong transaction nhưng `throw` sau commit (nếu ném trong
   transaction thì việc thu hồi bị rollback). Client phải refresh single-flight.
8. **Mật khẩu**: bcrypt cost 12, tối thiểu 8 ký tự (V2). Không log mật khẩu/token ở bất kỳ tầng nào (bất biến 2);
   `requestLogger` bỏ query string khỏi URL.

### 7.4. Kênh dịch vụ `/api/service` — "thay mặt người dùng"

```mermaid
sequenceDiagram
  participant U as Web/App
  participant NG as nginx
  participant AG as Agent
  participant BE as Backend
  U->>NG: POST /api/agent/v1/... (cookie sh_user hoặc Bearer)
  NG->>AG: chuyển tiếp (Bearer: bỏ Cookie)
  AG->>BE: /api/service/agent/homes/:id/... + Bearer SERVICE_API_TOKEN + credential của U
  BE->>BE: requireServiceToken → requireActingUser (xác thực U như guard portal/mobile)
  BE-->>AG: chỉ dữ liệu/quyền của U
```

Agent không có tài khoản và không có "siêu quyền": mọi thứ nó làm bị giới hạn đúng bằng quyền của người đang chat.
`SERVICE_API_TOKEN` trống → kênh tắt (503). Lỗi token bị đếm 30 lần/15 phút/IP → 429.

---

## 8. PHÂN QUYỀN (RBAC 2 TẦNG)

### 8.1. Tầng 1 — role hệ thống quyết định kênh

| Role (`users.role`) | Kênh | Sở hữu nhà | Phạm vi dữ liệu khách |
|---|---|---|---|
| `admin` | `/api/dashboard` (cổng admin) | Không | Mọi nhà |
| `operator` | `/api/dashboard` (cổng operator) | Không | Nhà **chưa claim** + nhà có grant còn hạn (`operator_home_access`: `reason`, `expires_at`, `revoked_at`) |
| `user` | `/api/portal`, `/api/mobile` | Có (qua `smart_home_members`) | Nhà mình là thành viên, theo role trong nhà |

Kiểm ở: `requireDashboard(...roles)` (kênh), `requireAdmin(auth)` (route chỉ Admin: nhân viên, bật/tắt luật, upload
firmware, ghi bảng giá AI, chạy job gợi ý), `loadStaffScope` + `canSeeCustomerData` (phạm vi Operator),
`requireOperatorHomeAccess` (thao tác trên nhà đã claim).

Operator lấy grant theo 2 cách: Admin cấp (`POST /operator-access`) hoặc Operator tự xin "break-glass" 1–24 h
(`POST /smart-homes/:id/access-requests`, có hiệu lực ngay, audit warning + báo Admin — xem V-03 ở §17).

### 8.2. Tầng 2 — role trong nhà quyết định hành động (`homes/domain/permissions.ts`)

| Quyền | OWNER | MEMBER |
|---|:-:|:-:|
| `view` — xem nhà, phòng, thiết bị, số đo, thông báo | ✓ | ✓ |
| `control_device` — điều khiển, hẹn giờ | ✓ | ✓ |
| `rename` — đổi tên nhà/phòng/thiết bị | ✓ | ✓ |
| `view_automation` | ✓ | ✓ |
| `create_automation` | ✓ | ✓ |
| `manage_any_rule` — sửa luật người khác tạo | ✓ | |
| `manage_members` — mời, xoá | ✓ | |
| `leave` — rời nhà | | ✓ |

- Đổi 2026-12-04: trước có 4 role (CONTROLLER/VIEWER/GUEST); nay MEMBER = quyền của CONTROLLER cũ. Không còn hạn truy cập thành viên, không còn danh sách thiết bị riêng (bảng `member_device_access` đã xoá): MEMBER thấy mọi thiết bị/phòng của nhà. MEMBER chỉ sửa/xoá luật do mình tạo.
- Xem camera trực tiếp và ảnh camera: OWNER và MEMBER.
- Mời thành viên chỉ tạo được `MEMBER` (body có `role` khác → 400); OWNER chỉ có khi claim nhà / Admin gán chủ.
- Web/mobile có bản sao ma trận chỉ để **ẩn nút**; backend mới cưỡng chế.

### 8.3. Cơ chế thực thi

```mermaid
flowchart TB
  R["Request khách: deviceId / homeId"] --> D{"Thiết bị tồn tại, có nhà,<br/>không phải gateway?"}
  D -- "không" --> N404["404"]
  D -- "có" --> M{"Là thành viên nhà?<br/>(requireHomeMember)"}
  M -- "không" --> N404
  M -- "có" --> P{"Role có quyền cần?"}
  P -- "không" --> F403["403"]
  P -- "có" --> W{"Thao tác ghi và nhà suspended?"}
  W -- "có" --> C409["409 HOME_SUSPENDED"]
  W -- "không" --> OK["Cho phép"]
```

- **404 khi không thuộc quyền, 403 khi đúng thành viên nhưng thiếu quyền** (bất biến 6) — kẻ đoán id không phân biệt được
  "không tồn tại" với "của người khác" (chống IDOR, chống dò số lượng nhà).
- Mọi đường điều khiển — bấm tay, automation, hẹn giờ, Trợ lý AI — đều gọi `requireDeviceAccess(..., "control_device")`
  trước `sendDeviceCommand`. Lịch hẹn kiểm lại quyền **người tạo** lúc chạy (mất quyền → `cancelled ACCESS_REVOKED`).
- Hàm: `homes/domain/access-policy.ts` (`requireHomeMember`, `requireRoomAccess`, `assertHomeWritable`),
  `devices/domain/device-access.ts` (`requireDeviceAccess`, `canViewDevice`), `homes/domain/staff-scope.ts`.

### 8.4. Ma trận nhân viên (console)

| Thao tác | ADMIN | OPERATOR |
|---|:-:|:-:|
| Xem khách, nhà chưa claim, gateway, thiết bị | ✓ | ✓ (nhà đã claim cần grant) |
| Tạo nhà (KIT), phát/thu hồi mã kích hoạt, gán chủ | ✓ | ✓ (chỉ sửa nhà chưa claim) |
| Đăng ký Gateway thật cho khách | ✓ (kể cả chuyển thiết bị giữa nhà) | ✓ (nhà mới; nhà đã có cần grant; không chuyển) |
| Khoá/mở thiết bị, sửa, xoá thiết bị | ✓ | theo phạm vi |
| Restart gateway | ✓ | theo phạm vi |
| Nhân viên (team), cấp/thu hồi grant | ✓ | ✗ |
| Bật/tắt luật tự động hoá của khách | ✓ | chỉ xem |
| Upload firmware | ✓ | ✗ |
| Triển khai OTA | ✓ mọi phạm vi | phạm vi `home` nhà chưa claim hoặc có grant |
| Log Center | ✓ | ✓ (**chưa lọc theo grant** — V-04) |
| AI Usage: xem / sửa giá, ngân sách | ✓ / ✓ | ✓ / ✗ |

---

## 9. API

Hợp đồng chi tiết (body, response, mã lỗi) ở [API_DESIGN](../API_DESIGN.md) §4–§8; mục này là **bản đồ route theo
module**, sinh từ các file `*.module.ts`.

### 9.1. Nguyên tắc phân nhóm

```
/api/health                      liveness, không xác thực
/api/device/**                   firmware (HMAC v2, không phiên)                         móc `device`
/api/dashboard/auth/**           đăng nhập nhân viên (TRƯỚC guard)
/api/dashboard/**                requireDashboard("admin","operator") + X-Portal          móc `dashboard`
/api/portal/auth/**              đăng ký/đăng nhập khách web (TRƯỚC guard, csrfGuard)
/api/portal/**                   requirePortalUser (cookie sh_user + X-Portal: user)      móc `customer` (channel "web")
/api/mobile/auth/**              đăng ký/đăng nhập/refresh app (TRƯỚC guard, không CSRF vì Bearer)
/api/mobile/**                   requireMobileUser (Bearer)                               móc `customer` (channel "mobile")
/api/service/**                  requireServiceToken (+ requireActingUser theo route)     móc `service`
/api/{auth,devices,audit-log,users,notifications}   legacy Prototype (cookie `token`)  móc `api`
```

Router `/auth` của mỗi kênh luôn mount **trước** guard của kênh (nếu không đăng nhập sẽ bị chặn 401). Module không bao giờ
`router.use(mw)` không kèm path trên router của kênh.

### 9.2. `/api/dashboard/**` (Admin, Operator)

| Method | Đường dẫn | Module · feature | Ghi chú quyền |
|---|---|---|---|
| POST | `/auth/login`, `/auth/logout` | identity · login, logout | Trước guard; role phải khớp cổng (`X-Portal`) |
| GET | `/auth/me` | identity · get-me | |
| GET | `/customers`, `/customers/:id` | identity · search-customers, get-customer-detail | Operator: che dữ liệu nhà không grant |
| GET · POST · PATCH · DELETE | `/team`, `/team/:id` | identity · list/create/update/delete-staff | Chỉ ADMIN |
| GET · POST | `/smart-homes` | homes · list/create-smart-home | |
| POST | `/smart-homes/register-gateway` | homes · register-gateway | Trả secret 0 lần (secret do người đăng ký nhập); 1 transaction |
| GET · PATCH | `/smart-homes/:id` | homes · get/update-smart-home | Operator chỉ sửa nhà chưa claim |
| POST | `/smart-homes/:id/assign-owner` | homes · assign-owner | |
| POST | `/smart-homes/:id/activation-codes`, `/activation-codes/revoke` | homes · issue/revoke-activation-code | Mã bản rõ chỉ trong response tạo |
| POST | `/smart-homes/:id/access-requests` | homes · request-home-access | Operator tự xin grant 1–24 h |
| GET · POST | `/operator-access` · POST `/operator-access/:id/revoke` | homes · list/grant/revoke-operator-grant | Cấp/thu hồi: ADMIN |
| GET | `/gateways`, `/gateways/:id` | devices · list-gateways, get-gateway-detail | |
| POST | `/gateways/:id/restart`, `/gateways/:id/factory-reset` | control · send-gateway-command | 202 `{command_id}`; `factory_reset` firmware chưa làm |
| GET · PATCH · DELETE | `/devices`, `/devices/:id` | devices · list-console-devices, get-console-device-detail, update-device, remove-device | |
| PATCH | `/devices/:id/status` | devices · set-device-status | Khoá/mở (reset `fail_count`) |
| GET | `/devices/:id/telemetry` | telemetry · get-device-telemetry | |
| GET · PATCH | `/automation`, `/automation/:id` | automation · list-console-automations, toggle-automation | Bật/tắt: ADMIN |
| POST | `/ai/suggestions/run` | recommendations · run-habit-suggestions | ADMIN; chỉ tạo gợi ý `pending` |
| GET · PATCH | `/notifications`, `/notifications/read-all`, `/notifications/:id/read` | notifications · staff | |
| GET · POST · PATCH | `/firmware`, `/firmware/:id` | ota · list/upload/update-firmware | Upload: ADMIN, `application/octet-stream` ≤ 4 MB (kiểm role trước khi đọc body) |
| GET · POST | `/ota/deployments`, `/ota/deployments/:id/rollback` | ota · list/create/rollback-deployment | Operator: phạm vi `home` |
| GET · DELETE | `/logs/:category` | audit · list-logs, delete-logs | 10 category (§14) |
| GET | `/stats/badges`, `/stats/operator`, `/stats/admin` | stats | |
| GET · POST | `/simulator/status`, `/simulator/devices/:id/power`, `/simulator/devices/:id/door` | simulator | Chỉ thiết bị `is_simulated = 1` |
| GET | `/ai-usage/summary?range=`, `/ai-usage/calls`, `/ai-usage/prices` | ai-usage | Admin + Operator |
| POST · PUT · DELETE | `/ai-usage/prices[/sync]`, `/ai-usage/prices/:id`, `/ai-usage/settings` | ai-usage | Chỉ ADMIN |

### 9.3. `/api/portal/**` và `/api/mobile/**` (khách hàng, cùng handler)

| Method | Đường dẫn | Module · feature | Quyền trong nhà |
|---|---|---|---|
| POST | `/auth/register`, `/auth/login`, `/auth/logout` | identity | — |
| POST | `/auth/refresh` (chỉ mobile) | identity · refresh-session | — |
| GET | `/auth/me` | identity · get-me | — |
| GET · PATCH | `/me/profile` · POST `/me/password` | identity · get/update-profile, change-password | — |
| GET | `/homes` | homes · list-my-homes | thành viên |
| GET | `/homes/:homeId/overview` | homes · get-home-overview (phòng, thiết bị, trạng thái) | `view` |
| PATCH | `/homes/:homeId` · GET/PATCH `/rooms/:roomId` | homes · update-home, get-room, rename-room | `rename` (ghi) |
| GET · POST | `/homes/:homeId/members`, `/homes/:homeId/members/invite` | homes · list/invite-member | `manage_members` (mời) |
| DELETE | `/members/:memberId` | homes · remove-member | `manage_members` (`PATCH` đã bỏ 2026-12-04) |
| POST | `/homes/:homeId/leave` | homes · leave-home | `leave` |
| GET · POST | `/invitations`, `/invitations/:id/accept`, `/invitations/:id/decline` | homes | người được mời |
| POST | `/claim` | homes · claim-home | khách bất kỳ (giới hạn sai) |
| GET · PATCH | `/devices/:deviceId` | devices · get-device-detail, rename-device | `view` / `rename` |
| GET | `/devices/:deviceId/telemetry` | telemetry · get-device-telemetry | `view` |
| POST | `/devices/:deviceId/commands` | control · send-device-command | `control_device` |
| GET | `/devices/:deviceId/snapshots` · `/snapshots/:snapshotId/image` | camera | `view` |
| GET · POST | `/homes/:homeId/automations` · PATCH/DELETE `/automations/:ruleId` · GET `/automations/:ruleId/history` | automation | `view_automation` / `create_automation` / `manage_any_rule` |
| GET · POST | `/homes/:homeId/schedules` · POST `/schedules/:scheduleId/cancel` | schedules | `view` / `control_device` |
| GET · POST | `/homes/:homeId/suggestions` · `/suggestions/:id/accept` · `/suggestions/:id/dismiss` | recommendations | `view_automation` / `create_automation` |
| GET · PATCH | `/notifications`, `/notifications/read-all`, `/notifications/:id/read` | notifications | của chính user |
| GET · POST | `/agent/requests/:requestId`, `/confirm`, `/reject` | agent | chỉ **người tạo** yêu cầu |

### 9.4. `/api/device/**` (firmware)

| Method | Đường dẫn | Xác thực | Ghi chú |
|---|---|---|---|
| POST | `/data` | Envelope v2: chữ ký gateway + chữ ký node + `sn_ctr` | Đường dự phòng khi MQTT rớt; cùng `authenticateTelemetry` với MQTT; lỗi ở đây **không khoá** thiết bị, chỉ giới hạn `ip|gateway_id` 20 lỗi/15 phút |
| POST | `/camera/snapshot` | Header `X-Gateway-Id`, `X-Device-Id`, `X-Timestamp`, `X-Trigger`, `X-Command-Id`, `X-Signature` = HMAC(secret gw, `<gw>:<ts>:<cam>:<trigger>:<command_id>:<sha256 ảnh>`) | `image/jpeg` ≤ 200 KB; kiểm rẻ trước (gateway tồn tại, ts, loại, camera thuộc gateway) rồi mới đọc body |
| WS | `/camera/live` | Header ký HMAC(secret gw, `<gw>:<ts>:<cam>:<session_id>`) | Uplink khung JPEG cho phiên đang mở |

### 9.5. `/api/service/**` (AI Agent, chặn ở nginx)

| Method | Đường dẫn | Module | Ghi chú |
|---|---|---|---|
| POST | `/ai-usage` | ai-usage · ingest-usage | Số liệu token/độ trễ/lỗi, không có nội dung prompt |
| GET | `/agent/homes/:homeId/context` | agent · get-agent-context | + `requireActingUser`; thiết bị người dùng được điều khiển, phòng, giờ nhà |
| POST | `/agent/homes/:homeId/requests` | agent · create-agent-request | + `requireActingUser`; JSON ≤ 32 KB; luật §18.7 |

### 9.6. WebSocket

| Đường | Ai | Xác thực | Nội dung |
|---|---|---|---|
| `/api/mobile/ws` | App | Khung đầu tiên `{"type":"auth","token":…}` trong 10 s; token hết hạn giữa chừng → đóng 4401 | `device_state`, `telemetry`, `notification`, `camera_snapshot`, `home_changed`; ping 30 s; lọc theo nhà/thiết bị được phép |
| `/api/portal/cameras/:deviceId/live` | Web khách | Cookie `sh_user` + kiểm `Origin` (chống CSWSH) | Khung JPEG nhị phân + trạng thái JSON |
| `/api/mobile/cameras/:deviceId/live` | App | Khung `auth` đầu tiên (Bearer) | Như web |
| `/api/device/camera/live` | Gateway | Header HMAC | Uplink khung |

Mã đóng camera: 4401 (xác thực), 4403 (không quyền), 4404 (không có camera), 4408 (camera không phản hồi 20 s), 4409,
4429 (quá giới hạn), 4501.

### 9.7. Quy ước response và lỗi

- Thành công: object JSON riêng của từng route (vd `{device}`, `{homes: […]}`, `{command, device}`); danh sách có
  `limit`/`page` khi cần. **Chưa thống nhất** envelope `{data, meta}` như thiết kế 2026-10.
- Lỗi: luôn `{"error": "UPPER_SNAKE", "detail"?: "…", …extra}`; mã thường gặp: `MISSING_FIELDS`, `INVALID_INPUT` (400),
  `NO_TOKEN`, `INVALID_TOKEN` (401), `CSRF_CHECK_FAILED`, `USE_DASHBOARD`, `USE_MOBILE_APP`, `ACCOUNT_LOCKED` (403),
  `NOT_FOUND` (404), `DEVICE_BLOCKED`, `DEVICE_OFFLINE`, `HOME_SUSPENDED` (409), `PAYLOAD_TOO_LARGE` (413),
  `TOO_MANY_REQUESTS`/`RATE_LIMITED` (429), `TIMEOUT` (504, thiết bị không ack). Danh sách đầy đủ: [API_DESIGN](../API_DESIGN.md) §2.3.

### 9.8. Route legacy (Prototype)

| Method | Đường dẫn | Ghi chú |
|---|---|---|
| POST · GET | `/api/auth/login`, `/logout`, `/me` | Cookie `token`, JWT không có `tv`, rate limit 10/15 phút |
| GET · POST · PATCH · DELETE | `/api/devices`, `/api/devices/:id`, `/:id/data`, `/:id/status` | Chỉ kiểm "là nhân viên", **không** kiểm grant Operator (V-01) |
| GET · DELETE | `/api/audit-log`, `/by-type`, `/bulk`, `/data-recv` | Xoá log thủ công (V-05) |
| GET · POST · PATCH · DELETE | `/api/users`, `/api/users/:id/password` | Mật khẩu ≥ 6 ký tự |
| GET · PATCH | `/api/notifications`, `/read-all`, `/:id/read` | |

Giữ lại cho `tests/security/attack_demo*.sh`; không phát triển thêm. Việc cần làm: chỉ mount khi bật cờ dev rồi gỡ (§19).

---

## 10. MQTT

Cách chạy, cấp/thu hồi chứng chỉ và kiểm thử: [MQTT_TLS](../guides/MQTT_TLS.md), `infra/pki/README.md`.

### 10.1. Nguyên tắc

| Nguyên tắc | Hiện thực (`infra/mosquitto/mosquitto.conf`, `acl`) |
|---|---|
| Một broker, chỉ TLS | `listener 8883`, `tls_version tlsv1.2`; không có cổng 1883 |
| Danh tính = chứng chỉ | `require_certificate true`, `use_identity_as_username true`, `use_username_as_clientid true` → CN chứng chỉ = username = client id; `allow_anonymous false` |
| Quyền theo topic | `acl_file`: gateway dùng `pattern … %u` (chỉ topic mang đúng id của mình); backend 4 user riêng; không dòng nào cho `$SYS/#` |
| Thu hồi | `crlfile ca.crl` (đọc lúc khởi động broker); `gen_mqtt_client.sh <gw> --revoke` |
| Backend không tin topic một mình | Kiểm thêm `gateway_id` trong payload = id trên topic, `home_id` trên topic = nhà của gateway, chữ ký HMAC từng gói |
| Đặt tên | Topic mới đều theo `home/<home_id>/gateway/<gateway_id>/…`; riêng số đo còn `gateway/<gateway_id>/data` (§10.4) |

### 10.2. Bảng topic

**Đang chạy:**

| Topic | Hướng | QoS | Payload | Chữ ký (secret gateway trừ khi ghi khác) | Backend xử lý |
|---|---|:-:|---|---|---|
| `gateway/<gw>/data` | GW → S | 1 | Envelope v2 `{v:2, gateway_id, gw_timestamp, gateway_ip, gw_hmac, sensor_payload:{sensor_id, sn_timestamp, sn_ctr, sn_hmac, data_raw}}` | `v2|gw|<gw>|<ts>|<gateway_ip>|<sensor_id>|<ctr>|<sn_hmac>` + của Node (secret node) `v2|sn|<sensor_id>|<ts>|<ctr>|<sha256_hex(data_raw)>` | `telemetry/features/ingest-mqtt` |
| `home/<h>/gateway/<gw>/heartbeat` | GW → S | 0 | `{v:2, ts, ctr, hmac, body_raw}`; `body_raw` = JSON `{uptime, ip, fw_version, nodes:[{device_id, online, fw_version?}]}`, 30 s/lần | `v2|hb|<gw>|<ts>|<ctr>|<sha256_hex(body_raw)>` | `devices/features/gateway-heartbeat` |
| `home/<h>/gateway/<gw>/device/<dev>/command` | S → GW | 1 | `{command_id, action, ts, hmac}`; `action` ∈ `turn_on`, `turn_off`, `set_temp_16..30`, `learn_t16..30`, `learn_off`; phiên camera `live_start`/`live_stop` (kèm `session_id`, không ghi `device_commands`) | `<command_id>:<device_id>:<action>:<ts>` (dạng cũ, ngoại lệ có chủ đích của bất biến 5) | `control/features/send-device-command`, `publish-session-command` |
| `home/<h>/gateway/<gw>/device/<dev>/command/ack` | GW → S | 1 | `{v:2, command_id, status, power?, ts, hmac}` | `v2|ack|<gw>|<device_uid>|<command_id>|<status>|<power>|<ts>` | `control/features/command-ack` |
| `home/<h>/gateway/<gw>/device/<cam>/camera/event` | GW → S | 1 | `{v:2, type:"motion", ts, snapshot_id?, hmac}` | `v2|evt|<gw>|<cam>|<type>|<ts>|<snapshot_id>` | `camera/features/camera-event` |
| `home/<h>/gateway/<gw>/command` | S → GW | 1 | `{command_id, action:"restart"|"factory_reset", ts, hmac}` | như lệnh thiết bị | `control/features/send-gateway-command` |
| `home/<h>/gateway/<gw>/ota/command` | S → GW | 1 | `{job_id, version, target_type, checksum_sha256, ts, hmac}` | `<job_id>:<version>:<ts>` | `control/features/publish-ota-command` |

Mọi chữ ký: HMAC-SHA256, hex thường, cửa sổ ±300 s, mọi trường đã kiểm không chứa `|`. Chuỗi `v2|…` phải khớp từng byte
giữa `backend/src/modules/devices/domain/signature-v2.ts` ↔ `firmware/common/security_manager` ↔ `tests/security/lib_v2.sh`
(bất biến 5). Dạng v1 chỉ được nhận khi `DEVICE_HMAC_V1=true`.

**Chưa làm** (thiết kế đích, rút gọn cho V2):

| Topic | Hướng | QoS / retain | Mục đích |
|---|---|---|---|
| `home/<h>/gateway/<gw>/device/<dev>/status` | GW → S | 1, **retain** | Trạng thái cuối của tải (gồm thao tác tại chỗ) — hiện suy ra từ số đo của Node (`devices/domain/appliance-sync.ts`) |
| `home/<h>/gateway/<gw>/ota/progress` · `ota/result` | GW → S | 0 · 1 | Tiến độ/kết quả OTA (cần ký `v2|ota|…`) |
| `home/<h>/gateway/<gw>/provision/<event>` | GW → S | 1 | `wifi_status`, `node_pair_result` |
| `home/<h>/gateway/<gw>/device/<dev>/telemetry` | GW → S | 1 | Thay `gateway/<gw>/data` khi chuyển topic số đo sang dạng có `home_id` |

### 10.3. QoS & retain

| Loại | QoS | Lý do |
|---|:-:|---|
| Số đo, lệnh, ack, sự kiện camera, OTA | 1 | Mất lệnh/ack gây hậu quả nghiệp vụ; gateway gửi bằng `esp_mqtt_client_enqueue` (outbox giữ tới khi broker xác nhận) |
| Heartbeat | 0 | 30 s/lần, mất một gói không sao (cửa sổ online 90 s = 3 heartbeat) |
| Retain | không dùng | Backend publish `retain: false`; topic `status` retained là việc **chưa làm** |

Gateway: `keepalive` 30 s, subscribe QoS 1 cho 3 topic lệnh của mình (wildcard `home/+`). Backend: `clean: true`,
`reconnectPeriod` 5 s. Lệnh không xếp hàng khi gateway offline — `sendDeviceCommand` từ chối 409 `DEVICE_OFFLINE` trước khi
publish.

### 10.4. Chuyển đổi topic và phiên bản chữ ký

| Đã có | Đích | Cách chuyển |
|---|---|---|
| `gateway/<gw>/data` (không `home_id`) | `home/<h>/gateway/<gw>/device/<dev>/telemetry` | Backend subscribe **cả hai** trong giai đoạn chuyển, firmware đổi sau, rồi bỏ topic cũ. Hiện chưa cần gấp: ACL `pattern write gateway/%u/data` đã cô lập theo gateway, backend kiểm `gateway_id` = topic |
| Chữ ký v1 `"<id>:<ts>"` | v2 `v2|<loại>|…` + bộ đếm | Đã chuyển 2026-11-16 (telemetry, heartbeat, ack, sự kiện camera). `DEVICE_HMAC_V1=true` nhận lại dạng cũ khi cần (cảnh báo log 1 lần/10 phút/gateway); mặc định tắt |
| Chuỗi lệnh `<command_id>:<device_id>:<action>:<ts>` | Có thể chuyển `v2|cmd|…` | Chưa đổi: lệnh đã có `command_id` dùng một lần + gateway nhớ 16 `command_id` gần nhất |

Từ 2026-11-13 chỉ còn 1 broker (bỏ "Broker 1" `local/sensors/+/data` của Prototype — Node nói với Gateway bằng ESP-NOW).

### 10.5. Bốn kết nối MQTT của backend

| Client (CN = username) | Quyền (ACL) | Module dùng |
|---|---|---|
| `iot-backend-data` | read `gateway/+/data` | telemetry |
| `iot-backend-heartbeat` | read `home/+/gateway/+/heartbeat` | devices |
| `iot-backend-camera` | read `home/+/gateway/+/device/+/camera/event` | camera |
| `iot-backend-commands` | read `…/device/+/command/ack`; write `…/device/+/command`, `…/gateway/+/command`, `…/ota/command` | control |

`connectBroker(name)` (`infrastructure/mqtt/broker.ts`): `mqtts://`, CA nội bộ + cert/key riêng của kết nối,
`rejectUnauthorized: true` (bất biến 3), tên kết nối kiểm regex `^iot-backend-[a-z]+$` trước khi ghép đường dẫn file. Lộ
khoá của kết nối đọc số đo không gửi được lệnh.

---

## 11. OTA

### 11.1. Mô hình dữ liệu

| Bảng | Cột chính | Ghi chú |
|---|---|---|
| `firmware` | `target_type` (`gateway`/`node`), `version` (unique theo loại), `file_name`, `size_bytes`, `checksum_sha256` (backend tính lúc upload), `storage_path`, `release_notes`, `is_stable`, `uploaded_by` | File lưu `FIRMWARE_STORAGE_DIR` (volume `firmware_data` ở prod) |
| `ota_jobs` | `firmware_id`, `scope_type` (`system`/`home`), `scope_id`, `status` (`running`/`completed`/`failed_partial`/`rolled_back`) | API trả `scope` = `fleet`/`home` |
| `ota_history` | `ota_job_id`, `device_id` (unique cặp), `status` (`pending`/`downloading`/`applied`/`failed`/`rolled_back`), `progress_percent`, `error_message` | Một dòng/thiết bị/đợt |

### 11.2. Luồng hiện tại

```mermaid
sequenceDiagram
  actor A as Admin
  participant O as ota module
  participant C as control.publishOtaCommand
  participant GW as Gateway
  participant SIM as simulator
  A->>O: POST /firmware (octet-stream ≤ 4 MB)
  O->>O: lưu file, ghi firmware (kiểm trùng version)
  A->>O: POST /ota/deployments {firmware_id, scope}
  O->>O: INSERT ota_jobs + ota_history theo thiết bị trong phạm vi
  alt Gateway thật
    O->>C: publishOtaCommand(job, version, target, sha256)
    C->>GW: home/<h>/gateway/<gw>/ota/command (HMAC job:version:ts)
    GW->>GW: kiểm chữ ký + ts + job chưa gặp → chỉ ghi log (chưa tải/flash)
  else Thiết bị mô phỏng
    SIM->>O: tiến độ 5 s/lần → applied
  end
  A->>O: POST /ota/deployments/:id/rollback
```

### 11.3. Chưa làm (bắt buộc trước khi gọi là "có OTA")

1. Firmware tải ảnh qua HTTPS (`esp_https_ota`) với CA nhúng, kiểm `sha256` + kích thước trước khi ghi phân vùng `ota_1`.
2. Ký mã ảnh bằng ECDSA (khoá ký offline, thiết bị giữ public key) độc lập với HMAC; khi bật Secure Boot v2 thì dùng chữ ký
   của Secure Boot.
3. Chữ ký lệnh phủ **toàn bộ manifest**: `v2|ota|<gw>|<job>|<version>|<target>|<sha256>|<size>|<ts>` (lỗ hổng V-06: hiện chỉ
   phủ `job:version:ts`).
4. Chống hạ cấp: `version > current`, kết hợp `CONFIG_BOOTLOADER_APP_ANTI_ROLLBACK`.
5. Topic `ota/progress` (QoS 0) và `ota/result` (QoS 1, có chữ ký) để cập nhật `ota_history` từ thiết bị thật.
6. Rollback tự động khi ảnh mới không tự xác nhận (`esp_ota_mark_app_valid_cancel_rollback`).

---

## 12. TỰ ĐỘNG HOÁ, HẸN GIỜ, SCENE

Ba cơ chế, cùng thực thi qua `sendDeviceCommand` (không có đường vòng quanh kiểm quyền/online/khoá):

| | Automation | Hẹn giờ một lần | Gợi ý thói quen |
|---|---|---|---|
| Module | `automation` | `schedules` | `recommendations` |
| Là gì | Luật lặp: theo giờ + thứ, hoặc theo ngưỡng cảm biến | "lúc 20:00" / "sau 30 phút" / `day_offset` 0–6, tối đa 7 ngày | Hệ thống thấy thói quen → **đề xuất** tạo luật |
| Worker | 30 s (luật giờ) + sự kiện `telemetry` (luật ngưỡng) | 5 s | 6 h |
| Bảng | `automation_rules`, `automation_history` | `scheduled_actions` | `recommendation_history`, `user_feedback` |
| Ai tạo | OWNER/MEMBER | OWNER/MEMBER; Trợ lý AI (origin `ai_agent`) | Job; người dùng chấp nhận → thành luật `origin = ai_suggested` |

### 12.1. Luật tự động hoá

- Một luật = **một điều kiện + một hành động**: `trigger_type` ∈ `sensor_threshold` (phòng + `TEMPERATURE`/`HUMIDITY` +
  `>`/`<`/`=` + ngưỡng) hoặc `schedule` (`HH:MM` + thứ trong tuần); hành động `turn_on`/`turn_off` trên một thiết bị.
- Luật ngưỡng đánh giá theo **cạnh**: chỉ chạy khi điều kiện chuyển sai → đúng (`last_condition_state`), cooldown 60 s.
- Luật giờ so `HH:MM` + thứ theo **múi giờ của nhà** (`smart_homes.timezone`); tối đa một lần mỗi phút dù mỗi phút có 2 tick.
- "Giành quyền chạy" bằng UPDATE có điều kiện → hai số đo đến cùng lúc chỉ kích hoạt một lần.
- Kết quả ghi `automation_history` (`success`/`failed`/`skipped`) + thông báo `AUTOMATION_TRIGGERED`/`AUTOMATION_FAILED`.
- Hạn chế đã biết: luật của thành viên đã rời nhà vẫn chạy (V-13).

### 12.2. Engine thực thi ở đâu

- **Hiện tại:** ở backend (một tiến trình). Ưu điểm: một chỗ kiểm quyền, có lịch sử. Nhược: nhà mất Internet thì luật không
  chạy.
- **Chưa làm:** đẩy luật đơn giản (ngưỡng, giờ cố định) xuống Gateway — cloud đồng bộ định nghĩa luật, Gateway tự đánh giá
  khi mất mạng.

### 12.3. Hẹn giờ một lần (`schedules`)

- `scheduled_actions.status`: `scheduled` → `running` → `done` / `skipped` / `failed` / `cancelled` / `missed`.
  `origin` ∈ `user`, `ai_agent` (có `agent_request_id`). Trần 50 lịch đang chờ mỗi nhà; huỷ được tới lúc chạy.
- Thực thi (`schedules/domain/execute-schedule.ts`, dùng chung cho worker và Trợ lý):

| Tình huống | Kết quả |
|---|---|
| Quá hạn > 5 phút (backend tắt qua giờ) | `missed` — **không chạy bù**, báo người tạo |
| Thiết bị đã xoá / không còn thuộc nhà | `failed NO_DEVICE` |
| Người tạo mất quyền (bị gỡ khỏi nhà, khoá) | `cancelled ACCESS_REVOKED` (kiểm lại bằng `requireDeviceAccess`) |
| Thiết bị đã ở trạng thái đích | `skipped ALREADY_IN_STATE` |
| Còn lại | `sendDeviceCommand` → `done` / `failed` |

- Không giữ transaction khi chờ ack (5 s). Thông báo `SCHEDULE_DONE/SKIPPED/MISSED/FAILED`.

### 12.4. Scene — **Chưa làm**

Thiết kế giữ nguyên: bảng `scenes` + `scene_devices` (thiết bị + lệnh cố định), kích hoạt một chạm hoặc làm hành động của
luật; thực thi tuần tự qua `sendDeviceCommand` (song song giữa thiết bị khác nhau như Trợ lý đang làm).

---

## 13. THÔNG BÁO

| Kênh | Hiện trạng |
|---|---|
| In-app (bảng `notifications`) | **Có**: `notifyUser(user_id)`, `notifyHomeMembers(home_id, roles?)`, `notifyStaff(role)`; `severity` ∈ `critical`/`warning`/`info`/`success` |
| Realtime | **Có** cho Mobile: sự kiện `notification` qua `/api/mobile/ws`, chỉ tới đúng `user_id`. Web poll SWR |
| Push FCM/APNs | **Chưa làm** |
| Email (mời thành viên, cảnh báo bảo mật) | **Chưa làm** (lời mời hiện là lời mời trong app theo email/mã người dùng) |
| Còi/đèn tại nhà qua MQTT | **Chưa làm** |

Loại thông báo đang phát (`type`): `HOME_CLAIMED`, `HOME_STATUS`, `MEMBER_INVITED/JOINED/LEFT/REMOVED/ROLE_CHANGED`,
`INVITE_DECLINED`, `DEVICE_REGISTER`, `DEVICE_REMOVED`, `DOOR_OPENED`, `TEMPERATURE`, `CAMERA_MOTION`,
`AUTOMATION_TRIGGERED/FAILED`, `SCHEDULE_DONE/SKIPPED/MISSED/FAILED`, `SUGGESTION_NEW`, `AGENT_SCHEDULED`,
`OPERATOR_ACCESS_GRANTED`, `OTA_DEPLOYED/COMPLETED`, `GATEWAY_DUPLICATE_SUSPECTED`, `LOGIN` (Operator đăng nhập → Admin).

Nguyên tắc: module nghiệp vụ gọi facade `notify*` sau khi commit; `notifications` phát sự kiện bus `notification` để
`realtime` đẩy; văn bản tiếng Việt. Cột `target_role` còn để phục vụ thông báo nhân viên theo role.

---

## 14. NHẬT KÝ (AUDIT LOG)

### 14.1. Một bảng, phân loại bằng danh mục

`audit_log` (`event_type`, `category`, `severity`, `device_id`, `home_id`, `actor_user_id`, `message`, `ip_address`,
`user_agent`, `details` JSONB). `logEvent({...})` tra `audit/domain/event-catalog.ts` để gán category/severity:

| Category | Ví dụ sự kiện |
|---|---|
| `security` | `GATEWAY_AUTH_FAIL`, `SENSOR_AUTH_FAIL`, `REPLAY_ATTACK`, `PRIVILEGE_ESCALATION`, `SENSOR_GATEWAY_MISMATCH`, `REFRESH_TOKEN_REUSED` (critical), `DEVICE_BLOCKED` (critical), `CLAIM_RATE_LIMITED`, `LOGIN_WRONG_CHANNEL`, `GATEWAY_DUPLICATE_SUSPECTED` |
| `device` | `DEVICE_REGISTER`, `DEVICE_STATUS_CHANGE`, `DEVICE_DELETE`, `DEVICE_COMMAND`, `DEVICE_COMMAND_FAILED`, `DEVICE_RENAMED`, `DEVICE_ONLINE/OFFLINE` |
| `gateway` | `GATEWAY_ONLINE` (success), `GATEWAY_OFFLINE` (critical), `GATEWAY_RESTART` |
| `auth` | đăng nhập thành công/thất bại, đăng xuất, đổi mật khẩu |
| `activity` | thao tác nghiệp vụ của người dùng/nhân viên (nhà, thành viên, grant…) |
| `provision` | claim, mã kích hoạt, đăng ký gateway |
| `automation` | luật tạo/sửa/chạy; yêu cầu Trợ lý `AGENT_REQUEST_*` |
| `ota` | firmware, đợt triển khai |
| `mqtt` | `DATA_RECV` (giữ 150 dòng mới nhất/thiết bị) |
| `error` | `UNHANDLED_ERROR` (lỗi 500) |

Xem/xoá ở Log Center: `GET|DELETE /api/dashboard/logs/:category`.

### 14.2. Nguyên tắc đang áp dụng

1. Không đưa password/token/secret/mã kích hoạt bản rõ vào `message`/`details`; `logEvent` che khoá nhạy cảm như lưới an toàn.
2. Ghi log không chặn luồng chính (lỗi ghi log chỉ `console.error`); log claim thất bại ghi bằng kết nối riêng để rollback
   không xoá.
3. Không log query string (`requestLogger` bỏ phần `?…`); request log dạng morgan `dev` ra stdout.

### 14.3. Chưa làm

- Tách bảng theo vòng đời (security 365 ngày, mqtt 30 ngày…) và job retention cho `audit_log`.
- Chống chối bỏ (V-05): bỏ xoá thủ công, role DB chỉ `INSERT/SELECT` trên `audit_log`, tuỳ chọn hash chain hoặc đẩy ra
  syslog/WORM.
- Log Center của Operator chưa lọc theo grant (V-04).
- Log tần suất cao đưa ra hệ thống chuyên dụng (Loki/ELK).

---

## 15. GIÁM SÁT THIẾT BỊ

| Chỉ số | Nguồn | Hiện trạng |
|---|---|---|
| Online/offline gateway, node, tải | `last_seen` cập nhật bởi số đo + heartbeat; `presence-monitor` 15 s, cửa sổ 90 s (`shared/time.ts`) | **Có**; phát `device_state`, audit `DEVICE_ONLINE/OFFLINE`, `GATEWAY_ONLINE/OFFLINE` |
| Node online theo Gateway | `nodes[]` trong heartbeat | **Có** |
| IP gateway | `gateway_ip` (số đo), `ip` (heartbeat) → `devices.last_ip` | **Có** |
| Phiên bản firmware | Gateway gửi `fw_version` của mình và của từng node trong `body_raw` heartbeat | Gửi rồi nhưng backend **chưa lưu** (parser chỉ lấy `ip`, `uptime`, node online); cột `devices.firmware_version` hiện chỉ simulator cập nhật |
| Uptime | heartbeat | **Có** (dùng cho dò nhân bản) |
| Nhân bản gateway | `devices/domain/gateway-clone-detector.ts`: uptime lùi xen kẽ, IP nhảy qua lại, heartbeat đúng chữ ký nhưng `ctr` bị phát lại | **Có**, cảnh báo `GATEWAY_DUPLICATE_SUSPECTED` tối đa 1 lần/giờ (warning — có thể báo giả khi khởi động lại liên tục) |
| RSSI, Wi-Fi SSID | cột `devices.rssi`, `wifi_ssid` | Cột có, firmware **chưa gửi** đều đặn |
| Heap, CPU, trạng thái ESP-NOW từng node | — | **Chưa làm** |
| Sức khoẻ broker (`$SYS`) | — | Không dùng (ACL chặn `$SYS`) |
| Số liệu console | `stats` (badges, thống kê Admin/Operator) | **Có** |
| Metrics hệ thống (Prometheus/Grafana), cảnh báo offline cho khách | — | **Chưa làm** |

---

## 16. LUỒNG SỰ KIỆN (SEQUENCE)

### 16.1. Tạo nhà và claim

Hai cách đưa một nhà về tay khách:

1. **Nhà KIT + mã kích hoạt** (luồng thương mại): nhân viên `POST /smart-homes` (KIT_A/KIT_B, trạng thái `unclaimed`) →
   `POST /smart-homes/:id/activation-codes` (mã bản rõ chỉ trả lần này, DB lưu hash) → in tem/QR → khách `POST /claim`.
2. **Đăng ký Gateway thật cho khách** (luồng demo phần cứng): `POST /smart-homes/register-gateway` — tạo/dùng lại nhà của
   khách, thêm OWNER, phòng, gateway + node + 3 tải + camera trong **một transaction**; secret do người đăng ký nhập (đã nạp
   vào NVS), không trả lại.

```mermaid
sequenceDiagram
  actor K as Khách
  participant H as homes · claim-home
  participant DB
  K->>H: POST /claim {code}
  H->>H: giới hạn sai (tài khoản 5/15 phút, 20/ngày; mã 5/giờ)
  H->>DB: tìm token theo hash(code)
  H->>DB: BEGIN · SELECT nhà FOR UPDATE
  H->>DB: UPDATE activation_tokens SET used_at… WHERE used_at IS NULL AND revoked_at IS NULL
  H->>DB: UPDATE smart_homes SET status='active', owner… WHERE status='unclaimed'
  H->>DB: thu hồi mã còn lại · INSERT member OWNER · COMMIT
  H-->>K: 200 {home} (0 dòng ở bước UPDATE → 409; hết hạn/thu hồi → 410)
  H->>DB: activation_logs + audit (mọi lần thử, lần lỗi ghi ngoài transaction)
```

### 16.2. Số đo: Node → Gateway → MQTT → DB

```mermaid
sequenceDiagram
  participant N as Node
  participant GW as Gateway
  participant BR as Broker
  participant C as ingest-mqtt
  participant A as ingest-auth
  participant DB
  N->>GW: ESP-NOW TELEMETRY_V2 (ký v2|sn, ctr)
  GW->>GW: kiểm MAC/ts/ctr, ký lớp v2|gw (không có secret Node)
  GW->>BR: gateway/<gw>/data (mTLS, ACL theo CN)
  BR->>C: kết nối iot-backend-data
  C->>A: authenticateTelemetry(body, source=mqtt, topic gw)
  A->>A: 1 dạng envelope · 2 gw trên payload = topic · 3 v1? · 4 chữ ký gw · 5 chữ ký node · 6 quan hệ gw-node
  A->>DB: 7 data_raw hợp lệ · 8 UPDATE devices SET last_ctr WHERE last_ctr < ctr
  C->>DB: INSERT sensor_data
  C->>C: bus: telemetry, device_state (+ appliance_changed nếu tải đổi)
  C->>DB: last_seen, last_ip, audit DATA_RECV
```

HTTP `POST /api/device/data` đi cùng `authenticateTelemetry` với `source = http` — khác duy nhất: lỗi chữ ký qua HTTP
**không** tính vào ngưỡng khoá 5 lần (ai cũng POST được, tránh bị khoá thiết bị nhà khác), thay bằng giới hạn theo
`ip|gateway_id`.

### 16.3. Lệnh điều khiển và ack

```mermaid
sequenceDiagram
  participant U as Web/App/Lịch/Trợ lý
  participant S as sendDeviceCommand
  participant P as pending-acks (RAM)
  participant BR as Broker
  participant GW as Gateway
  participant N as Node
  participant K as command-ack
  U->>S: (đã qua requireDeviceAccess control_device)
  S->>S: relay? đúng loại lệnh? không khoá? nhà không suspended? online 90 s?
  S->>S: INSERT device_commands (pending)
  S->>P: registerPending(command_id, signer, 5 s / học IR 15 s)
  S->>BR: …/device/<dev>/command {command_id, action, ts, hmac}
  BR->>GW: (ACL: chỉ topic của gw)
  GW->>N: ESP-NOW CMD (0x20)
  N-->>GW: CMD_ACK (0x21)
  GW->>BR: …/command/ack {v:2, …, hmac v2|ack}
  BR->>K: kết nối iot-backend-commands
  K->>P: đúng topic + chữ ký + ts → resolve
  P-->>S: ack ok / error / timeout
  S->>S: power_state, device_commands=acked, user_behavior_logs, audit, bus device_state
  S-->>U: 200 {command, device} hoặc 504 TIMEOUT
```

Sổ chờ đăng ký **trước** khi publish (ack về quá nhanh không bị mất); ack hợp lệ đầu tiên xoá mục nên ack phát lại không
còn gì để resolve. Thiết bị `is_simulated = 1` đi `control/domain/simulated-command.ts`, không qua MQTT.

### 16.4. Heartbeat và online/offline

```mermaid
sequenceDiagram
  participant GW as Gateway
  participant H as gateway-heartbeat
  participant M as presence-monitor
  participant R as realtime
  loop 30 s
    GW->>H: home/<h>/gateway/<gw>/heartbeat (v2|hb, ctr)
    H->>H: chữ ký, giành ctr trên dòng gateway, home_id trên topic = nhà của gateway
    H->>H: last_seen gateway + node online, dò nhân bản (uptime/IP/ctr)
  end
  loop 15 s
    M->>M: last_seen > 90 s → offline
    M->>R: device_state (online/offline)
  end
```

### 16.5. Camera: chuyển động, ảnh, xem trực tiếp

```mermaid
sequenceDiagram
  participant CAM as ESP32-CAM
  participant GW as Gateway
  participant BE as Backend
  participant V as Người xem
  CAM->>GW: PIR → POST /local/camera/snapshot (Local AP, ký v2|cam-up)
  GW->>BE: POST /api/device/camera/snapshot (X-Signature phủ sha256 ảnh)
  GW->>BE: MQTT …/camera/event {type:motion, snapshot_id} (v2|evt)
  BE->>V: thông báo CAMERA_MOTION (chống lặp 60 s) + bus camera_snapshot
  V->>BE: WS /api/portal|mobile/cameras/:id/live
  BE->>GW: MQTT live_start {session_id}
  GW->>CAM: GET /stream (ký v2|cam-stream)
  GW->>BE: WS /api/device/camera/live (header HMAC) đẩy khung JPEG
  BE->>V: chuyển khung (chỉ RAM; người xem chậm > 256 KB đệm → bỏ khung)
  V-->>BE: người xem cuối rời → 10 s → live_stop
```

Mốc thời gian: chưa có uplink sau 10 s → gửi lại `live_start`; 20 s → `camera_unavailable` (4408); uplink rớt → người xem
thấy `reconnecting`, chờ 15 s. Một ticker 1 s quản lý mọi phiên và kiểm lại quyền người xem mỗi 30 s.

### 16.6. Trợ lý AI

```mermaid
sequenceDiagram
  actor U as Người dùng
  participant AG as Agent (Python)
  participant BE as Backend · agent
  participant SC as schedules
  U->>AG: giọng nói / chữ (qua nginx /api/agent)
  AG->>BE: GET /api/service/agent/homes/:id/context (thay mặt U)
  AG->>AG: STT → LLM (tool propose_plan / ask_clarification) → guard
  AG->>BE: POST /api/service/agent/homes/:id/requests {utterance, steps[], evidence_span}
  BE->>BE: requireHomeMember · evaluateSteps (quyền, loại, giờ, isExplicitStep từ câu gốc)
  BE->>SC: 1 transaction: agent_requests (bước chờ) + scheduled_actions (origin ai_agent)
  BE->>SC: sau commit: executeScheduleNow cho bước "chạy ngay" (chờ ≤ 6 s)
  BE-->>AG: executed / scheduled / pending (request_hash)
  AG-->>U: câu trả lời; bước chờ → U xác nhận POST /agent/requests/:id/confirm
```

---

## 17. BẢO MẬT

### 17.1. Các lớp đang có

| Lớp | Biện pháp | Nơi hiện thực |
|---|---|---|
| Vận chuyển | nginx chỉ HTTPS (80 → 301), cert `web.crt` riêng; MQTT chỉ TLS 8883 + mTLS bắt buộc + CRL | `infra/nginx/nginx.conf`, `infra/mosquitto/` |
| Định danh thiết bị | CN chứng chỉ = `gateway_id`; ACL theo CN; backend kiểm lại `gateway_id` payload = topic, `home_id` topic = nhà của gateway | `acl`, `ingest-auth.ts`, `gateway-heartbeat` |
| Toàn vẹn số đo | Chữ ký v2 hai lớp (Node phủ nội dung + `ctr`; Gateway phủ chữ ký Node), so thời gian hằng, tách miền bằng tiền tố `v2|<loại>|` | `devices/domain/signature-v2.ts` |
| Chống phát lại | ±300 s + `last_ctr` tăng ngặt (UPDATE có điều kiện), chặn `ctr` > giờ + 1 ngày; lệnh: `command_id` dùng một lần | `device.repository.ts` `claimDeviceCounter` |
| Khoá thiết bị | 5 lần sai chữ ký **quy được trách nhiệm** (chỉ qua MQTT) → `blocked`; lệch giờ/phát lại/v1 tắt không khoá | `devices/domain/auth-failure.ts` |
| Secret lưu trữ | AES-256-GCM, khoá ngoài DB, AAD = `device-secret|<device_id>`; chỉ 1 repository SELECT; module khác nhận closure | `secret-box.ts`, `device-secret.repository.ts`, `gateway-signer.ts` |
| Phiên người dùng | JWT `typ` + `tv`, HS256 ghim, nạp lại user mỗi request; refresh xoay vòng + phát hiện dùng lại | `identity/domain/session-tokens.ts`, `guards/auth.guards.ts` |
| CSRF / CSWSH | SameSite=Strict + `X-Portal`; WebSocket cookie kiểm `Origin` | `checkPortalHeader`, `live-viewer.controller.ts` |
| Cô lập theo nhà | 404/403 tập trung; grant Operator có hạn | §8 |
| Giới hạn tần suất | `/api/**` 6000/5 phút/IP; đăng nhập 20–30/15 phút theo IP và theo định danh; legacy login 10/15 phút; `/api/device/data` 60/phút + 20 lỗi/15 phút theo `ip|gateway_id`; ảnh camera 30/phút + 20 lỗi/15 phút; `/api/service` 30 lỗi/15 phút; claim theo tài khoản/mã; nginx `/api/agent/` 30 req/phút/IP | `core/http/rate-limit.ts`, `claim-home.handler.ts`, `nginx.conf` |
| IP thật sau proxy | `TRUST_PROXY` chỉ nhận số hop/subnet | `config/env.ts` |
| Đầu vào | Validate tập trung; SQL luôn tham số hoá; UID không chứa `|`; `data_raw` không NUL; giới hạn kích thước body | `shared/validation`, `infrastructure/database/db.ts` |
| Header | `helmet` (nosniff, frame-options…) trên API — nginx đang ẩn HSTS và trang web chưa có CSP (V-08); CORS theo `FRONTEND_URL` | `app.ts`, `nginx.conf` |
| Kênh nội bộ | `/api/service` 404 từ ngoài (regex không phân biệt hoa thường); token so thời gian hằng | `nginx.conf`, `core/auth/service-token.ts` |
| AI | Agent không có tool thực thi; backend quyết định từ câu gốc; không lưu câu nói/audio | `agent/domain/*` |
| Không log bí mật | Bỏ query string khỏi log; `logEvent` che khoá nhạy cảm; secret chỉ trả 1 lần | `request-logger.ts`, `audit` |

### 17.2. Lỗ hổng còn mở chạm backend (theo audit 2026-11-22)

| Mã | Mức | Vấn đề | Hướng sửa |
|---|---|---|---|
| V-01 | High | Route legacy bỏ qua phạm vi Operator và `tv` (Operator không grant đọc/khoá thiết bị mọi nhà) | Chỉ mount khi `LEGACY_ROUTES=true` ở dev; chuyển `attack_demo*.sh` sang route V2 rồi gỡ |
| V-03 | Medium | Operator tự cấp grant tức thì; register-gateway đặt lại được secret thiết bị đang chạy | Grant tự xin cần duyệt/báo OWNER; chỉ ADMIN đặt lại secret, audit `DEVICE_SECRET_RESET` |
| V-04 | Medium | Log Center và danh sách gateway lộ dữ liệu chéo nhà cho Operator | Lọc `home_id` theo grant; che trường khách |
| V-05 | Medium | Audit xoá được (admin, route legacy), role DB là owner | Bỏ xoá thủ công, tách role DB, hash chain |
| V-06 | Medium (tiềm ẩn) | Hợp đồng OTA chỉ ký `job:version:ts` | §11.3 |
| V-07 | Medium (demo) | Dev compose publish 5000/3000 ra LAN | Bind `127.0.0.1` hoặc demo bằng `compose.prod.yaml` |
| V-11 | Low | Khoá gateway không thu hồi cert; CRL chỉ nạp lúc khởi động | Khoá → `--revoke` + SIGHUP broker |
| V-12 | Low | Ack, sự kiện camera, ảnh không có bộ đếm | Thêm `ctr` vào `v2|evt` và chuỗi ảnh |
| V-13 | Low | Luật của thành viên đã rời vẫn chạy | Engine kiểm thành viên như lịch hẹn |
| V-16 | Low | Không MFA cho Admin | TOTP, giới hạn IP console |

Lỗ hổng phía thiết bị (V-02 secret trong flash, V-09 ESP-NOW, V-10 Local AP, V-14 SNTP): [Firmware](../firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §19.

---

## 18. AI — DỮ LIỆU HÀNH VI, GỢI Ý, TRỢ LÝ

Nguyên tắc bất biến (bất biến 8): **AI không tự điều khiển thiết bị khi lệnh chưa rõ**. Gợi ý thói quen và việc AI tự suy
ra luôn chờ người dùng xác nhận; chỉ lệnh người dùng nói/gõ rõ ràng (có động từ, đúng một thiết bị, có giờ nếu hẹn giờ,
không phủ định — backend kiểm từ câu gốc) mới chạy ngay hoặc tự hẹn giờ, và mọi việc Trợ lý làm đều đi qua
`scheduled_actions` + `sendDeviceCommand`, có lưu vết.

### 18.1. Dữ liệu phục vụ AI — đã có gì

| Nhóm | Hiện trạng | Nơi lưu |
|---|---|---|
| Lệnh điều khiển + trạng thái trước/sau | **Có** — mọi lần bật/tắt/đặt mức (bấm web/app, lịch, automation, Trợ lý, **bấm tại chỗ** trên Gateway/Node) | `user_behavior_logs` (`action`, `previous_state`, `new_state`, `level_before`, `level_after`, `device_command_id`) + `device_commands` |
| Nguồn hành động | **Có** — `source` ∈ `manual` (web), `mobile`, `dashboard`, `local` (tại chỗ), `schedule`, `automation`, `ai_agent` (+ `voice`, `ai_suggested` để dành) | `user_behavior_logs.source` |
| Ngữ cảnh thời gian | **Có** — `weekday`, `minute_of_day`, `is_weekend` tính theo múi giờ nhà lúc ghi; `is_holiday` luôn `false` (**chưa có** bảng ngày lễ) | cùng bảng |
| Ngữ cảnh môi trường | **Có một phần** — `temperature`, `humidity` của phòng tại thời điểm thao tác (`telemetry.getRoomClimate`); khí hậu theo giờ ở `telemetry_history`. Ánh sáng/chuyển động **chưa** | `user_behavior_logs`, `telemetry_history` |
| Hiện diện (về/rời nhà) | **Chưa làm** (chưa có cảm biến; PIR camera chỉ dùng cho ảnh) | — |
| Phản hồi người dùng | **Có** — chấp nhận/từ chối gợi ý | `recommendation_history`, `user_feedback` |
| Thiết bị mô phỏng | Đánh dấu `is_simulated` để loại khỏi dữ liệu huấn luyện | `user_behavior_logs.is_simulated` |

### 18.2. Event bus (đã có) và event store (chưa làm)

`shared/events/event-bus.ts` là `EventEmitter` có kiểu, trong tiến trình; listener lỗi được bọc:

| Sự kiện | Phát bởi | Nghe bởi |
|---|---|---|
| `telemetry` | telemetry ingest, simulator | automation engine (luật ngưỡng), realtime |
| `device_state` | control (sau ack), heartbeat, presence monitor, telemetry | realtime |
| `appliance_changed` | `devices/domain/appliance-sync.ts` (số đo cho thấy tải đổi, vd bấm tại chỗ) | `control/record-behavior` → `user_behavior_logs` (`source = local`) |
| `notification` | notifications | realtime (đúng user) |
| `home_changed` | homes | realtime (client tải lại) |
| `camera_snapshot` | camera ingest | realtime |

**Chưa làm:** event store append-only (bảng `events` với envelope `event_id, event_type, occurred_at, home_id, device_id,
actor, source, payload`), chuyển bus sang Redis Streams khi chạy nhiều instance. Hiện `user_behavior_logs` (có `event_id`
UUID unique) đóng vai nguồn dữ liệu thô cho AI.

### 18.3. Ghi dữ liệu hành vi

```mermaid
flowchart LR
  A["Lệnh qua sendDeviceCommand<br/>(web, app, lịch, automation, Trợ lý)"] -- "ack ok" --> R["record behavior"]
  B["Bấm tại chỗ trên Node/Gateway"] -- "số đo cho thấy tải đổi<br/>appliance_changed" --> R
  R --> C["getRoomClimate<br/>(nhiệt độ, độ ẩm phòng)"]
  R --> L[("user_behavior_logs")]
  T["sensor_data"] -- "rollup 1 h" --> H[("telemetry_history")]
```

- Nguồn được suy từ `device_commands.source` + `channel` (`control/domain/behavior-derive.ts`).
- Tải điều chỉnh mức (điều hoà `ac_setpoint`) ghi `level_before`/`level_after`.
- Ghi **ngoài** transaction của lệnh (lỗi ghi hành vi không làm hỏng lệnh).

### 18.4. Dataset

- View `v_behavior_training` (`001_schema.sql`): các cột của `user_behavior_logs` + `seconds_since_prev_change` (khoảng
  cách tới lần đổi trước của cùng thiết bị).
- `npm run export:behavior -- --home <id> [--from] [--to] [--include-simulated]` → 2 file CSV (hành vi + khí hậu theo giờ)
  trong `backend/storage/exports/`; mặc định 30 ngày, bỏ thiết bị mô phỏng; chỉ có `user_id` số, không tên/email.
- **Chưa làm:** feature store, `training_dataset`, `prediction_history`, `model_versions` (thiết kế ở
  [Database](DATABASE_REFACTOR_SMARTHOME.md) §7.12).

### 18.5. Đường đi dữ liệu hiện tại

```mermaid
flowchart LR
  DEV["Thiết bị"] --> ING["ingest + command-ack"]
  ING --> UBL[("user_behavior_logs")]
  ING --> SD[("sensor_data")] --> TH[("telemetry_history")]
  UBL --> HAB["habit suggestions (6 h)"] --> REC[("recommendation_history")]
  REC -- "người dùng chấp nhận" --> AR[("automation_rules<br/>origin ai_suggested")]
  REC -- "từ chối" --> FB[("user_feedback")]
  UBL --> EXP["export:behavior CSV"] --> OFF["Huấn luyện offline (chưa làm)"]
```

### 18.6. Gợi ý thói quen (`recommendations/domain/habit-pattern.ts`)

Thống kê giải thích được, không phải mô hình học máy:

1. Lấy `user_behavior_logs` **7 ngày** gần nhất, chỉ thao tác do người (`source` ∈ `mobile`, `manual`, `local`; bỏ
   automation, lịch, Trợ lý để gợi ý không tự nuôi chính nó).
2. Với mỗi cặp (thiết bị, `turn_on`/`turn_off`): tìm mốc phút `t` có thao tác trong ±15 phút quanh `t` ở **≥ 5 ngày khác
   nhau** (giờ địa phương của nhà).
3. Giờ gợi ý = trung vị các phút khớp, làm tròn 5 phút (độ lệch có dấu → đúng cả khi thói quen vắt qua nửa đêm).
4. Bỏ nếu đã có gợi ý/luật tương tự (±15 phút), bị từ chối trong 30 ngày, hoặc nhà đã nhận gợi ý trong 24 giờ.
5. Ghi `recommendation_history` (`pending`, kèm `suggested_rule_config`, `days_matched`/`window_days`) + thông báo
   `SUGGESTION_NEW`. **Không có đường nào từ job tới `sendDeviceCommand`**; chấp nhận mới tạo `automation_rules`
   (`origin = ai_suggested`, `source_recommendation_id`).

### 18.7. Trợ lý AI (module `agent` + dịch vụ `agent/`)

| Phần | Ở đâu | Làm gì |
|---|---|---|
| Dịch vụ Python | `agent/` (FastAPI, OpenAI SDK) | `POST /v1/homes/{id}/voice|messages`: STT → LLM (Responses API, 2 tool `ask_clarification`/`propose_plan`, effort thấp) → guard → gọi backend; hội thoại ngắn trong RAM; rate limit + giới hạn ngày/nhà; gửi số liệu `POST /api/service/ai-usage` |
| Luật tất định | `backend/src/modules/agent/domain/` | `step-rules.ts` (quyền, loại thiết bị/thao tác, giờ 30 s – 7 ngày), `explicit-step.ts` (nói rõ chưa: C1 evidence nguyên văn trong câu, C2 đúng loại tải, C3 động từ/giá trị đúng hướng, C5 đúng một thiết bị; R1 điều kiện, R2 câu hỏi/kể, R3 phủ định/quá khứ/ý định, R4 dấu hiệu hoãn/lặp, R5 giờ khớp câu nói) |
| Kết quả mỗi bước | `create-agent-request` | Rõ + không giờ → **chạy ngay**; rõ + có giờ → **tự hẹn giờ**; còn lại → **chờ xác nhận** 5 phút (`request_hash`); sai → `rejected` |
| Lưu trữ | `agent_requests` (`summary`, `pending_steps`, `confirmed_steps`, `request_hash`, `status`), `scheduled_actions` (origin `ai_agent`) | **Không lưu** câu nói/transcript/audio |
| Xác nhận | `POST /api/portal|mobile/agent/requests/:id/confirm` | Chỉ người tạo; mang `request_hash` nguyên văn + danh sách bước chọn; nội dung đổi → từ chối |

Chi tiết từng luật, ví dụ câu, giới hạn: [AI_AGENT](../AI_AGENT.md), [docs/code/AGENT.md](../code/AGENT.md).

### 18.8. Đo chi phí LLM (`ai-usage`)

`ai_usage_logs` (mỗi lần gọi: model, token vào/ra, độ trễ, lỗi, chi phí tính theo bảng giá), `ai_model_prices` (giá chính
thức + đồng bộ kho giá LiteLLM), `ai_usage_settings` (ngân sách ngày, tỷ giá VNĐ). Không lưu prompt/câu trả lời. Console:
tab AI Usage.

### 18.9. Lộ trình AI

| Giai đoạn | Phạm vi | Trạng thái |
|---|---|---|
| V2 — dữ liệu | Ghi hành vi (mọi nguồn, kể cả tại chỗ) + khí hậu theo giờ + dataset CSV | **Xong** |
| V2 — gợi ý thống kê | Thói quen giờ cố định, chấp nhận → luật | **Xong** |
| V2 — Trợ lý giọng nói/chữ | Agent + luật tất định + hẹn giờ + xác nhận | **Xong** (đã chạy với OpenAI thật) |
| V2.5 | Bảng ngày lễ (`is_holiday`), cảm biến ánh sáng/hiện diện, event store | Chưa làm |
| V3 | Feature store, mô hình học thói quen (cần ≥ 30–60 ngày dữ liệu liên tục của một nhà), `prediction_history` | Chưa làm |
| V3.x | STT cục bộ, luật dự phòng khi LLM lỗi, active learning từ `user_feedback` | Chưa làm |

---

## 19. VIỆC CÒN LẠI

| Ưu tiên | Việc | Lý do / tham chiếu |
|---|---|---|
| P0 | Chỉ mount `legacyModule` khi bật cờ dev; chuyển `tests/security/attack_demo*.sh` sang route V2 rồi gỡ | V-01 (High) |
| P0 (demo) | Bind cổng dev `5000`, `3000` vào `127.0.0.1`, demo qua nginx HTTPS | V-07 |
| P1 | Lọc Log Center/danh sách gateway theo grant Operator; grant tự xin cần duyệt; chỉ ADMIN đặt lại secret | V-03, V-04 |
| P1 | Audit chống chối bỏ: bỏ xoá thủ công, tách role DB, retention theo category | V-05, §14.3 |
| P1 | Lưu `fw_version` từ heartbeat; cảnh báo gateway offline cho chủ nhà | §15 |
| P2 | OTA thật theo §11.3 (manifest ký đầy đủ, HTTPS, ECDSA, anti-rollback, progress/result) | V-06 |
| P2 | Scene (§12.4); luật nhiều điều kiện/hành động | Thiết kế 2026-10 |
| P2 | Push FCM/APNs, email mời thành viên | §13 |
| P2 | Bộ đếm cho ack/sự kiện camera/ảnh; thu hồi cert khi khoá gateway (SIGHUP) | V-11, V-12 |
| P2 | Test tích hợp với DB (Testcontainers/Postgres tạm) cho claim, ingest, lệnh | §1.7 |
| P3 | Chạy nhiều instance: Redis cho rate limit, sổ ack (hoặc ack qua pub/sub), phiên camera, đăng ký WS; pool DB theo cấu hình | §2 #14, #17 |
| P3 | Event store + Redis Streams; feature store; mô hình học thói quen | §18.9 |
| P3 | Danh mục thành bảng (loại thiết bị, loại tải, hành động); envelope response thống nhất | §3 |
| P3 | Topic `status` retained, telemetry có `home_id`, provision/pairing qua app | §10.2, [WiFi Provisioning](../firmware/SMART_HOME_WIFI_PROVISIONING.md) |

