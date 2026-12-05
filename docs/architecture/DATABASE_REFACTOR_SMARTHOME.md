
# DATABASE_REFACTOR_SMARTHOME.md — Kiến trúc Database

> **Phạm vi.** Schema PostgreSQL 16 **đang chạy** (đọc lại `infra/postgres/migrations/001_schema.sql`,
> `infra/postgres/init/00_init.sh`, `backend/src/infrastructure/database/*`, `backend/tools/check-architecture.mjs` ngày
> 2026-11-24) và phần thiết kế đích **chưa làm** — ghi "**Chưa làm**" tại chỗ, gom ở §15. DDL nguồn sự thật:
> `001_schema.sql` (baseline) + mảng `migrations` trong `backend/src/infrastructure/database/migrate.ts` (runtime).
>
> **Đọc kèm.** Module sở hữu từng bảng và luật truy cập: [Backend](BACKEND_REFACTOR_SMARTHOME.md) §5–6 · quy tắc thay đổi
> schema: skill `database` (`.claude/skills/database/SKILL.md`) · giải thích code truy vấn: [docs/code/BACKEND.md](../code/BACKEND.md) §15.
>
> **Lịch sử.** Bản 2026-10 của file này review schema Prototype (MySQL 8, 5 bảng) và thiết kế đích ~45 bảng theo 11 domain.
> 2026-10-27 chuyển sang PostgreSQL 16 (dữ liệu cũ không chuyển). Từ đó schema lớn dần theo tính năng tới **30 bảng + 1 view**;
> mô hình đích "tách bảng danh mục / secret / trạng thái / log" phần lớn **chưa làm** — giữ lại ở §7 dưới nhãn "Đích".

---

## MỤC LỤC

