# DESIGN_PATTERNS.md

> **Design pattern của Backend, Frontend (Web + Mobile), Agent và Firmware — đang dùng, nên áp dụng, không nên.**
> Mỗi pattern ghi theo cùng một khuôn: **vấn đề nó giải quyết → áp ở đâu → trạng thái**.
> - **Đang dùng** — đã có trong code (ghi file). Giữ nguyên, code mới làm theo.
> - **Nên áp dụng** — chưa có, giải quyết một vấn đề cụ thể đang có hoặc sắp gặp (OTA, provisioning, mất mạng).
> - **Không nên** — pattern nghe hợp lý nhưng tốn công hơn lợi ích ở quy mô đồ án.
>
> Nguyên tắc chọn: **pattern phải trả lời một vấn đề có thật trong repo này**. Không thêm lớp trừu tượng "cho đẹp". Khi phân
> vân, chọn cách đơn giản hơn.
>
> Tài liệu liên quan: [API Design](API_DESIGN.md) (hợp đồng giữa các tầng), [Backend](architecture/BACKEND_REFACTOR_SMARTHOME.md),
> [Frontend](architecture/FRONTEND_REFACTOR_SMARTHOME.md), [Mobile](architecture/MOBILE_APP_ARCHITECTURE.md),
> [Firmware](firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §4–9, [IoT Node Network](firmware/IOT_NODE_NETWORK.md),
> `backend/src/modules/README.md`, [docs/code/](code/README.md) (giải thích code từng tầng).
>
> Cập nhật: 2026-11-24 — đối chiếu lại toàn bộ code: chuyển các mục đã làm (Port–Adapter ảnh, fan-out camera trực tiếp,
> thư viện `firmware/common`, nguồn realtime duy nhất ở Mobile, phiên camera gắn vòng đời màn hình, xác thực ingest dùng chung)
> sang "Đang dùng"; thay phần firmware Arduino bằng firmware ESP-IDF thật; sửa mục điều khiển lạc quan cho đúng code (lạc
> quan **có hoàn tác**); thêm pattern của Trợ lý AI.

---

## MỤC LỤC

1. [Tóm tắt một trang](#1-tóm-tắt-một-trang)
2. [Pattern xuyên tầng](#2-pattern-xuyên-tầng)
3. [Backend](#3-backend)
4. [Frontend Web](#4-frontend-web)
5. [Mobile](#5-mobile)
6. [Firmware](#6-firmware)
7. [Pattern không nên dùng](#7-pattern-không-nên-dùng)
8. [Thứ tự áp dụng](#8-thứ-tự-áp-dụng)
9. [Checklist cho review](#9-checklist-cho-review)

---

## 1. TÓM TẮT MỘT TRANG

| Tầng | Đang dùng (giữ) | Nên áp dụng (ưu tiên cao → thấp) |
|---|---|---|
| **Xuyên tầng** | Signed Envelope v2 + bộ đếm đơn điệu, Correlation ID + Request–Reply, Idempotency key, Mapper/DTO, Contract-first, Retry có backoff | Jitter cho retry, chữ ký lệnh/ack có bộ đếm |
| **Backend** | Modular Monolith + Vertical slice (`check:arch`), Composition root theo kênh, Controller → Handler → Repository, Read Model, Facade module, Middleware chain, Policy (RBAC 2 tầng), Unit of Work, Observer (`eventBus`), Strategy (simulator), Pending-request registry, UPDATE có điều kiện, Capability closure (secret), Port–Adapter (ảnh), Fan-out relay có bỏ khung, Shared auth core cho ingest, Deterministic policy cho LLM | Gom pipeline ingest sau xác thực, Strategy registry automation, Scheduler |
| **Frontend Web** | Micro-frontend trong monorepo, Vertical slice, Slot composition, Hook bọc SWR, Query-key factory, API client duy nhất, Error-code → thông điệp, Lạc quan có hoàn tác, Cache theo phiên | State machine tường minh cho lệnh (thay cờ rời), WebSocket thay polling khi cần |
| **Mobile** | Module → feature + Clean Architecture, Composition root + named route, Repository interface + remote/mock, Riverpod DI + state, Mapper, Single-flight refresh, Nguồn realtime duy nhất + fallback polling, Phiên camera gắn vòng đời màn hình, Lạc quan có hoàn tác | State machine provisioning/ghép nối (khi làm provisioning) |
| **Agent (Python)** | Tool-calling chỉ đề xuất (không tool thực thi), Guard trước/sau LLM, Rate limiter, Adapter backend client | Luật dự phòng khi LLM lỗi |
| **Firmware** | Layered + Driver theo thiết bị (cưỡng chế bằng CMake), Active Object (callback → queue → task), Event queue một task sở hữu trạng thái, Command routing + ack cache idempotent, Shared protocol component (`firmware/common`), Buffer pool đếm tham chiếu "khung mới nhất", Monotonic counter có sàn NVS, Kiểm rẻ trước — đọc thân sau, Secret một file + closure ký | FSM tường minh cho vòng đời Gateway, Store-and-forward, Config có phiên bản, Supervisor báo sống |

---

## 2. PATTERN XUYÊN TẦNG

Các pattern này xuất hiện ở **nhiều tầng cùng lúc**; phải hiện thực giống nhau ở mọi nơi.

| Pattern | Vấn đề | Áp ở đâu | Trạng thái |
|---|---|---|---|
| **Signed Envelope (v2, tách miền)** | Ai cũng có thể publish MQTT / gọi `/api/device` giả danh thiết bị; chữ ký loại gói này không được dùng lại cho loại khác | Mọi chuỗi bắt đầu `v2|<loại>|…`, HMAC-SHA256 hex thường, ±300 s; số đo ký 2 lớp (Node phủ nội dung, Gateway phủ chữ ký Node). Chuỗi ở [API Design](API_DESIGN.md) §3 | **Đang dùng**: `backend/src/modules/devices/domain/signature-v2.ts` ↔ `firmware/common/security_manager` ↔ `tests/security/lib_v2.sh` (bất biến 5, có test đối chiếu vector) |
| **Monotonic counter** | Cửa sổ ±300 s một mình vẫn cho phát lại gói trong 5 phút | Thiết bị: `ctr = max(ctr+1, now_ms)`, sàn NVS đặt trước 10 phút (`sm_counter.c`). Backend: `UPDATE devices SET last_ctr=? WHERE … last_ctr < ?` | **Đang dùng** cho số đo, heartbeat, ảnh/luồng Camera ↔ Gateway. **Nên áp dụng** cho ack, sự kiện camera, ảnh lên server (V-12) |
| **Correlation ID + Request–Reply qua kênh bất đồng bộ** | MQTT không có "response"; HTTP cần trả kết quả lệnh | `command_id` (UUID) đi trong lệnh MQTT → ESP-NOW `CMD` → `CMD_ACK` → ack MQTT; backend giữ sổ chờ 5 s (học IR 15 s) | **Đang dùng**: `control/domain/pending-acks.ts`, `gw_app.c` (chờ ack node 3 s), `node_link.c` |
| **Idempotency key + chống trùng** | QoS 1 và retry giao **trùng**; ESP-NOW gửi lại | Node đệm 8 ack gần nhất (gửi lại cùng `command_id` → trả ack cũ, không làm lại); Gateway nhớ 16 `command_id`; ack hợp lệ đầu tiên xoá mục chờ; ESP-NOW `seq` (cửa sổ 8); `uq_user_behavior_logs_command`; ảnh mang `X-Command-Id` | **Đang dùng** |
| **Mapper / DTO** | Dữ liệu DB, API và model UI khác nhau; lộ cột nhạy cảm nếu trả thẳng row | Backend `toCustomerDevice`, `toConsoleDevice`, `deployment.mapper.ts`; Mobile `*_mapper.dart` (+ `test/contract_mapping_test.dart`); Web DTO ở `@shh/api-client/{dashboard,portal}` | **Đang dùng** |
| **Retry có backoff** | Mất mạng thì thiết bị/app nối lại dồn dập | Mobile WS 1→30 s (`realtime_source.dart` `backoffDelay`); Camera Wi-Fi 1→30 s; Gateway kéo luồng camera 1/2/4 s; esp-mqtt tự nối lại; backend MQTT 5 s | **Đang dùng** — **nên** thêm jitter ±20 % (nhiều gateway cùng nối lại sau sự cố broker) |
| **Contract-first** | Backend, web, app, firmware code song song, lệch tên trường | Chốt hợp đồng ở [API Design](API_DESIGN.md) trước khi code; thay đổi chạm ≥ 2 tầng theo quy trình multi-agent trong `CLAUDE.md` | **Đang dùng** (`contracts/*.yaml|json` còn là bản tạm, chưa sinh code) |

---

## 3. BACKEND

### 3.1. Đang dùng — giữ và làm theo

| Pattern | Vấn đề | Ở đâu |
|---|---|---|
| **Modular Monolith** | Một tiến trình dễ chạy, dễ demo; vẫn cần ranh giới domain rõ | 18 module `backend/src/modules/<domain>` ghép ở `app.module.ts` |
| **Vertical slice + quy tắc phụ thuộc kiểm tự động** | Mỗi use case gom một chỗ; ranh giới không mục dần | `modules/<m>/{domain,infrastructure,features/<f>}`; `npm run check:arch` (L1–L4, T1–T3, C1 — `modules/README.md` §3), chạy trong CI |
| **Composition root theo kênh** | Module không được quên guard; một feature khách phục vụ cả web và app | `AppModule` có móc `device`/`dashboard`/`customer`/`service`; `app.module.ts` gắn sau guard của kênh; `buildCustomerRouter(channel)` gọi móc `customer` 2 lần (`/api/portal`, `/api/mobile`) |
| **Controller → Handler → Repository** | Tách HTTP, nghiệp vụ, SQL | `features/<f>/<f>.{controller,handler}.ts` + `infrastructure/*.repository.ts`; consumer (MQTT) và job (timer/bus) thay controller khi không phải HTTP |
| **Read Model (CQRS nhẹ)** | Màn hình cần JOIN nhiều bảng, khác mô hình ghi | `*.read-model.ts` (vd `devices/infrastructure/device.read-model.ts`); đọc chéo bảng module khác chỉ ở đây (T2) |
| **Facade module** | Module khác cần chức năng mà không được thấy nội bộ | `<m>.facade.ts` + `index.ts` (vd `control.facade.ts`: `sendDeviceCommand`, `publishOtaCommand`, `registerSimulatedCommandHandler`); facade ghi bảng nhận `db?: Queryable` để chạy trong transaction của người gọi |
| **Middleware chain** | Auth, CSRF, rate limit, xác thực thiết bị áp cho cả nhóm route | `requireDashboard`, `requirePortalUser`, `requireMobileUser`, `csrfGuard`, `requireActingUser` (`identity/guards`), `requireServiceToken`, `core/http/rate-limit.ts`; ảnh camera: `precheckSnapshotRequest` → `express.raw` → `verifySnapshotSignature` |
| **Policy / Permission matrix** | RBAC 2 tầng nhất quán ở mọi endpoint | Ma trận `homes/domain/permissions.ts` + `requireHomeMember` (`access-policy.ts`), `requireRoomAccess` (`room-access.ts`), `requireDeviceAccess` (`devices/domain/device-access.ts`), `assertHomeWritable`, `loadStaffScope` (`staff-scope.ts`) — 404/403 đúng bất biến 6; mọi đường điều khiển (tay, lịch, automation, Trợ lý) gọi cùng hàm |
| **Unit of Work** | Ghi nhiều bảng cùng thành công hoặc cùng huỷ (bất biến 9) | `withTransaction(conn => …)` (`infrastructure/database/db.ts`); chờ thiết bị (ack 5 s) để **ngoài** transaction |
| **Observer / in-process Event Bus** | Một việc cần nhiều module phản ứng mà bên phát không phải biết hết | `shared/events/event-bus.ts`: `telemetry`, `device_state`, `appliance_changed`, `notification`, `home_changed`, `camera_snapshot`; listener lỗi bị bọc |
| **Strategy (đăng ký handler)** | Thiết bị mô phỏng và thiết bị thật nhận lệnh theo 2 cách | `registerSimulatedCommandHandler` (`control/domain/simulated-command.ts`), simulator ack 300–900 ms |
| **Pending-request registry** | Chờ ack MQTT có timeout, không rò bộ nhớ, không mất ack đến sớm | `control/domain/pending-acks.ts`: đăng ký **trước** khi publish, timer xoá mục, mục giữ signer để kiểm ack |
| **Giành quyền bằng UPDATE có điều kiện** | Hai sự kiện đồng thời không được làm một việc hai lần; không cần khoá ứng dụng | Bộ đếm `last_ctr`, claim mã kích hoạt (`assignOwner`: `FOR UPDATE` + UPDATE có điều kiện), luật automation (`last_condition_state`), runner hẹn giờ (`scheduled → running`) |
| **Capability closure cho secret** | Module khác cần ký/kiểm HMAC nhưng không được cầm secret (bất biến 1, 2) | `getGatewaySigner()` trả `{sign, verify}` (`devices/domain/gateway-signer.ts`); chỉ `device-secret.repository.ts` SELECT `secret_key`; lưu AES-256-GCM có AAD (`secret-box.ts`) |
| **Port–Adapter (lưu ảnh)** | Demo lưu đĩa, production nên dùng object storage — không sửa nghiệp vụ | `infrastructure/storage/snapshot-store.ts` (port) + `local-disk-snapshot-store.ts` (adapter); `storage_key` không lộ ra client (§3.2c) |
| **Fan-out relay có bỏ khung** | 1 gateway đẩy khung, N người xem; người chậm không được làm chậm người khác hay đầy RAM | `camera/features/live-relay`: phiên trong RAM, người xem đệm > 256 KB thì bỏ khung, một ticker 1 s cho mọi mốc thời gian (§3.2d) |
| **Shared auth core cho ingest** | HTTP và MQTT phải cùng logic xác thực (bất biến 4) | `telemetry/domain/ingest-auth.ts` (`authenticateTelemetry`, 8 bước) + `ingest-common.ts`; hai adapter chỉ khác tham số `source` (§3.2a) |
| **Single upgrade router** | Node chỉ nên có một listener `upgrade` cho mọi WebSocket | `core/ws/upgrade-router.ts`; module đăng ký pathname, đường lạ bị huỷ |
| **Deterministic policy cho LLM** | LLM có thể bịa, hiểu sai; không được tự điều khiển khi lệnh chưa rõ (bất biến 8) | Agent chỉ **đề xuất** bước kèm `evidence_span`; backend `agent/domain/step-rules.ts` + `explicit-step.ts` (C1–C5, R1–R5) kiểm từ **câu gốc**; rõ → làm ngay/tự hẹn giờ, còn lại → chờ xác nhận (`request_hash`) |

### 3.2. Nên áp dụng (và mục đã làm)

#### a) Ingest Pipeline dùng chung cho HTTP và MQTT — **xác thực đã chung, pipeline còn 2 nơi**

**Đã làm:** cả hai đường gọi **một** hàm `authenticateTelemetry` (`telemetry/domain/ingest-auth.ts`: envelope → topic =
`gateway_id` → v1 tắt → chữ ký gateway → chữ ký node → quan hệ gateway–node → `data_raw` hợp lệ → giành `last_ctr`); chính
sách khoá thiết bị (`countsTowardBlock`: chỉ lỗi qua MQTT mới tính) cũng ở đó.

**Còn lại:** phần sau xác thực (`insertSensorData` → `onTelemetryIngested` → `markGatewayAndSensorSeen`) vẫn viết ở cả
`ingest-http.handler.ts` và `ingest-mqtt.handler.ts`. Gom thành một hàm:

```ts
// telemetry/domain/ingest-pipeline.ts (đề xuất)
export async function acceptTelemetry(auth: AuthenticatedTelemetry, meta: { ip?: string; source: "http" | "mqtt" }) {
  // 1. đọc lại trạng thái thiết bị (có thể vừa bị khoá)  2. INSERT sensor_data
  // 3. onTelemetryIngested (trước khi cập nhật last_seen)  4. markGatewayAndSensorSeen + audit DATA_RECV
}
```

Lợi ích: thứ tự các bước sau xác thực cũng được bảo đảm bằng cấu trúc code; topic `home/<h>/…/telemetry` sau này chỉ thêm adapter.

#### b) Strategy registry cho trigger và action của automation — **chưa làm**

**Vấn đề:** `automation/features/run-automation-engine/` xử lý 2 trigger (`sensor_threshold`, `schedule`) bằng code riêng; thêm
trigger `motion` (camera) hay action đặt mức (rèm %, nhiệt độ điều hoà) phải sửa lõi engine.

```ts
interface TriggerStrategy { type: string; subscribe(onFire: (ruleId: number, ctx: FireContext) => void): () => void; }
interface ActionStrategy  { type: string; execute(rule: RuleRow, ctx: FireContext): Promise<void>; }
const triggers = new Map<string, TriggerStrategy>([["sensor_threshold", thresholdTrigger], ["schedule", scheduleTrigger]]);
```

Giữ các đảm bảo hiện có: UPDATE có điều kiện chống chạy đôi, mọi action qua `requireDeviceAccess` + `sendDeviceCommand`.

#### c) Port–Adapter cho lưu ảnh camera — **đã làm**

```ts
// backend/src/infrastructure/storage/snapshot-store.ts
interface SnapshotStore {
  put(...): Promise<{ key: string }>;   // LocalDiskSnapshotStore: SNAPSHOT_STORAGE_DIR
  open(key: string): Promise<NodeJS.ReadableStream>;
  remove(key: string): Promise<void>;
}
```

Nghiệp vụ (`camera/features/ingest-snapshot`, `get-snapshot-image`, `purge-old-snapshots`) chỉ biết `SnapshotStore`; đổi sang
object storage = thêm adapter. `storage_key` **không** ra client; ảnh lấy qua `GET /snapshots/:id/image` có kiểm quyền theo nhà.

#### d) Fan-out hub cho camera trực tiếp — **đã làm**

`camera/features/live-relay`: người xem đầu tiên mở phiên (`session_id`) và gửi `live_start`; uplink gateway (WSS có HMAC) đẩy
khung; backend chuyển nguyên khung cho mọi người xem, **bỏ khung** với người xem chậm (đệm > 256 KB); người xem cuối rời → 10 s
→ `live_stop`; một ticker 1 s lo mọi mốc thời gian, ping và kiểm lại quyền người xem mỗi 30 s. Firmware Gateway làm phía bên kia
bằng buffer pool "khung mới nhất" (§6.1).

#### e) Gom job định kỳ về một Scheduler — **một phần**

**Đã có:** worker khai báo tập trung (`AppModule.workers`, `listWorkers()`, `safeStart` ở `main.ts`).
**Còn thiếu:** mỗi job tự `setInterval`, chưa có chống chạy chồng chung và `stopAll()` (khó test, khó tắt sạch). Scheduler nhỏ:
`{name, intervalMs, run}`, bọc try/catch, bỏ lượt nếu lượt trước chưa xong, `stopAll()`. Không cần thư viện cron.

---

## 4. FRONTEND WEB

### 4.1. Đang dùng — giữ và làm theo

| Pattern | Vấn đề | Ở đâu |
|---|---|---|
| **Micro-frontend trong monorepo** | 3 app (admin, operator, user) trùng nhiều màn hình; một app phình to thì khó tách việc | npm workspaces; app mỏng `apps/*`; mỗi domain một package `@shh/<x>`; nền `@shh/ui`, `@shh/api-client`, `@shh/utils` |
| **Vertical slice theo ca sử dụng** | Code theo domain + ca sử dụng dễ tìm, dễ xoá | `packages/modules/<x>/src/{api,model,ui,features/<ca>}`; luật R1–R6 bằng `npm run check:arch` |
| **Slot composition (render prop)** | Module không được import nhau mà trang cần phần của module khác | `renderTelemetry`, `renderCamera`, `renderSchedule`, `renderLogs`, `renderDevices`, `noHomeSlot` — trang của app nối hai module |
| **Hook bọc SWR** | Mỗi trang tự fetch, tự cache, tự poll sẽ lệch nhau | Hook trong `api/` của module; chu kỳ cổng khách đặt một chỗ (`api-client/src/portal/client.ts`: tổng quan + chi tiết 2 s, thông báo + ảnh 15 s, số đo 60 s), lịch 10 s (sắp tới) / 30 s (lịch sử); console 5–10 s |
| **Query-key factory** | Chuỗi key viết tay dễ sai, khó làm mới đúng chỗ | `deviceKey(id)`, `overviewKey`, `schedulesPrefix`… (khoá nhiều module cùng làm mới ở `@shh/api-client`) |
| **API client duy nhất (Facade)** | Cookie, `X-Portal`, 401, lỗi mạng xử lý một chỗ | `packages/api-client/src/http.ts` (`configureApi`, `api`) + `errors.ts` (`FetchError`); cửa ra `/dashboard`, `/portal` |
| **Error-code → thông điệp** | UI hiện hướng dẫn tiếng Việt, không mã thô (bất biến 10) | `errorMessage`, `portalErrorMessage`, `model/errors.ts` của từng module |
| **Lạc quan có hoàn tác (optimistic + rollback)** | Chờ ack ≤ 5 s làm giao diện "đơ"; nhưng không được giữ trạng thái sai | `useDevicePower`: đổi ngay → khoá nút khi đang chờ → gửi lệnh (huỷ sau 8 s) → lỗi thì toast → **luôn** tải lại trạng thái thật rồi mới bỏ giá trị tạm; điều hoà debounce 600 ms |
| **Cache theo phiên** | Đăng xuất rồi đăng nhập tài khoản khác không được thấy dữ liệu cũ | `PortalSwrProvider` (cache mới mỗi lần đăng nhập), `AuthProvider` xoá cache khi hết phiên, xử lý 401 một lần (`expiringRef`), chờ logout cũ xong (`pendingLogoutRef`) |
| **Chỉ tiêu thụ khung mới nhất** | Camera trực tiếp không được trễ dần | `useCameraLive`: đang giải nén thì chỉ giữ **một** khung chờ; tab ẩn → đóng WS |

### 4.2. Nên áp dụng

#### a) State machine tường minh cho lệnh điều khiển

**Hiện tại:** lạc quan có hoàn tác dùng vài state rời (`optimistic`, `isPending`, toast). Đủ đúng, nhưng thêm loại lệnh mới (học
mã IR, đặt mức rèm) dễ lọt trạng thái. Gom thành union:

```ts
type CommandState =
  | { kind: "idle" }
  | { kind: "sending"; action: string; optimistic: DeviceView }   // nút khoá, hiển thị giá trị tạm
  | { kind: "confirmed" }                                         // đã tải lại trạng thái thật
  | { kind: "failed"; code: string };                             // hoàn tác + câu tiếng Việt
```

#### b) Adapter mock ↔ API

Web **không còn** module mock (AI Dashboard, Settings đã gỡ 2026-11-13). Nếu thêm màn hình trước khi có API: dữ liệu chỉ lấy qua
hook ở `api/`, hook chọn nguồn — như Mobile `USE_MOCK`.

#### c) Polling cho console, WebSocket khi cần

Console và cổng khách dùng polling SWR (2–60 s) — ít code, không thêm kênh realtime cần bảo mật. WebSocket chỉ dùng cho camera.
Chuyển sang sự kiện (dùng lại kênh như `/api/mobile/ws`) khi số người dùng đồng thời lớn hoặc cần trễ < 1 s.

---

## 5. MOBILE

### 5.1. Đang dùng — giữ và làm theo

| Pattern | Vấn đề | Ở đâu |
|---|---|---|
| **Module → feature + Clean Architecture** | Tách UI, nghiệp vụ, nguồn dữ liệu; cùng ranh giới với backend và web | `lib/modules/<m>/{domain,data,application,ui,features/<f>}`, barrel `<m>.dart`; luật A1–A6 bằng `dart run tool/check_architecture.dart` |
| **Composition root + named route** | Feature không biết trang của feature khác nhưng vẫn mở được nhau | `lib/app/router.dart` ghép `<m>Route`; `core/navigation/app_routes.dart` |
| **Repository interface + 2 hiện thực** | Chạy app/test không cần backend | `domain/*_repository.dart` + `data/*_remote_repository.dart` / `*_mock_repository.dart`, chọn theo `USE_MOCK` |
| **Riverpod làm DI + state** | Không service locator toàn cục; override khi test | `AsyncNotifier`, `Notifier`, `.autoDispose`, `.family` trong `application/` |
| **Mapper** | JSON API ≠ entity | `data/*_mapper.dart` + `test/contract_mapping_test.dart` |
| **Single-flight refresh** | Nhiều request cùng 401 mà refresh song song → backend coi là dùng lại token, thu hồi cả họ | `core/network/api_client.dart`: `_refreshing` dùng chung một Future, `staleAccessToken` |
| **Lạc quan có hoàn tác** | Như web | `PendingCommandsNotifier` (thiết bị đang chờ lệnh: ô hiện vòng quay, bỏ chạm tiếp tới khi có ack/lỗi/hết giờ), hoàn tác khi lỗi; điều hoà `SetpointDraftsNotifier` giữ nhiệt độ tạm, gộp bấm −/+ sau 600 ms yên |
| **Enum trạng thái phiên + `switch` đủ nhánh** | Màn hình phải xử lý mọi trạng thái phiên | `enum AuthStatus { checking, authenticated, unauthenticated, failed }` (`auth/application/auth_providers.dart`) → `app/app_root.dart` `switch` chọn màn |

### 5.2. Nên áp dụng (và mục đã làm)

#### a) Một nguồn sự thật cho sự kiện realtime — **đã làm**

Sự kiện WS (`device_state`, `telemetry`, `notification`, `camera_snapshot`, `home_changed`) chỉ đi vào **một** chỗ:
`app/realtime_controller.dart`, nơi gọi `applyDeviceState` / `applyTelemetry` / `invalidate` của notifier tương ứng; màn hình
chỉ `watch` provider. Nằm ở composition root vì một sự kiện có thể cần cập nhật nhiều module (vd `SCHEDULE_DONE` làm mới cả
thông báo lẫn hẹn giờ). WS rớt → poll REST 15 s; có lại → dừng poll.

#### b) State machine cho provisioning và ghép nối — **chưa làm** (chưa có provisioning)

Khi làm provisioning BLE/SoftAP ([WiFi Provisioning](firmware/SMART_HOME_WIFI_PROVISIONING.md) §8):

```dart
sealed class ProvisionState {}
class Scanning extends ProvisionState {}
class Handshaking extends ProvisionState {}
class SendingWifi extends ProvisionState {}
class WaitingOnline extends ProvisionState { final DateTime deadline; WaitingOnline(this.deadline); }
class Done extends ProvisionState {}
class Failed extends ProvisionState { final String code; Failed(this.code); } // map sang hướng dẫn tiếng Việt
```

`switch` trên sealed class buộc UI xử lý **mọi** trạng thái; Dart báo lỗi biên dịch nếu thiếu.

#### c) Phiên camera trực tiếp gắn vòng đời màn hình — **đã làm**

`devices/features/device_detail/camera_live_view.dart` mở WS `/api/mobile/cameras/:id/live` khi khối xem hiển thị, huỷ
subscription trong `dispose()`; backend thấy người xem cuối rời → `live_stop`. Không giữ phiên live trong state toàn cục; không
còn cơ chế gia hạn 30 s (backend làm chủ phiên).

---

## 6. FIRMWARE

Firmware là 3 project **ESP-IDF 5.4** (Gateway, Node phòng khách, ESP32-CAM) + `firmware/common`; firmware Arduino super-loop cũ
đã gỡ. Kiến trúc chi tiết: [Firmware](firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §4–9.

### 6.1. Bảng tổng hợp

| Pattern | Vấn đề | Áp ở đâu | Trạng thái |
|---|---|---|---|
| **Layered + Driver theo thiết bị** | Driver dính MQTT/ESP-NOW thì không test, không đổi phần cứng được | `main → application → services/ui/board → drivers`; chân GPIO chỉ ở `board/` (Node) hoặc Kconfig; **cưỡng chế bằng `REQUIRES`/`PRIV_REQUIRES`** | **Đang dùng** |
| **Active Object (callback → queue → task)** | Việc nặng trong callback Wi-Fi/ESP-NOW làm rớt gói | `gw_espnow.c` `on_recv` chép vào `s_rx_queue` (đầy thì bỏ), task `gw_espnow` xử lý; callback services → `post()` vào hàng đợi `gw_app`; HTTPS chậm sang task `gw_uplink` | **Đang dùng** |
| **Event queue, một task sở hữu trạng thái** | Nhiều task sửa chung registry/chờ ack/UI → tranh chấp | Task `gw_app` xử lý tuần tự `EV_TELEMETRY`, `EV_CMD_ACK`, `EV_DEVICE_CMD`, `EV_SNAPSHOT`, `EV_LOCAL_CMD`… ([Firmware](firmware/EMBEDDED_ARCHITECTURE_ESP_IDF.md) §9.2) | **Đang dùng** |
| **Command routing + ack cache idempotent** | Lệnh từ Server, từ LCD Gateway, từ màn hình Node xử lý giống nhau, có ack, không làm hai lần | Gateway `find_cmd_target` (UID node/camera hoặc `<node>-lamp|fan|curtain|ac`) → ESP-NOW `CMD`; Node định tuyến sang `node_switches` / `node_curtain` / `node_ac`, đệm 8 ack | **Đang dùng** |
| **Shared protocol component** | Hai bản `hmac_util` khác API cho cùng thuật toán (đã xảy ra ở Arduino) | `firmware/common/security_manager` (chữ ký v2, `sm_counter`), `firmware/common/espnow_proto` (khung) — 3 project kéo bằng `EXTRA_COMPONENT_DIRS` | **Đang dùng** |
| **Buffer pool "khung mới nhất" (đếm tham chiếu)** | Ảnh camera lớn; cấp phát lại mỗi khung gây phân mảnh; người tiêu thụ chậm làm trễ dần | `gw_camera_live.c`: 4 bộ đệm 200 KB PSRAM, `refs` atomic, LCD và relay mỗi bên chỉ giữ khung mới nhất; Camera `fb_count = 3`, `CAMERA_GRAB_LATEST` | **Đang dùng** |
| **Monotonic counter có sàn NVS** | Chống phát lại qua khởi động lại mà không ghi flash liên tục | `sm_counter.c`: sàn `sec/ctr_floor` đặt trước 10 phút, mutex, giới hạn 2^53 − 1 | **Đang dùng** |
| **Kiểm rẻ trước, đọc thân sau** | Kẻ tấn công gửi body lớn bắt thiết bị đọc/băm | `gw_local_http.c`: IP Local AP → camera đã ghép → có giờ → ts → chữ ký → `ctr` → kích thước → **mới** đọc ảnh; backend làm tương tự cho ảnh (`precheckSnapshotRequest`) | **Đang dùng** |
| **Secret một file + hàm ký** | Lộ secret qua log/biến toàn cục | `gw_config.c` (`gw_config_sign/verify`), `gw_registry.c`, `node_config.c`, `cam_config.c`; `mbedtls_platform_zeroize` | **Đang dùng** |
| **Không dựng lại dữ liệu đã ký** | Parse rồi stringify đổi byte → hỏng chữ ký | Node ký `data` không khoảng trắng; Gateway cắt nguyên văn đoạn `"data"` (khoá cuối) làm `data_raw` | **Đang dùng** |
| **Retry có backoff** | Nối lại dồn dập | Camera Wi-Fi 1→30 s; luồng camera 1/2/4 s; Node dò kênh lại sau 3 lần gửi lỗi liên tiếp (`CONFIG_NODE_LINK_MAX_FAILS`) | **Đang dùng** (thiếu jitter) |
| **FSM tường minh cho vòng đời Gateway** | Provisioning, ghép nối, online, OTA, mất mạng nhiều nhánh | §6.3 | **Nên áp dụng** (khi làm provisioning/OTA) |
| **Store-and-forward (ring buffer)** | Mất Internet thì mất số đo/ảnh | Thẻ TF của Gateway | **Nên áp dụng** (đang bỏ gói, có log) |
| **Supervisor + Watchdog** | Task treo im lặng | Task Watchdog mặc định của ESP-IDF đang bật; **nên** cho mỗi task báo sống + gửi nguyên nhân reset lên server | **Một phần** |
| **Config object có phiên bản trong NVS** | Đổi cấu trúc cấu hình sau OTA làm đọc sai | Khoá `schema_version` mỗi namespace; migrate khi khởi động | **Nên áp dụng** (trước khi có OTA) |

### 6.2. Active Object: callback không bao giờ làm việc nặng

Callback ESP-NOW chạy trong task Wi-Fi của hệ thống — làm việc nặng ở đây làm rớt gói. Code thật (`gw_espnow.c`, rút gọn):

```c
static void on_recv(const esp_now_recv_info_t *info, const uint8_t *data, int len)
{
    rx_item_t item;
    if (len <= 0 || len > (int)sizeof(item.data)) return;
    memcpy(item.mac, info->src_addr, 6);
    memcpy(item.data, data, len);
    item.len = len;
    xQueueSend(s_rx_queue, &item, 0);   /* đầy thì bỏ gói, không chặn task WiFi */
}

static void espnow_task(void *arg)
{
    rx_item_t item;
    for (;;) {
        if (xQueueReceive(s_rx_queue, &item, portMAX_DELAY) == pdTRUE) {
            handle_item(&item);   /* lọc MAC, chống trùng seq, theo loại khung: handle_telemetry_v2 (ts, ctr,
                                     "data" khoá cuối), handle_cmd_ack, handle_event… → callback → post() vào gw_app */
        }
    }
}
```

Gateway **không** kiểm chữ ký Node (không có secret Node) — chỉ ký lớp 2 và chuyển nguyên chữ ký Node lên backend.
Cùng nguyên tắc cho: HTTP server nhận ảnh (`gw_local_http.c` → `EV_SNAPSHOT`), sự kiện cảm ứng LVGL (`EV_PAGE`, `EV_LOCAL_CMD`).

### 6.3. State machine

**Hiện tại:** Gateway dùng **event queue + handler theo loại sự kiện** (§6.1), trạng thái rời (đã có giờ, MQTT nối chưa, trang
LCD, phiên relay). Node có trạng thái liên kết rõ (`BOOT → UNPAIRED | SEARCHING → ONLINE`, hiện bằng LED WS2812).

**Đích** (khi có provisioning + OTA) — bảng chuyển trạng thái thay cho cờ rời:

```mermaid
stateDiagram-v2
    [*] --> BOOT
    BOOT --> PROVISIONING: chưa có Wi-Fi trong NVS
    BOOT --> CONNECTING: có Wi-Fi
    PROVISIONING --> CONNECTING: nhận Wi-Fi qua BLE/SoftAP
    CONNECTING --> ONLINE: Wi-Fi + MQTT mTLS OK
    CONNECTING --> OFFLINE_LOCAL: quá 3 lần thử
    ONLINE --> OFFLINE_LOCAL: mất Wi-Fi/MQTT
    OFFLINE_LOCAL --> CONNECTING: thử lại theo backoff
    ONLINE --> PAIRING: chủ nhà mở cửa sổ ghép
    PAIRING --> ONLINE: xong hoặc hết 60 s
    ONLINE --> OTA: nhận ota/command hợp lệ
    OTA --> BOOT: ghi xong, khởi động lại
    OTA --> ONLINE: lỗi tải/kiểm sha256
```

```c
typedef enum { ST_BOOT, ST_PROVISIONING, ST_CONNECTING, ST_ONLINE, ST_OFFLINE_LOCAL, ST_PAIRING, ST_OTA } gw_state_t;
typedef gw_state_t (*state_fn)(const app_event_t *ev);
// Task gw_app (đã là chủ duy nhất của trạng thái) tra bảng state_fn theo trạng thái hiện tại.
```

Ở `OFFLINE_LOCAL` Gateway **vẫn** nhận dữ liệu node và cho điều khiển tại chỗ (đã đúng ở hiện tại); đệm thẻ TF là việc chưa làm
([IoT Node Network](firmware/IOT_NODE_NETWORK.md) §7).

### 6.4. Command routing

**Hiện tại (Gateway, `gw_app.c`):** lệnh MQTT đã kiểm HMAC + ts + `command_id` → `find_cmd_target` → nếu là camera: `snapshot`
xuống camera qua ESP-NOW, `live_start`/`live_stop` dừng ở Gateway (bật/tắt kéo luồng + relay); nếu là node: chuyển nguyên
`CMD` → chờ `CMD_ACK` 3 s (học IR 14 s) → ký `v2|ack`. Lệnh tại chỗ từ LCD tạo `command_id` tiền tố `gw-` và đi cùng đường.

**Node (`node_app.c` `on_cmd`):** bỏ `command_id` trùng (trả ack đệm) → theo hậu tố UID → module tải:

| Đích | Module | Action |
|---|---|---|
| `<node>-lamp`, `<node>-fan` | `node_switches.c` | `turn_on`, `turn_off`, `toggle` |
| `<node>-curtain` | `node_curtain.c` | `turn_on`, `turn_off`, `toggle`, `stop`, `set_pos_<0..100>` |
| `<node>-ac` | `node_ac.c` | `turn_on`, `turn_off`, `set_temp_<16..30>`, `learn_off`, `learn_t<NN>` |

Mọi nguồn lệnh (MQTT, LCD Gateway, màn hình Node, sau này automation cục bộ) đi cùng một đường và **luôn** có ack, kể cả lỗi.

---

## 7. PATTERN KHÔNG NÊN DÙNG

| Pattern | Vì sao không, ở quy mô này |
|---|---|
| **Microservices** | Một người làm, một máy chạy; tách service thêm network, deploy, tracing mà không giải quyết vấn đề nào. Modular Monolith + `check:arch` đã có ranh giới; Agent Python tách riêng vì khác ngôn ngữ/thư viện, không phải để "microservice hoá" |
| **CQRS đầy đủ / Event Sourcing** | Read Model + `user_behavior_logs` đã đủ cho V2; event store + projector là thiết kế đích ([Backend](architecture/BACKEND_REFACTOR_SMARTHOME.md) §18.2) |
| **DI container (InversifyJS, tsyringe) / NestJS** | Truyền phụ thuộc qua tham số + `index.ts` là đủ; container thêm decorator, reflect-metadata, khó đọc. `AppModule` tự viết thay `@Module` |
| **Generic Repository / BaseRepository** | Truy vấn mỗi domain khác nhau; lớp generic che SQL và khuyến khích `SELECT *` lộ cột nhạy cảm (`secret_key`) |
| **Đổi sang ORM giữa dự án** | SQL tay + `?` placeholder đang chạy, đã kiểm; đổi ORM là viết lại toàn bộ repository |
| **Redux / store toàn cục cho Web** | SWR cache đã là store cho dữ liệu server; state UI nhỏ để trong component |
| **Optimistic update *không* chờ thiết bị** | Hiện "đã bật" mà không bao giờ đối chiếu là sai sự thật. Cách đang dùng: lạc quan **có** khoá nút khi chờ, hoàn tác khi lỗi/hết giờ, và luôn tải lại trạng thái thật (§4.1) |
| **Cho LLM gọi tool thực thi lệnh trực tiếp** | LLM có thể hiểu sai/bịa; vi phạm bất biến 8. Agent chỉ có tool `propose_plan`/`ask_clarification`, backend quyết định bằng luật tất định |
| **Parse rồi dựng lại dữ liệu đã ký** | Đổi thứ tự khoá/cách viết số (`61.0` → `61`) làm hỏng chữ ký; luôn chuyển nguyên byte (`data_raw`) |
| **Gửi secret Node cho Gateway** (kể cả khi thay Gateway) | Gateway bị chiếm sẽ giả được số đo; phá mô hình "không tin bên nào một mình" (bất biến 5) |
| **Kế thừa nhiều tầng / C++ phức tạp trong firmware** | Khó đọc, tốn vtable, khó debug; dùng struct + callback + bảng như §6.4 |
| **Cấp phát động trong callback/ISR** | Phân mảnh heap, crash sau nhiều giờ; callback chỉ chép vào queue/bộ đệm có sẵn |

---

## 8. THỨ TỰ ÁP DỤNG

| # | Việc | Tầng | Trạng thái | Lý do / gắn với |
|---|---|---|---|---|
| 1 | Xác thực ingest dùng chung HTTP + MQTT (3.2a) | Backend | **Xong** | Bất biến 4 |
| 2 | Shared protocol component + Active Object + event queue (6.1–6.2) | Firmware | **Xong** | Nền của 3 project ESP-IDF |
| 3 | Command routing + idempotency + ack cache (6.4, mục 2) | Firmware | **Xong** | Lệnh từ server/LCD/Node |
| 4 | Port–Adapter ảnh (3.2c), buffer pool camera (6.1) | Backend, Firmware | **Xong** | FR-5.8 |
| 5 | Fan-out hub (3.2d), phiên live gắn vòng đời màn hình (5.2c), nguồn realtime duy nhất (5.2a) | Backend, Mobile | **Xong** | FR-5.8, realtime |
| 6 | Gom pipeline ingest sau xác thực (3.2a phần còn lại) | Backend | Nên làm | Trước khi thêm topic `home/…/telemetry` |
| 7 | Bộ đếm cho ack/sự kiện camera/ảnh (mục 2) | Backend + Firmware | Nên làm | Audit V-12 |
| 8 | Strategy registry automation (3.2b) | Backend | Nên làm | Trước khi thêm trigger `motion`, action đặt mức |
| 9 | FSM Gateway (6.3) + state machine provisioning ở app (5.2b) | Firmware, Mobile | Khi làm provisioning/OTA | [WiFi Provisioning](firmware/SMART_HOME_WIFI_PROVISIONING.md) |
| 10 | Scheduler (3.2e), Store-and-forward, config có phiên bản, jitter cho retry | Backend, Firmware | Nên làm | Độ bền, không chặn tính năng |
| 11 | State machine tường minh cho lệnh trên web (4.2a) | Web | Tuỳ chọn | Khi thêm loại lệnh mới |

---

## 9. CHECKLIST CHO REVIEW

**Backend**
- [ ] SQL chỉ trong repository/read-model; luôn dùng `?`; không nối chuỗi.
- [ ] `npx tsc --noEmit && npm run check:arch` sạch; không thêm `arch-allow` khi chưa có lý do; bảng mới có chủ trong `TABLE_OWNERS`.
- [ ] Ghi ≥ 2 bảng trong `withTransaction`; không giữ transaction khi chờ thiết bị.
- [ ] Endpoint theo nhà đi qua `requireHomeMember` / `requireDeviceAccess` / `requireRoomAccess` (404/403 đúng); Operator qua `loadStaffScope`.
- [ ] Logic xác thực thiết bị chỉ trong `ingest-auth.ts` / `signature-v2.ts`; đổi chuỗi ký thì sửa cả firmware + `lib_v2.sh` + test.
- [ ] Không SELECT/trả/log `secret_key`; dùng `getGatewaySigner`.
- [ ] Mọi lệnh tới thiết bị qua `sendDeviceCommand`; mọi việc của Trợ lý qua `scheduled_actions`.
- [ ] Module nói chuyện qua `eventBus` hoặc facade trong `index.ts`, không import sâu.

**Web / Mobile**
- [ ] Dữ liệu server lấy qua hook/provider, không fetch trực tiếp trong component/widget.
- [ ] Lỗi hiển thị bằng câu tiếng Việt qua bảng map mã lỗi.
- [ ] Lệnh điều khiển: khoá nút khi đang chờ, hoàn tác khi lỗi/hết giờ, luôn tải lại trạng thái thật.
- [ ] Mobile: repository có cả remote và mock; sự kiện WS chỉ vào `realtime_controller.dart`; refresh token single-flight.
- [ ] Ẩn nút theo quyền chỉ là UX — backend vẫn phải từ chối.

**Firmware**
- [ ] Callback (ESP-NOW, Wi-Fi, HTTP, ngắt) chỉ chép dữ liệu vào queue rồi trả về; không `malloc` trong callback.
- [ ] Include đúng tầng (`REQUIRES`/`PRIV_REQUIRES`); chân GPIO chỉ ở `board/`/Kconfig.
- [ ] Trạng thái do một task sở hữu (`gw_app`); component khác chỉ `post()` sự kiện.
- [ ] Lệnh luôn có ack, kể cả lỗi; `command_id` trùng trả ack cũ.
- [ ] Chữ ký, bộ đếm, khung ESP-NOW lấy từ `firmware/common/`, không chép lại; không dựng lại dữ liệu đã ký.
- [ ] Kiểm header/rẻ trước khi đọc thân; giới hạn kích thước.
- [ ] Không log secret, LMK, mật khẩu Wi-Fi, khoá riêng (bất biến 2); không thêm tuỳ chọn tắt kiểm chứng TLS (bất biến 3); cờ DEV mặc định `n`.
