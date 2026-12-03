# Backend — giải thích code chi tiết

> `backend/src/` — Node.js 20, Express 5, TypeScript strict, PostgreSQL 16 qua `pg` (SQL viết tay, không ORM),
> `mqtt` (client MQTT), `ws` (WebSocket), `jsonwebtoken`, `bcrypt`, `helmet`, `express-rate-limit`.
> Bảng tra từng feature của từng module: [`backend/src/modules/README.md`](../../backend/src/modules/README.md).
> File này giải thích **code chạy thế nào và vì sao viết như vậy**, kèm trích đoạn code thật.

Mục lục:
[1. Vai trò](#1-backend-làm-gì) ·
[2. Thư mục](#2-cấu-trúc-thư-mục) ·
[3. Khởi động](#3-khởi-động-maints) ·
[4. Một request HTTP](#4-một-request-http-đi-qua-backend) ·
[5. Hệ thống module](#5-hệ-thống-module) ·
[6. Xác thực người dùng](#6-xác-thực-người-dùng) ·
[7. Phân quyền trong nhà](#7-phân-quyền-trong-nhà-rbac-tầng-2) ·
[8. Nhận dữ liệu thiết bị](#8-nhận-dữ-liệu-thiết-bị-ingest) ·
[9. Gửi lệnh](#9-gửi-lệnh-xuống-thiết-bị) ·
[10. Bảo vệ secret](#10-bảo-vệ-secret-thiết-bị) ·
[11. Event bus](#11-event-bus--phản-ứng-chéo-module) ·
[12. WebSocket](#12-websocket-realtime-mobile-và-camera-trực-tiếp) ·
[13. Tự động hoá](#13-tự-động-hoá-automation-hẹn-giờ-gợi-ý-thói-quen) ·
[14. Trợ lý AI](#14-module-agent--luật-quyết-định-của-trợ-lý-ai) ·
[15. Database](#15-database) ·
[16. Audit, thông báo](#16-audit-và-thông-báo) ·
[17. Script, test](#17-script-vận-hành-và-kiểm-tra) ·
[18. Hỏi–đáp](#18-câu-hỏi-dễ-gặp-khi-bảo-vệ)

---

## 1. Backend làm gì

Backend là **trung tâm duy nhất** của hệ thống. Mọi bên khác chỉ nói chuyện với backend, không nói chuyện với nhau:

| Bên gọi | Bằng gì | Backend làm gì cho bên đó |
|---|---|---|
| Gateway | MQTT mTLS (8883) + HTTPS `/api/device/**` | Nhận số đo, heartbeat, ack lệnh, sự kiện camera, ảnh, luồng camera; gửi lệnh xuống |
| Web Admin/Operator | HTTPS `/api/dashboard/**` (cookie) | Quản lý khách hàng, nhà, gateway, thiết bị, log, OTA, AI Usage |
| Web khách hàng | HTTPS `/api/portal/**` (cookie) + WebSocket camera | Xem/điều khiển nhà, hẹn giờ, tự động hoá, thành viên, thông báo |
| App Mobile | HTTPS `/api/mobile/**` (Bearer) + WebSocket realtime/camera | Như web khách hàng |
| AI Agent | HTTP nội bộ `/api/service/**` | Cung cấp ngữ cảnh nhà, quyết định và thực thi các bước Trợ lý đề xuất, nhận số liệu dùng LLM |

Backend là một **modular monolith**: một tiến trình Node.js duy nhất, nhưng bên trong chia thành 17 module có ranh giới
rõ ràng được kiểm tự động. Chọn monolith (thay vì microservice) vì đồ án một người làm, triển khai một máy; chia module
kỹ để sau này tách dịch vụ được nếu cần.

## 2. Cấu trúc thư mục

```
backend/
├── Dockerfile / Dockerfile.dev   image production (build tsc → node dist/main.js, user node) / dev (ts-node-dev, hot reload)
├── tools/check-architecture.mjs  script kiểm luật phụ thuộc (npm run check:arch)
└── src/
    ├── main.ts                   điểm vào: migrate → seed → listen → WebSocket → worker
    ├── app.ts                    tạo Express app: middleware bảo mật, rate limit, router /api, xử lý lỗi
    ├── app.module.ts             "bản đồ": danh sách module + gắn module vào từng kênh API
    ├── config/env.ts             đọc + kiểm biến môi trường lúc khởi động
    ├── core/                     thứ dùng chung KHÔNG phụ thuộc module nào
    │   ├── auth/                 AuthContext (req.auth), getAuth(), requireServiceToken, requireAdmin
    │   ├── http/                 rate-limit.ts, request-meta.ts (IP, user-agent), request-logger.ts
    │   ├── ws/upgrade-router.ts  MỘT listener 'upgrade' phân phối WebSocket theo đường dẫn
    │   ├── filters/error.filter.ts  đổi HttpError thành JSON, lỗi lạ thành 500
    │   └── health/               GET /api/health
    ├── shared/                   "nhân dùng chung": kiểu, lỗi, validate, crypto, giờ, event bus
    │   ├── errors/http-error.ts  class HttpError(status, code, detail?, extra?) + notFound()/forbidden()
    │   ├── validation/validate.ts requireString/Int/Enum/Email…, parseIdParam, parseLimit
    │   ├── crypto.ts             hmacHex, safeEqualHex (so sánh thời gian hằng), sha256Hex, newUuid, randomToken
    │   ├── time.ts               ONLINE_WINDOW_SECONDS = 90, isOnline, homeLocalParts (giờ theo múi giờ nhà)
    │   ├── events/               event-bus.ts + event-payloads.ts
    │   ├── privacy.ts            che dữ liệu nhạy cảm
    │   └── module.ts             interface AppModule
    ├── infrastructure/           kết nối ra ngoài
    │   ├── database/             pool.ts (pg Pool, ép UTC), db.ts (helper), migrate.ts, like-pattern.ts
    │   ├── mqtt/broker.ts        connectBroker(tên) — kết nối mTLS tới broker
    │   └── storage/              SnapshotStore (port) + LocalDiskSnapshotStore (adapter lưu ảnh ra đĩa)
    ├── modules/<tên>/            17 module nghiệp vụ (mục 5)
    ├── seed/                     demo-seed.ts (tài khoản demo khi dev), legacy-demo-cleanup.ts
    └── scripts/                  seed.ts, register-hardware.ts, rotate-secrets.ts, export-behavior.ts
```

Luật tầng (L1 của `check:arch`): `config` không import gì; `shared` chỉ import `shared`; `infrastructure` → `config`,
`shared`; `core` → `config`, `shared`, `infrastructure`; `modules` → mọi tầng trên + `index.ts` của module khác. Không ai
được import `app.module.ts`. Nhờ vậy phần lõi (`shared`, `core`) không bao giờ "biết" nghiệp vụ.

## 3. Khởi động (`main.ts`)

```ts
import "./config/env"; // nạp .env và kiểm biến bắt buộc – PHẢI là import đầu tiên
...
async function main(): Promise<void> {
  const migrated = await runMigrations();
  if (migrated) {
    try { await runDemoSeed(); } catch (err) { console.error("[seed] demo seed failed:", ...); }
  } else {
    console.warn("[startup] migrations incomplete – demo seed skipped");
  }

  const server: Server = app.listen(PORT, () => {
    const upgrades = createUpgradeRouter(server);
    safeStart("wsHub", () => attachWsHub(server, app, upgrades));             // /api/mobile/ws
    safeStart("cameraLive", () => attachCameraLive(server, app, upgrades));   // camera trực tiếp
    for (const worker of listWorkers()) safeStart(worker.name, worker.start);
  });
}
```

Giải thích từng bước:

1. **`import "./config/env"` đứng đầu.** File này chạy ngay khi được import: đọc `.env`, kiểm `JWT_SECRET` ≥ 32 ký tự,
   production thì bắt buộc `DEVICE_SECRET_KEY` (64 ký tự hex)… thiếu là `process.exit(1)`. Đặt đầu để không module nào
   kịp đọc biến môi trường chưa kiểm. Nó cũng chuẩn hoá: `TRUST_PROXY` chỉ nhận số hop hoặc subnet (không nhận `true`,
   vì `true` cho phép bất kỳ ai giả `X-Forwarded-For` để né rate limit); `FRONTEND_URL` tách thành danh sách origin.
2. **Migration trước, rồi mới nhận request**, để request đầu tiên luôn thấy schema mới nhất. Migration lỗi thì server
   **vẫn chạy** (để còn xem log, health) nhưng bỏ seed.
3. **Mọi thứ nền chỉ chạy sau khi `listen` thành công**: WebSocket và worker (MQTT consumer, job định kỳ) bắt đầu ghi DB
   khi server đã sẵn sàng.
4. **`safeStart`** bọc `try/catch` từng bước: một worker lỗi (VD thiếu chứng chỉ MQTT) không làm sập cả server.
5. **Một listener `upgrade` duy nhất** (`core/ws/upgrade-router.ts`): Node chỉ nên có một nơi xử lý nâng cấp WebSocket;
   module đăng ký đường dẫn của mình (`/api/mobile/ws`, `/api/device/camera/live`, `/api/portal|mobile/cameras/:id/live`),
   đường lạ bị huỷ ngay.

## 4. Một request HTTP đi qua backend

```
nginx ─► helmet ─► cors ─► express.json ─► requestLogger ─► rate limit ─► /api router (app.module.ts)
            │        │          │                                              │
            │        │          └ giới hạn thân 10 KB (riêng /api/service/agent 32 KB)
            │        └ chỉ origin trong FRONTEND_URL, credentials: true
            └ header bảo mật (HSTS, X-Content-Type-Options, X-Frame-Options…)
                                                                               ├─ guard của kênh (cookie / Bearer / token dịch vụ)
                                                                               ├─ controller: parse + validate input
                                                                               ├─ handler: nghiệp vụ, kiểm quyền, transaction
                                                                               └─ repository: SQL
        lỗi ở bất kỳ đâu ─────────────────────────────────────────────────────► error filter → JSON {error, detail?}
```

**Xử lý lỗi** — code nghiệp vụ không bao giờ tự viết `res.status(...).json(...)` cho lỗi, chỉ ném:

```ts
if (device.status === "blocked") throw new HttpError(409, "DEVICE_BLOCKED", "Device is blocked");
```

`core/filters/error.filter.ts` bắt mọi lỗi: `HttpError` → `{ "error": "DEVICE_BLOCKED", "detail": "Device is blocked" }`
với status tương ứng; lỗi không lường trước → 500 `INTERNAL_ERROR` + ghi audit `UNHANDLED_ERROR` (không lộ stack trace
ra ngoài). Express 5 tự chuyển lỗi của hàm `async` vào filter nên controller không cần `try/catch`. Client (web/mobile)
đổi `error` thành câu tiếng Việt — backend chỉ trả mã ổn định.

**Validate input** — `shared/validation/validate.ts`: `requireString(body, "name", {max: 60})`, `requireInt`,
`requireEnum`, `parseIdParam(req.params.id)` (id rác → **404** thay vì 400, để không phân biệt được "id sai dạng" với
"id không tồn tại"). Thiếu trường → 400 `MISSING_FIELDS`; sai → 400 `INVALID_INPUT`.

**Rate limit** — `core/http/rate-limit.ts` dùng `express-rate-limit` theo IP cho đăng nhập (20–30 lần/cửa sổ), đăng ký,
đường thiết bị (lỗi xác thực camera 20 lần/15 phút → 429)… Sau nginx, `app.set("trust proxy", env.trustProxy)` với
`TRUST_PROXY=1` để `req.ip` là IP thật của client; không đặt thì mọi người dùng chung IP của nginx và bị khoá cùng lúc.

## 5. Hệ thống module

### 5.1 Interface `AppModule`

Thay vì NestJS (`@Module`, decorator, DI container), dự án tự định nghĩa một interface nhỏ ở `shared/module.ts`:

```ts
export interface AppModule {
  name: string;
  api?: (router: Router) => void;        // chỉ route legacy
  device?: (router: Router) => void;     // /api/device/**     — HMAC, không phiên
  dashboard?: (router: Router) => void;  // /api/dashboard/**  — đã qua requireDashboard
  service?: (router: Router) => void;    // /api/service/**    — đã qua requireServiceToken
  customer?: (router: Router, channel: CustomerChannel) => void; // /api/portal/** VÀ /api/mobile/**
  workers?: readonly ModuleWorker[];     // việc nền: { name, start }
}
```

Mỗi module khai báo "tôi có route gì ở kênh nào, tôi có worker nào". Ví dụ `control.module.ts` (rút gọn):

```ts
customer(router, channel) {
  router.post("/devices/:deviceId/commands", sendDeviceCommandController(channel));
},
dashboard(router) {
  router.post("/gateways/:id/restart", sendGatewayCommandController("restart"));
},
workers: [commandAckListener, behaviorRecorder],
```

`app.module.ts` duyệt `APP_MODULES` và gắn vào đúng kênh **sau guard của kênh đó**:

```ts
const dashboard = Router();
dashboard.use("/auth", createDashboardAuthRouter());          // đăng nhập: TRƯỚC guard
dashboard.use(requireDashboard("admin", "operator"));        // guard của kênh
for (const mod of APP_MODULES) mod.dashboard?.(dashboard);   // route của các module
api.use("/dashboard", dashboard);

api.use("/portal", requirePortalUser, buildCustomerRouter("web"));
api.use("/mobile", requireMobileUser, buildCustomerRouter("mobile"));
```

Hệ quả quan trọng:

- **Module không thể quên gắn guard** — route khai báo trong `dashboard()` mặc nhiên đã được bảo vệ.
- **Web khách hàng và Mobile dùng chung code**: `customer(router, channel)` được gọi hai lần. Một tính năng khách hàng
  viết một lần, chạy ở cả `/api/portal/...` (cookie) lẫn `/api/mobile/...` (Bearer); `channel` chỉ dùng khi cần khác
  biệt (VD ghi audit theo kênh).
- Module **không được** `router.use(middleware)` không kèm đường dẫn trên router của kênh (sẽ áp lên route của module khác).

### 5.2 Bên trong một module — ví dụ `control`

```
modules/control/
├── index.ts                         cửa ra duy nhất: controlModule, sendDeviceCommand, publishSessionCommand, kiểu…
├── control.module.ts                bảng route + worker
├── control.facade.ts                hàm module khác được gọi
├── domain/
│   ├── pending-acks.ts              sổ "lệnh đang chờ ack" trong RAM
│   ├── command-topics.ts            dựng topic MQTT
│   ├── behavior-derive.ts           suy ra hành vi người dùng để ghi user_behavior_logs
│   └── simulated-command.ts         xử lý thiết bị mô phỏng (is_simulated)
├── infrastructure/
│   ├── command-mqtt.client.ts       kết nối MQTT "iot-backend-commands", publishJson()
│   ├── device-command.repository.ts SQL bảng device_commands
│   └── behavior-log.repository.ts   SQL bảng user_behavior_logs
└── features/
    ├── send-device-command/         .controller.ts (HTTP) + .handler.ts (nghiệp vụ)
    ├── command-ack/                 .consumer.ts (subscribe MQTT) + .handler.ts
    ├── send-gateway-command/, publish-ota-command/, publish-session-command/
    └── record-behavior/             .job.ts nghe sự kiện appliance_changed
```

Quy ước tên file: `controller` chỉ đọc request + gọi handler + trả response; `handler` chứa nghiệp vụ (không biết
Express); `repository` chứa SQL trên bảng của module; `read-model` chứa SQL chỉ-đọc JOIN bảng module khác;
`consumer` nhận MQTT; `job` là timer hoặc listener của event bus.

### 5.3 Luật phụ thuộc (`npm run check:arch`) và lý do

| Mã | Luật | Vì sao |
|---|---|---|
| L2 | Module khác chỉ import qua `index.ts` | `index.ts` là "hợp đồng công khai"; đổi bên trong không ảnh hưởng module khác |
| L3 | Feature không import feature khác; `domain/`, `infrastructure/` không import `features/` | Mỗi ca sử dụng độc lập; logic chung phải đưa xuống `domain/` |
| T1 | Chỉ module chủ được INSERT/UPDATE/DELETE bảng của mình | Một bảng chỉ có một nơi ghi → dễ tìm lỗi, giữ được bất biến (VD `devices.last_ctr` chỉ do devices ghi) |
| T2 | JOIN bảng module khác chỉ trong `*.read-model.ts` | Phụ thuộc dữ liệu chéo được gom về một chỗ, dễ thấy |
| T3 | Không import hằng `*_SQL` của module khác | Không chép SQL vòng qua ranh giới |
| C1 | Giá trị import từ module khác chỉ dùng trong thân hàm | Cho phép vòng import (homes ↔ devices) mà không gặp `undefined` lúc nạp module CommonJS |

Bảng nào thuộc module nào được khai trong `TABLE_OWNERS` của `tools/check-architecture.mjs`; thêm bảng mới mà không
khai là script báo lỗi. Module khác muốn ghi bảng của bạn thì gọi facade, và facade nhận tham số `db?: Queryable` để
chạy **trong transaction của người gọi** (bất biến 9).

## 6. Xác thực người dùng

### 6.1 Ba loại token

| Loại (`typ`) | Dùng cho | Hạn | Lưu ở đâu phía client | Khoá ký |
|---|---|---|---|---|
| `dashboard` | Admin/Operator | 8 giờ | Cookie HttpOnly `sh_admin` / `sh_operator` | `JWT_SECRET` |
| `portal` | Khách hàng trên web | 7 ngày | Cookie HttpOnly `sh_user` | `JWT_SECRET` |
| `access` | App Mobile | 15 phút | `flutter_secure_storage` | `MOBILE_JWT_SECRET` (mặc định dẫn xuất từ `JWT_SECRET`) |
| refresh token | App Mobile | 30 ngày | `flutter_secure_storage`; DB chỉ lưu **SHA-256** của token | — (chuỗi ngẫu nhiên 32 byte) |

Ký token (`identity/domain/session-tokens.ts`):

```ts
jwt.sign({ role: user.role, typ, tv: Number(user.token_version) }, secretFor(typ), {
  algorithm: "HS256",
  subject: String(user.id),
  expiresIn: SESSION_TTL_SECONDS[typ],
});
```

- `typ` ngăn dùng nhầm loại: token `portal` đưa vào kênh `dashboard` bị từ chối dù chữ ký đúng.
- `tv` (**token version**) là chìa khoá để **thu hồi phiên** dù JWT là stateless: mỗi user có cột `users.token_version`.
  Đổi mật khẩu, bị khoá, đăng xuất mọi nơi → tăng `token_version` → mọi token cũ có `tv` lệch bị từ chối ngay.
- Thuật toán ghim `HS256` khi verify — chặn tấn công đổi `alg`.

### 6.2 Guard nạp lại người dùng ở **mỗi** request

`identity/guards/auth.guards.ts`:

```ts
export const requirePortalUser: RequestHandler = async (req, _res, next) => {
  checkPortalHeader(req, ["user"]);                              // chống CSRF (6.5)
  const token = readCookie(req, SESSION_COOKIE.user);
  if (!token) throw new HttpError(401, "NO_TOKEN");
  const verified = verifySessionToken(token, "portal");          // chữ ký + hạn + typ
  const user = await loadSessionUser(verified.userId, verified.role, verified.tokenVersion);
  if (user.role !== "user") throw new HttpError(403, "USE_DASHBOARD", ...);
  req.auth = toAuthContext(user, "portal");
  next();
};
```

`loadSessionUser` đọc lại user từ DB: không còn tồn tại, role đã đổi, hoặc `token_version` lệch → 401 `INVALID_TOKEN`;
đang bị khoá → 403 `ACCOUNT_LOCKED`. Tốn thêm một truy vấn mỗi request nhưng đổi lại **khoá tài khoản có hiệu lực ngay**,
không phải chờ token hết hạn.

Sau guard, handler đọc người dùng bằng `getAuth(req)` → `AuthContext { userId, role, customerId, username, email,
displayName, channel, userTag }`. Không ai dùng `(req as any).user`.

Kênh cũng chặn **nhầm vai trò**: khách hàng cầm phiên dashboard → 403 `USE_MOBILE_APP`; nhân viên vào portal/mobile →
403 `USE_DASHBOARD`. Web dùng mã này để hướng dẫn "hãy dùng cổng X".

### 6.3 Đăng nhập (`identity/features/login/login.handler.ts`)

Ba chi tiết chống dò tài khoản:

1. **Luôn chạy bcrypt** kể cả khi không có user — so với một hash giả hợp lệ (`DUMMY_HASH`, cost 12). Nếu bỏ qua bcrypt
   khi không có user, phản hồi nhanh hơn hẳn → kẻ tấn công đo thời gian biết email nào có tài khoản.
2. **Kiểm mật khẩu trước khi tiết lộ trạng thái khoá/vai trò**: người không biết mật khẩu luôn chỉ thấy 401
   `INVALID_CREDENTIALS`, không biết tài khoản bị khoá hay là nhân viên.
3. **Audit không chứa định danh người gõ** khi sai (có thể là mật khẩu gõ nhầm vào ô email).

Đăng nhập khách nhận email **hoặc** mã người dùng (`user_tag`, VD `dat#4821`). Đăng nhập Dashboard kiểm thêm role khớp
cổng (`admin` đăng nhập cổng Operator → 403 `WRONG_PORTAL`). Operator đăng nhập → gửi thông báo cho Admin.

### 6.4 Refresh token xoay vòng (Mobile)

```mermaid
sequenceDiagram
  participant App
  participant BE as Backend
  participant DB
  App->>BE: POST /api/mobile/auth/refresh {refresh_token: R1}
  BE->>DB: SELECT ... WHERE token_hash = sha256(R1) FOR UPDATE
  alt R1 hợp lệ
    BE->>DB: INSERT refresh R2 (cùng family_id), đánh dấu R1 rotated → R2
    BE-->>App: access mới + R2
  else R1 đã bị thu hồi (bị dùng lại)
    BE->>DB: thu hồi CẢ family_id
    BE-->>App: 401 REFRESH_TOKEN_REUSED + audit critical
  end
```

Mỗi lần refresh, token cũ bị thu hồi và trỏ sang token mới (`replaced_by_id`); mọi token sinh ra từ một lần đăng nhập
chung một `family_id`. Nếu ai đó dùng lại token **đã bị thu hồi**, nghĩa là token đã bị đánh cắp (kẻ trộm và chủ thật
cùng cầm một token) → backend thu hồi **cả họ**, cả hai bên phải đăng nhập lại. Chi tiết code: quyết định nằm **trong**
transaction nhưng `throw` **sau** commit — nếu ném lỗi trong transaction thì việc thu hồi cả họ cũng bị rollback.

Vì vậy client phải refresh **đơn luồng** (single-flight): hai request song song cùng refresh một token sẽ bị coi là dùng
lại. App Mobile có `_refreshing` dùng chung một Future cho mọi lời gọi ([MOBILE.md §4](MOBILE.md#4-mạng-api-client-token-và-xử-lý-lỗi)).

### 6.5 Chống CSRF trên kênh cookie

Hai lớp:

1. Cookie `sameSite: "strict"`, `httpOnly`, `secure` (production) — trình duyệt không gửi cookie khi request xuất phát
   từ trang khác.
2. Request ghi (POST/PUT/PATCH/DELETE) **bắt buộc** header `X-Portal` đúng kênh (`checkPortalHeader`). Form HTML hay
   thẻ `<img>` của trang lạ không gắn được header tuỳ biến. Thiếu → 403 `CSRF_CHECK_FAILED`.

Header `X-Portal` còn dùng để **chọn cookie**: 3 app dev chạy chung `localhost` khác cổng nên trình duyệt gửi kèm cả
`sh_admin` lẫn `sh_operator`; backend đọc đúng cookie theo `X-Portal`.

### 6.6 Kênh dịch vụ `/api/service` và "thay mặt người dùng"

AI Agent không có tài khoản. Mỗi lời gọi mang **hai** danh tính:

- `Authorization: Bearer <SERVICE_API_TOKEN>` — chứng minh "đây là dịch vụ agent" (`core/auth/service-token.ts`, so
  thời gian hằng; token trống → kênh tắt, 503).
- Credential của **chính người đang chat**: header `Cookie: sh_user=...` (web) hoặc `X-User-Authorization: Bearer ...`
  (mobile). `requireActingUser` xác thực người này y như guard của portal/mobile.

Kết quả: agent chỉ làm được đúng những gì người dùng đó tự làm được; không có "siêu quyền". nginx trả 404 cho mọi
`/api/service` từ bên ngoài (regex không phân biệt hoa thường, vì Express định tuyến không phân biệt hoa thường).

## 7. Phân quyền trong nhà (RBAC tầng 2)

### 7.1 Ma trận quyền (`homes/domain/permissions.ts`)

| Quyền | OWNER | CONTROLLER | VIEWER | GUEST |
|---|:-:|:-:|:-:|:-:|
| `view` — xem nhà, phòng, thiết bị, số đo, thông báo | ✓ | ✓ | ✓ | ✓ (chỉ thiết bị được cấp) |
| `control_device` — điều khiển | ✓ | ✓ | | ✓ (chỉ thiết bị được cấp) |
| `rename` — đổi tên nhà/phòng/thiết bị | ✓ | ✓ | | |
| `view_automation` | ✓ | ✓ | ✓ | |
| `create_automation` | ✓ | ✓ | | |
| `manage_any_rule` — sửa rule của người khác | ✓ | | | |
| `manage_members` — mời/đổi vai trò/xoá | ✓ | | | |
| `leave` — rời nhà | | ✓ | ✓ | ✓ |

GUEST bắt buộc có hạn ≤ 30 ngày và danh sách thiết bị (`member_device_access`). CONTROLLER chỉ sửa được rule do chính
mình tạo (`canEditRule`). Client (web/mobile) có bản sao ma trận này chỉ để **ẩn nút**; backend mới là nơi cưỡng chế.

### 7.2 Một hàm kiểm cho mọi endpoint thiết bị

```ts
export async function requireDeviceAccess(auth, deviceId, permission?) {
  const device = await getDeviceRow(deviceId);
  if (!device || device.home_id === null || device.device_type === "gateway") throw notFound("Device not found");
  const access = await requireHomeMember(auth, device.home_id, permission);
  if (!canViewDevice(access, device.id)) throw notFound("Device not found");   // GUEST không được cấp thiết bị này
  return { device, access };
}
```

- **404 khi không thuộc quyền** (bất biến 6): người lạ đoán id thiết bị/nhà không phân biệt được "không tồn tại" với
  "của người khác" → không dò được hệ thống có bao nhiêu nhà, id nào hợp lệ (chống IDOR).
- **403 khi đúng thành viên nhưng thiếu quyền**: VIEWER bấm điều khiển → 403, vì với họ nhà đó "tồn tại" rồi.
- GUEST xem thiết bị ngoài danh sách → **404**, không phải 403 (không lộ thiết bị đó có tồn tại).
- Nhà `suspended` vẫn đọc được, mọi thao tác ghi → 409 `HOME_SUSPENDED` (`assertHomeWritable`).
- Mọi đường điều khiển (bấm tay, lịch hẹn, automation, Trợ lý AI) đều đi qua hàm này → không có đường vòng.

**Operator** không tự động thấy nhà của khách: nhà đã có chủ cần Admin cấp quyền (`operator_home_access`, kiểm bằng
`requireOperatorHomeAccess`, `loadStaffScope`).

### 7.3 Claim nhà an toàn khi tranh chấp (`homes/domain/activation.ts`)

Khách nhập mã kích hoạt (hoặc quét QR) để thành chủ nhà. Nếu hai người nhập cùng một mã cùng lúc, chỉ một người được
thắng. `assignOwner` chạy trong một transaction:

1. `SELECT ... FOR UPDATE` dòng nhà → mọi claim khác của cùng nhà phải xếp hàng.
2. `UPDATE activation_tokens SET used_at = ... WHERE used_at IS NULL AND revoked_at IS NULL` → 0 dòng bị ảnh hưởng nghĩa
   là mã đã dùng/thu hồi → 409.
3. `UPDATE smart_homes SET status='active' ... WHERE status='unclaimed'` → 0 dòng → 409.
4. Thu hồi các mã còn lại, `INSERT` thành viên OWNER.

Kỹ thuật "UPDATE có điều kiện rồi kiểm số dòng" được dùng khắp nơi trong backend để giành quyền nguyên tử mà không cần
khoá phức tạp (bộ đếm chống phát lại, automation, lịch hẹn cũng vậy).

## 8. Nhận dữ liệu thiết bị (ingest)

### 8.1 Gói số đo v2 trông thế nào

Gateway publish lên `gateway/gw-s3-demo-01/data`:

```json
{
  "v": 2,
  "gateway_id": "gw-s3-demo-01",
  "gw_timestamp": 1763600000,
  "gateway_ip": "192.168.1.50",
  "gw_hmac": "<64 hex>",
  "sensor_payload": {
    "sensor_id": "node-living-01",
    "sn_timestamp": 1763599998,
    "sn_ctr": 1763599998123,
    "sn_hmac": "<64 hex>",
    "data_raw": "{\"temperature\":28.4,\"humidity\":61.0}"
  }
}
```

`data_raw` là **chuỗi** JSON nguyên văn Node đã ký — không phải object. Nếu Gateway hay backend parse rồi stringify lại,
thứ tự khoá hoặc cách viết số có thể đổi (`61.0` → `61`) làm sai chữ ký. Backend băm đúng chuỗi đó rồi mới parse.

### 8.2 Luồng xử lý

```mermaid
sequenceDiagram
  participant GW as Gateway
  participant MQ as Broker
  participant C as ingest-mqtt.consumer
  participant A as ingest-auth.ts
  participant DB
  GW->>MQ: publish gateway/gw-01/data (mTLS, CN=gw-01)
  MQ->>MQ: ACL: gw-01 chỉ được ghi gateway/gw-01/data
  MQ->>C: message (kết nối iot-backend-data)
  C->>A: authenticateTelemetry(body, {source:"mqtt", topicGatewayUid:"gw-01"})
  A->>DB: lấy secret gateway, secret node (giải mã AES-GCM)
  A->>A: kiểm 2 chữ ký + loại thiết bị + quan hệ
  A->>DB: UPDATE devices SET last_ctr=? WHERE id=? AND last_ctr < ?
  A-->>C: ok / rejection
  C->>DB: kiểm status active → INSERT sensor_data
  C->>C: onTelemetryIngested → eventBus "telemetry", "device_state"
  C->>DB: cập nhật last_seen gateway + node, audit DATA_RECV
```

### 8.3 Tám bước kiểm của `authenticateTelemetry`

| # | Kiểm | Sai thì | Audit |
|---|---|---|---|
| 1 | Envelope đúng dạng (`telemetry-envelope.ts`): kiểu từng trường, UID không chứa `\|`, hex 64 ký tự | 400 | — |
| 2 | MQTT: `gateway_id` trong payload = gateway trên topic | 401 `GATEWAY_AUTH_FAIL` `TOPIC_MISMATCH` | `GATEWAY_AUTH_FAIL` |
| 3 | Gói v1 cũ khi `DEVICE_HMAC_V1=false` | 401 `PROTOCOL_V1_DISABLED` | chỉ cảnh báo log 1 lần/10 phút/gateway |
| 4 | Chữ ký gateway `v2\|gw\|...` (± 300 s) | 401 `GATEWAY_AUTH_FAIL` | `GATEWAY_AUTH_FAIL` hoặc `REPLAY_ATTACK` (quá hạn) |
| 5 | Chữ ký node `v2\|sn\|...` (± 300 s) | 401 `SENSOR_AUTH_FAIL` | tương tự |
| 6 | `gateway_id` đúng là gateway, `sensor_id` đúng là sensor; node thuộc **chính** gateway này | 403 `INVALID_DEVICE_TYPE` / `SENSOR_GATEWAY_MISMATCH` | `PRIVILEGE_ESCALATION` / `SENSOR_GATEWAY_MISMATCH` |
| 7 | `data_raw` là JSON object, không có ký tự NUL (PostgreSQL JSONB không nhận) | 400 `MISSING_PAYLOAD_DATA` | — |
| 8 | `sn_ctr` ≤ giờ hiện tại + 1 ngày và **lớn hơn** `last_ctr` | 401 `SENSOR_AUTH_FAIL` `REPLAYED` | `REPLAY_ATTACK` |

Hai chuỗi ký (`devices/domain/signature-v2.ts`, hàm thuần):

```
Node:    HMAC(secret node,    "v2|sn|<sensor_id>|<sn_timestamp>|<sn_ctr>|<sha256_hex(data_raw)>")
Gateway: HMAC(secret gateway, "v2|gw|<gateway_id>|<gw_timestamp>|<gateway_ip>|<sensor_id>|<sn_ctr>|<sn_hmac>")
```

- Node ký phủ **nội dung** (qua sha256) và bộ đếm → sửa một ký tự số đo là sai chữ ký.
- Gateway ký phủ **chữ ký của Node** → Gateway "bảo lãnh" đúng gói đó, không ghép được chữ ký gateway hợp lệ với số đo khác.
- Tiền tố `v2|sn|`, `v2|gw|` **tách miền**: chữ ký của loại gói này không bao giờ dùng được cho loại gói khác.
- Mọi trường đã được kiểm không chứa `|` → chuỗi ký không nhập nhằng (không thể dịch ranh giới giữa hai trường).
- So chữ ký bằng `safeEqualHex` (thời gian hằng, `crypto.timingSafeEqual`) → không dò được chữ ký từng byte qua thời gian.
- **Gateway không có secret Node** → Gateway bị chiếm vẫn không giả được số đo; backend kiểm hai lớp độc lập.

### 8.4 Chống phát lại bằng bộ đếm

Cửa sổ ±300 s một mình không đủ: kẻ nghe lén có thể gửi lại nguyên gói trong 5 phút. Mỗi gói mang `sn_ctr` tăng ngặt
(firmware đặt ≈ unix ms, xem [FIRMWARE.md §6](FIRMWARE.md#6-bộ-đếm-chống-phát-lại-sm_counter)). Backend giành bộ đếm bằng
**một câu UPDATE có điều kiện** (`devices/infrastructure/device.repository.ts`):

```ts
const result = await runSql(
  "UPDATE devices SET last_ctr = ? WHERE id = ? AND (last_ctr IS NULL OR last_ctr < ?)",
  [ctr, deviceDbId, ctr], db);
return result.affectedRows === 1;
```

PostgreSQL thực thi UPDATE nguyên tử theo dòng: hai bản sao của cùng một gói đến đồng thời thì chỉ một bản cập nhật
được (`affectedRows = 1`), bản kia thấy `last_ctr` đã bằng → 0 dòng → `REPLAYED`. Không cần khoá ở tầng ứng dụng.

Chặn trên "≤ giờ + 1 ngày" tồn tại để một lần chạy thử nhầm với `ctr` khổng lồ không đẩy `last_ctr` lên trời rồi khoá
thiết bị thật vĩnh viễn.

### 8.5 Khi nào thì khoá thiết bị

`devices/domain/auth-failure.ts`: sai chữ ký **5 lần** → `devices.status = blocked` (Admin mở lại ở console, reset
`fail_count`). Nhưng chỉ đếm lỗi **quy được trách nhiệm**:

```ts
function countsTowardBlock(result, attributable) {
  return attributable && result.error === "HMAC_MISMATCH";   // attributable = (source === "mqtt")
}
```

- Qua MQTT người gửi đã qua mTLS + ACL, chỉ có thể là chính gateway đó → chữ ký sai là gateway có vấn đề → đếm.
- Qua HTTP `/api/device/data` ai cũng POST được → kẻ tấn công có thể cố tình gửi rác để khoá thiết bị nhà người khác
  (tấn công từ chối dịch vụ) → **không đếm**, chỉ audit, để rate limit theo IP xử lý.
- Gateway A (hợp lệ) gửi `sensor_id` của node nhà B kèm chữ ký rác → **không** đếm vào node nhà B (tách tenant).
- Lệch giờ, gói phát lại, giao thức v1 bị tắt không bao giờ làm khoá thiết bị.

Đường HTTP và MQTT gọi **cùng một hàm** `authenticateTelemetry` (bất biến 4) — chỉ khác tham số `source`.

### 8.6 Sau khi xác thực

`ingest-mqtt.handler.ts` đọc lại trạng thái (có thể vừa bị khoá trên Dashboard) → `INSERT sensor_data` →
`onTelemetryIngested` (phát `telemetry` + `device_state` lên bus; gọi **trước** khi cập nhật `last_seen` vì cần
`last_seen` cũ để biết thiết bị vừa online trở lại) → cập nhật `last_seen` + IP → audit `DATA_RECV` (có cắt tỉa để
bảng audit không phình). Số đo cũ hơn `TELEMETRY_RETENTION_DAYS` (mặc định 8) bị xoá mỗi giờ; nhiệt độ/độ ẩm được gộp theo
giờ vào `telemetry_history` để giữ lâu dài và làm dữ liệu khí hậu cho AI.

### 8.7 Các luồng thiết bị khác

**Heartbeat** (`devices/features/gateway-heartbeat/`): gateway gửi mỗi 30 s lên `home/<h>/gateway/<gw>/heartbeat`
`{"v":2, ts, ctr, hmac, body_raw}`, ký `v2|hb|<gw>|<ts>|<ctr>|<sha256(body_raw)>`. Backend kiểm chữ ký, giành `ctr` trên
dòng gateway, `home_id` trên topic phải đúng nhà của gateway, rồi đánh dấu gateway và các node trong `nodes[]` là online.
Thiết bị không có heartbeat/số đo trong 90 s → `presence-monitor` (15 s/lần) đánh dấu offline.

**Phát hiện nhân bản gateway** (`devices/domain/gateway-clone-detector.ts`): nếu hai board dùng chung chứng chỉ + secret,
backend thấy uptime lùi xen kẽ, IP nhảy qua lại, hoặc nhiều heartbeat đúng chữ ký nhưng `ctr` bị phát lại → cảnh báo
`GATEWAY_DUPLICATE_SUSPECTED` (tối đa 1 lần/giờ). Chỉ là **nghi ngờ** (khởi động lại liên tục cũng giống) nên mức warning.

**Ảnh camera** (`camera/features/ingest-snapshot/`): `POST /api/device/camera/snapshot` thân là JPEG ≤ 200 KB, header
`X-Gateway-Id`, `X-Device-Id`, `X-Timestamp`, `X-Trigger`, `X-Command-Id`, `X-Signature` =
`HMAC(secret gw, "<gw>:<ts>:<cam>:<trigger>:<command_id>:<sha256 ảnh>")`. Xác thực dùng chung với uplink camera trực tiếp
(`camera/domain/gateway-auth.ts`): kiểm "rẻ" trước (gateway tồn tại → ts ±300 s → đúng loại, active → camera thuộc gateway),
chữ ký sau. Đường này **không khoá** gateway khi sai (không có danh tính transport như MQTT), thay bằng giới hạn lỗi theo
IP: 20 lỗi / 15 phút → 429. Ảnh lưu ra đĩa qua `SnapshotStore`, metadata vào `camera_snapshots`, phát `camera_snapshot`
lên bus; xoá sau 7 ngày, trần 500 ảnh/camera.

**Sự kiện chuyển động** (`camera/features/camera-event/`): MQTT `…/device/<cam>/camera/event`, ký `v2|evt|...` → thông
báo `CAMERA_MOTION` cho thành viên nhà, chống lặp 60 s/camera.

### 8.8 Kết nối MQTT của backend (`infrastructure/mqtt/broker.ts`)

```ts
return mqtt.connect(`mqtts://${host}:${port}`, {
  ca, cert, key,              // CA nội bộ + chứng chỉ client của RIÊNG kết nối này
  rejectUnauthorized: true,   // luôn kiểm chứng chỉ broker (bất biến 3)
  clientId: clientName,       // = CN chứng chỉ; broker cũng ép client id = CN
  clean: true, reconnectPeriod: 5000,
});
```

Có **4 kết nối**, mỗi kết nối một chứng chỉ và đúng quyền nó cần (`infra/mosquitto/acl`):

| Kết nối | Quyền | Dùng bởi |
|---|---|---|
| `iot-backend-data` | đọc `gateway/+/data` | telemetry ingest |
| `iot-backend-heartbeat` | đọc `home/+/gateway/+/heartbeat` | devices heartbeat |
| `iot-backend-camera` | đọc `…/camera/event` | camera event |
| `iot-backend-commands` | đọc `…/command/ack`; ghi `…/command`, `…/ota/command` | control |

Lộ khoá của kết nối đọc số đo không gửi được lệnh. Tên kết nối bị kiểm bằng regex `^iot-backend-[a-z]+$` trước khi
ghép đường dẫn file (chống path traversal).

## 9. Gửi lệnh xuống thiết bị

### 9.1 Toàn cảnh

```mermaid
sequenceDiagram
  participant U as Web/Mobile
  participant H as send-device-command
  participant P as pending-acks (RAM)
  participant MQ as Broker
  participant GW as Gateway
  participant N as Node
  participant K as command-ack
  U->>H: POST /devices/42/commands {action:"turn_on"}
  H->>H: requireDeviceAccess(control_device), kiểm relay/online/không khoá
  H->>H: INSERT device_commands (pending)
  H->>P: registerPending(command_id, signer, 5 s)
  H->>MQ: publish home/3/gateway/gw-01/device/lamp-01/command {command_id, action, ts, hmac}
  MQ->>GW: (ACL: gw-01 đọc topic của mình)
  GW->>GW: kiểm HMAC + ts ±300 s + command_id chưa thấy
  GW->>N: ESP-NOW CMD
  N-->>GW: CMD_ACK {status, power}
  GW->>MQ: …/command/ack {"v":2, command_id, status, power, ts, hmac}
  MQ->>K: message
  K->>P: findPendingAck(command_id) + kiểm topic + chữ ký
  P-->>H: resolve({kind:"ack", status:"ok", power:true})
  H->>H: UPDATE power_state, device_commands=acked, user_behavior_logs, audit, bus device_state
  H-->>U: 200 {command, device}
```

### 9.2 Sổ "ack đang chờ" (`control/domain/pending-acks.ts`)

HTTP là đồng bộ (client chờ kết quả) nhưng MQTT là bất đồng bộ (ack đến trên một kết nối khác, lúc khác). Cầu nối là một
`Map<command_id, PendingAck>` trong RAM:

```ts
const timer = setTimeout(() => { pendingAcks.delete(id); settle({ kind: "timeout", errorCode: "ACK_TIMEOUT" }); }, timeoutMs);
pendingAcks.set(id, { ...entry, resolve: (outcome) => { clearTimeout(timer); pendingAcks.delete(id); settle(outcome); } });
```

- **Đăng ký trước khi publish**: nếu publish trước, ack có thể về nhanh tới mức chưa có ai chờ → mất.
- Hết 5 s (lệnh học mã IR 15 s vì người dùng phải bấm remote) → `timeout` → HTTP 504 `TIMEOUT`.
- Mỗi mục giữ **bộ ký** của gateway để kiểm chữ ký ack, xoá ngay khi xong.
- Ack hợp lệ đầu tiên xoá mục → ack bị phát lại không còn gì để resolve. Vì vậy ack không cần bộ đếm.

### 9.3 Kiểm ack (`control/features/command-ack/command-ack.handler.ts`)

Ack bị bỏ im lặng nếu: topic sai dạng · không phải `"v":2` (trừ khi bật v1) · `command_id` không có trong sổ (lạ hoặc
đến muộn) · **topic không khớp** đúng nhà/gateway/thiết bị của lệnh đã gửi (chặn thiết bị khác mạo danh `command_id`) ·
`ts` ngoài ±300 s · chữ ký `v2|ack|<gw>|<device_uid>|<command_id>|<status>|<power>|<ts>` sai (audit 1 lần/lệnh, không đếm
khoá).

### 9.4 Lệnh và chuỗi ký

```ts
const payload = {
  command_id: commandUuid,          // UUID v4, dùng một lần
  action,                           // turn_on | turn_off | set_temp_24 | set_pos_50 | learn_t24 | learn_off
  ts,
  hmac: signer.sign(`${commandUuid}:${device.device_id}:${action}:${ts}`),
};
```

Chuỗi ký lệnh vẫn ở dạng cũ (không có tiền tố `v2|`) — ghi rõ trong bất biến 5 là ngoại lệ có chủ đích. Gateway chống
phát lại bằng ts ±300 s + nhớ 16 `command_id` gần nhất.

`sendDeviceCommand` là **cửa duy nhất** gửi lệnh: người dùng bấm, automation engine, lịch hẹn và Trợ lý AI đều gọi nó.
Nó kiểm (theo thứ tự): là relay · `set_temp`/`learn_*` chỉ cho điều hoà, `set_pos` chỉ cho rèm · không bị khoá · nhà
không tạm ngưng · online (thấy trong 90 s). Quyền người dùng **không** kiểm ở đây — người gọi phải gọi
`requireDeviceAccess(..., "control_device")` trước.

Thành công: trong một transaction cập nhật `power_state` (+ `ac_setpoint`, `curtain_pos` tuỳ lệnh), `device_commands =
acked`; ngoài transaction ghi `user_behavior_logs` (kèm khí hậu phòng lúc đó — dữ liệu học thói quen), audit
`DEVICE_COMMAND`, phát `device_state`. Lệnh học mã IR không đổi trạng thái, chỉ bật bit ô đã học trong `ac_codes`.

Thiết bị `is_simulated = 1` (đèn/quạt/rèm mô phỏng khi chưa có phần cứng) đi đường `control/domain/simulated-command.ts`,
không qua MQTT.

## 10. Bảo vệ secret thiết bị

### 10.1 Mã hoá khi lưu (`devices/domain/secret-box.ts`)

Cột `devices.secret_key` lưu:

```
enc1:<base64url(iv 12 byte)>.<base64url(bản mã)>.<base64url(tag 16 byte)>
```

- AES-256-GCM, khoá `DEVICE_SECRET_KEY` (32 byte, nằm ngoài DB, trong biến môi trường).
- **AAD = `"device-secret|<device_id>"`**: bản mã gắn với đúng thiết bị — chép bản mã của gateway A sang dòng của
  thiết bị B thì giải mã thất bại (tag sai).
- Dữ liệu cũ dạng rõ vẫn đọc được; worker `seal-secrets` (10 phút/lần) mã hoá dần các dòng đó khi đã có khoá.
- Lộ bản sao DB mà không có biến môi trường → không có secret. **Mất khoá = mọi thiết bị phải đăng ký lại.**

### 10.2 Secret không bao giờ rời module devices dưới dạng giá trị

`secret_key` chỉ được SELECT trong `devices/infrastructure/device-secret.repository.ts`. Module khác cần ký/kiểm thì nhận
một **closure**:

```ts
export async function getGatewaySigner(gatewayDbId: number): Promise<GatewaySigner | null> {
  const secret = await loadGatewaySecret(gatewayDbId);
  if (!secret) return null;
  return {
    sign: (message) => hmacHex(secret, message),
    verify: (message, hmac) => safeEqualHex(hmacHex(secret, message), hmac),
  };
}
```

Module `control` gửi lệnh mà không bao giờ cầm được chuỗi secret — không thể vô tình log hay trả nó ra (bất biến 1, 2).
Secret chỉ trả **một lần** trong response tạo thiết bị (trang Đăng ký Gateway / `npm run hw:register`).

## 11. Event bus — phản ứng chéo module

`shared/events/event-bus.ts` là một `EventEmitter` có kiểu. Dùng khi một việc xảy ra cần **nhiều** module phản ứng mà
không muốn module gây ra sự việc phải biết hết các module đó.

| Sự kiện | Ai phát | Ai nghe |
|---|---|---|
| `telemetry` | telemetry ingest, simulator | automation engine (luật ngưỡng), realtime (Mobile) |
| `device_state` | control (sau ack), heartbeat, presence monitor, telemetry | realtime |
| `appliance_changed` | `devices/domain/appliance-sync.ts` (thấy tải đổi qua telemetry — VD bấm tại chỗ trên Node) | control/record-behavior → ghi `user_behavior_logs` |
| `notification` | notifications/notify.service | realtime (đẩy đúng user) |
| `home_changed` | homes (thành viên, phòng, claim…) | realtime (client tải lại) |
| `camera_snapshot` | camera ingest | realtime (Mobile làm mới ảnh) |

Listener lỗi được bọc lại, không làm hỏng bên phát. Còn việc **cần kết quả ngay** (kiểm quyền, ghi audit) thì gọi đồng
bộ qua facade, không qua bus.

## 12. WebSocket: realtime Mobile và camera trực tiếp

### 12.1 `/api/mobile/ws` (`realtime/features/mobile-ws/mobile-ws.gateway.ts`)

```
App ── mở ws://.../api/mobile/ws
App ── khung đầu tiên (≤ 10 s): {"type":"auth","token":"<access token>"}
Server ── {"type":"auth_ok","user_id":7,"home_ids":[3]}
Server ── {"type":"device_state",...} {"type":"telemetry",...} {"type":"notification",...} {"type":"camera_snapshot",...} {"type":"home_changed",...}
Server ── ping mỗi 30 s; không pong sau 1 chu kỳ → ngắt
Server ── access token hết hạn giữa chừng → đóng mã 4401 (app refresh rồi nối lại)
```

- Token đi trong **khung đầu tiên**, không trong URL (URL hay bị proxy ghi log).
- Sự kiện được **lọc theo từng kết nối**: chỉ nhà mà user là thành viên; GUEST chỉ thấy thiết bị được cấp;
  `notification` chỉ tới đúng `user_id`. Danh sách nhà làm mới mỗi 60 s và khi có `home_changed`.
- Có giới hạn số kết nối chưa xác thực theo IP và số kết nối theo user.

### 12.2 Camera trực tiếp (`camera/features/live-relay/`)

Backend làm **trạm chuyển tiếp** khung JPEG, chỉ trong RAM, không ghi đĩa:

1. Người xem đầu tiên mở `/api/portal/cameras/:id/live` (cookie, có kiểm Origin chống CSWSH) hoặc
   `/api/mobile/cameras/:id/live` (khung `auth` đầu tiên) → tạo phiên (`session_id` UUID) + publish MQTT `live_start`.
2. Gateway mở WebSocket TLS `/api/device/camera/live` (header ký HMAC) và đẩy khung.
3. Backend chuyển nguyên vẹn mỗi khung cho mọi người xem; người xem chậm (bộ đệm > 256 KB) thì **bỏ khung** — luôn ưu tiên
   khung mới nhất thay vì xếp hàng gây trễ.
4. Sau 10 s chưa có uplink → gửi lại `live_start`; 20 s → báo `camera_unavailable`, đóng 4408.
5. Người xem cuối rời → chờ 10 s → `live_stop`. Uplink rớt → người xem thấy `reconnecting`, chờ 15 s.
6. Một ticker 1 s duy nhất lo mọi mốc thời gian + ping + kiểm lại quyền người xem mỗi 30 s (bị gỡ khỏi nhà giữa chừng thì
   bị ngắt), thay vì mỗi phiên một đống `setTimeout`.

## 13. Tự động hoá: automation, hẹn giờ, gợi ý thói quen

Ba cơ chế khác nhau, đều thực thi qua `sendDeviceCommand`:

| | Automation (`automation`) | Hẹn giờ (`schedules`) | Gợi ý thói quen (`recommendations`) |
|---|---|---|---|
| Là gì | Quy tắc lặp: theo giờ + thứ trong tuần, hoặc theo ngưỡng cảm biến | Một lần: "lúc 20:00" / "sau 30 phút", tối đa 7 ngày | Hệ thống phát hiện thói quen rồi **đề xuất** tạo quy tắc |
| Worker | 30 s (luật giờ) + nghe bus `telemetry` (luật ngưỡng) | 5 s | 6 giờ/lần |
| Bảng | `automation_rules`, `automation_history` | `scheduled_actions` | `recommendation_history`, `user_feedback` |

**Automation engine** (`automation/features/run-automation-engine/`): luật ngưỡng đánh giá theo **cạnh** (điều kiện chuyển
từ sai sang đúng, lưu `last_condition_state`), cooldown 60 s; luật giờ so HH:MM + thứ theo **múi giờ của nhà**. "Giành
quyền chạy" là một UPDATE có điều kiện → hai số đo đến cùng lúc chỉ kích hoạt luật một lần; luật giờ tối đa một lần mỗi
phút dù mỗi phút có 2 tick.

**Thực thi một lịch hẹn** (`schedules/domain/execute-schedule.ts`) — dùng chung cho worker và cho Trợ lý AI:

| Tình huống | Kết quả |
|---|---|
| Đến hạn quá 5 phút (backend đã tắt qua giờ) | `missed` — **không chạy bù**, báo người tạo |
| Thiết bị đã xoá / không còn thuộc nhà | `failed NO_DEVICE` |
| Người tạo mất quyền (bị gỡ khỏi nhà, khoá, GUEST hết hạn) | `cancelled ACCESS_REVOKED` — kiểm lại bằng chính `requireDeviceAccess` |
| Thiết bị đã ở trạng thái đích | `skipped ALREADY_IN_STATE` |
| Còn lại | gọi `sendDeviceCommand` → `done` / `failed` |

Không giữ transaction trong lúc chờ ack thiết bị (5 s) — giữ lâu sẽ khoá dòng, nghẽn DB. Trần 50 lịch đang chờ mỗi nhà.

**Gợi ý thói quen** (`recommendations/domain/habit-pattern.ts`) — thống kê, không phải mô hình học máy (đủ yêu cầu "gợi ý
giải thích được"):

1. Lấy `user_behavior_logs` 7 ngày gần nhất, chỉ thao tác **do người** (nguồn mobile/manual; bỏ automation và AI để gợi
   ý không tự nuôi chính nó).
2. Với mỗi cặp (thiết bị, hành động), tìm mốc phút `t` sao cho có thao tác trong ±15 phút quanh `t` ở **≥ 5 ngày khác nhau**
   (giờ địa phương).
3. Giờ gợi ý = trung vị các phút khớp, làm tròn 5 phút (tính độ lệch có dấu nên đúng cả khi thói quen vắt qua nửa đêm).
4. Bỏ nếu đã có gợi ý/quy tắc tương tự (±15 phút), bị từ chối trong 30 ngày, hoặc nhà đã nhận gợi ý trong 24 giờ.

Job **chỉ** ghi gợi ý `pending` + thông báo; không có đường nào từ đây tới `sendDeviceCommand` (bất biến 8). Người dùng
chấp nhận thì mới tạo `automation_rule`.

## 14. Module `agent` — luật quyết định của Trợ lý AI

Dịch vụ Python ([AGENT.md](AGENT.md)) gửi lên `POST /api/service/agent/homes/:homeId/requests`:

```json
{
  "input_kind": "voice",
  "utterance": "tắt đèn phòng khách lúc 10 giờ tối",
  "summary": "Tắt đèn phòng khách lúc 22:00",
  "steps": [{ "device_id": 42, "action": "turn_off", "temperature": null, "position": null,
              "when": {"at": "22:00", "day_offset": null}, "reason": "Theo yêu cầu",
              "evidence_span": "tắt đèn phòng khách lúc 10 giờ tối" }]
}
```

`create-agent-request.handler.ts`:

1. `requireHomeMember` (404 nếu không thuộc nhà) → nạp thiết bị của nhà **một lần**.
2. `evaluateSteps` (`domain/step-rules.ts`) phân loại từng bước:
   - quyền: `checkDeviceControl` = `requireDeviceAccess(control_device)` + thiết bị đúng nhà + nhà không tạm ngưng;
   - thao tác hợp loại thiết bị, giờ hợp lệ (30 s – 7 ngày);
   - **người dùng đã nói rõ chưa** (`isExplicitStep`, `domain/explicit-step.ts`) → rõ + không giờ: **chạy ngay**;
     rõ + có giờ: **tự hẹn giờ**; còn lại: **chờ xác nhận** (5 phút); bước sai: `rejected`.
3. Trong **một transaction**: ghi `agent_requests` (nếu có bước chờ) + `scheduled_actions` (origin `ai_agent`).
4. **Sau commit** mới chạy các bước "chạy ngay" (song song giữa thiết bị khác nhau, tuần tự trên cùng thiết bị) và chờ
   tối đa 6 s — vì agent gọi backend với timeout 10 s; quá thì trả trạng thái hiện tại, lệnh vẫn chạy tiếp ở nền.
5. Thông báo `AGENT_SCHEDULED` cho lịch tương lai, audit `AGENT_REQUEST_CREATED`. **Không lưu câu nói** vào DB/log.

**"Nói rõ" được kiểm từ câu gốc**, không tin LLM. Các luật chính trong `explicit-step.ts`:

| Mã | Luật | Ví dụ bị chặn → hỏi xác nhận |
|---|---|---|
| C1 | `evidence_span` phải là cụm từ nguyên vẹn có trong câu (sau chuẩn hoá chữ) | LLM bịa đoạn trích |
| C2 | Evidence nhắc đúng loại tải của bước | Bước "tắt quạt" mà evidence là "tắt đèn" |
| C3 | Động từ/giá trị đúng hướng | "tắt đèn và bật quạt" mà LLM đề xuất "tắt quạt" |
| C5 | Chỉ đúng **một** thiết bị cùng loại | Nhà có 2 đèn mà nói "bật đèn" |
| R1 | Câu điều kiện | "nếu trời tối thì bật đèn" |
| R2 | Câu hỏi / kể lại | "đèn đã bật chưa?" |
| R3 | Phủ định / quá khứ / ý định trước động từ | "đừng tắt đèn", "hôm qua tôi đã tắt quạt" |
| R4 | Bước chạy ngay nhưng câu có giờ/dấu hiệu hoãn; dấu hiệu lặp | "tối nay bật đèn" mà LLM để "now"; "mỗi tối bật đèn" |
| R5 | Bước có giờ phải khớp giá trị giờ đã nói; "8h" trần là mơ hồ | Nói "8 giờ tối" mà bước đặt 08:00 |

Luôn nghiêng về **hỏi xác nhận** khi không chắc. Xác nhận: `POST /api/portal|mobile/agent/requests/:id/confirm` mang
`request_hash` nguyên văn + danh sách bước chọn — chỉ người tạo được xác nhận, nội dung đổi thì hash lệch → từ chối.

## 15. Database

### 15.1 Helper truy vấn (`infrastructure/database/db.ts`)

```ts
const rows = await queryRows<DeviceRow>("SELECT * FROM devices WHERE home_id = ? AND status = ?", [homeId, "active"]);
const one  = await queryOne<HomeRow>("SELECT * FROM smart_homes WHERE id = ?", [id]);
const { insertId, affectedRows } = await runSql("INSERT INTO rooms (home_id, name) VALUES (?, ?) RETURNING id", [homeId, name]);
await withTransaction(async (conn) => { await a(conn); await b(conn); });   // lỗi → ROLLBACK
```

- Viết `?` (thói quen từ thời MySQL), `toPgPlaceholders` đổi sang `$1..$n` — có xử lý đúng `?` nằm trong chuỗi, comment,
  dollar-quote. **Luôn tham số hoá**, không nối chuỗi → không có SQL injection.
- Mọi hàm repository nhận `db: Queryable = pool` — truyền `conn` khi chạy trong transaction.
- Session PostgreSQL ép UTC (`pool.ts`); giờ địa phương chỉ tính khi hiển thị/đặt lịch theo `smart_homes.timezone`.
- `isDuplicateKeyError` (SQLSTATE 23505) để đổi trùng khoá thành 409.

### 15.2 Schema và migration

- `infra/postgres/migrations/001_schema.sql`: schema đầy đủ, chạy **một lần** khi volume Postgres còn trống
  (`infra/postgres/init/00_init.sh` tạo role ứng dụng không phải superuser rồi chạy schema bằng role đó — mọi bảng
  thuộc role ứng dụng, nên migration sau này có quyền DDL mà backend không cần quyền superuser).
- `infrastructure/database/migrate.ts`: mảng migration **chỉ thêm vào cuối**, mỗi entry một câu, bảng `_migrations`
  ghi entry đã chạy. Thay đổi schema phải thêm entry **và** sửa baseline cho khớp.

### 15.3 Bảng theo module

| Module | Bảng |
|---|---|
| identity | `users`, `customers`, `refresh_tokens` |
| homes | `smart_homes`, `rooms`, `smart_home_members`, `member_device_access`, `operator_home_access`, `activation_tokens`, `activation_logs` |
| devices | `devices`, `device_tokens` |
| telemetry | `sensor_data`, `telemetry_history` |
| camera | `camera_snapshots` (file ảnh trên đĩa) |
| control | `device_commands`, `user_behavior_logs` (+ view `v_behavior_training`) |
| automation | `automation_rules`, `automation_history` |
| schedules | `scheduled_actions` |
| recommendations | `recommendation_history`, `user_feedback` |
| notifications | `notifications` |
| ota | `firmware`, `ota_jobs`, `ota_history` |
| audit | `audit_log` |
| ai-usage | `ai_usage_logs`, `ai_model_prices`, `ai_usage_settings` |
| agent | `agent_requests` |

Mô hình dữ liệu: `customers` → `smart_homes` → `rooms` → `devices` (gateway, sensor/node, relay, camera — relay và camera
trỏ về gateway qua `gateway_device_id`) → `sensor_data`.

## 16. Audit và thông báo

- **Audit** (`modules/audit`, `logEvent({...})`): mọi sự kiện bảo mật (đăng nhập, sai chữ ký, phát lại, khoá thiết bị,
  lệnh, thay đổi quyền, lỗi không lường) ghi vào `audit_log` kèm IP, user agent, `details` JSON. `logEvent` che các khoá
  nhạy cảm trong `details`, nhưng quy ước là **không bao giờ đưa** password/token/secret vào (bất biến 2). Admin xem ở
  Log Center theo loại.
- **Thông báo** (`modules/notifications`): `notifyUser`, `notifyHomeMembers`, `notifyStaff` ghi `notifications` và phát
  `notification` lên bus. Văn bản tiếng Việt; `detail` của lỗi API bằng tiếng Anh (cho lập trình viên).

## 17. Script vận hành và kiểm tra

| Lệnh | Việc |
|---|---|
| `npm run dev` | `ts-node-dev` tự khởi động lại khi sửa code |
| `npm run build` / `npm start` | `tsc` → `node dist/main.js` |
| `npm run seed` | Tạo Admin từ `ADMIN_USERNAME`/`ADMIN_PASSWORD` (production: ≥ 12 ký tự, không dùng mật khẩu demo) |
| `npm run hw:register` | Đăng ký Gateway/Node/Camera thật từ `nvs_dev.csv`, in `home_id` để ghi vào NVS gateway |
| `npm run hw:rotate` | Xoay secret thiết bị |
| `npm run export:behavior` | Xuất dữ liệu hành vi ra CSV để huấn luyện AI |

Trong container production không có `tsc`: `docker compose -f compose.prod.yaml exec backend node dist/scripts/seed.js`.

```bash
npx tsc --noEmit       # kiểu
npm run check:arch     # luật phụ thuộc
npm test               # node:test — 74 test đơn vị: chữ ký v2, mã hoá secret, parse envelope, phát hiện nhân bản, heartbeat…
```

Chưa có test tích hợp với DB; luồng thật kiểm bằng `tests/security/*.sh` khi stack đang chạy.

## 18. Câu hỏi dễ gặp khi bảo vệ

| Câu hỏi | Trả lời ngắn | Chỉ vào code |
|---|---|---|
| Gói số đo bị bắt lại rồi gửi lại thì sao? | Bộ đếm tăng ngặt, giành bằng UPDATE có điều kiện | `device.repository.ts` `claimDeviceCounter` |
| Gateway bị chiếm có giả được số đo không? | Không, chữ ký Node dùng secret mà Gateway không có | `signature-v2.ts` |
| Gateway A ghi vào topic của Gateway B? | Broker chặn bằng ACL theo CN chứng chỉ; backend còn so `gateway_id` với topic | `infra/mosquitto/acl`, `ingest-auth.ts` bước 2 |
| Spam chữ ký sai để khoá thiết bị người khác? | Chỉ lỗi qua MQTT (đã mTLS) mới tính khoá | `ingest-auth.ts` `countsTowardBlock` |
| Lộ DB có lộ secret thiết bị? | Không, AES-256-GCM, khoá ngoài DB, AAD gắn thiết bị | `secret-box.ts` |
| Đổi id để xem nhà người khác? | 404 — không phân biệt "không có" với "không phải của bạn" | `device-access.ts`, `access-policy.ts` |
| Khoá tài khoản có hiệu lực ngay không? | Có, guard nạp lại user + `token_version` mỗi request | `auth.guards.ts`, `session.service.ts` |
| Refresh token bị đánh cắp? | Xoay vòng; dùng lại token cũ → thu hồi cả họ | `refresh-session.handler.ts` |
| Dò email bằng thời gian phản hồi đăng nhập? | Luôn chạy bcrypt với hash giả | `login.handler.ts` `DUMMY_HASH` |
| AI có tự bật thiết bị khi nói mơ hồ? | Không, luật tất định kiểm câu gốc, còn lại chờ xác nhận | `agent/domain/explicit-step.ts`, `step-rules.ts` |
| Hai người claim cùng một mã? | `FOR UPDATE` + UPDATE có điều kiện trong 1 transaction | `homes/domain/activation.ts` |
| Vì sao không dùng NestJS/ORM? | Ít phép thuật, SQL rõ ràng dễ chứng minh an toàn; ranh giới module kiểm bằng script | `shared/module.ts`, `check-architecture.mjs` |