0. [Tóm tắt](#0-tóm-tắt)
1. [Hiện trạng database](#1-hiện-trạng-database)
2. [Đối chiếu 18 vấn đề của schema Prototype](#2-đối-chiếu-18-vấn-đề-của-schema-prototype)
3. [Nguyên tắc thiết kế](#3-nguyên-tắc-thiết-kế)
4. [Mô hình phân cấp](#4-mô-hình-phân-cấp)
5. [ERD](#5-erd)
6. [Quy ước đặt tên](#6-quy-ước-đặt-tên)
7. [Chi tiết từng bảng](#7-chi-tiết-từng-bảng)
8. [Cô lập dữ liệu theo nhà (multi-tenant)](#8-cô-lập-dữ-liệu-theo-nhà-multi-tenant)
9. [Index](#9-index)
10. [Partition](#10-partition)
11. [Giữ và dọn dữ liệu (retention)](#11-giữ-và-dọn-dữ-liệu-retention)
12. [Bảo mật dữ liệu](#12-bảo-mật-dữ-liệu)
13. [Luồng dữ liệu](#13-luồng-dữ-liệu)
14. [Migration](#14-migration)
15. [Việc còn lại](#15-việc-còn-lại)

---

## 0. TÓM TẮT

| Khía cạnh | Hiện trạng |
|---|---|
| Hệ quản trị | PostgreSQL 16 (container `postgres`, cổng host dev 5433), extension `unaccent`, session ép UTC |
| Truy cập | Driver `pg`, SQL viết tay (không ORM), placeholder `?` tự đổi sang `$n`, pool `max: 10` |
| Quy mô schema | **30 bảng + 1 view** (`v_behavior_training`) + bảng hệ thống `_migrations`; mỗi bảng có đúng **một module chủ** (`TABLE_OWNERS`) |
| Thay đổi schema | Baseline `001_schema.sql` (chạy 1 lần khi volume trống) + **55 entry** runtime migration append-only (mỗi entry 1 câu SQL) — hai nơi luôn khớp |
| Quyền DB | Backend chạy bằng **role ứng dụng không phải superuser**, sở hữu database (để chạy DDL của migration); PUBLIC bị thu quyền kết nối |
| Mô hình thiết bị | **Một bảng `devices`** cho gateway, node, tải, camera — phân biệt bằng `device_type` (danh tính ký), `category` (vai trò), `appliance` (loại tải) |
| Số đo | `sensor_data` (JSONB nguyên văn Node đã ký, giữ 8 ngày) + `telemetry_history` (nhiệt độ/độ ẩm tổng hợp theo giờ, giữ lâu) |
| Dữ liệu AI | `user_behavior_logs` (mỗi lần tải đổi trạng thái = 1 dòng, kèm nguồn + ngữ cảnh) + view huấn luyện + gợi ý/phản hồi + chi phí LLM |
| Bí mật | `devices.secret_key` lưu bản mã AES-256-GCM (`enc1:`); mã kích hoạt, refresh token chỉ lưu SHA-256; mật khẩu bcrypt |
| Chưa làm | Bảng danh mục (`*_types`, `roles/permissions`), tách `gateways`/`device_status`/`device_secret`, log tách bảng, partition, event store, feature store, scene |

---

## 1. HIỆN TRẠNG DATABASE

### 1.1. Hạ tầng

| Thành phần | Hiện thực | File |
|---|---|---|
| Container | Image PostgreSQL 16, volume `pg_data`; dev publish `127.0.0.1:5433` | `compose.yaml`, `compose.prod.yaml` |
| Khởi tạo | `00_init.sh` (chạy khi volume trống): tạo role ứng dụng `LOGIN` không superuser/createdb/createrole, giao quyền sở hữu database, `REVOKE ALL … FROM PUBLIC`, rồi chạy `001_schema.sql` **bằng role ứng dụng** (mọi bảng thuộc role đó). Mật khẩu đi qua biến môi trường, câu `CREATE ROLE` không vào log (`log_min_error_statement = panic`) | `infra/postgres/init/00_init.sh` |
| Múi giờ | Pool mở mọi kết nối với `options: -c TimeZone=UTC`; mọi cột thời gian là `TIMESTAMPTZ`; giờ địa phương chỉ tính khi hiển thị/đặt lịch theo `smart_homes.timezone` | `backend/src/infrastructure/database/pool.ts` |
| Tìm kiếm tiếng Việt | `CREATE EXTENSION unaccent` (trusted, role owner tạo được); SQL `unaccent(col) ILIKE unaccent(?)` + escape `\ % _` | `like-pattern.ts`, `logs.read-model.ts` |
| `updated_at` tự động | Hàm `set_updated_at()` + trigger `trg_<bảng>_updated_at` trên `smart_homes`, `rooms`, `devices`, `automation_rules`, `ai_model_prices` | `001_schema.sql` |

### 1.2. Bảng theo module chủ

| Module chủ | Bảng | Số bảng |
|---|---|:-:|
| `identity` | `users`, `customers`, `refresh_tokens` | 3 |
| `homes` | `smart_homes`, `rooms`, `smart_home_members`, `operator_home_access`, `activation_tokens`, `activation_logs` | 6 |
| `devices` | `devices`, `device_tokens` | 2 |
| `telemetry` | `sensor_data`, `telemetry_history` | 2 |
| `camera` | `camera_snapshots` | 1 |
| `control` | `device_commands`, `user_behavior_logs` (+ view `v_behavior_training`) | 2 |
| `automation` | `automation_rules`, `automation_history` | 2 |
| `schedules` | `scheduled_actions` | 1 |
| `agent` | `agent_requests` | 1 |
| `recommendations` | `recommendation_history`, `user_feedback` | 2 |
| `notifications` | `notifications` | 1 |
| `ota` | `firmware`, `ota_jobs`, `ota_history` | 3 |
| `audit` | `audit_log` | 1 |
| `ai-usage` | `ai_usage_logs`, `ai_model_prices`, `ai_usage_settings` | 3 |
| | **Tổng** | **30** |

Luật (kiểm bằng `npm run check:arch`): chỉ module chủ được `INSERT/UPDATE/DELETE` (T1); module khác cần ghi thì gọi facade
nhận `db?: Queryable` để chạy trong transaction của người gọi; `FROM/JOIN` bảng module khác chỉ nằm trong `*.read-model.ts`
(T2). Bảng mới mà thiếu chủ trong `TABLE_OWNERS` → script báo lỗi. Ngoại lệ: `legacy`, `simulator`, `seed/`, `scripts/`.

### 1.3. Kiểu dữ liệu và quy ước PostgreSQL

| Nhu cầu | Cách làm trong schema |
|---|---|
| Khoá chính | `INT GENERATED BY DEFAULT AS IDENTITY`; `BIGINT` cho bảng tăng nhanh (log, số đo, lệnh, hành vi). `BY DEFAULT` để seed chèn được id tường minh |
| Giá trị liệt kê | `VARCHAR` + `CONSTRAINT ck_<bảng>_<cột> CHECK (… IN (…))` — thêm giá trị = migration đổi CHECK (đã làm 2 lần cho `source`) |
| Cờ | `BOOLEAN`, SQL so `= TRUE/FALSE` |
| Thời gian | `TIMESTAMPTZ`; `TIMESTAMPTZ(3)` (mili-giây) cho bảng sự kiện: `device_commands`, `user_behavior_logs`, `automation_history`, `activation_logs` |
| JSON | `JSONB` (`sensor_data.payload`, `audit_log.details`, `agent_requests.*_steps`, `recommendation_history.suggested_rule_config`) |
| Số thập phân | `NUMERIC(p,s)` — driver `pg` trả **chuỗi**, backend tự ép số |
| Không phân biệt hoa thường | unique index `LOWER(username)`, `LOWER(email)`; truy vấn `LOWER(col) = LOWER(?)` |
| Trùng khoá | SQLSTATE `23505` → `isDuplicateKeyError` → 409 |

### 1.4. Truy cập từ code (`backend/src/infrastructure/database/db.ts`)

```ts
const rows = await queryRows<DeviceRow>("SELECT * FROM devices WHERE home_id = ? AND status = ?", [homeId, "active"]);
const one  = await queryOne<HomeRow>("SELECT * FROM smart_homes WHERE id = ?", [id]);
const { insertId, affectedRows } = await runSql("INSERT INTO rooms (home_id, name, room_type) VALUES (?, ?, ?) RETURNING id", [...]);
await withTransaction(async (conn) => { await a(conn); await b(conn); });   // ném lỗi → ROLLBACK
```

- `toPgPlaceholders` đổi `?` → `$1..$n`, bỏ qua `?` trong chuỗi, comment, dollar-quote. **Luôn tham số hoá**.
- Mọi hàm repository nhận `db: Queryable = pool`; trong transaction truyền `conn` xuống (cả facade module khác) — bất biến 9.
- Helper khác: `placeholders(n)`, `toBool`, `toIso`, `toCount`, `isDuplicateKeyError`.
- Giành quyền nguyên tử bằng **UPDATE có điều kiện rồi kiểm số dòng**: `last_ctr` chống phát lại, claim mã kích hoạt,
  luật automation, lịch hẹn giờ.

### 1.5. Seed và dữ liệu khởi tạo

| Cách | Tạo gì | Khi nào |
|---|---|---|
| `backend/src/seed/demo-seed.ts` (marker `seed_demo_v3`) | **Chỉ tài khoản demo** (admin, operator, khách) — không nhà/thiết bị/số đo giả | Khởi động backend khi `SEED_DEMO_DATA` bật (mặc định khi không production) |
| `npm run seed` | Admin từ `ADMIN_USERNAME`/`ADMIN_PASSWORD` | Production |
| Trang **Đăng ký Gateway** (console) / `npm run hw:register` | Nhà + OWNER + phòng + gateway + node + 3 tải + camera thật (secret đã nạp NVS) | Khi gắn phần cứng thật |
| Migration `seed_ai_model_prices_2026_11` | Giá LLM mặc định cho tab AI Usage | Runtime migration |
| `POST /api/dashboard/smart-homes` | Nhà KIT (`KIT_A`/`KIT_B`) theo mẫu `homes/domain/kit-templates.ts` | Luồng thương mại |

`001_schema.sql` cố ý **không** seed tài khoản: mật khẩu cố định trong schema sẽ có mặt ở mọi DB mới, kể cả production.

### 1.6. Đánh giá

| Tiêu chí | Đạt | Hạn chế |
|---|---|---|
| Toàn vẹn | FK có `ON DELETE` chủ đích; CHECK có tên; unique cho mọi định danh nghiệp vụ | Không FK ở bảng log/lịch sử (có chủ đích, §8.3) |
| Cô lập theo nhà | Mọi bảng dữ liệu khách có `home_id` trực tiếp hoặc qua 1 FK | Cưỡng chế ở tầng ứng dụng, chưa có Row-Level Security |
| Hiệu năng | Index cho mọi FK và mọi mẫu truy vấn nóng (§9) | Chưa partition; `sensor_data` xoá bằng `DELETE` theo giờ |
| Mở rộng | Thêm cột/bảng bằng migration runtime không downtime | Danh mục là CHECK, thêm loại thiết bị/tải cần migration |
| Bảo mật | Role không superuser, secret mã hoá, hash 1 chiều | Role ứng dụng là owner → `UPDATE/DELETE` được `audit_log` (V-05) |
| AI-ready | Dữ liệu hành vi + khí hậu + nguồn + view huấn luyện | `is_holiday` luôn `false`; chưa event store/feature store |

---

## 2. ĐỐI CHIẾU 18 VẤN ĐỀ CỦA SCHEMA PROTOTYPE

| # | Vấn đề (schema MySQL 5 bảng, 2026-10) | Trạng thái | Hiện trạng |
|---|---|---|---|
| 1 | Không có Customer/Smart Home/Room | **Đã xử lý** | `customers`, `smart_homes`, `rooms`, `smart_home_members` (§7.1–7.3) |
| 2 | `device_type` ENUM gộp Gateway + Sensor | **Một phần** | Thêm `category` (5 loại) + `appliance` (3 loại tải) + `gateway_device_id`; vẫn một bảng, vẫn CHECK (chưa `device_types`) |
| 3 | `secret_key` dạng rõ | **Đã xử lý** | Bản mã `enc1:` AES-256-GCM (AAD gắn `device_id`), cột nới `VARCHAR(255)` (`widen_devices_secret_key`). Chưa tách bảng secret |
| 4 | `location` text tự do | **Đã xử lý** | `room_id` FK; `location` còn giữ (mô tả tự do) |
| 5 | `sensor_data.payload` JSON tự do | **Giữ có chủ đích** | Payload là **chuỗi Node đã ký** (phải giữ nguyên byte để kiểm chữ ký); chuẩn hoá theo chỉ số làm ở `telemetry_history` (`metric`) |
| 6 | Giới hạn 150 bản ghi/thiết bị bằng DELETE mỗi lần insert | **Đã xử lý** | Giữ theo **thời gian** (8 ngày, job 1 h) + rollup theo giờ. Riêng audit `DATA_RECV` còn cắt 150 dòng/thiết bị |
| 7 | Một `audit_log` gộp mọi mục đích | **Một phần** | Vẫn một bảng, thêm `category` (10) + `severity` + `home_id`; chưa tách bảng |
| 8 | `notifications.target_role` hard-code | **Đã xử lý** | `user_id` + `home_id` + `severity`; `target_role` chỉ dùng cho thông báo nhân viên |
| 9 | `device_tokens` là bảng chết | **Chưa** | Vẫn không module nào ghi/đọc (chỉ bị xoá dây chuyền khi xoá thiết bị) |
| 10 | Không có bảng danh mục | **Chưa** | Danh mục vẫn là CHECK + hằng TypeScript |
| 11 | Không có Provisioning/Activation | **Một phần** | `activation_tokens`, `activation_logs`; chưa `device_pairing`, `wifi_profiles` |
| 12 | Không có OTA | **Đã xử lý (dữ liệu)** | `firmware`, `ota_jobs`, `ota_history` (firmware chưa tải thật) |
| 13 | Không có Automation/Scene | **Một phần** | `automation_rules`, `automation_history`, `scheduled_actions`; chưa scene |
| 14 | Thiếu index cột lọc | **Đã xử lý** | Index mọi FK + mẫu truy vấn (§9) |
| 15 | Thời gian chỉ tới giây | **Đã xử lý** | `TIMESTAMPTZ(3)` cho bảng sự kiện |
| 16 | Không tách trạng thái sống khỏi đăng ký thiết bị | **Chưa** | `last_seen`, `power_state`, `last_ctr` vẫn trên `devices` |
| 17 | Không có Event Store/Behavior Log/Feature Store | **Một phần** | Có `user_behavior_logs` + view; chưa event store/feature store |
| 18 | Không phân biệt hành vi thủ công với tự động | **Đã xử lý** | `user_behavior_logs.source` (9 giá trị), `previous_state`/`new_state`, ngữ cảnh thời gian |

Tổng: 10 đã xử lý · 5 một phần · 2 chưa · 1 giữ có chủ đích.

---

## 3. NGUYÊN TẮC THIẾT KẾ

**Đang áp dụng:**

1. **Mọi bảng dữ liệu của khách có `home_id`** trực tiếp, hoặc qua đúng một FK (`automation_history` → rule → home). Đây là cột lọc của mọi truy vấn phía khách (§8).
2. **Một bảng một chủ** (module), ghi chéo qua facade trong transaction của người gọi.
3. **Bảng log/lịch sử không đặt FK tới người dùng/nhà** (`audit_log`, `activation_logs`, `ai_usage_logs`, phần lớn
   `user_behavior_logs`) để lịch sử sống sau khi xoá; bảng nghiệp vụ dùng FK + `ON DELETE CASCADE`/`SET NULL` có chủ đích.
4. **Bí mật không lưu dạng đọc được**: mã dùng một lần lưu hash (`code_hash`, `token_hash`); secret thiết bị cần giải mã để
   tính HMAC nên lưu bản mã có xác thực; mật khẩu bcrypt.
5. **Dữ liệu ký giữ nguyên byte**: `sensor_data.payload` là chuỗi JSON Node đã ký (kiểm không có NUL trước khi ghi JSONB).
6. **Theo thời gian, không theo số dòng**: dọn dữ liệu bằng job theo tuổi (`sensor_data` 8 ngày, ảnh 7 ngày + trần 500/camera).
7. **Không mất dữ liệu hành vi**: `user_behavior_logs`, `telemetry_history` không có job xoá.
8. **Baseline và migration runtime luôn khớp**; migration append-only, 1 câu/entry, idempotent.

**Đích (chưa làm):** danh mục mở rộng được thành bảng `*_types`; tách bảng theo tần suất ghi (`device_status`) và theo độ
nhạy cảm (`device_secret` với quyền SELECT riêng); log tách theo vòng đời; partition cho bảng thời gian.

---

## 4. MÔ HÌNH PHÂN CẤP

```mermaid
flowchart TD
  U["users (role user)"] --> C["customers (1-1)"]
  C -. "owner_user_id / members" .-> H["smart_homes"]
  H --> R["rooms"]
  H --> G["devices: gateway"]
  R --> N["devices: node (sensor)"]
  N --> L["devices: relay lamp / fan / ac"]
  G -. "gateway_device_id" .-> N
  G -. "gateway_device_id" .-> L
  R --> CAM["devices: camera"]
  N --> SD["sensor_data → telemetry_history"]
  L --> DC["device_commands → user_behavior_logs"]
```

| | Đang chạy | Đích (thiết kế 2026-10) |
|---|---|---|
| Chủ sở hữu | `smart_homes.owner_user_id` + thành viên OWNER | Giữ nguyên |
| Gateway | Dòng `devices` (`device_type = gateway`) | Bảng `gateways` + `gateway_secret` |
| Node / tải / camera | Dòng `devices` (`category` + `appliance`), trỏ gateway bằng `gateway_device_id`; tải của Node thật gắn node theo tiền tố UID `<node>-<appliance>` (nhà KIT tạo trên console dùng `node_uid` chung cho thiết bị cùng phòng) | `devices` + `device_types` |
| Kênh đo | Khoá trong JSON (`temperature`, `humidity`, `lamp`…) | `device_sensors` + `sensor_types` |
| Số đo | `sensor_data` (JSONB) + `telemetry_history` (theo chỉ số) | `telemetry` (1 dòng/giá trị, partition) + `telemetry_history` |

Ví dụ một nhà demo sau khi Đăng ký Gateway:

| `device_id` | `device_type` | `category` | `appliance` | Trỏ tới |
|---|---|---|---|---|
| `gw-s3-demo-01` | `gateway` | `gateway` | — | — |
| `node-living-01` | `sensor` | `sensor` | — | gateway |
| `node-living-01-lamp` · `-fan` · `-ac` | `sensor` | `relay` | `lamp` · `fan` · `ac` | gateway; thuộc node theo tiền tố UID `<node>-<appliance>` |
| `camera-01` | `sensor` | `camera` | — | gateway (phòng "Camera") |

---

## 5. ERD

### 5.1. Danh tính, nhà, quyền

```mermaid
erDiagram
  users ||--o| customers : "1-1 (role user)"
  users ||--o{ refresh_tokens : ""
  users ||--o{ smart_home_members : ""
  smart_homes ||--o{ smart_home_members : ""
  smart_homes ||--o{ rooms : ""
  smart_homes ||--o{ activation_tokens : ""
  users ||--o{ operator_home_access : "operator"
  smart_homes ||--o{ operator_home_access : ""
  users |o--o{ smart_homes : "owner_user_id"
```

### 5.2. Thiết bị, số đo, lệnh, camera

```mermaid
erDiagram
  smart_homes ||--o{ devices : "home_id (SET NULL)"
  rooms ||--o{ devices : "room_id (SET NULL)"
  devices ||--o{ devices : "gateway_device_id"
  devices ||--o{ sensor_data : "device_id, gateway_id"
  devices ||--o{ telemetry_history : ""
  devices ||--o{ device_commands : ""
  devices ||--o{ camera_snapshots : ""
  devices ||--o{ device_tokens : "(không dùng)"
  device_commands ||--o| user_behavior_logs : "device_command_id (không FK)"
```

### 5.3. Kích hoạt và OTA

```mermaid
erDiagram
  smart_homes ||--o{ activation_tokens : ""
  activation_tokens ||..o{ activation_logs : "activation_token_id (không FK)"
  firmware ||--o{ ota_jobs : ""
  ota_jobs ||--o{ ota_history : ""
  devices ||--o{ ota_history : ""
```

### 5.4. Tự động hoá, hẹn giờ, Trợ lý, thông báo, nhật ký

```mermaid
erDiagram
  smart_homes ||--o{ automation_rules : ""
  automation_rules ||--o{ automation_history : ""
  rooms |o--o{ automation_rules : "condition_room_id"
  devices |o--o{ automation_rules : "action_device_id"
  smart_homes ||--o{ scheduled_actions : ""
  devices |o--o{ scheduled_actions : ""
  device_commands |o--o{ scheduled_actions : "device_command_id"
  agent_requests |o--o{ scheduled_actions : "agent_request_id"
  smart_homes ||--o{ agent_requests : ""
  users |o--o{ notifications : "user_id"
  smart_homes |o--o{ notifications : "home_id"
  devices |o--o{ audit_log : "device_id (SET NULL)"
```

### 5.5. AI

```mermaid
erDiagram
  smart_homes ||--o{ user_behavior_logs : "smart_home_id"
  smart_homes ||--o{ recommendation_history : ""
  devices ||--o{ recommendation_history : ""
  recommendation_history ||--o{ user_feedback : ""
  recommendation_history |o..o| automation_rules : "created_rule_id / source_recommendation_id"
  ai_model_prices ||..o{ ai_usage_logs : "provider + model (không FK)"
```

---

## 6. QUY ƯỚC ĐẶT TÊN

Áp dụng cho mọi bảng/cột mới (skill `database` và reviewer kiểm theo bảng này).

| Hạng mục | Quy ước | Ví dụ trong schema | Ghi chú |
|---|---|---|---|
| Bảng | `snake_case`, **số nhiều**; bảng 1-1/trạng thái dùng số ít | `smart_homes`, `devices`, `scheduled_actions` | Ngoại lệ lịch sử: `audit_log`, `sensor_data` |
| Khoá chính | `id` | `id INT GENERATED BY DEFAULT AS IDENTITY` | `BIGINT` cho bảng tăng nhanh |
| Khoá ngoại (cột) | `<thực_thể>_id` | `home_id`, `room_id`, `gateway_device_id`, `device_command_id` | Riêng `user_behavior_logs.smart_home_id` (tên cũ) |
| Người làm | `created_by`, `<động_từ>_by` | `granted_by`, `revoked_by`, `uploaded_by`, `responded_by` | FK tới `users`, `ON DELETE SET NULL` |
| Thời gian | `created_at`, `updated_at`, `<sự_kiện>_at` | `claimed_at`, `expires_at`, `acked_at`, `run_at` | Luôn `TIMESTAMPTZ` |
| Boolean | Tiền tố `is_` | `is_read`, `is_enabled`, `is_simulated`, `is_stable` | Ngoại lệ lịch sử: `revoked` (`device_tokens`), `power_state` |
| Bí mật | Hậu tố `_hash` (hash 1 chiều) hoặc `_encrypted` (mã hoá) | `code_hash`, `token_hash`, `password_hash` | `devices.secret_key` là tên cũ (giá trị là bản mã `enc1:`); **không** tạo cột `secret_key` trần mới |
| CHECK | `ck_<bảng>_<cột>` | `ck_devices_category`, `ck_scheduled_actions_status` | Bắt buộc đặt tên để migration `DROP CONSTRAINT` được |
| UNIQUE | `uq_<bảng>_<cột>` | `uq_devices_device_id`, `uq_telemetry_history_bucket` | Index unique dạng biểu thức cũng theo tên này (`uq_users_email`) |
| FK (ràng buộc) | `fk_<bảng>_<thực_thể>` | `fk_devices_gateway`, `fk_scheduled_actions_agent_request` | `ON DELETE` luôn ghi rõ |
| Index | `idx_<bảng>_<cột>` | `idx_sensor_data_device_received`, `idx_audit_log_home_created` | Hai index cũ không theo mẫu: `idx_target_is_read`, `idx_created_at` (bảng `notifications`) |
| Trigger | `trg_<bảng>_updated_at` | `trg_devices_updated_at` | Hàm dùng chung `set_updated_at()` |
| Bảng log | Hậu tố `_logs` | `activation_logs`, `ai_usage_logs`, `user_behavior_logs` | `audit_log` là ngoại lệ lịch sử |
| Bảng danh mục (đích) | Hậu tố `_types` | `device_types`, `room_types` (chưa có) | Dùng khi tập giá trị mở rộng theo nghiệp vụ |
| Migration | `snake_case` mô tả hành động | `create_scheduled_actions_table`, `add_last_ctr_to_devices`, `drop_ck_device_commands_source_v1` | Một câu SQL mỗi entry |
| Giá trị mã | `UPPER_SNAKE` cho role/loại trong nhà, `lower_snake` cho trạng thái | `OWNER`, `INITIAL_CLAIM` · `scheduled`, `sensor_threshold` | Giữ như schema hiện có |

---

## 7. CHI TIẾT TỪNG BẢNG

> Mỗi bảng: mục đích · cột · ràng buộc/index · module ghi · ai đọc. Kiểu `TSTZ` = `TIMESTAMPTZ`. "**Đích**" = bảng thiết kế
> 2026-10 chưa tạo.

### 7.1. Domain: Danh tính (module `identity`)

#### `users`

Tài khoản đăng nhập của cả nhân viên và khách.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | INT identity | PK | |
| `username` | VARCHAR(64) | unique `LOWER()`, NULL | Nhân viên đăng nhập bằng username; khách NULL |
| `email` | VARCHAR(190) | unique `LOWER()`, NULL | Khách đăng nhập bằng email (hoặc `customers.user_tag`) |
| `full_name` | VARCHAR(128) | NULL | |
| `password_hash` | VARCHAR(255) | NOT NULL | bcrypt cost 12 |
| `role` | VARCHAR(16) | `ck_users_role`: `admin`/`operator`/`user`, mặc định `operator` | Role hệ thống — chọn kênh API |
| `status` | VARCHAR(16) | `active`/`locked` | `locked` → 403 ngay ở request kế tiếp |
| `last_login` | TSTZ | NULL | |
| `token_version` | INT | ≥ 0, mặc định 0 | Claim `tv` trong JWT; tăng để thu hồi mọi phiên |
| `created_at` | TSTZ | | |

#### `customers`

Hồ sơ khách hàng, 1-1 với `users` (`role = user`).

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `user_id` | INT | unique, FK `users` CASCADE | |
| `full_name` | VARCHAR(128) | NOT NULL | |
| `phone`, `address` | VARCHAR | NULL | |
| `user_tag` | VARCHAR(32) | unique | Mã người dùng `<slug>#<4 số>` (vd `dat#4821`) — đăng nhập thay email, Operator dùng để gán chủ nhà |

#### `refresh_tokens`

Refresh token của app Mobile (xoay vòng).

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `user_id` | INT | FK `users` CASCADE | |
| `token_hash` | CHAR(64) | unique | SHA-256 của token (token 32 byte ngẫu nhiên chỉ nằm ở client) |
| `family_id` | CHAR(36) | index | Mọi token sinh từ một lần đăng nhập; dùng lại token đã thu hồi → thu hồi cả họ |
| `expires_at` | TSTZ | | 30 ngày |
| `revoked_at`, `replaced_by_id` | | NULL | Chuỗi xoay vòng |
| `user_agent`, `ip_address` | | NULL | Thiết bị đăng nhập |

Dọn: worker `refreshTokenRetention` mỗi giờ xoá token hết hạn/đã thu hồi lâu.

**Đích (chưa làm):** `roles`, `permissions`, `role_permissions`, `user_roles` — ma trận quyền thành dữ liệu thay cho
`homes/domain/permissions.ts` + `users.role`. Hoãn vì 3 role hệ thống + 2 role trong nhà ổn định, quyền kiểm ở một chỗ.

### 7.2. Domain: Khách hàng & nhà (module `homes`)

#### `smart_homes`

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `name` | VARCHAR(128) | NOT NULL | |
| `package_code` | VARCHAR(16) | `KIT_A`/`KIT_B` | Gói thiết bị lúc tạo nhà |
| `address`, `expected_owner_name` | VARCHAR | NULL | Thông tin khi nhân viên tạo nhà chưa claim |
| `timezone` | VARCHAR(64) | mặc định `Asia/Ho_Chi_Minh` | Dùng cho luật giờ, hẹn giờ, ngữ cảnh hành vi |
| `status` | VARCHAR(16) | `unclaimed`/`active`/`suspended` | `suspended`: đọc được, mọi thao tác ghi → 409 |
| `owner_user_id` | INT | FK `users` SET NULL | Chủ nhà |
| `created_by`, `claimed_at`, `created_at`, `updated_at` | | | Trigger `updated_at` |

Index: `status`, `owner_user_id`, `created_by`.

#### `smart_home_members`

Thành viên và lời mời. Lời mời đang chờ: `user_id` NULL + `invite_email` có giá trị. Thành viên hiệu lực: `user_id` có
giá trị (không còn điều kiện hạn truy cập; đổi 2026-12-04: trước có 4 role + `expires_at` cho GUEST, nay chỉ `OWNER`/`MEMBER`).

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id` | INT | FK CASCADE | |
| `user_id` | INT | NULL, FK CASCADE; unique (`home_id`, `user_id`) | |
| `member_role` | VARCHAR(16) | CHECK `OWNER`/`MEMBER` | Role trong nhà (RBAC tầng 2) |
| `display_name` | VARCHAR(128) | NULL | Tên hiển thị trong nhà |
| `invite_email`, `invite_expires_at`, `invited_by` | | NULL | Lời mời theo email/mã người dùng |
| `accepted_at` | TSTZ | NULL | |

#### `member_device_access`

**Đã xoá 2026-12-04** (migration `drop_member_device_access`): trước là danh sách thiết bị GUEST được dùng; nay thành viên thấy mọi thiết bị của nhà.

#### `operator_home_access`

Grant cho Operator vào nhà đã claim. Hiệu lực: `revoked_at IS NULL AND expires_at > NOW()`.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `operator_user_id` | INT | FK CASCADE | |
| `home_id` | INT | FK CASCADE | |
| `reason` | VARCHAR(255) | NOT NULL | Lý do (bắt buộc) |
| `granted_by` | INT | FK CASCADE | Admin, hoặc chính Operator khi tự xin 1–24 h (CASCADE để xoá được Operator đó) |
| `expires_at` | TSTZ | NOT NULL | |
| `revoked_at`, `revoked_by` | | NULL | |

Index: (`operator_user_id`, `home_id`), `expires_at`, `home_id`, `granted_by`.

### 7.3. Domain: Không gian (module `homes`)

#### `rooms`

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id` | INT | FK CASCADE, index | |
| `name` | VARCHAR(64) | NOT NULL | Khách đổi tên được |
| `room_type` | VARCHAR(32) | NOT NULL (kiểm ở ứng dụng) | `living_room`, `bedroom`, `kitchen`, `bathroom`, `office`, `garage`, `garden`, `door`, `camera` |
| `sort_order` | SMALLINT | mặc định 0 | Thứ tự hiển thị |
| `created_at`, `updated_at` | | | Trigger `updated_at` |

**Đích (chưa làm):** `room_types` (danh mục có icon, tên tiếng Việt) thay cho chuỗi kiểm ở ứng dụng.

### 7.4. Domain: Hạ tầng gateway

Hiện **không có bảng riêng**: gateway là một dòng `devices` (`device_type = gateway`, `category = gateway`); thông tin
mạng nằm trên chính dòng đó (`last_ip`, `wifi_ssid`, `rssi`, `firmware_version`, `provision_status`). Chứng chỉ client MQTT
không lưu trong DB (cấp bằng `infra/pki/gen_mqtt_client.sh <gateway_id>`, CN = `gateway_id`).

**Đích (chưa làm):**

| Bảng | Mục đích | Vì sao chưa cần |
|---|---|---|
| `gateways` | Tách gateway khỏi `devices` (vòng đời, quan hệ nhà, cấu hình mạng) | Một bảng `devices` + `category` đủ cho 1 gateway/nhà; tách sẽ đổi mọi truy vấn ingest |
| `gateway_secret` | Secret gateway với quyền SELECT riêng ở tầng DB | Đã mã hoá AES-GCM + chỉ 1 repository SELECT (§12) |
| `gateway_activation` | Lịch sử thay gateway (replace) | Chưa có luồng thay gateway |
| `wifi_profiles` | Hồ sơ Wi-Fi đã mã hoá (cần đồng ý của khách) | Wi-Fi nạp thẳng NVS gateway, không qua cloud |

### 7.5. Domain: Thiết bị & lệnh

#### `devices` (module `devices`)

Một dòng = một thiết bị logic (gateway, node, tải, camera).

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `device_id` | VARCHAR(64) | unique | UID dùng trong chữ ký, topic MQTT, NVS (`gw-s3-demo-01`, `node-living-01-lamp`); không chứa `|` |
| `device_name` | VARCHAR(128) | NOT NULL | Tên hiển thị (khách đổi được) |
| `device_type` | VARCHAR(16) | `sensor`/`gateway` | Danh tính giao thức: ai ký gói |
| `category` | VARCHAR(16) | `gateway`/`sensor`/`relay`/`camera`/`door_contact`, index | Vai trò sản phẩm |
| `appliance` | VARCHAR(16) | `lamp`/`fan`/`ac` hoặc NULL | Loại tải của relay |
| `secret_key` | VARCHAR(255) | NOT NULL | Secret HMAC — bản mã `enc1:<iv>.<ciphertext>.<tag>` (AES-256-GCM, AAD `device-secret|<device_id>`) khi có `DEVICE_SECRET_KEY`; dòng cũ dạng rõ được worker `secretSealer` mã hoá dần. Chỉ `device-secret.repository.ts` SELECT |
| `status` | VARCHAR(16) | `inactive`/`active`/`blocked`, index | `blocked` sau 5 lần sai chữ ký quy được trách nhiệm |
| `fail_count` | SMALLINT | ≥ 0 | Đếm lỗi chữ ký; Admin mở khoá thì reset |
| `last_ctr` | BIGINT | NULL hoặc > 0 | Bộ đếm lớn nhất đã nhận (chống phát lại); heartbeat dùng dòng gateway |
| `last_seen`, `last_ip` | TSTZ, VARCHAR(45) | NULL | Online nếu `last_seen` trong 90 s |
| `home_id` | INT | FK `smart_homes` SET NULL | NULL = chưa gán nhà |
| `room_id` | INT | FK `rooms` SET NULL | |
| `gateway_device_id` | INT | FK `devices` SET NULL, index | Node/tải/camera trỏ về gateway |
| `node_uid` | VARCHAR(64) | NULL | Nhà KIT: các thiết bị logic cùng phòng chung một node |
| `power_state` | BOOLEAN | NULL | Trạng thái bật/tắt của tải |
| `ac_setpoint` | SMALLINT | 16–30 | Nhiệt độ đặt điều hoà IR |
| `ac_codes` | INTEGER | 0–65535 | Bitmask mã IR đã học: bit 0 = TẮT, bit (t − 15) = BẬT làm lạnh ở t °C |
| `firmware_version`, `rssi`, `wifi_ssid` | | NULL | Thông tin thiết bị (xem [Backend](BACKEND_REFACTOR_SMARTHOME.md) §15 về mức cập nhật) |
| `provision_status` | VARCHAR(16) | `pending`/`provisioned` | |
| `is_simulated`, `sim_online` | BOOLEAN | | Thiết bị ảo cho demo (`simulator`); chỉ đổi một chiều mô phỏng → thật |
| `location` | VARCHAR(255) | NULL | Mô tả tự do (di sản Prototype) |
| `created_by`, `created_at`, `updated_at` | | | Trigger `updated_at` ở mọi UPDATE |

Index: `status`, (`home_id`, `room_id`), `gateway_device_id`, `category`, `room_id`, `created_by`.

#### `device_tokens` (module `devices`)

`device_id` (FK CASCADE), `token_hash`, `expires_at`, `revoked`. **Không còn code nào ghi/đọc** (di sản Prototype) — ứng
viên xoá ở bước "contract" (§14.3).

#### `device_commands` (module `control`)

Sổ lệnh điều khiển (mọi lệnh tới thiết bị hoặc gateway).

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `device_id` | INT | FK CASCADE | Thiết bị đích (có thể là gateway: `restart`) |
| `home_id` | INT | NULL | Chép lúc tạo để lọc theo nhà |
| `issued_by` | INT | FK `users` SET NULL | NULL khi hệ thống phát |
| `source` | VARCHAR(16) | `user`/`automation`/`operator`/`schedule`/`ai_agent` | Ai/cơ chế nào ra lệnh |
| `channel` | VARCHAR(16) | `mobile`/`web`/`dashboard`/`system` | Qua kênh nào |
| `command` | VARCHAR(32) | NOT NULL | `turn_on`, `turn_off`, `set_temp_<16..30>`, `learn_t<16..30>`, `learn_off`, `restart`, `factory_reset` |
| `status` | VARCHAR(16) | `pending`/`sent`/`acked`/`failed`/`timeout` | `pending` (đã ghi) → `sent` (đã publish) → `acked` / `timeout` / `failed` |
| `error_code` | VARCHAR(32) | NULL | `ACK_TIMEOUT`, `NO_GATEWAY`, `BROKER_DOWN`, `PUBLISH_FAILED`, `DEVICE_ERROR`, `NO_HOME`… |
| `issued_at`, `acked_at` | TSTZ(3) | | Độ trễ lệnh tính được |

Index: (`device_id`, `status`), `issued_at`, `issued_by`. Lệnh phiên camera (`live_start`/`live_stop`) **không** ghi bảng này.

**Đích (chưa làm):** `device_types` + `sensor_types` + `device_sensors` (danh mục loại thiết bị/kênh đo), `device_status`
(tách `last_seen`/`power_state`/`rssi` ghi liên tục khỏi dòng đăng ký), `device_secret` (bảng secret quyền riêng).

### 7.6. Domain: Số đo & ảnh

#### `sensor_data` (module `telemetry`)

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `id` | BIGINT identity | PK | |
| `device_id` | INT | FK CASCADE | Node gửi số đo |
| `gateway_id` | INT | FK CASCADE, index | Gateway đã ký lớp 2 |
| `payload` | JSONB | NOT NULL | Object `data_raw` Node đã ký, vd `{"temperature":28.4,"humidity":61.0,"lamp":1,"fan":0,"ac":1,"ac_temp":24,"ac_codes":3}` — khoá đúng như firmware gửi; kiểm không có ký tự NUL |
| `received_at` | TSTZ | mặc định NOW() | |

Index: (`device_id`, `received_at DESC`) cho "N số đo gần nhất", `received_at` cho job dọn, `gateway_id`. Giữ
`TELEMETRY_RETENTION_DAYS` (mặc định 8 ngày — đủ vẽ biểu đồ 7 ngày), job xoá mỗi giờ.

#### `telemetry_history` (module `telemetry`)

Tổng hợp theo giờ, giữ lâu dài (nguồn khí hậu cho AI).

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `device_id` | INT | FK CASCADE | |
| `home_id`, `room_id` | INT | NULL, **không FK** | Chép lúc tổng hợp để lịch sử sống sau khi chuyển/xoá nhà, phòng |
| `metric` | VARCHAR(16) | `temperature`/`humidity` | |
| `bucket_type` | VARCHAR(8) | `hourly`/`daily` | Hiện chỉ dùng `hourly` |
| `bucket_start` | TSTZ | | Đầu giờ (UTC) |
| `avg_value`, `min_value`, `max_value` | NUMERIC(12,4) | | |
| `sample_count` | INT | NOT NULL | |

Unique (`device_id`, `metric`, `bucket_type`, `bucket_start`) → rollup chạy lại không trùng (upsert). Index `bucket_start`,
(`home_id`, `bucket_start`). Worker `telemetryRollup`: lần đầu backfill 7 ngày, sau đó mỗi giờ gộp 3 giờ gần nhất.

#### `camera_snapshots` (module `camera`)

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `device_id` | INT | FK CASCADE | Camera |
| `gateway_id` | INT | FK SET NULL | Gateway đã ký ảnh |
| `home_id` | INT | FK SET NULL | |
| `trigger` | VARCHAR(16) | `motion`/`request` | |
| `command_id` | VARCHAR(64) | NULL | Khi chụp theo yêu cầu |
| `storage_key` | VARCHAR(255) | unique | Khoá nội bộ của `SnapshotStore` — **không trả ra client** |
| `size_bytes` | INT | | ≤ 200 KB |
| `captured_at` | TSTZ | | `X-Timestamp` của gateway (đã kiểm ±300 s) |

File JPEG nằm ngoài DB (`SNAPSHOT_STORAGE_DIR`). Job mỗi giờ xoá ảnh quá `CAMERA_SNAPSHOT_RETENTION_DAYS` (7) và giữ tối đa
500 ảnh/camera.

**Đích (chưa làm):** `telemetry` dạng chuẩn hoá (1 dòng/giá trị, `device_sensor_id`, `value_numeric`, `recorded_at(3)`,
partition theo tháng) và `alerts` (cảnh báo ngưỡng có vòng đời open/ack/resolved).

### 7.7. Domain: Thông báo (module `notifications`)

#### `notifications`

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `title` | VARCHAR(255) | NOT NULL | Tiếng Việt |
| `message` | TEXT | NOT NULL | |
| `type` | VARCHAR(64) | mặc định `info` | `HOME_CLAIMED`, `CAMERA_MOTION`, `SCHEDULE_DONE`, `SUGGESTION_NEW`… ([Backend](BACKEND_REFACTOR_SMARTHOME.md) §13) |
| `severity` | VARCHAR(16) | `critical`/`warning`/`info`/`success` | |
| `target_role` | VARCHAR(32) | mặc định `admin` | Nhân viên: `admin`/`operator`/`all` (cờ `is_read` dùng chung); khách: `user` |
| `user_id` | INT | FK CASCADE, NULL | Người nhận (khách — mỗi người một dòng) |
| `home_id` | INT | FK CASCADE, NULL | |
| `related_device_id` | INT | NULL | |
| `actor_id`, `actor_username`, `actor_role` | | NULL | Ai gây ra sự kiện |
| `is_read` | BOOLEAN | | |

Index: (`target_role`, `is_read`), `created_at`, (`user_id`, `is_read`, `created_at`) cho badge chưa đọc, `home_id`.
Chưa có job dọn thông báo cũ.

**Đích (chưa làm):** `notification_logs` (mỗi lần gửi qua push/email: kênh, trạng thái, lỗi) khi có FCM/APNs/email.

### 7.8. Domain: Tự động hoá, hẹn giờ, Trợ lý AI

#### `automation_rules` (module `automation`)

Một luật = một điều kiện + một hành động.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id` | INT | FK CASCADE | |
| `name` | VARCHAR(128) | NOT NULL | |
| `trigger_type` | VARCHAR(24) | `sensor_threshold`/`schedule` | |
| `is_enabled` | BOOLEAN | | Index (`home_id`, `is_enabled`) |
| `condition_room_id` | INT | FK `rooms` SET NULL | Luật ngưỡng: phòng lấy số đo |
| `condition_sensor_type` | VARCHAR(16) | `TEMPERATURE`/`HUMIDITY` | |
| `condition_operator` | VARCHAR(2) | `>`/`<`/`=` | |
| `condition_threshold_value` | NUMERIC(8,2) | | Driver trả chuỗi, backend ép số |
| `schedule_time_of_day` | CHAR(5) | `HH:MM` | Luật giờ, theo múi giờ nhà |
| `schedule_days_of_week` | VARCHAR(16) | | Danh sách thứ |
| `action_device_id` | INT | FK `devices` SET NULL | |
| `action_command` | VARCHAR(16) | `turn_on`/`turn_off` | |
| `origin` | VARCHAR(16) | `user`/`ai_suggested` | Luật do chấp nhận gợi ý mang `ai_suggested` |
| `source_recommendation_id` | BIGINT | NULL | Gợi ý gốc |
| `last_condition_state` | BOOLEAN | NULL | Đánh giá theo cạnh (sai → đúng mới chạy) |
| `last_triggered_at` | TSTZ | NULL | Cooldown 60 s; giành quyền chạy bằng UPDATE có điều kiện |
| `created_by` | INT | FK SET NULL | MEMBER chỉ sửa luật của mình |

#### `automation_history` (module `automation`)

`rule_id` (FK CASCADE), `home_id`, `triggered_at` TSTZ(3), `result` (`success`/`failed`/`skipped`), `details` JSONB.
Index (`rule_id`, `triggered_at`).

#### `scheduled_actions` (module `schedules`)

Hẹn giờ **một lần** — của người dùng và của Trợ lý AI.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id` | INT | FK CASCADE | |
| `device_id` | INT | FK SET NULL | Thiết bị bị xoá → lịch chạy ra `failed NO_DEVICE` |
| `action` | VARCHAR(32) | NOT NULL | `turn_on`, `turn_off`, `set_temp_<NN>` |
| `run_at` | TSTZ | NOT NULL | Thời điểm tuyệt đối (UTC), ≤ 7 ngày tới |
| `status` | VARCHAR(16) | `scheduled`/`running`/`done`/`skipped`/`failed`/`cancelled`/`missed` | Runner giành `scheduled → running` bằng UPDATE có điều kiện |
| `origin` | VARCHAR(16) | `user`/`ai_agent` | |
| `channel` | VARCHAR(8) | `web`/`mobile` | |
| `created_by_user_id`, `cancelled_by_user_id` | INT | FK SET NULL | Runner kiểm lại quyền người tạo lúc chạy |
| `error_code` | VARCHAR(32) | NULL | `NO_DEVICE`, `ACCESS_REVOKED`, `ALREADY_IN_STATE`… |
| `device_command_id` | BIGINT | FK `device_commands` SET NULL | Lệnh đã gửi |
| `agent_request_id` | BIGINT | FK `agent_requests` SET NULL, index | Lịch do Trợ lý đặt |
| `executed_at`, `cancelled_at` | TSTZ | NULL | |

Index: (`status`, `run_at`) cho runner 5 s, (`home_id`, `run_at DESC`) cho danh sách, `agent_request_id`. Trần 50 lịch
`scheduled` mỗi nhà (kiểm ở ứng dụng); bước "chạy ngay" của Trợ lý chèn thẳng `running` (không tính trần).

#### `agent_requests` (module `agent`)

Một dòng = một lần người dùng ra lệnh cho Trợ lý. **Không lưu audio, câu nói gốc hay transcript**.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id` | INT | FK CASCADE | |
| `user_id` | INT | FK SET NULL | Chỉ người tạo được xác nhận/từ chối |
| `channel` | VARCHAR(8) | `web`/`mobile` | |
| `input_kind` | VARCHAR(8) | `voice`/`text` | |
| `summary` | VARCHAR(200) | NOT NULL | Tóm tắt do agent soạn (không phải câu gốc) |
| `pending_steps` | JSONB | NULL | `[{index, device_id, command, run_at, reason, explicit}]` — bước chờ xác nhận |
| `confirmed_steps` | JSONB | NULL | Bước người dùng đã chọn |
| `request_hash` | CHAR(64) | NULL | SHA-256 các bước chờ — chống đổi nội dung giữa lúc hiện thẻ và lúc xác nhận |
| `status` | VARCHAR(16) | `pending`/`confirmed`/`rejected`/`expired`/`completed` | `completed` cũng dùng khi chỉ có bước chạy ngay/tự hẹn giờ |
| `expires_at` | TSTZ | NULL | 5 phút sau khi tạo (bước chờ) |
| `confirmed_at`, `created_at`, `updated_at` | | | |

Index: (`home_id`, `created_at DESC`), (`user_id`, `created_at DESC`).

**Đích (chưa làm):** `automation_conditions`, `automation_actions` (luật nhiều điều kiện AND/OR, nhiều hành động), `scenes`
+ `scene_devices` (một chạm nhiều lệnh), `schedules` dạng cron lặp lại (hiện luật giờ nằm trong `automation_rules`).

### 7.9. Domain: OTA (module `ota`)

#### `firmware`

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `target_type` | VARCHAR(16) | `gateway`/`node` | |
| `version` | VARCHAR(32) | unique (`target_type`, `version`) | |
| `file_name`, `size_bytes` | | `size_bytes ≥ 0` | Ảnh ≤ 4 MB |
| `checksum_sha256` | CHAR(64) | NOT NULL | Backend tính khi upload |
| `storage_path` | VARCHAR(255) | NOT NULL | Trong `FIRMWARE_STORAGE_DIR` |
| `release_notes` | VARCHAR(500) | NULL | |
| `is_stable` | BOOLEAN | | Admin gắn thủ công |
| `uploaded_by` | INT | FK SET NULL | |

#### `ota_jobs`

`firmware_id` (FK CASCADE), `scope_type` (`system`/`home`), `scope_id`, `status` (`running`/`completed`/`failed_partial`/
`rolled_back`), `created_by`, `created_at`, `finished_at`. Index `status`, `firmware_id`, `created_by`.

#### `ota_history`

`ota_job_id` (FK CASCADE), `device_id` (FK CASCADE), unique cặp; `status` (`pending`/`downloading`/`applied`/`failed`/
`rolled_back`), `progress_percent` (0–100), `started_at`, `finished_at`, `error_message`. Index (`device_id`, `status`).
Hiện chỉ simulator cập nhật tiến độ (firmware thật chưa báo `ota/progress`).

### 7.10. Domain: Kích hoạt (module `homes`)

#### `activation_tokens`

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id` | INT | FK CASCADE, index | |
| `code_hash` | CHAR(64) | unique | SHA-256 của mã — bản rõ chỉ trả **một lần** lúc tạo |
| `token_type` | VARCHAR(32) | `INITIAL_CLAIM` | Chừa chỗ cho thay gateway/chuyển chủ |
| `expires_at` | TSTZ | NOT NULL | `ACTIVATION_CODE_TTL_DAYS` (180) |
| `used_at`, `used_by_user_id` | | NULL | Claim thành công |
| `revoked_at`, `revoked_by` | | NULL | |
| `created_by` | INT | FK SET NULL | |

Claim giành mã bằng `UPDATE … WHERE used_at IS NULL AND revoked_at IS NULL` trong transaction có `SELECT … FOR UPDATE`
dòng nhà.

#### `activation_logs`

Append-only, **không FK** (sống sau khi xoá nhà/người dùng): `home_id`, `user_id`, `activation_token_id`, `code_hash`,
`method` (`qr`/`code`/`operator_assign`), `result` (`success`/`failed`), `reason` (vd `RATE_LIMITED`), `ip_address`,
`user_agent`, `created_at` TSTZ(3). Index (`user_id`, `created_at`), (`code_hash`, `created_at`) — dùng để đếm số lần sai
theo tài khoản (5/15 phút, 20/ngày) và theo mã (5/giờ). 100% lần thử đều ghi; lần thất bại ghi bằng kết nối riêng ngoài
transaction.

**Đích (chưa làm):** `device_pairing` (phiên ghép Node/Camera có thời hạn, theo `home_id`), `gateway_provision`,
`provision_logs`, `wifi_change_logs` — xem [WiFi Provisioning](../firmware/SMART_HOME_WIFI_PROVISIONING.md) §14.

### 7.11. Domain: Nhật ký (module `audit`)

#### `audit_log`

Kho duy nhất của Log Center. **Không FK `home_id`/`actor_user_id`** (log sống sau khi xoá nhà/người dùng); `device_id` FK
`SET NULL`.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `event_type` | VARCHAR(64) | NOT NULL | `GATEWAY_AUTH_FAIL`, `DEVICE_COMMAND`, `HOME_CLAIMED`… |
| `category` | VARCHAR(16) | `gateway`/`device`/`provision`/`mqtt`/`security`/`auth`/`activity`/`automation`/`ota`/`error` | Gán từ `audit/domain/event-catalog.ts` |
| `severity` | VARCHAR(16) | `critical`/`warning`/`info`/`success` | |
| `device_id`, `home_id`, `actor_user_id` | INT | NULL | `home_id` có thể chèn bằng `INSERT … SELECT home_id FROM devices` (nguyên tử) |
| `message` | VARCHAR(255) | NULL | Tiếng Việt, không chứa bí mật |
| `ip_address`, `user_agent` | | NULL | |
| `details` | JSONB | NULL | `logEvent` che khoá nhạy cảm |

Index: (`event_type`, `created_at DESC`), (`category`, `created_at`), (`home_id`, `created_at`), `device_id`.
`DATA_RECV` (category `mqtt`) chỉ giữ 150 dòng mới nhất mỗi thiết bị; loại khác **chưa có retention**.

**Đích (chưa làm):** tách `security_logs`, `authentication_logs`, `activity_logs`, `gateway_logs`, `provision_logs`,
`mqtt_logs`, `automation_logs`, `ota_logs`, `api_logs` theo vòng đời (§11), role DB chỉ `INSERT/SELECT`.

### 7.12. Domain: AI — hành vi, gợi ý, chi phí LLM

#### `user_behavior_logs` (module `control`)

Mỗi lần trạng thái tải (đèn/quạt/điều hoà) đổi = **đúng một dòng**, bất kể nguồn. Chỉ FK `smart_home_id`; user/room/
device không FK để log sống sau khi xoá.

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `event_id` | CHAR(36) | unique | UUID sự kiện |
| `timestamp` | TSTZ(3) | NOT NULL | Lúc trạng thái đổi |
| `user_id` | INT | NULL | NULL = bấm tại chỗ / hệ thống |
| `smart_home_id` | INT | FK CASCADE | |
| `room_id`, `device_id` | INT | NULL | |
| `device_type`, `appliance` | VARCHAR | `appliance` ∈ `lamp`/`fan`/`ac` | |
| `action` | VARCHAR(64) | NOT NULL | `turn_on`, `turn_off`, `set_temp_24`… |
| `previous_state`, `new_state` | VARCHAR(128) | NULL | |
| `level_before`, `level_after` | SMALLINT | NULL | Nhiệt độ đặt của điều hoà (°C) |
| `weekday`, `minute_of_day`, `is_weekend` | | NOT NULL | Tính theo **múi giờ nhà** lúc ghi |
| `is_holiday` | BOOLEAN | mặc định FALSE | Chưa có bảng ngày lễ → luôn FALSE |
| `source` | VARCHAR(16) | `manual`/`mobile`/`dashboard`/`local`/`schedule`/`automation`/`ai_agent`/`voice`/`ai_suggested` | Nguồn hành động (2 giá trị cuối để dành) |
| `temperature`, `humidity` | NUMERIC(5,2) | NULL | Khí hậu phòng lúc thao tác |
| `device_command_id` | BIGINT | unique một phần (`WHERE NOT NULL`) | Chống ghi trùng khi số đo về trước ack (`ON CONFLICT DO NOTHING`) |
| `is_simulated` | BOOLEAN | | Loại khỏi dữ liệu huấn luyện |

Index: (`smart_home_id`, `timestamp`), (`device_id`, `timestamp`). Không có job xoá.

#### View `v_behavior_training`

Các cột của `user_behavior_logs` (đổi `smart_home_id` → `home_id`) + `seconds_since_prev_change` (khoảng cách tới lần đổi
trước của cùng thiết bị, `LAG()` theo `device_id`). Nguồn của `npm run export:behavior`.

#### `recommendation_history` (module `recommendations`)

| Cột | Kiểu | Ràng buộc | Ý nghĩa |
|---|---|---|---|
| `home_id`, `device_id` | INT | FK CASCADE | |
| `action` | VARCHAR(16) | `turn_on`/`turn_off` | |
| `time_of_day` | CHAR(5) | | Giờ gợi ý (trung vị, làm tròn 5 phút) |
| `days_matched`, `window_days` | SMALLINT | | Bằng chứng: khớp ≥ 5 trong 7 ngày |
| `suggested_rule_config` | JSONB | NOT NULL | Cấu hình luật sẽ tạo khi chấp nhận |
| `status` | VARCHAR(16) | `pending`/`confirmed`/`rejected`/`expired` | API trả `pending`/`accepted`/`dismissed` |
| `presented_at`, `responded_at`, `responded_by` | | | |
| `created_rule_id` | INT | NULL | Luật đã tạo |

Index (`home_id`, `status`), `device_id`.

#### `user_feedback` (module `recommendations`)

`recommendation_id` (FK CASCADE), `user_id`, `feedback_type` (`accepted`/`rejected`/`modified`), `reason`, `created_at`.

#### `ai_usage_logs`, `ai_model_prices`, `ai_usage_settings` (module `ai-usage`)

| Bảng | Cột chính | Ghi chú |
|---|---|---|
| `ai_usage_logs` | `provider`, `model`, `purpose` (`planner`/`clarify`/`summary`/`stt`/`eval`/`other`), `source` (`agent`/`backend`/`eval`), `status` (`success`/`error`/`timeout`), `error_code`, `input_tokens` (gồm cache), `cached_input_tokens`, `cache_write_tokens`, `output_tokens`, `reasoning_tokens`, `audio_seconds`, `latency_ms`, `ttft_ms`, `cost_usd`, `home_id`, `user_id`, `request_id`, `round_index`, `occurred_at` | 1 dòng/lần gọi LLM/STT; **không lưu prompt/câu trả lời**; không FK nhà/người dùng; CHECK token không âm và cache ≤ input |
| `ai_model_prices` | `provider` + `model` (unique), giá USD/1 triệu token (vào, đọc cache, ghi cache, ra), `audio_usd_per_minute`, `source` (`official`/`litellm`/`manual`), `source_url`, `checked_at`, `updated_by` | Giá mặc định nạp bằng migration; nút "Đồng bộ giá" lấy từ kho LiteLLM |
| `ai_usage_settings` | `id = 1` (CHECK một dòng), `daily_budget_usd`, `usd_to_vnd`, `updated_by` | Ngân sách ngày, tỷ giá |

**Đích (chưa làm)** — giữ thiết kế 2026-10 cho giai đoạn học máy (V3):

| Bảng | Mục đích |
|---|---|
| `events` | Event store append-only: `event_id, event_type, schema_version, occurred_at, home_id, room_id, device_id, actor_type, actor_id, source, payload` |
| `calendar_holidays` | Ngày lễ theo địa phương → điền `is_holiday` |
| `device_usage_logs`, `room_usage_logs`, `lighting_usage_logs`, `automation_execution_logs`, `scene_execution_logs`, `presence_logs`, `motion_logs` | Bảng hẹp chiếu từ event store (thời lượng bật, hoạt động theo phòng, hiện diện…) |
| `feature_definitions`, `feature_store` | Kho đặc trưng dạng EAV (`entity_type, entity_id, feature_name, feature_value, computed_at`) |
| `training_dataset` | Metadata bộ dữ liệu xuất (khoảng thời gian, phiên bản đặc trưng, `storage_uri` Parquet) |
| `prediction_history` | Dự đoán của mô hình + `confidence_score`, nối tới `recommendation_history` |
| `model_versions` | Sổ phiên bản mô hình (A/B, rollback) |

---

## 8. CÔ LẬP DỮ LIỆU THEO NHÀ (MULTI-TENANT)

### 8.1. Mô hình

**Shared database, shared schema, cô lập theo dòng bằng `home_id`.** Không dùng schema/database riêng mỗi khách (migration
đồng bộ N schema không quản lý nổi, không cần ở quy mô hàng nghìn nhà).

```mermaid
flowchart TD
  Q["Request của khách<br/>(homeId / deviceId / roomId)"] --> A{"requireHomeMember /<br/>requireDeviceAccess"}
  A -- "không thuộc nhà" --> N404["404 (không lộ nhà khác tồn tại)"]
  A -- "thiếu quyền" --> F403["403"]
  A -- "được phép" --> S["SQL luôn có điều kiện home_id<br/>(hoặc id đã kiểm thuộc nhà)"]
```

### 8.2. `home_id` có mặt ở đâu

| Cách gắn nhà | Bảng |
|---|---|
| Cột `home_id` (FK) | `rooms`, `smart_home_members`, `activation_tokens`, `operator_home_access`, `automation_rules`, `scheduled_actions`, `agent_requests`, `recommendation_history`, `notifications`, `camera_snapshots`, `devices` (SET NULL) |
| Cột `smart_home_id` (FK) | `user_behavior_logs` |
| Cột `home_id` **không FK** (lịch sử phải sống) | `audit_log`, `activation_logs`, `telemetry_history`, `ai_usage_logs`, `device_commands`, `automation_history` |
| Gián tiếp qua 1 FK | `sensor_data` (→ device), `ota_history` (→ device), `user_feedback` (→ recommendation) |
| Toàn cục (không thuộc nhà) | `users`, `customers`, `refresh_tokens`, `firmware`, `ota_jobs`, `ai_model_prices`, `ai_usage_settings` |

### 8.3. Nguyên tắc thực thi

1. Mọi đường đọc/ghi dữ liệu khách đi qua `requireHomeMember` / `requireRoomAccess` / `requireDeviceAccess` trước khi chạm
   SQL (bất biến 6). Nhân viên đi qua `loadStaffScope` (Operator chỉ thấy nhà chưa claim + nhà có grant còn hạn).
2. `home_id` được **chép xuống** bảng con dù có thể suy qua `room_id`/`device_id` (devices, device_commands, camera_snapshots,
   telemetry_history) — tránh JOIN trên truy vấn nóng nhất và giữ được ngữ cảnh khi thiết bị đổi nhà.
3. Xoá nhà → CASCADE dọn dữ liệu nghiệp vụ; thiết bị chỉ `SET NULL` (đăng ký lại được); log/lịch sử không FK nên còn.
4. Đọc chéo bảng nhà trong module khác chỉ qua `*.read-model.ts` (dễ rà soát IDOR).
5. **Chưa làm:** PostgreSQL Row-Level Security (policy theo `current_setting('app.home_ids')`) làm lớp phòng thủ thứ hai.
   Lỗ hổng còn mở về phạm vi Operator ở tầng ứng dụng: V-01 (route legacy), V-04 (Log Center) — [Backend](BACKEND_REFACTOR_SMARTHOME.md) §17.2.

---

## 9. INDEX

Nguyên tắc: cột lọc bằng (`=`) đứng trước, cột sắp xếp/khoảng sau; **mọi cột FK có index** (PostgreSQL không tự tạo như
InnoDB — thiếu thì xoá dòng cha quét toàn bảng con).

| Mẫu truy vấn | Index đang có |
|---|---|
| Đăng nhập không phân biệt hoa thường | `uq_users_username` (`LOWER(username)`), `uq_users_email` (`LOWER(email)`) |
| Thiết bị theo nhà/phòng, theo gateway, theo loại | `idx_devices_home_room`, `idx_devices_room`, `idx_devices_gateway`, `idx_devices_category`, `idx_devices_status` |
| Tra thiết bị theo UID (ingest, topic) | `uq_devices_device_id` |
| N số đo gần nhất của thiết bị | `idx_sensor_data_device_received (device_id, received_at DESC)` |
| Job dọn số đo | `idx_sensor_data_received` |
| Biểu đồ khí hậu, export | `uq_telemetry_history_bucket`, `idx_telemetry_history_home_bucket` |
| Claim bằng mã | `uq_activation_tokens_code_hash`; đếm lần sai: `idx_activation_logs_user`, `idx_activation_logs_code` |
| Quyền Operator | `idx_operator_home_access_operator_home`, `idx_operator_home_access_expires` |
| Badge thông báo chưa đọc | `idx_notifications_user (user_id, is_read, created_at)`, `idx_target_is_read` |
| Runner hẹn giờ | `idx_scheduled_actions_status_run (status, run_at)` |
| Luật đang bật của nhà | `idx_automation_rules_home_enabled` |
| Log Center | `idx_audit_log_category_created`, `idx_audit_log_event_created`, `idx_audit_log_home_created` |
| Dữ liệu AI theo nhà/thiết bị | `idx_user_behavior_logs_home_time`, `idx_user_behavior_logs_device_time`; chống trùng `uq_user_behavior_logs_command` (partial) |
| Lịch sử Trợ lý | `idx_agent_requests_home_created`, `idx_agent_requests_user_created` |
| Tab AI Usage | `idx_ai_usage_logs_occurred`, `idx_ai_usage_logs_model_occurred`, `idx_ai_usage_logs_home_occurred` |
| Ảnh camera mới nhất | `idx_camera_snapshots_device_created`; job dọn `idx_camera_snapshots_created` |

Migration runtime **không** dùng `CREATE INDEX CONCURRENTLY` (mỗi entry chạy trong transaction); bảng lớn cần index mới thì
chạy tay ngoài giờ.

---

## 10. PARTITION

**Hiện trạng: chưa partition bảng nào.** Lượng dữ liệu demo nhỏ: 1 node gửi số đo vài giây/lần, `sensor_data` giữ 8 ngày
và xoá bằng `DELETE … WHERE received_at < $1` mỗi giờ (có index).

**Đích (khi có tải thật):**

| Bảng | Kiểu | Chu kỳ | Lý do |
|---|---|---|---|
| `sensor_data` (hoặc `telemetry` chuẩn hoá) | `PARTITION BY RANGE (received_at)` | Ngày/tuần | Xoá bằng `DETACH` + `DROP` partition thay cho `DELETE` quét bảng |
| `audit_log` (hoặc các bảng log tách) | `RANGE (created_at)` | Tháng | Partition pruning cho Log Center; retention theo partition |
| `user_behavior_logs`, `events` | `RANGE` | Tháng | Chỉ để truy vấn nhanh — **không** xoá theo lịch (dữ liệu huấn luyện) |

Tạo trước partition 2–3 kỳ bằng job; chỉ `DROP` partition số đo **sau khi rollup** vào `telemetry_history` đã chạy xong. Khi
số đo lên hàng trăm triệu dòng: cân nhắc TimescaleDB (extension của PostgreSQL — đường nâng cấp tự nhiên).

---

## 11. GIỮ VÀ DỌN DỮ LIỆU (RETENTION)

| Dữ liệu | Hiện tại | Cơ chế | Đích |
|---|---|---|---|
| `sensor_data` | 8 ngày (`TELEMETRY_RETENTION_DAYS`) | Worker `retentionJob` 1 h | Partition + DROP sau rollup |
| `telemetry_history` | Vĩnh viễn | — | 2–3 năm, xuất Parquet sang object storage |
| `camera_snapshots` + file | 7 ngày + trần 500 ảnh/camera | Worker `snapshotRetention` 1 h | Object storage có lifecycle |
| `refresh_tokens` | Xoá token hết hạn/thu hồi | Worker `refreshTokenRetention` 1 h | Giữ |
| `audit_log` `DATA_RECV` | 150 dòng mới nhất/thiết bị | Cắt ngay khi ghi | Chuyển sang log chuyên dụng |
| `audit_log` loại khác | **Không giới hạn** | — | Theo category: security/auth/activity 365 ngày, provision/ota 180, gateway/automation 90, mqtt 30 |
| `user_behavior_logs` | Vĩnh viễn | — | Giữ ≥ 2 năm (giá trị huấn luyện tăng theo độ dài lịch sử); xuất trước khi dọn |
| `device_commands`, `automation_history`, `scheduled_actions`, `agent_requests` | Vĩnh viễn | — | 180–365 ngày |
| `notifications` | Vĩnh viễn | — | 90 ngày sau khi đã đọc |
| `activation_tokens` / `activation_logs` | Vĩnh viễn | — | Token: tới hết hạn + 1 chu kỳ; log: 365 ngày |
| `ai_usage_logs` | Vĩnh viễn | — | 365 ngày (tổng hợp theo ngày giữ lâu hơn) |

Nguyên tắc: không xoá dữ liệu thô trước khi bản tổng hợp/xuất đã chạy thành công; job dọn chạy theo tuổi, không theo số dòng.

---

## 12. BẢO MẬT DỮ LIỆU

| Hạng mục | Hiện thực | Còn thiếu |
|---|---|---|
| Quyền DB | Role ứng dụng `LOGIN`, không superuser/createdb/createrole, là owner database (để chạy DDL migration); PUBLIC bị thu `CONNECT`; dev chỉ bind `127.0.0.1:5433` | Tách role owner (migration) ≠ role app (DML); role app chỉ `INSERT/SELECT` trên `audit_log` (V-05) |
| Secret thiết bị | AES-256-GCM `enc1:`, khoá `DEVICE_SECRET_KEY` ngoài DB, AAD `device-secret|<device_id>` (chép bản mã sang dòng khác → giải mã hỏng); chỉ 1 repository SELECT; worker mã hoá dần dữ liệu cũ | KMS/Vault, xoay khoá chủ (`hw:rotate` chỉ xoay secret thiết bị); mất khoá = đăng ký lại mọi thiết bị |
| Mã dùng một lần | `activation_tokens.code_hash`, `refresh_tokens.token_hash` = SHA-256 | — |
| Mật khẩu | bcrypt cost 12 | — |
| Không lưu nội dung nhạy cảm | Không lưu câu nói/audio của Trợ lý, prompt LLM; export hành vi chỉ có `user_id` số | — |
| Không log bí mật | `audit_log.details` qua `logEvent` (che khoá nhạy cảm); không ghi mã kích hoạt bản rõ | — |
| SQL injection | Luôn tham số hoá; `like-pattern.ts` escape `\ % _` | — |
| Mã hoá đĩa / TDE | — | Mã hoá volume ở tầng hạ tầng (VPS) |
| Sao lưu | — | `pg_dump` định kỳ, mã hoá bản sao lưu, thử khôi phục ([DEPLOY_VPS](../guides/DEPLOY_VPS.md)) |

---

## 13. LUỒNG DỮ LIỆU

### 13.1. Số đo → lưu → tổng hợp → dọn

```mermaid
flowchart LR
  GW["Gateway (MQTT / HTTP)"] --> ING["authenticateTelemetry<br/>(2 chữ ký + last_ctr)"]
  ING --> SD[("sensor_data")]
  ING --> DV[("devices: last_seen, last_ip,<br/>power_state, ac_*")]
  ING -. "tải đổi" .-> UBL[("user_behavior_logs<br/>source = local")]
  SD -- "rollup 1 h" --> TH[("telemetry_history")]
  SD -- "> 8 ngày" --> DEL["DELETE (1 h)"]
```

### 13.2. Tạo nhà → claim → thành viên

```mermaid
flowchart LR
  OP["Nhân viên"] --> SH[("smart_homes: unclaimed")]
  OP --> AT[("activation_tokens: code_hash")]
  K["Khách nhập mã / quét QR"] --> TX["1 transaction:<br/>FOR UPDATE nhà · UPDATE token · UPDATE nhà · INSERT OWNER"]
  TX --> SH2[("smart_homes: active, owner_user_id")]
  TX --> M[("smart_home_members: OWNER")]
  K --> AL[("activation_logs (mọi lần thử)")]
```

### 13.3. Lệnh → hành vi

```mermaid
flowchart LR
  SRC["Web / App / Lịch / Automation / Trợ lý"] --> CMD[("device_commands: pending → sent")]
  CMD -- "ack" --> OK[("device_commands: acked<br/>devices: power_state…")]
  OK --> UBL[("user_behavior_logs<br/>source theo kênh")]
  SA[("scheduled_actions")] -- "runner 5 s" --> SRC
  AR[("agent_requests")] -. "agent_request_id" .-> SA
```

### 13.4. Ghi nhật ký

Mọi module gọi `logEvent({eventType, …})` → `event-catalog.ts` gán `category`/`severity` → một dòng `audit_log`. Log Center
đọc theo `category`. (Đích: router ghi vào bảng log theo vòng đời — §7.11.)

---

## 14. MIGRATION

### 14.1. Hai cơ chế

| Cơ chế | File | Khi chạy | Dùng cho |
|---|---|---|---|
| Baseline | `infra/postgres/migrations/001_schema.sql` (idempotent: `IF NOT EXISTS`, `ON CONFLICT DO NOTHING`) | Volume `pg_data` trống (`00_init.sh`), hoặc chạy tay `psql -v ON_ERROR_STOP=1 -U <app_user> -d secure_smart_home_iot -f …` | DB tạo mới có ngay schema cuối |
| Runtime | Mảng `migrations` trong `migrate.ts`, bảng `_migrations` | Mỗi lần backend khởi động, trước `listen` | Mọi thay đổi sau baseline |

Quy tắc: **append-only** (không sửa/xoá/đổi tên entry cũ) · **1 câu SQL/entry** · idempotent · lỗi "đã tồn tại" (SQLSTATE
`42P07`/`42701`/`42710`) coi như đã áp dụng · lỗi khác → `[migrate] FAILED <name>`, server vẫn chạy nhưng bỏ seed ·
**cập nhật `001_schema.sql` song song** · không `CREATE INDEX CONCURRENTLY` · bảng mới phải khai chủ trong `TABLE_OWNERS`.

### 14.2. 55 entry hiện có (theo nhóm)

| Nhóm | Entry | Tính năng |
|---|---|---|
| Camera | `create_camera_snapshots_table`, 4 × `add_idx_camera_snapshots_*` | Ảnh chụp camera |
| Tải của Node | `add_appliance_to_devices`, `add_ac_setpoint_to_devices`, `add_ac_codes_to_devices`, `set_node_appliances_real_2026_11` | Đèn/quạt/điều hoà thật, học mã IR |
| AI Usage | `create_ai_model_prices_table`, `add_idx_ai_model_prices_updated_by`, `add_trg_ai_model_prices_updated_at`, `create_ai_usage_logs_table`, 3 × `add_idx_ai_usage_logs_*`, `create_ai_usage_settings_table`, `add_idx_ai_usage_settings_updated_by`, `seed_ai_model_prices_2026_11` | Tab AI Usage |
| Hẹn giờ | `create_scheduled_actions_table`, `add_idx_scheduled_actions_status_run`, `add_idx_scheduled_actions_home_run` | Hẹn giờ một lần |
| Nguồn hành động | `drop_ck_device_commands_source_v1`, `add_ck_device_commands_source_v2`, `drop_ck_user_behavior_logs_source_v1`, `add_ck_user_behavior_logs_source_v2` | Thêm `schedule`, `ai_agent`, `local` (mẫu đổi CHECK: drop rồi add) |
| Dữ liệu AI | `add_behavior_context_columns`, `add_uq_user_behavior_logs_command`, `backfill_user_behavior_logs_appliance`, `create_telemetry_history_table`, 2 × `add_idx_telemetry_history_*`, `create_view_behavior_training_v1` | Ngữ cảnh hành vi, khí hậu theo giờ, view huấn luyện |
| Trợ lý AI | `create_agent_requests_table`, 2 × `add_idx_agent_requests_*`, `add_agent_request_id_to_scheduled_actions`, `add_idx_scheduled_actions_agent_request` | Bước chờ xác nhận |
| Bảo mật thiết bị | `add_last_ctr_to_devices`, `widen_devices_secret_key` | Chữ ký v2 + bộ đếm, secret mã hoá |
| Dọn dữ liệu 2026-12 | 10 entry trước 4 entry cuối của `migrate.ts` | Xoá dữ liệu của loại tải không còn hỗ trợ, siết CHECK `appliance` ở `devices` và `user_behavior_logs` về `lamp`/`fan`/`ac`, bỏ cột trạng thái không còn dùng |
| Role trong nhà 2 giá trị (2026-12-04) | `delete_non_owner_members`, `restrict_member_role_owner_member`, `drop_member_device_access`, `drop_expires_at_from_smart_home_members` | Xoá thành viên/lời mời không phải OWNER (dữ liệu cũ CONTROLLER/VIEWER/GUEST bị xoá, không chuyển thành MEMBER), CHECK `member_role` chỉ `OWNER`/`MEMBER`, xoá bảng `member_device_access` và cột `smart_home_members.expires_at` |

### 14.3. Thay đổi lớn theo Expand → Migrate → Contract

Dùng khi chuyển dần sang mô hình đích (tách `gateways`, `device_status`, danh mục, log tách bảng):

1. **Expand** — tạo bảng/cột mới song song, chưa xoá gì; code ghi cả hai.
2. **Migrate** — job chép dữ liệu cũ; code chuyển sang đọc bảng mới.
3. **Contract** — sau ≥ 1 chu kỳ chạy ổn định mới `DROP` (ứng viên đầu tiên: `device_tokens`; sau đó `devices.location`).

Thay đổi phá dữ liệu phải hỏi trước; dữ liệu demo đang được firmware dùng (`devices`, `sensor_data`, `audit_log`).

---

## 15. VIỆC CÒN LẠI

| Ưu tiên | Việc | Lý do |
|---|---|---|
| P1 | Tách role DB owner/app; `REVOKE UPDATE, DELETE` trên `audit_log` cho role app; bỏ xoá log thủ công | V-05 |
| P1 | Retention cho `audit_log` theo category, `notifications` đã đọc | Bảng tăng không giới hạn |
| P1 | Lưu `fw_version` heartbeat vào `devices.firmware_version` | Dữ liệu có sẵn từ gateway |
| P2 | `calendar_holidays` → điền `is_holiday` | Ngữ cảnh AI |
| P2 | `scenes` + `scene_devices`; `automation_conditions/actions` | Tính năng |
| P2 | `notification_logs` khi có push/email | Theo dõi giao thông báo |
| P2 | Xoá `device_tokens` (contract) | Bảng chết |
| P3 | Bảng danh mục `device_types`, `room_types`, `sensor_types` thay CHECK | Mở rộng loại thiết bị không cần migration |
| P3 | Tách `device_status` (ghi liên tục) và `device_secret` (quyền riêng) khỏi `devices` | Tranh chấp khoá khi nhiều thiết bị; phòng thủ tầng DB |
| P3 | Partition `sensor_data`/log; cân nhắc TimescaleDB | Khi có tải thật |
| P3 | Event store `events` + feature store + `prediction_history` + `model_versions` | AI giai đoạn V3 |
| P3 | Row-Level Security theo nhà | Lớp phòng thủ thứ hai cho cô lập dữ liệu |
| P3 | Sao lưu/khôi phục có mã hoá, mã hoá volume | Vận hành production |

