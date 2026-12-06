# INTERFACE_SPEC.md

> **Đặc tả giao diện hệ thống Secure Smart Home IoT — theo code hiện tại.**
> Một chỗ tra mọi điểm nối của hệ thống: người dùng ↔ ứng dụng, ứng dụng ↔ Backend, Backend ↔ AI Agent, Backend ↔ thiết bị, thiết bị ↔ thiết bị, board ↔ linh kiện, cùng cấu hình và lệnh vận hành.
>
> - **Nguồn:** đọc từ code nhánh `develop` ngày 2026-12-01 (gồm cả thay đổi chưa commit của firmware Node: loa MAX98357A). Mỗi mục có dòng **Code:** trỏ tới file nguồn; tài liệu lệch code thì code đúng.
> - **Phạm vi:** chỉ những gì đang có. Chỗ code có khung nhưng chưa làm (OTA trên Gateway, ghép nối ESP-NOW tự động, chụp ảnh theo lệnh từ Server…) gom ở [mục 12](#12-giới-hạn-hiện-tại).
> - **Quan hệ với tài liệu khác:** [API_DESIGN](API_DESIGN.md) giữ chi tiết sâu của từng API (thứ tự kiểm lỗi, luật hẹn giờ, luật Trợ lý, close code camera) và các API *dự kiến*; tài liệu này gom theo **giao diện** và thêm phần giao diện người dùng, phần cứng, cấu hình, vận hành. Bảo mật: [SECURITY_ARCHITECTURE](SECURITY_ARCHITECTURE.md), [LUONG_BAO_MAT](LUONG_BAO_MAT.md); Trợ lý AI: [AI_AGENT](AI_AGENT.md); giải thích code: [docs/code/](code/README.md).
> - **Trạng thái chạy thật:** Backend, Web và AI Agent đã chạy; Mobile mới kiểm tĩnh + test trên backend giả; firmware trong repo đã build kiểm nhưng **chưa nạp lại lên board**.

---

## MỤC LỤC

1. [Bức tranh tổng thể](#1-bức-tranh-tổng-thể)
2. [Quy ước chung](#2-quy-ước-chung)
3. [Giao diện người dùng](#3-giao-diện-người-dùng)
4. [REST API của Backend](#4-rest-api-của-backend)
5. [WebSocket](#5-websocket)
6. [AI Agent](#6-ai-agent)
7. [MQTT — Gateway ↔ Backend](#7-mqtt--gateway--backend)
8. [Giao tiếp trong nhà — ESP-NOW và Local AP](#8-giao-tiếp-trong-nhà--esp-now-và-local-ap)
9. [Chữ ký HMAC và bộ đếm](#9-chữ-ký-hmac-và-bộ-đếm)
10. [Giao diện phần cứng](#10-giao-diện-phần-cứng)
11. [Dữ liệu, cấu hình và vận hành](#11-dữ-liệu-cấu-hình-và-vận-hành)
12. [Giới hạn hiện tại](#12-giới-hạn-hiện-tại)
- [Phụ lục A — Kiểu dữ liệu chính](#phụ-lục-a--kiểu-dữ-liệu-chính)
- [Phụ lục B — Mã lỗi thường gặp](#phụ-lục-b--mã-lỗi-thường-gặp)

---

## 1. BỨC TRANH TỔNG THỂ

```mermaid
flowchart LR
    STAFF["Nhân viên<br/>Web Admin / Operator"] --> NGX["nginx<br/>HTTPS :443"]
    CUS["Khách hàng<br/>Web user / App Mobile"] --> NGX
    NGX --> BE["Backend<br/>Express :5000"]
    NGX --> AG["AI Agent<br/>FastAPI :8000"]
    AG -->|"/api/service"| BE
    AG -.->|"HTTPS"| OAI["OpenAI<br/>LLM + STT"]
    BE <-->|"MQTT mTLS qua broker :8883"| GW["Gateway<br/>ESP32-S3 + LCD"]
    GW -->|"HTTPS / WSS"| NGX
    GW <-->|"ESP-NOW"| NODE["Node phòng khách"]
    GW <-->|"ESP-NOW + Wi-Fi Local AP"| CAM["ESP32-CAM"]
```

| Mã | Giao diện | Hai đầu | Giao thức | Xác thực | Mục |
|---|---|---|---|---|---|
| G1 | Console nhân viên | Web Admin/Operator → Backend | HTTPS REST `/api/dashboard/**` | Cookie `sh_admin` / `sh_operator` + header `X-Portal` | 3.1, 4.3 |
| G2 | Cổng web khách | Web user → Backend | HTTPS REST `/api/portal/**` | Cookie `sh_user` + `X-Portal: user` | 3.2, 4.2 |
| G3 | App khách | Mobile → Backend | HTTPS REST `/api/mobile/**` | `Authorization: Bearer` + refresh token | 3.3, 4.2 |
| G4 | Realtime Mobile | Backend → Mobile | WebSocket `/api/mobile/ws` | Khung `auth` đầu tiên | 5.1 |
| G5 | Xem camera trực tiếp | Backend → Web/Mobile | WebSocket `/api/{portal,mobile}/cameras/:id/live` | Cookie + `Origin` / khung `auth` | 5.2 |
| G6 | Trợ lý AI | Web/Mobile → AI Agent | HTTPS `/api/agent/**` (nginx → `agent:8000/v1/**`) | Cookie `sh_user` + `X-Portal` / Bearer | 6.1 |
| G7 | Kênh dịch vụ nội bộ | AI Agent → Backend | HTTP trong mạng Docker `/api/service/**` | Bearer `SERVICE_API_TOKEN` + danh tính người dùng chuyển tiếp | 4.4, 6.2 |
| G8 | Mô hình ngôn ngữ | AI Agent → OpenAI | HTTPS (Responses API, chuyển giọng nói thành chữ) | `OPENAI_API_KEY` | 6.3 |
| G9 | Lệnh + số đo | Gateway ↔ Broker ↔ Backend | MQTT trên TLS 1.2, cổng 8883 | mTLS (CN chứng chỉ = danh tính) + ACL + HMAC trong payload | 7 |
| G10 | Đường HTTP của thiết bị | Gateway → Backend | HTTPS `/api/device/**`, WSS `/api/device/camera/live` | HMAC secret gateway | 4.5, 5.3 |
| G11 | Mạng trong nhà | Node/Camera ↔ Gateway | ESP-NOW, khung ≤ 250 byte | CCMP với LMK riêng từng thiết bị + `ts`/`ctr` (+ HMAC Node cho số đo) | 8.1 |
| G12 | Ảnh và luồng camera | Camera ↔ Gateway | HTTP trên Wi-Fi Local AP của Gateway (WPA2) | HMAC secret camera + `ctr` | 8.2 |
| G13 | Cơ sở dữ liệu | Backend → PostgreSQL 16 | SQL viết tay (driver `pg`) | Role ứng dụng, không superuser | 11.1 |
| G14 | Tại chỗ | Người ↔ Gateway/Node | Màn hình cảm ứng LVGL, remote IR, loa | — | 3.4, 3.5, 10 |

Ba quy tắc xuyên suốt:
- Mobile **không** nói MQTT — nhận realtime qua WebSocket của Backend (bất biến 7).
- Node và Camera **không** gọi Server — mọi thứ đi qua Gateway.
- Dữ liệu theo nhà: nhà không thuộc quyền → **404**, sai vai trò trong nhà → **403** (bất biến 6).

Code: `backend/src/app.module.ts` (bản đồ route), `backend/src/main.ts` (gắn WebSocket), `infra/nginx/nginx.conf`, `infra/mosquitto/{mosquitto.conf,acl}`, `firmware/common/espnow_proto/include/espnow_proto.h`.

---

## 2. QUY ƯỚC CHUNG

### 2.1. Kênh API và phiên đăng nhập

| Tiền tố | Ai gọi | Xác thực | Hạn |
|---|---|---|---|
| `/api/dashboard/**` | Web Admin, Operator | Cookie HttpOnly `sh_admin` / `sh_operator` (JWT `typ=dashboard`) + `X-Portal: admin\|operator` | 8 giờ |
| `/api/portal/**` | Web khách (cổng khách của `apps/web`) | Cookie `sh_user` (JWT `typ=portal`) + `X-Portal: user` | 7 ngày |
| `/api/mobile/**` | App Flutter | `Authorization: Bearer <access>` (JWT `typ=access`, khoá `MOBILE_JWT_SECRET`) + refresh token | access 15 phút, refresh 30 ngày |
| `/api/device/**` | Gateway | HMAC-SHA256 bằng secret gateway (+ secret Node trong số đo) | — |
| `/api/service/**` | AI Agent | `Authorization: Bearer <SERVICE_API_TOKEN>` (≥ 32 ký tự; chưa đặt → 503 `SERVICE_CHANNEL_DISABLED`) | — |
| `/api/health` | Giám sát | Không | — |
| `/api/auth`, `/api/devices`, `/api/users`, `/api/audit-log`, `/api/notifications` | Route cũ thời Prototype | Cookie `token` | mục 4.6 |

- JWT ký HS256, payload `{sub, role, typ, tv}`. `typ` khác kênh → bị từ chối, nên token kênh này không dùng được ở kênh khác. `tv` = `users.token_version`: đổi mật khẩu làm phiên cũ hết hiệu lực (401 `INVALID_TOKEN`); tài khoản bị khoá → 403 `ACCOUNT_LOCKED` ngay ở request kế tiếp.
- Refresh token **không** phải JWT: chuỗi ngẫu nhiên, DB chỉ lưu sha256, xoay vòng theo họ (`family_id`).
- `X-Portal` vừa cho Backend biết đọc cookie của cổng nào (khi dev chạy thẳng `next dev` `localhost:3000`, 3 cổng chung origin; qua nginx mỗi cổng một host nhưng header vẫn là chốt chọn cookie), vừa là lớp chống CSRF cho request ghi (trang khác origin không tự gắn được custom header). Kênh Mobile dùng Bearer nên không cần.
- Router `/auth` của mỗi kênh gắn **trước** guard của kênh (chưa đăng nhập vẫn gọi được `login`).
- Cookie có cờ `Secure` khi `COOKIE_SECURE` bật (mặc định bật ở production).

Code: `backend/src/modules/identity/domain/session-tokens.ts`, `backend/src/modules/identity/identity.module.ts`, `backend/src/core/auth/service-token.ts`, `frontend/packages/api-client/src/http.ts`.

### 2.2. Định dạng request và response

- JSON UTF-8, tên trường `snake_case` như backend trả; thời gian dạng ISO 8601 UTC; payload thiết bị dùng unix giây (`ts`).
- Giới hạn thân request: **10 KB** JSON chung · **32 KB** cho `/api/service/agent/**` · **4 MB** `application/octet-stream` (upload firmware) · **200 KB** `image/jpeg` (ảnh camera; quá cỡ → 413 `PAYLOAD_TOO_LARGE`).
- Lỗi Backend: `{"error": "UPPER_SNAKE_CODE", "detail": "english detail"}` — client đổi mã thành câu tiếng Việt có hướng dẫn (bất biến 10). Lỗi AI Agent khác dạng: `{"error": "CODE", "message": "câu tiếng Việt"}`.
- Id trên URL sai định dạng → **404**, không phải 400.
- Danh sách có phân trang trả `{items, total, page, limit}`, query `page`, `limit` (mỗi API một trần).
- Mã thành công: **201** cho thao tác tạo (claim, đăng ký, mời thành viên, tạo luật/lịch/nhà/nhân viên/grant, cấp mã kích hoạt, upload firmware, ảnh camera, số liệu AI); **202** cho lệnh gateway (chạy nền); **204** không thân cho đăng xuất, đổi mật khẩu, đánh dấu đã đọc, xoá luật/thành viên/thiết bị/log/nhân viên, rời nhà, từ chối lời mời, thu hồi mã kích hoạt.

### 2.3. Giới hạn tần suất

| Đường | Giới hạn | Khoá đếm |
|---|---|---|
| `/api/**` (chung) | 6000 request / 5 phút | IP (bỏ qua 2 đường thiết bị bên dưới) |
| `POST /api/{dashboard,portal,mobile}/auth/login` | 10 / 15 phút **và** 10 / 15 phút | IP **và** sha256 của tên đăng nhập/email |
| `POST /api/{portal,mobile}/auth/register` | 10 / giờ (chung 2 kênh) | IP |
| `POST /api/mobile/auth/refresh` | 60 / 15 phút | IP |
| `POST /api/{portal,mobile}/claim` | 20 / giờ | IP |
| `POST /api/{portal,mobile}/devices/:id/commands` | 60 / phút | IP |
| `POST /api/device/data` | 60 / phút + 20 lần bị từ chối xác thực / 15 phút | IP · `ip\|gateway_id` |
| `POST /api/device/camera/snapshot` | 30 / phút + 20 lần bị từ chối / 15 phút | IP · `ip\|X-Gateway-Id` |
| `/api/service/**` | 30 lần **sai token** / 15 phút | IP |
| `POST /api/auth/login` (cũ) | 10 / 15 phút | IP |
| nginx `/api/agent/` | 30 request / phút | IP |
| AI Agent | 10 / phút mỗi người, 200 / ngày mỗi nhà | sha256 credential, `home_id` |

Vượt giới hạn → 429 `TOO_MANY_REQUESTS` (Backend) hoặc 429 của nginx/Agent. Lỗi xác thực trên đường HTTP của thiết bị **không** khoá gateway (chống kẻ ngoài khoá oan) — chỉ chặn theo khoá đếm.

Code: `backend/src/core/http/rate-limit.ts`, `infra/nginx/nginx.conf`, `agent/src/smarthome_agent/ratelimit.py`.

### 2.4. Phân quyền hai tầng

Tầng 1 — **vai trò hệ thống** quyết định kênh: `admin`, `operator` → `/api/dashboard`; `user` → `/api/portal` và `/api/mobile` (nhân viên đăng nhập kênh khách → 403 `USE_DASHBOARD`).

Tầng 2 — **vai trò trong nhà** quyết định hành động:

| Quyền | OWNER (Chủ nhà) | MEMBER (Thành viên) |
|---|---|---|
| `view` (xem nhà, phòng, thiết bị, lịch) | ✓ | ✓ |
| `control_device` (lệnh, hẹn giờ) | ✓ | ✓ |
| `rename` (đổi tên nhà/phòng/thiết bị) | ✓ | ✓ |
| `view_automation` | ✓ | ✓ |
| `create_automation` (tạo luật, nhận/bỏ gợi ý) | ✓ | ✓ |
| `manage_any_rule` (sửa/xoá luật của người khác) | ✓ | — |
| `manage_members` (mời, xoá) | ✓ | — |
| `leave` (rời nhà) | — | ✓ |

Thành viên thấy mọi thiết bị/phòng của nhà, không có hạn truy cập (đổi 2026-12-04: trước có 4 role, GUEST có hạn + thiết bị chỉ định).

- Nhà tạm ngưng (`suspended`): vẫn đọc được, mọi thao tác ghi/điều khiển → 409 `HOME_SUSPENDED`.
- Operator xem dữ liệu nhà đã có chủ phải có grant còn hạn trong `operator_home_access`, thiếu → 403 `ACCESS_GRANT_REQUIRED`.
- Client chỉ phản chiếu ma trận để ẩn/hiện nút (`can_control`, `can_edit`, `can_cancel`…); Backend là nơi cưỡng chế.

Code: `backend/src/modules/homes/domain/permissions.ts`, `backend/src/modules/homes/domain/access-policy.ts`, `backend/src/modules/devices/domain/console-access.ts`.

---

## 3. GIAO DIỆN NGƯỜI DÙNG

Mọi chữ hiển thị bằng tiếng Việt; lỗi hiện câu hướng dẫn, không hiện mã thô (bất biến 10). Màn hình không bao giờ hiển thị secret, mật khẩu Wi-Fi hay token (bất biến 1, 2).

### 3.1. Web console — cổng Admin (`/admin/*`) và Operator (`/operator/*`)

Next.js 16 + React 19 + SWR, một app `apps/web` chứa cả 3 cổng (mỗi vai trò một cổng, nginx tách host `admin.localhost` / `operator.localhost`); trang chỉ ghép tính năng từ các module `@shh/*`. Đường dẫn trang trong bảng là **sau tiền tố cổng** (vd `/admin/dashboard`, `/operator/dashboard`). Mọi đường API dưới đây có tiền tố `/api/dashboard`.

| Trang | Mục trên sidebar | Nội dung | API chính | Ai dùng |
|---|---|---|---|---|
| `/login` | — | Đăng nhập tên + mật khẩu | `POST /auth/login`, `GET /auth/me` | Cả hai |
| `/forgot-password` | — | Hướng dẫn liên hệ quản trị viên (không gọi API) | — | Cả hai |
| `/dashboard` | Tổng quan › Dashboard | Số liệu tổng hợp, badge sidebar | `GET /stats/admin` (Admin), `GET /stats/operator` (Operator), `GET /stats/badges` | Cả hai |
| `/customers`, `/customers/[id]` | Khách hàng (Operator: Hỗ trợ khách hàng) › Customers | Tìm khách; nhà, bảo hành, lịch sử kích hoạt của khách | `GET /customers?q=`, `GET /customers/:id` | Cả hai |
| `/smart-homes`, `/smart-homes/[id]` | › Smart Homes | Danh sách/tạo nhà; chi tiết: chủ, gateway, phòng, thiết bị, thành viên, luật, dòng thời gian; giao chủ nhà; cấp/thu hồi mã kích hoạt; Operator mở quyền khẩn cấp vào nhà | `GET\|POST /smart-homes`, `GET\|PATCH /smart-homes/:id`, `POST /smart-homes/:id/{assign-owner, activation-codes, activation-codes/revoke, access-requests}`, `GET /automation?home_id=`, `PATCH /automation/:id` | Cả hai (đổi trạng thái nhà, bật/tắt luật: Admin) |
| `/gateways/register` | Thiết bị › Đăng ký Gateway | Gắn gateway + node/camera thật (id và secret đã nạp NVS) vào tài khoản khách | `POST /smart-homes/register-gateway` | Cả hai (chuyển thiết bị từ nhà khác: Admin) |
| `/gateways`, `/gateways/[id]` | › Gateways | Danh sách, chi tiết + node + log; khởi động lại; khôi phục cài đặt gốc | `GET /gateways`, `GET /gateways/:id`, `POST /gateways/:id/{restart, factory-reset}` | Cả hai |
| `/devices`, `/devices/[id]` | › Devices | Lọc thiết bị; chi tiết + lệnh gần đây; đổi tên/nhà/phòng; khoá/mở; xoá; biểu đồ; điều khiển thiết bị ảo | `GET /devices`, `GET\|PATCH\|DELETE /devices/:id`, `PATCH /devices/:id/status`, `GET /devices/:id/telemetry`, `GET /simulator/status`, `POST /simulator/devices/:id/{power, door}` | Cả hai (xoá: Admin) |
| `/ota` | › OTA & Firmware | Phiên bản firmware, đợt triển khai | `GET\|POST /firmware`, `PATCH /firmware/:id`, `GET\|POST /ota/deployments`, `POST /ota/deployments/:id/rollback` | Xem: cả hai; ghi: Admin |
| `/ai-usage` | Trí tuệ nhân tạo › AI Usage | Chi phí, token, độ trễ LLM; bảng giá model; ngân sách ngày; tỷ giá VNĐ | `GET /ai-usage/{summary, calls, prices}`, `POST /ai-usage/prices[/sync]`, `PUT\|DELETE /ai-usage/prices/:id`, `PUT /ai-usage/settings` | Xem: cả hai; ghi: Admin |
| `/notifications` | Giám sát › Notification Center | Thông báo nhân viên | `GET /notifications`, `PATCH /notifications/:id/read`, `PATCH /notifications/read-all` | Cả hai |
| `/logs/[category]` | › Logs | Nhật ký theo nhóm, lọc nhà/mức/thời gian/người | `GET /logs/:category`, `DELETE /logs/:category` (Admin) | Admin: 10 nhóm; Operator: `gateway`, `device`, `provision`, `automation`, `ota` |
| `/team` | Quản trị hệ thống › Team & Roles | Tài khoản nhân viên | `GET\|POST /team`, `PATCH\|DELETE /team/:id` | Chỉ Admin |
| `/team/access` | › Operator Access | Cấp/thu hồi quyền Operator vào nhà | `GET\|POST /operator-access`, `POST /operator-access/:id/revoke` | Chỉ Admin |

Đăng ký Gateway nhận secret do người nạp board nhập vào; response **không bao giờ** trả lại secret (bất biến 1).

Code: `frontend/apps/web/src/app/{admin,operator}/**/page.tsx`, `frontend/apps/web/src/config/nav/{admin,operator}.ts`, `frontend/packages/api-client/src/dashboard/`, `frontend/packages/modules/*/src/features/`.

### 3.2. Web khách hàng — cổng khách (gốc `/`)

Cổng web cho chủ nhà và người nhà (host `localhost` qua nginx; dev `http://localhost:3000`); mọi đường API có tiền tố `/api/portal` trừ khi ghi khác.

| Trang | Mục trên sidebar | Nội dung | API chính |
|---|---|---|---|
| `/login`, `/register` | — | Đăng nhập bằng email hoặc mã người dùng (`ten#1234`); đăng ký email + mật khẩu + họ tên | `POST /auth/login`, `POST /auth/register`, `GET /auth/me` |
| `/forgot-password` | — | Hướng dẫn lấy lại quyền truy cập (không gọi API) | — |
| `/home` | Nhà của tôi › Tổng quan | Tổng quan nhà (gateway, khí hậu theo phòng, cảnh báo, gợi ý) + lưới "Điều khiển nhanh" | `GET /homes`, `GET /homes/:id/overview`, `POST /devices/:id/commands` |
| `/rooms`, `/rooms/[id]` | › Phòng | Danh sách phòng; chi tiết phòng + công tắc thiết bị; đổi tên | `GET /rooms/:id`, `PATCH /rooms/:id` |
| `/devices`, `/devices/[id]` | › Thiết bị | Danh sách; chi tiết: điều khiển (bật/tắt, điều hoà 16–30 °C, học mã IR), biểu đồ nhiệt/ẩm 24 h/7 ngày, camera xem trực tiếp + ảnh đã chụp, hẹn giờ cho thiết bị | `GET\|PATCH /devices/:id`, `GET /devices/:id/telemetry?range=`, `POST /devices/:id/commands`, `GET /devices/:id/snapshots`, `GET /snapshots/:id/image`, WS `/api/portal/cameras/:id/live`, `POST /homes/:id/schedules` |
| `/schedules` | Tiện ích › Hẹn giờ | Lịch sắp chạy / lịch sử; tạo, huỷ | `GET /homes/:id/schedules?scope=`, `POST /homes/:id/schedules`, `POST /schedules/:id/cancel` |
| `/automation` | › Tự động hoá (badge gợi ý) | Luật IF/THEN, lịch sử chạy, gợi ý thói quen | `/homes/:id/automations`, `/automations/:id[/history]`, `/homes/:id/suggestions`, `/suggestions/:id/{accept, dismiss}` |
| `/notifications` | › Thông báo (badge chưa đọc) | Thông báo theo nhà | `GET /notifications`, `PATCH /notifications/{:id/read, read-all}` |
| `/members` | Gia đình › Thành viên | Thành viên của nhà + lời mời đang chờ của tôi | `/homes/:id/members[/invite]`, `/members/:id`, `/homes/:id/leave`, `/invitations[/:id/accept\|decline]` |
| `/claim` | › Thêm Smart Home | Nhập mã kích hoạt hoặc nội dung QR | `POST /claim` |
| `/profile` | Tài khoản › Hồ sơ | Sửa hồ sơ, đổi mật khẩu | `GET\|PATCH /me/profile`, `POST /me/password` |
| Header (mọi trang) | — | Chọn nhà, chuông thông báo, nút **Trợ lý** (micro): khung chat giọng nói/chữ, xác nhận/từ chối đề xuất | `POST /api/agent/homes/:id/{voice, messages}`, `GET\|POST /agent/requests/:id[/confirm\|/reject]` |

- **Cập nhật dữ liệu:** web không dùng WebSocket realtime, SWR tự hỏi lại: tổng quan/chi tiết **2 s**, ảnh camera **15 s**, thông báo **15 s**, biểu đồ **60 s**. Riêng camera trực tiếp dùng WebSocket (mục 5.2).
- **Ghi âm cho Trợ lý:** `MediaRecorder` của trình duyệt, tự dừng ở 30 s, gửi audio thô với `Content-Type` = định dạng ghi và `X-Audio-Duration-Ms`.
- Chưa có nhà nào → trang chặn hiện lời mời đang chờ + hướng dẫn thêm nhà.
- Ảnh camera dùng thẳng `<img src="/api/portal/snapshots/<id>/image">` (GET không cần `X-Portal`, cookie tự gửi).

Code: `frontend/apps/web/src/app/(customer)/**`, `frontend/apps/web/src/config/nav/customer.ts`, `frontend/packages/api-client/src/portal/{client,keys,types}.ts`, `frontend/packages/modules/ai/src/api/{assistant.api,useVoiceRecorder}.ts`.

### 3.3. App Mobile (Flutter, khách hàng)

Thanh điều hướng dưới: **Trang chủ · Tự động · (nút micro Trợ lý ở giữa) · Thông báo · Hồ sơ**. Màn hình của tính năng khác mở bằng named route (`/devices`, `/devices/detail`, `/devices/camera-live`, `/homes/room`, `/homes/members`, `/homes/invitations`, `/homes/claim`, `/register`). Mọi đường API có tiền tố `/api/mobile`.

| Màn hình | Mở từ | Nội dung | API chính |
|---|---|---|---|
| Splash | Khởi động | Kiểm phiên đã lưu; mất mạng thì giải thích + thử lại | `GET /auth/me`, `POST /auth/refresh` |
| Đăng nhập / Đăng ký / Quên mật khẩu | Splash | Email hoặc `ten#1234` + mật khẩu; đăng ký; trang hướng dẫn | `POST /auth/login`, `POST /auth/register` |
| Onboarding | Chưa có nhà | Thêm nhà bằng mã/QR hoặc nhận lời mời | `POST /claim`, `GET /invitations` |
| Trang chủ | Tab | Tên nhà + vai trò, gateway, khí hậu theo phòng, thiết bị đang bật, cảnh báo, gợi ý AI, điều khiển nhanh, mục **Camera** (ảnh mới nhất + "Xem trực tiếp"), đổi nhà | `GET /homes`, `GET /homes/:id/overview`, `POST /devices/:id/commands`, `GET /devices/:id/snapshots` |
| Thiết bị | "Tất cả thiết bị" | Mọi thiết bị theo phòng, bộ lọc, điều khiển | như trên |
| Chi tiết phòng | Chạm tên phòng | Đồng hồ khí hậu, bộ đếm, danh sách thiết bị realtime | `GET /rooms/:id` |
| Chi tiết thiết bị | Chạm thiết bị | Bật/tắt; điều hoà 16–30 °C + học mã IR; biểu đồ; hẹn giờ; camera: ảnh + xem trực tiếp | `GET /devices/:id`, `GET /devices/:id/telemetry`, `POST /devices/:id/commands`, `GET /snapshots/:id/image`, WS `/api/mobile/cameras/:id/live` |
| Tự động | Tab | Hai tab con **Hẹn giờ \| Tự động hoá**; form tạo lịch; soạn luật; lịch sử luật | `/homes/:id/schedules`, `/schedules/:id/cancel`, `/homes/:id/automations`, `/automations/:id[/history]`, `/homes/:id/suggestions` |
| Thông báo | Tab | Nhà hiện tại hoặc mọi nhà; đánh dấu đã đọc | `GET /notifications`, `PATCH /notifications/{:id/read, read-all}` |
| Hồ sơ | Tab | Tài khoản, nhà của tôi, thành viên, lời mời, giới thiệu, đăng xuất; sửa hồ sơ; đổi mật khẩu (xong thì đăng xuất) | `GET\|PATCH /me/profile`, `POST /me/password`, `POST /auth/logout` |
| Thành viên / Mời / Lời mời của tôi | Hồ sơ | OWNER mời (chỉ role `MEMBER`) và xoá thành viên | `/homes/:id/members[/invite]`, `/members/:id`, `/homes/:id/leave`, `/invitations/:id/{accept, decline}` |
| Thêm nhà (Claim) | Hồ sơ, bộ chọn nhà, Onboarding | Quét QR (`mobile_scanner`), nhập mã khi không có camera | `POST /claim` |
| Trợ lý | Nút micro giữa thanh dưới | Chạm để mở, **giữ để nói** (`record`), hoặc gõ chữ; xác nhận/từ chối đề xuất | `POST <AGENT_BASE_URL>/homes/:id/{voice, messages}` (Bearer), `POST /agent/requests/:id/{confirm, reject}` |

- **Realtime:** WebSocket `/api/mobile/ws` (mục 5.1) cập nhật trạng thái thiết bị, số đo, ảnh mới, thông báo.
- **Cấu hình chạy** (`--dart-define`): `API_BASE_URL` (origin backend, không có `/api`), `AGENT_BASE_URL` (mặc định `<API_BASE_URL>/api/agent`), `API_CA_PEM_BASE64` (CA nội bộ khi đi qua nginx HTTPS), `USE_MOCK=true` (dữ liệu giả của `user01`).
- Token lưu trong `flutter_secure_storage`; 401 → tự refresh 1 lần rồi gọi lại.

Code: `mobile/lib/app/shell/app_shell_page.dart`, `mobile/lib/core/navigation/app_routes.dart`, `mobile/lib/core/config/app_config.dart`, `mobile/lib/core/network/api_client.dart`, `mobile/lib/modules/*/features/**`.

### 3.4. Màn hình Gateway (LCD 4,3" 800×480, cảm ứng GT911)

```
┌ Gateway Smart Home ······························ Th 7 14/11/2026  21:05:33 ┐
│ [CAMERA     ] │ Camera       hình trực tiếp 448×336                       │
│ [LIVING ROOM] │ Living room  nhiệt độ, độ ẩm + công tắc quạt, điều hoà,   │
│ [THIẾT BỊ   ] │              đèn                                          │
│               │ Thiết bị     bảng thiết bị đã ghép: kết nối, RSSI, lần    │
│               │              cuối thấy                                    │
└ dòng trạng thái ···························· WiFi <ip> · Máy chủ OK ┘
```

- Chạm mục bên trái đổi trang; có chuyển động camera → tự sang trang Camera rồi quay lại sau 30 s (`GW_CAMERA_LIVE_ON_MOTION_S`).
- Công tắc ở trang Living room điều khiển **tại chỗ** — Gateway gửi thẳng ESP-NOW tới Node, không qua Server; Server biết trạng thái mới qua số đo kế tiếp của Node. Lệnh thất bại → công tắc trở về trạng thái thật.
- Bảng Thiết bị: chấm đỏ/vàng/xanh theo kết nối Gateway ↔ thiết bị; Node coi là mất kết nối sau 90 s không thấy gói (`GW_NODE_OFFLINE_S`).

Code: `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting/components/ui/{include/gw_ui.h,src/gw_ui.c}`; hướng dẫn: [MAN_HINH_GATEWAY](guides/MAN_HINH_GATEWAY.md).

### 3.5. Màn hình Node phòng khách (TFT 3,5" ILI9488 480×320, cảm ứng XPT2046)

```
┌ Living Room                        Th 7, 14/11/2026  21:05  ● ┐  ● = kết nối Gateway
│ [ Nhiệt độ           °C ]   [ Độ ẩm                   % ]     │
│ [ Đèn         (công tắc) ]   [ Quạt           (công tắc) ]     │
│ [ Điều hòa                                   (công tắc) ]     │
└ (wifi)  dòng thông báo ───────────────────────────────────────┘
```

- Chạm ô **Điều hòa** mở bảng: nhiệt độ đặt, học mã IR từ remote thật.
- LED WS2812 báo trạng thái (đỏ nháy chậm = chưa ghép nối Gateway) — chỉ khi gắn thêm, PCB hiện tại không có, mặc định tắt; loa MAX98357A bíp khi bật/tắt và phát âm báo khởi động.
- Chưa cấp phát hoặc chưa ghép nối: màn hình, cảm biến, tải vẫn chạy (điều khiển tại chỗ), góc phải báo "Chưa ghép nối Gateway".

Code: `firmware/esp32_s3_firmware_node/components/ui/{include/node_ui.h,src/node_ui.c}`, `components/application/src/node_app.c`; hướng dẫn: [MAN_HINH_NODE](guides/MAN_HINH_NODE.md), [HOC_MA_IR_DIEU_HOA](guides/HOC_MA_IR_DIEU_HOA.md).

---

## 4. REST API CỦA BACKEND

Kiểu dữ liệu (`MyHome`, `CustomerDevice`, `Schedule`…) xem [Phụ lục A](#phụ-lục-a--kiểu-dữ-liệu-chính).

### 4.1. Xác thực — 3 kênh

| Method | Đường (sau tiền tố kênh) | Kênh | Thân request | Phản hồi |
|---|---|---|---|---|
| POST | `/auth/login` | dashboard | `{username, password, portal?: "admin"\|"operator"}` | 200 `{user: MeUser}` + cookie `sh_admin`/`sh_operator` |
| POST | `/auth/login` | portal | `{email, password}` — `email` nhận cả email lẫn `user_tag` | 200 `{user}` + cookie `sh_user` |
| POST | `/auth/login` | mobile | như portal | 200 `TokenResponse` |
| POST | `/auth/register` | portal, mobile | `{email, password, full_name, phone?}` | 201 `{user}` + cookie / 201 `TokenResponse` |
| POST | `/auth/refresh` | mobile | `{refresh_token}` | 200 `TokenResponse` (token cũ bị thay; dùng lại token đã thay → thu hồi cả họ) |
| POST | `/auth/logout` | cả 3 | mobile: `{refresh_token}` | 204 |
| GET | `/auth/me` | cả 3 | — | 200 `{user: MeUser}` |

- `MeUser` = `{id, role, username, email, display_name, customer_id, user_tag}`.
- `TokenResponse` = `{access_token, refresh_token, token_type: "Bearer", expires_in: 900, refresh_expires_in: 2592000, user}`.
- Router `/auth` của dashboard và portal kiểm `X-Portal` (chống CSRF); mobile thì không.

Code: `backend/src/modules/identity/features/{login,register,refresh-session,logout,get-me}/`.

### 4.2. Kênh khách hàng — `/api/portal/**` và `/api/mobile/**`

Hai kênh dùng **chung handler** (mỗi module gắn route qua móc `customer`); khác nhau ở cách xác thực và kênh ghi nhận (`web` / `mobile`). Ví dụ `GET /homes` = `GET /api/portal/homes` = `GET /api/mobile/homes`.

| Nhóm | Method + đường | Quyền trong nhà | Thân / query | Phản hồi |
|---|---|---|---|---|
| Kích hoạt | `POST /claim` | — | `{code}` hoặc `{qr_payload}` (QR dạng `SH1:<code>:<sig16>`) | 201 `{home, role: "OWNER"}` (1 transaction) |
| Nhà | `GET /homes` | thành viên | — | 200 `MyHome[]` |
| | `GET /homes/:homeId/overview` | `view` | — | 200 `HomeOverview` |
| | `PATCH /homes/:homeId` | `rename` | `{name?, address?}` | 200 `Home` |
| Phòng | `GET /rooms/:roomId` | `view` | — | 200 `RoomDetail` |
| | `PATCH /rooms/:roomId` | `rename` | `{name}` | 200 `RoomSummary` |
| Thiết bị | `GET /devices/:deviceId` | `view` | — | 200 `DeviceDetail` |
| | `PATCH /devices/:deviceId` | `rename` | `{device_name}` | 200 `CustomerDevice` |
| | `GET /devices/:deviceId/telemetry` | `view` | `?range=24h\|7d` | 200 `Telemetry` (gộp theo 300 s / 3600 s) |
| | `POST /devices/:deviceId/commands` | `control_device` | `DeviceCommandBody` (bên dưới) | 200 `DeviceCommandResult` |
| Camera | `GET /devices/:deviceId/snapshots` | `view` | `?limit=1..50` (mặc định 20) | 200 `{device_id, items: CameraSnapshot[]}` mới nhất trước |
| | `GET /snapshots/:snapshotId/image` | `view` | — | 200 `image/jpeg` (`Cache-Control: private, max-age=86400, immutable`) |
| Hẹn giờ | `GET /homes/:homeId/schedules` | `view` | `?scope=upcoming\|history&limit=1..100` | 200 `{items: Schedule[]}` |
| | `POST /homes/:homeId/schedules` | `control_device` | `ScheduleInput` | 201 `Schedule` |
| | `POST /schedules/:scheduleId/cancel` | người tạo hoặc OWNER | — | 200 `Schedule` |
| Trợ lý AI | `GET /agent/requests/:requestId` | người tạo | — | 200 `AgentRequestDetail` |
| | `POST /agent/requests/:requestId/confirm` | người tạo + `control_device` từng thiết bị | `{request_hash, step_indexes}` | 200 `{request_id, status: "completed", results: Schedule[]}` |
| | `POST /agent/requests/:requestId/reject` | người tạo | — | 200 `{request_id, status: "rejected"}` |
| Tự động hoá | `GET /homes/:homeId/automations` | `view_automation` | — | 200 `AutomationRule[]` |
| | `POST /homes/:homeId/automations` | `create_automation` | `CreateAutomationInput` | 201 `AutomationRule` |
| | `PATCH /automations/:ruleId` | OWNER mọi luật; MEMBER luật của mình | `UpdateAutomationInput` (có `enabled`) | 200 `AutomationRule` |
| | `DELETE /automations/:ruleId` | như trên | — | 204 |
| | `GET /automations/:ruleId/history` | `view_automation` | `?limit=` (mặc định 20, tối đa 100) | 200 `AutomationHistoryEntry[]` |
| Gợi ý thói quen | `GET /homes/:homeId/suggestions` | `view_automation` | — | 200 `HabitSuggestion[]` |
| | `POST /suggestions/:id/accept` | `create_automation` | — | 200 `{suggestion, rule}` (tạo luật — bất biến 8) |
| | `POST /suggestions/:id/dismiss` | `create_automation` | `{reason?}` | 200 `{suggestion}` |
| Thành viên | `GET /homes/:homeId/members` | `view` | — | 200 `PortalMember[]` |
| | `POST /homes/:homeId/members/invite` | `manage_members` | `InviteMemberInput` = `{email, name, role?: "MEMBER"}` (role khác → 400 `INVALID_INPUT`) | 201 `PortalMember` |
| | `DELETE /members/:memberId` | `manage_members` | — | 204 |
| | `POST /homes/:homeId/leave` | `leave` (OWNER → 403 `OWNER_CANNOT_LEAVE`) | — | 204 |
| Lời mời | `GET /invitations` | — | — | 200 `Invitation[]` |
| | `POST /invitations/:id/accept` | — | — | 200 `MyHome` |
| | `POST /invitations/:id/decline` | — | — | 204 |
| Thông báo | `GET /notifications` | — | `?home_id=&limit=` (mặc định 50, tối đa 200) | 200 `{notifications, unread_count}` |
| | `PATCH /notifications/:id/read`, `PATCH /notifications/read-all` | — | — | 204 |
| Hồ sơ | `GET /me/profile` | — | — | 200 `CustomerProfile` |
| | `PATCH /me/profile` | — | `{full_name?, phone?, address?}` | 200 `CustomerProfile` |
| | `POST /me/password` | — | `{current_password, new_password}` | 204 (thu hồi mọi refresh token) |

**Lệnh thiết bị** — `DeviceCommandBody`, chỉ cho relay (`category = "relay"`):

| `action` | Thêm trường | Áp cho | Lệnh MQTT gửi Gateway | Chờ ack |
|---|---|---|---|---|
| `turn_on`, `turn_off` | — | đèn, quạt, điều hoà | `turn_on` / `turn_off` | ≤ 5 s |
| `set_temp` | `temperature: 16..30` | điều hoà (`appliance = "ac"`) | `set_temp_<NN>` | ≤ 5 s |
| `learn_code` | `slot: "off" \| 16..30` | điều hoà | `learn_off` / `learn_t<NN>` | ≤ 15 s (Node chờ bấm remote ≤ 10 s) |

Thứ tự kiểm: không tồn tại / nhà không thuộc quyền → 404 · thiếu quyền → 403 · không phải relay hoặc sai loại tải → 400 `NOT_CONTROLLABLE` · bị khoá → 409 `DEVICE_BLOCKED` · nhà tạm ngưng → 409 `HOME_SUSPENDED` · offline (không thấy > 90 s) → 409 `DEVICE_OFFLINE` · không ack → 504 `TIMEOUT` · Node báo lỗi → 502 `COMMAND_FAILED`. Thành công: cập nhật trạng thái, phát sự kiện `device_state`, ghi `user_behavior_logs` (trừ `learn_*`) và audit.

**Hẹn giờ một lần** — `ScheduleInput`:

```json
{ "device_id": 41,
  "action": "turn_on | turn_off | set_temp",
  "temperature": 26,
  "when": { "at": "20:00", "date": "2026-11-15" } }
```

`when` có **đúng một** dạng: `{at: "HH:MM", date?: "YYYY-MM-DD"}` hoặc `{after_minutes: 1..10080}`, quy đổi theo múi giờ của nhà, phải nằm trong `[now + 30 s, now + 7 ngày]`. Mỗi nhà tối đa 50 lịch đang chờ (409 `SCHEDULE_LIMIT`). Worker chạy lịch mỗi 5 s qua đúng hàm gửi lệnh ở trên. Chi tiết trạng thái và `error_code`: [API_DESIGN](API_DESIGN.md) mục 5.1 "Hẹn giờ một lần".

Code: `backend/src/modules/*/` — file `<module>.module.ts` là bảng route; logic lệnh ở `modules/control/features/send-device-command/`, hẹn giờ ở `modules/schedules/`, Trợ lý ở `modules/agent/`.

### 4.3. Kênh Dashboard — `/api/dashboard/**`

Sau `requireDashboard("admin", "operator")`. Cột **Ai** ghi giới hạn thêm trong handler.

| Nhóm | Method + đường | Thân / query | Phản hồi | Ai |
|---|---|---|---|---|
| Thống kê | `GET /stats/badges` | — | `ConsoleBadges` | cả hai |
| | `GET /stats/operator` · `GET /stats/admin` | — | `OperatorStats` · `AdminStats` | Operator · Admin |
| Khách hàng | `GET /customers` | `?q=` | `Customer[]` | cả hai |
| | `GET /customers/:id` | — | `CustomerDetail` | cả hai |
| Nhà | `GET /smart-homes` | `?status=&q=` | `SmartHomeRow[]` | cả hai |
| | `POST /smart-homes` | `{name, package: "KIT_A"\|"KIT_B", address?, expected_owner_name?}` | 201 `{home, rooms, gateway, devices, nodes, activation: {code, qr_payload, expires_at}}` — tạo nhà kèm bộ KIT + mã kích hoạt (bản rõ chỉ trả **một lần**) | cả hai |
| | `POST /smart-homes/register-gateway` | `RegisterGatewayInput` (`customer_id`, `home_name`, `gateway{device_id, secret}`, `nodes[{kind: "node"\|"camera", device_id, secret, room_name?}]`, `transfer?`) | 201 `RegisterGatewayResult` (không có secret); 409 `DEVICE_IN_OTHER_HOME` | cả hai; `transfer` chỉ Admin |
| | `GET /smart-homes/:id` | — | `SmartHomeDetail` | Operator cần grant với nhà đã có chủ |
| | `PATCH /smart-homes/:id` | `{name?, address?, status?: "active"\|"suspended"}` | `SmartHomeDetailHome` | Operator chỉ sửa nhà chưa có chủ; đổi `status`: Admin |
| | `POST /smart-homes/:id/assign-owner` | `{customer_id}` hoặc `{user_tag}` | `SmartHomeDetailHome` | cả hai |
| | `POST /smart-homes/:id/activation-codes` | — | 201 `{code, qr_payload, expires_at}` (bản rõ chỉ trả **một lần**) | cả hai |
| | `POST /smart-homes/:id/activation-codes/revoke` | — | 204 | cả hai |
| | `POST /smart-homes/:id/access-requests` | `{reason, duration_hours}` | 201 `OperatorAccessGrant` — quyền khẩn cấp ("break-glass") có hiệu lực ngay, báo Admin, audit mức warning, tối đa 5 grant / 24 giờ | Operator |
| Grant Operator | `GET /operator-access` · `POST /operator-access` · `POST /operator-access/:id/revoke` | `{operator_id, home_id, reason, duration_hours}` | `OperatorAccessGrant` | Admin |
| Gateway | `GET /gateways` · `GET /gateways/:id` | — | `Gateway[]` · `GatewayDetail` | cả hai |
| | `POST /gateways/:id/restart` · `POST /gateways/:id/factory-reset` | — | 202 `{command_id}` | cả hai (factory-reset nhà đã có chủ: cần grant) |
| Thiết bị | `GET /devices` | `?home_id=&category=&status=&q=&include_gateways=1` | `ConsoleDevice[]` | cả hai |
| | `GET /devices/:id` | — | `{device: ConsoleDevice, recent_commands}` | cả hai |
| | `PATCH /devices/:id` | `{device_name?, home_id?, room_id?}` | `ConsoleDevice` | cả hai |
| | `PATCH /devices/:id/status` | `{status: "active"\|"inactive"\|"blocked"}` | `ConsoleDevice` | cả hai |
| | `DELETE /devices/:id` | — | 204 | Admin |
| | `GET /devices/:id/telemetry` | `?range=24h\|7d` | `Telemetry` | cả hai |
| Tự động hoá | `GET /automation` · `PATCH /automation/:id` | `?home_id=` · `{enabled}` | `AutomationRule[]` · `AutomationRule` | xem: cả hai; bật/tắt: Admin |
| Gợi ý AI | `POST /ai/suggestions/run` | — | `{homes_scanned, suggestions_created}` | Admin |
| Firmware | `GET /firmware` | — | `FirmwareVersion[]` | cả hai |
| | `POST /firmware` | thân `application/octet-stream` ≤ 4 MB; query `type`, `version`, `stable`, `file_name?`, `release_notes?` | 201 `FirmwareVersion` | Admin |
| | `PATCH /firmware/:id` | `{stable}` | `FirmwareVersion` | Admin |
| OTA | `GET /ota/deployments` · `POST /ota/deployments` · `POST /ota/deployments/:id/rollback` | `{firmware_id, scope: "fleet"\|"home", target_home_id?}` | `OtaDeployment` | xem: cả hai; ghi: Admin |
| Nhật ký | `GET /logs/:category` | `?home_id=&severity=&from=&to=&actor=&q=&page=&limit=` (limit mặc định 50, tối đa 200) | `Paginated<LogEntry>` | theo nhóm (mục 3.1) |
| | `DELETE /logs/:category` | `{ids: number[]}` (≤ 500) | 204 | Admin |
| Thông báo | `GET /notifications` · `PATCH /notifications/:id/read` · `PATCH /notifications/read-all` | — | `{notifications, unread_count}` · 204 | cả hai |
| Nhân viên | `GET /team` · `POST /team` · `PATCH /team/:id` · `DELETE /team/:id` | `{username, password, role}` · `{password?, status?}` | `StaffAccount[]` · 201 `StaffAccount` · `StaffAccount` · 204 | Admin |
| AI Usage | `GET /ai-usage/summary` | `?range=24h\|7d\|30d` | `AiUsageSummary` | cả hai |
| | `GET /ai-usage/calls` | `?status=&model=&purpose=&limit=` | `AiUsageCall[]` | cả hai |
| | `GET /ai-usage/prices` | — | `AiPriceList` | cả hai |
| | `POST /ai-usage/prices` · `PUT /ai-usage/prices/:id` · `DELETE /ai-usage/prices/:id` | `AiPriceInput` | `AiModelPrice` · 204 | Admin |
| | `POST /ai-usage/prices/sync` | `{apply: boolean}` (false = xem trước) | `AiPriceSyncResult` | Admin |
| | `PUT /ai-usage/settings` | `{daily_budget_usd, usd_to_vnd}` | `AiUsageSettings` | Admin |
| Mô phỏng | `GET /simulator/status` · `POST /simulator/devices/:id/power` · `POST /simulator/devices/:id/door` | — · `{online: boolean}` · `{open: boolean}` | `{enabled}` · `ConsoleDevice` · 204 | cả hai (chỉ thiết bị `is_simulated`) |

Code: `backend/src/modules/{stats,identity,homes,devices,control,automation,recommendations,ota,audit,notifications,ai-usage,simulator}/*.module.ts`; kiểu dữ liệu phía web: `frontend/packages/api-client/src/dashboard/types.ts`.

### 4.4. Kênh dịch vụ nội bộ — `/api/service/**`

Chỉ AI Agent gọi, trong mạng Docker (`backend:5000`). nginx trả **404** cho `/api/service` (mọi kiểu hoa/thường) từ bên ngoài.

| Method + đường | Danh tính thêm | Thân | Phản hồi |
|---|---|---|---|
| `GET /agent/homes/:homeId/context` | Người dùng mà agent thay mặt: `Cookie: sh_user=<…>` chuyển tiếp **hoặc** `X-User-Authorization: Bearer <access>` | — | 200 `{home{id, timezone, local_now, iso_weekday, status}, actor{user_id, home_role}, rooms[{id, name, climate}], devices[{id, name, room_id, appliance, power, level, online, can_control, actions}]}` |
| `POST /agent/homes/:homeId/requests` | như trên | `{input_kind: "voice"\|"text", utterance (1..500), summary (1..200), steps[1..10]: {device_id, action, temperature?, when: {now: true} \| {at, day_offset?} \| {after_minutes}, reason (≤ 255), evidence_span (≤ 200)}}` | 201 `{request_id, status, executed: Schedule[], scheduled: Schedule[], pending: AgentPending\|null, rejected[{index, code}]}` |
| `POST /ai-usage` | — | `{records: […]}` — số liệu từng lần gọi LLM/STT (token, độ trễ, model, lỗi; **không** có nội dung hội thoại) | 201 |

- Backend giữ **luật tất định**: quyền, loại thiết bị, giờ hợp lệ, "lệnh nói rõ" (có động từ + đúng một thiết bị + có giờ nếu hẹn, không phủ định, đoạn `evidence_span` phải có thật trong câu gốc) → chạy ngay (`executed`) hoặc tự hẹn giờ (`scheduled`); còn lại thành bước **chờ xác nhận** (`pending`, hạn 5 phút) — bất biến 8.
- Mọi bước chạm thiết bị đi qua `scheduled_actions` + hàm gửi lệnh chung, ghi `origin = "ai_agent"`.
- Body tới 32 KB; 30 lần sai token / 15 phút / IP → 429.

Code: `backend/src/modules/agent/` (`agent.module.ts`, `features/create-agent-request/`, `features/get-agent-context/`, `domain/step-rules.ts`), `backend/src/modules/ai-usage/features/ingest-usage/`, `backend/src/core/auth/service-token.ts`.

### 4.5. Kênh thiết bị — `/api/device/**` (HTTP)

Gateway gọi qua nginx HTTPS (`location /api/device/`, thân ≤ 512 KB). Không có phiên người dùng.

| Method + đường | Xác thực | Thân | Phản hồi |
|---|---|---|---|
| `POST /api/device/data` | HMAC 2 lớp trong thân (gateway + Node) | Phong bì telemetry v2 — **giống hệt** payload MQTT `gateway/<gw>/data` (mục 7.3) | 200 `{success: true, sensor_id, gateway_id, received_at}`; 401 `GATEWAY_AUTH_FAIL` / `SENSOR_AUTH_FAIL` (kèm `reason`: `REPLAYED`, …); 401 `PROTOCOL_V1_DISABLED`; 403 `DEVICE_BLOCKED` / `DEVICE_NOT_ACTIVE` / `INVALID_DEVICE_TYPE` |
| `POST /api/device/camera/snapshot` | Header `X-Gateway-Id`, `X-Device-Id` (camera), `X-Timestamp`, `X-Trigger: motion\|request`, `X-Command-Id?`, `X-Signature` (mục 9) | `image/jpeg` ≤ 200 KB | 201 `{snapshot_id}`; 400 thiếu/sai header; 401 sai chữ ký/lệch giờ; 413; 415 |

- Đường HTTP là **dự phòng** khi MQTT mất kết nối; cùng logic xác thực với MQTT (bất biến 4 — chung `telemetry/domain/ingest-auth.ts`, `ingest-common.ts`).
- Lỗi xác thực trên HTTP chỉ ghi audit và tính vào giới hạn theo `ip|gateway_id`, **không** tăng `fail_count` (chỉ lỗi `HMAC_MISMATCH` qua MQTT mới khoá thiết bị).
- Ảnh mới → lưu đĩa `backend/storage/snapshots`, phát sự kiện `camera_snapshot` (WebSocket Mobile).

Code: `backend/src/modules/telemetry/features/ingest-http/`, `backend/src/modules/camera/features/ingest-snapshot/`, `backend/src/modules/camera/domain/gateway-auth.ts`.

### 4.6. Route cũ (Prototype)

Giữ nguyên cho `tests/security/attack_demo*.sh`, không phát triển thêm, không dùng cho tính năng mới. Xác thực cookie `token` (JWT không có `typ`, không dùng được ở kênh mới).

| Tiền tố | Route |
|---|---|
| `/api/auth` | `POST /login`, `POST /logout`, `GET /me` |
| `/api/devices` | `POST /register`, `GET /`, `GET /:id`, `GET /:id/data`, `PATCH /:id/status`, `DELETE /:id` |
| `/api/users` | `GET /`, `POST /`, `PATCH /:id/password`, `DELETE /:id` (admin) |
| `/api/audit-log` | `GET /`; `DELETE /by-type`, `DELETE /bulk`, `DELETE /data-recv` (admin) |
| `/api/notifications` | `GET /`, `PATCH /read-all`, `PATCH /:id/read` (admin) |
| `/api/health` | `GET /` — liveness, không xác thực |

Code: `backend/src/modules/legacy/routes/*.routes.ts`, `backend/src/core/health/health.routes.ts`.

---

## 5. WEBSOCKET

Một listener `upgrade` duy nhất trên HTTP server của Backend định tuyến theo đường dẫn (`core/ws/upgrade-router.ts`); đường lạ bị đóng. Lỗi **trước** khi nâng cấp → phản hồi HTTP thô `{error}` rồi đóng socket; lỗi **sau** khi nâng cấp → mã close của WebSocket. Không log URL, header, token.

### 5.1. Realtime Mobile — `GET /api/mobile/ws`

```mermaid
sequenceDiagram
    participant M as App Mobile
    participant B as Backend
    M->>B: Mở WebSocket /api/mobile/ws
    M->>B: Khung auth kèm access token (trong 10 s)
    B-->>M: {"type":"auth_ok","user_id","home_ids"}
    B-->>M: device_state / telemetry / camera_snapshot / notification / home_changed
    B-->>M: Đóng 4401 khi token hết hạn → app refresh rồi nối lại
```

| Khung server → client | Trường | Khi nào |
|---|---|---|
| `auth_ok` | `user_id`, `home_ids[]` | Xác thực xong |
| `device_state` | `home_id`, `device{id, room_id, online, last_seen, power, status, ac_setpoint, ac_codes}` | Online/offline, bật/tắt, khoá, đổi nhiệt độ đặt |
| `telemetry` | `home_id`, `room_id`, `device_id`, `reading{temperature, humidity, door_open, received_at}` | Có số đo mới |
| `camera_snapshot` | `home_id`, `device_id`, `snapshot{id, trigger, size_bytes, captured_at}` | Camera có ảnh mới |
| `notification` | `home_id`, `notification` (`CustomerNotification`) | Chỉ gửi đúng người nhận |
| `home_changed` | `home_id` | Thành viên/vai trò/tên/phòng/claim đổi → tải lại dữ liệu nhà |

- Client chỉ gửi **một** khung (`auth`, token ≤ 2048 ký tự); khung sau bị bỏ qua. Khung tối đa 4 KB.
- Lọc theo từng kết nối: chỉ nhà mà người dùng là thành viên hiệu lực (dòng `smart_home_members` có `user_id`).
- Đóng **4401**: thiếu/sai token, quá 10 s chưa xác thực, access token hết hạn, đổi mật khẩu/khoá tài khoản (kiểm mỗi 60 s). Đóng **1008**: quá 20 kết nối chưa xác thực / IP hoặc quá 5 kết nối / người dùng.
- Server ping mỗi 30 s; không pong → ngắt. Client chậm (bộ đệm > 1 MB) bị bỏ sự kiện thay vì dồn RAM.

Code: `backend/src/modules/realtime/features/mobile-ws/mobile-ws.gateway.ts`, `backend/src/modules/realtime/domain/ws-connection.ts`, `backend/src/shared/events/event-bus.ts`; phía app: `mobile/lib/modules/realtime/`, `mobile/lib/core/realtime/realtime_source.dart`.

### 5.2. Xem camera trực tiếp — viewer Web và Mobile

| | Web: `GET /api/portal/cameras/:deviceId/live` | Mobile: `GET /api/mobile/cameras/:deviceId/live` |
|---|---|---|
| Trước nâng cấp | ≤ 60 upgrade / phút / IP; `Origin` bắt buộc khớp `Host` hoặc `FRONTEND_URL` (403 `ORIGIN_NOT_ALLOWED`); cookie `sh_user` hợp lệ (401) | ≤ 60 upgrade / phút / IP; không kiểm `Origin`, không đọc cookie |
| Xác thực | Cookie | Khung đầu tiên `{"type":"auth","token":"<access>"}` trong 10 s |
| Quyền | OWNER, MEMBER của nhà chứa camera (mất quyền giữa chừng → 4403) | như Web |

- **Server → client:** tin **nhị phân** = đúng một khung JPEG; tin văn bản `{"type":"state","state":"connecting"|"live"|"reconnecting"|"camera_unavailable"}`. Người xem chậm (`bufferedAmount` > 256 KB) bị bỏ khung, luôn giữ khung mới nhất.
- **Mã close:** `4401` phiên hết hạn/bị thu hồi · `4403` không đủ vai trò · `4404` camera không tồn tại/không thuộc nhà · `4408` camera không phản hồi (20 s chưa có luồng, hoặc mất luồng > 15 s) · `4409` đã đủ 4 người xem · `4429` quá 2 luồng hoặc quá 10 lần mở / phút / người · `4501` camera mô phỏng · `1000` kết thúc bình thường.
- **Phiên do Backend làm chủ** (chỉ trong RAM): người xem đầu tiên → tạo `session_id` (UUID v4) + MQTT `live_start`; người xem cuối rời → chờ 10 s rồi `live_stop`. Audit `CAMERA_LIVE_VIEW_START` / `_END`.

Code: `backend/src/modules/camera/features/live-relay/{live-viewer.controller,live-mobile-viewer.controller,live-viewer.run,live-relay.handler}.ts`, `backend/src/modules/camera/domain/live-session.ts`; phía client: `frontend/packages/modules/devices/src/features/camera-live/`, `mobile/lib/modules/devices/data/camera_live_ws_source.dart`.

### 5.3. Uplink camera — Gateway → Backend, `GET wss://<server>/api/device/camera/live`

```mermaid
sequenceDiagram
    participant V as Người xem
    participant B as Backend
    participant G as Gateway
    participant C as ESP32-CAM
    V->>B: Mở WebSocket xem camera
    B->>G: MQTT live_start (command_id = session_id)
    G->>C: GET /stream (HMAC camera)
    G->>B: WSS /api/device/camera/live (HMAC gateway)
    C-->>G: MJPEG
    G-->>B: Khung JPEG nhị phân
    B-->>V: Khung JPEG nhị phân
```

- **Header khi nâng cấp:** `X-Gateway-Id`, `X-Device-Id` (camera), `X-Session-Id`, `X-Timestamp`, `X-Signature` = HMAC(secret gateway, `<gateway_id>:<ts>:<device_id>:<session_id>`).
- **Kiểm theo thứ tự:** header (400) → gateway tồn tại (401) → `ts` ±300 s (401) → gateway/camera hợp lệ (403/404) → chữ ký (401) → phiên tồn tại và khớp (404 `LIVE_SESSION_NOT_FOUND`) → uplink cũ còn sống (409 `LIVE_UPLINK_BUSY`). Trước tất cả: ≤ 30 upgrade / phút / IP và ≤ 20 lỗi xác thực / 15 phút theo `ip|X-Gateway-Id` (429).
- **Gateway → Server:** nhị phân = một khung JPEG (≤ 200 KB); văn bản `{"type":"status","state":"connecting"|"streaming"|"camera_unavailable"}` (khi đổi trạng thái và mỗi 5 s khi không có khung), `{"type":"end"}` trước khi tự đóng. Gateway giới hạn 15 khung/giây (`GW_CAMERA_RELAY_MAX_FPS`).
- **Nối lại:** mất mạng, 409 hoặc 429 → Gateway nối lại cùng phiên sau 1, 2, 4 s; Server đóng hoặc trả 400/401/403/404 → dừng hẳn.

Code: `backend/src/modules/camera/features/live-relay/{live-uplink.controller,live-relay.dto}.ts`; Gateway: `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting/components/services/{include/gw_camera_relay.h,src/gw_camera_relay.c}`.

---

## 6. AI AGENT

Dịch vụ Python FastAPI riêng (`agent/`), điều phối LLM; Backend giữ luật quyết định và lưu trữ (mục 4.4).

```mermaid
flowchart LR
    U["Web / Mobile"] -->|"giọng nói hoặc chữ"| A["AI Agent"]
    A -->|"STT + LLM"| O["OpenAI"]
    A -->|"context, requests"| B["Backend"]
    B -->|"lệnh / hẹn giờ"| G["Gateway"]
    U -->|"xác nhận / từ chối"| B
```

### 6.1. Client → Agent

nginx (host khách) chuyển `/api/agent/<x>` → `agent:8000/v1/<x>` (web dev: rewrite của Next.js, biến `AGENT_URL`). `admin.localhost` / `operator.localhost`: 404.

| Method + đường | Thân | Giới hạn | Phản hồi |
|---|---|---|---|
| `POST /api/agent/homes/{home_id}/voice?conversation_id=` | Audio thô, `Content-Type` ∈ `audio/{webm, ogg, mp4, mpeg, wav, x-wav, x-m4a}`; header `X-Audio-Duration-Ms` | ≤ 1 MB, ≤ 30 s | 200 `AgentReply` (có `transcript`) |
| `POST /api/agent/homes/{home_id}/messages` | `{text: 1..500 ký tự, conversation_id?: ≤ 64}` | thân ≤ 16 KB | 200 `AgentReply` |
| `GET /health` (chỉ trong mạng nội bộ / cổng dev `127.0.0.1:8000`) | — | — | `{status, llm_configured, stt_ready, backend_configured}` |

- **Xác thực:** `Authorization: Bearer <access>` (Mobile) hoặc cookie `sh_user` (Web); POST bằng cookie bắt buộc `X-Portal: user` (thiếu → 403 `CSRF_CHECK_FAILED`). Không có credential → 401 `NO_TOKEN`. Agent **không** tự kiểm JWT — chuyển credential cho Backend kiểm (mục 4.4).
- **nginx:** chỉ host khách (`localhost`, `user.localhost`, `https://<IP>` dùng cho Mobile) chuyển, thân ≤ 2 MB, 30 request / phút / IP: có `Authorization: Bearer` (Mobile) thì bỏ header `Cookie`; không có Bearer (web khách) thì chỉ chuyển cookie `sh_user`, cookie khác bị lọc (agent kiểm `X-Portal: user` cho POST). `admin.localhost` / `operator.localhost` → 404.
- **`AgentReply`** = `{conversation_id, type: "answer"|"done"|"scheduled"|"confirm"|"mixed"|"clarify"|"refuse", reply, transcript, clarification{question, options[]}|null, executed: Schedule[], scheduled: Schedule[], pending: {request_id, request_hash, expires_at, steps[]}|null, rejected[{index, code, message?}]}`.
- **Lỗi:** 401 `NO_TOKEN` / `SESSION_EXPIRED` (Backend từ chối phiên người dùng — app refresh rồi gọi lại 1 lần), 413 `AUDIO_TOO_LARGE` / `MESSAGE_TOO_LARGE`, 415 `UNSUPPORTED_AUDIO`, 400 `EMPTY_AUDIO` / `INVALID_INPUT`, 429 vượt hạn mức, 503 `AGENT_UNAVAILABLE`. Thân lỗi: `{error, message}` (câu tiếng Việt).
- Xác nhận/từ chối bước chờ **không** đi qua Agent mà gọi thẳng Backend: `POST /api/{portal|mobile}/agent/requests/:id/{confirm, reject}` (mục 4.2).
- Hội thoại giữ trong RAM theo `conversation_id`; không lưu audio, không log câu nói/cookie/token.

Code: `agent/src/smarthome_agent/api/{commands,deps,health}.py`, `agent/src/smarthome_agent/reply.py`, `agent/src/smarthome_agent/errors.py`.

### 6.2. Agent → Backend

| Gọi | Header | Ghi chú |
|---|---|---|
| `GET {BACKEND_URL}/api/service/agent/homes/{id}/context` | `Authorization: Bearer <BACKEND_SERVICE_TOKEN>` + `Cookie: sh_user=<…>` (chỉ cookie này) **hoặc** `X-User-Authorization: Bearer <access>` | Gọi **trước** STT để không tốn tiền khi người dùng/nhà không hợp lệ |
| `POST {BACKEND_URL}/api/service/agent/homes/{id}/requests` | như trên | Nộp kế hoạch LLM đề xuất |
| `POST {BACKEND_URL}/api/service/ai-usage` | `Authorization: Bearer <BACKEND_SERVICE_TOKEN>` | Số liệu token/độ trễ/lỗi cho tab AI Usage |

`BACKEND_SERVICE_TOKEN` của Agent = `SERVICE_API_TOKEN` của Backend. Trống → Trợ lý trả 503, không gửi số liệu.

Code: `agent/src/smarthome_agent/clients/backend/client.py`, `agent/src/smarthome_agent/usage/reporter.py`.

### 6.3. Agent → OpenAI

- **STT:** model `STT_OPENAI_MODEL` (mặc định `gpt-4o-mini-transcribe`), ngôn ngữ `vi`, khi `STT_PROVIDER=openai`.
- **Planner:** Responses API, model `OPENAI_MODEL` (mặc định `gpt-5-mini`), `reasoning.effort` = `OPENAI_REASONING_EFFORT` (mặc định `low`), tối đa 6 vòng gọi công cụ, tối đa 2 lần hỏi lại.
- **Hai công cụ LLM được gọi** (schema chặt, `extra="forbid"`):
  - `ask_clarification` → `{question (1..200), options[≤ 4]}`.
  - `propose_plan` → `{summary (1..200), steps[1..10]: {device_ref: "d1", "d2"…, action: turn_on|turn_off|set_temp, temperature?, when{kind: now|at|after, at?, day_offset?, after_minutes?}, reason (≤ 255), evidence_span (≤ 200)}}`.
  - LLM chỉ thấy mã tạm `d1, d2…`, không thấy id thật trong DB; không có trường "mức rủi ro" hay "đã xác nhận" — quyết định là của Backend.

Code: `agent/src/smarthome_agent/planner/{schemas,llm,orchestrator,context}.py`, `agent/src/smarthome_agent/stt/openai_stt.py`, `agent/src/smarthome_agent/config.py`, `agent/prompts/`.

---

## 7. MQTT — GATEWAY ↔ BACKEND

### 7.1. Broker và danh tính

- Một broker **Mosquitto 2** (`mqtt-broker`), chỉ một listener **TLS 1.2 cổng 8883**; `allow_anonymous false`, `require_certificate true` (**mTLS bắt buộc**), `use_identity_as_username` + `use_username_as_clientid` → **CN chứng chỉ = username = client id**; danh sách thu hồi `ca.crl`; không publish log ra topic `$SYS`.
- **Gateway:** CN = `gateway_id`; chứng chỉ + khoá client nạp vào NVS `cloud/mqtt_cert`, `cloud/mqtt_key`; CA nhúng trong firmware.
- **Backend:** 4 kết nối, mỗi kết nối một chứng chỉ và đúng quyền nó cần: `iot-backend-data`, `iot-backend-heartbeat`, `iot-backend-camera`, `iot-backend-commands` (luôn kiểm chứng chứng chỉ broker, `rejectUnauthorized: true`).
- Backend publish QoS 1, không `retain`; subscribe QoS 1.

Code: `infra/mosquitto/mosquitto.conf`, `infra/mosquitto/acl`, `backend/src/infrastructure/mqtt/broker.ts`, `firmware/.../08_lvgl_Porting/components/services/{include/gw_mqtt.h,src/gw_mqtt.c}`, `infra/pki/`.

### 7.2. Bảng topic

`<gw>` = `gateway_id`, `<h>` = `home_id`, `<dev>` = `device_id` (UID) của thiết bị đích.

| Topic | Hướng | QoS | Gateway (ACL theo `%u`) | Backend (kết nối) | Nội dung |
|---|---|---|---|---|---|
| `gateway/<gw>/data` | GW → BE | 1 | write | read (`iot-backend-data`) | Số đo + trạng thái tải của Node |
| `home/<h>/gateway/<gw>/heartbeat` | GW → BE | 0 | write | read (`iot-backend-heartbeat`) | Gateway còn sống, IP, danh sách node |
| `home/<h>/gateway/<gw>/device/<dev>/command/ack` | GW → BE | 1 | write | read (`iot-backend-commands`) | Kết quả lệnh |
| `home/<h>/gateway/<gw>/device/<dev>/camera/event` | GW → BE | 1 | write | read (`iot-backend-camera`) | Sự kiện camera (chuyển động) |
| `home/<h>/gateway/<gw>/device/<dev>/command` | BE → GW | 1 | read | write (`iot-backend-commands`) | Lệnh thiết bị; lệnh phiên camera `live_start`/`live_stop` |
| `home/<h>/gateway/<gw>/command` | BE → GW | 1 | read | write (`iot-backend-commands`) | Lệnh gateway `restart`, `factory_reset` |
| `home/<h>/gateway/<gw>/ota/command` | BE → GW | 1 | read | write (`iot-backend-commands`) | Lệnh OTA |

Gateway subscribe với `home/+/…` (chưa chắc biết `home_id` — học từ lệnh hợp lệ đầu tiên hoặc NVS `cloud/home_id`). Không dòng ACL nào cho phép → bị từ chối, kể cả `$SYS/#`.

### 7.3. Payload

**Số đo** — `gateway/<gw>/data` (cũng là thân `POST /api/device/data`):

```json
{ "v": 2,
  "gateway_id": "GW-…", "gw_timestamp": 1764000000, "gateway_ip": "192.168.1.50",
  "gw_hmac": "<64 hex>",
  "sensor_payload": {
    "sensor_id": "NODE-…", "sn_timestamp": 1764000000, "sn_ctr": 1764000000123,
    "sn_hmac": "<64 hex>",
    "data_raw": "{\"temperature\":28.4,\"humidity\":61.2,\"ac\":1,\"ac_temp\":26,\"lamp\":0,\"fan\":1}" } }
```

- `data_raw` là **chuỗi JSON nguyên văn** Node đã ký (≤ 2 KB) — Backend băm đúng các byte này để kiểm chữ ký Node; `gateway_ip` có thể vắng (ký chuỗi rỗng).
- Khoá trong `data_raw`: `temperature`, `humidity` (SHT31, ngoài dải −40..125 °C / 0..100 % bị bỏ), `lamp`, `fan`, `ac` (0/1), `ac_temp` (16..30), `ac_codes` (bitmask mã IR đã học, đi gói riêng khi đổi). Khoá thiếu → giữ giá trị cũ, không từ chối gói.
- Backend tách trạng thái tải sang các dòng thiết bị `<node_id>-lamp|fan|ac` (mỗi tải một dòng `devices`, cột `appliance`) — đây là các `device_id` mà lệnh điều khiển nhắm tới.

**Heartbeat** — `home/<h>/gateway/<gw>/heartbeat`, mỗi 30 s (`GW_HEARTBEAT_INTERVAL_S`):

```json
{ "v": 2, "ts": 1764000000, "ctr": 1764000000456, "hmac": "<64 hex>",
  "body_raw": "{\"uptime\":3600,\"rssi\":-55,\"ip\":\"192.168.1.50\",\"fw_version\":\"…\",\"nodes\":[{\"device_id\":\"NODE-…\",\"online\":true,\"rssi\":-60,\"last_seen\":…,\"fw_version\":\"…\"}]}" }
```

`body_raw` ≤ 4096 byte, chỉ được parse sau khi chữ ký đúng; tối đa 32 phần tử `nodes`. Backend dùng `uptime`/`ip`/`ctr` để phát hiện gateway bị nhân bản (audit `GATEWAY_DUPLICATE_SUSPECTED`, không tự khoá).

**Ack lệnh** — `…/device/<dev>/command/ack`:

```json
{ "v": 2, "command_id": "<uuid>", "status": "ok", "power": true, "ts": 1764000000, "hmac": "<64 hex>" }
```

`status` ∈ `ok` | `error`; `power` tuỳ chọn (boolean). Ack phải về đúng topic của lệnh đã gửi; ack lạ, muộn, sai chữ ký → bỏ.

**Sự kiện camera** — `…/device/<dev>/camera/event`:

```json
{ "v": 2, "type": "motion", "snapshot_id": "345", "ts": 1764000000, "hmac": "<64 hex>" }
```

Backend chống lặp 60 s / camera, tạo thông báo `CAMERA_MOTION`.

**Lệnh Backend → Gateway** (3 topic lệnh, cùng khuôn):

```json
{ "command_id": "<uuid>", "action": "set_temp_26", "ts": 1764000000, "hmac": "<64 hex>" }
```

| Topic | `action` | Chuỗi ký (secret gateway) |
|---|---|---|
| `…/device/<dev>/command` | `turn_on`, `turn_off`, `set_temp_<16..30>`, `learn_off`, `learn_t<16..30>`; camera: `live_start`, `live_stop` (`command_id` = `session_id`, Gateway **không** ack) | `<command_id>:<device_id>:<action>:<ts>` |
| `…/command` | `restart`, `factory_reset` | `<command_id>:<gateway_id>:<action>:<ts>` |
| `…/ota/command` | `{job_id, version, target_type, checksum_sha256, ts, hmac}` | `<job_id>:<version>:<ts>` |

Gateway chỉ nhận lệnh khi: topic mang đúng `gateway_id` của mình, `home_id` là số, đã có giờ và `|now − ts| ≤ 300 s`, HMAC khớp, `command_id` chưa gặp gần đây. Lệnh tới `<node_id>-lamp|fan|ac` được đổi thành lệnh ESP-NOW tới Node kèm `params.target` (mục 8.1).

Code: `backend/src/modules/telemetry/domain/telemetry-envelope.ts`, `backend/src/modules/telemetry/domain/ingest-common.ts`, `backend/src/modules/devices/domain/heartbeat.ts`, `backend/src/modules/control/features/{send-device-command,send-gateway-command,publish-ota-command,publish-session-command,command-ack}/`, `backend/src/modules/camera/domain/camera-event.ts`; Gateway: `components/services/src/gw_envelope.c`, `components/application/src/gw_app.c`.

---

## 8. GIAO TIẾP TRONG NHÀ — ESP-NOW VÀ LOCAL AP

### 8.1. ESP-NOW — Gateway ↔ Node / Camera

**Khung tin** (dùng chung cả 3 firmware):

```
| ver (u8) = 1 | type (u8) | seq (u16, little-endian) | body: JSON thu gọn, không có NUL |
  tổng ≤ 250 byte (ESP-NOW v1), header 4 byte
```

| `type` | Tên | Hướng | Body | Ai dùng |
|---|---|---|---|---|
| `0x01` | PING | Node/Cam → GW | `{}` | Node, Camera (GW trả TIME_SYNC) |
| `0x02` | TIME_SYNC | GW → Node/Cam | `{ts}` | Cấp giờ cho Node/Camera (chưa có giờ thì không ký được) |
| `0x03` | HEARTBEAT | Node/Cam → GW | `{uptime, rssi, fw_version}` (Node) · `{uptime, …}` (Camera) | Không ký HMAC, dựa CCMP; GW trả TIME_SYNC |
| `0x10` | TELEMETRY | Node → GW | chữ ký v1 | **Bị Gateway bỏ** (firmware cũ) |
| `0x11` | EVENT | Cam → GW | `{event: "motion", ts}` | Camera (PIR) |
| `0x12` | TELEMETRY_V2 | Node → GW | `{"sn_timestamp":T,"sn_ctr":C,"sn_hmac":"<64 hex>","data":{…}}` — `data` là **khoá cuối**, không khoảng trắng | Node, mỗi 10 s hoặc ngay khi tải đổi |
| `0x20` | CMD | GW → Node/Cam | `{command_id, action, params?{target}, ts}` | Lệnh từ Server hoặc từ màn hình Gateway |
| `0x21` | CMD_ACK | Node/Cam → GW | `{command_id, status, power?}` | Kết quả lệnh |
| `0x30`–`0x33` | PAIR_* | — | — | Khung ghép nối, **chưa dùng** (mục 12) |

**Gateway kiểm từng gói theo thứ tự:** MAC nguồn có trong danh sách đã ghép (NVS `nodes/*`) và peer mã hoá bằng **LMK riêng** (ESP-NOW CCMP — chỉ thiết bị giữ LMK tạo được khung hợp lệ) → đúng phiên bản, ≤ 250 byte, body là JSON object, bỏ `seq` trùng (8 gói gần nhất/thiết bị) → TELEMETRY_V2: đủ trường, lệch giờ ≤ ±300 s, `sn_ctr` **tăng ngặt**. Gateway **không** giữ secret Node nên không kiểm `sn_hmac` — chuyển nguyên văn `data` + chữ ký lên Server (Backend kiểm).

**Lệnh tới Node** (`params.target` do Gateway thêm theo UID `<node_id>-<target>`):

| `target` | `action` Node nhận | Ack |
|---|---|---|
| `ac` | `turn_on`, `turn_off`, `set_temp_<16..30>`, `learn_off`, `learn_t<16..30>` | Sau khi phát IR / học xong |
| `lamp`, `fan` | `turn_on`, `turn_off`, `toggle` | Sau khi đóng/cắt relay |

Camera nhận `snapshot` → chụp ảnh rồi gửi qua HTTP (mục 8.2) với `X-Command-Id`, rồi CMD_ACK. Gateway chờ CMD_ACK 3 s (`GW_NODE_ACK_TIMEOUT_MS`), lệnh `learn_*` chờ lâu hơn.

Code: `firmware/common/espnow_proto/`, Gateway `components/services/{include/gw_espnow.h,src/gw_espnow.c}`, Node `components/services/src/{node_link,node_telemetry}.c` + `components/application/include/node_app.h`, Camera `components/services/src/cam_espnow.c`.

### 8.2. HTTP trên Local AP — Camera ↔ Gateway

Gateway phát Wi-Fi riêng (**Local AP**, WPA2, tối đa 2 camera, NVS `local_ap/ssid|password`, thiếu thì tự sinh). Camera nối vào AP này; IP camera = IP do DHCP của AP cấp cho **MAC camera đã ghép** (không nhận IP do ai khai báo). Kênh không TLS: yêu cầu được ký, nội dung dựa vào WPA2.

| Đường | Chiều | Header | Thân | Phản hồi |
|---|---|---|---|---|
| `POST http://<gateway>:80/local/camera/snapshot` | Camera → Gateway | `X-Device-Id`, `X-Timestamp`, `X-Counter`, `X-Signature`, `X-Trigger: motion\|request`, `X-Command-Id?` | `image/jpeg` ≤ 200 KB (SVGA, chất lượng 12) | 201 nhận · 400 · 401 `AUTH_FAIL` (không nói lý do) · 403 không đến từ Local AP · 411 · 413 · 415 · 503 chưa có giờ/bận |
| `GET http://<camera>/stream?fs=vga\|qvga&q=10..30` | Gateway → Camera | `X-Device-Id`, `X-Timestamp`, `X-Counter`, `X-Signature` | — | 200 `multipart/x-mixed-replace` (mỗi phần 1 JPEG, ≤ 20 khung/s) · 400 · 401 · 409 đã có 1 luồng · 503 chưa có giờ |

- Chữ ký (secret camera): ảnh lên `v2|cam-up|<cam_id>|<ts>|<ctr>|<trigger>|<command_id hoặc rỗng>`; mở luồng `v2|cam-stream|<cam_id>|<ts>|<ctr>|<fs>|<q>` (giá trị đã chuẩn hoá: vắng `fs` → `vga`, vắng `q` → `12`).
- Bên nhận giữ `last_ctr` trong RAM; sau khởi động sàn = `(now − 300) × 1000`; chỉ cập nhật sau khi nhận đủ thân hợp lệ. Gateway đọc thân **sau** khi đã kiểm chữ ký.
- Gateway là bên **duy nhất** kéo luồng; màn hình LCD và relay lên Server dùng chung luồng. Mất luồng → thử lại sau 1, 2, 4 s; hỏng 3 lần liên tiếp → dừng.
- Nhận EVENT `motion`, Gateway chờ ảnh của camera tối đa 5 s (`GW_MOTION_SNAPSHOT_WAIT_S`): có ảnh → `POST /api/device/camera/snapshot` lên Server rồi publish `camera/event` kèm `snapshot_id`; quá hạn → publish `camera/event` không kèm ảnh.

Code: Gateway `components/services/{include/gw_local_http.h,include/gw_camera_live.h,src/gw_local_http.c,src/gw_camera_live.c}`; Camera `firmware/esp32_cam/components/services/{include/cam_stream.h,src/cam_stream.c,src/cam_snapshot.c}`, `components/application/include/cam_app.h`.

---

## 9. CHỮ KÝ HMAC VÀ BỘ ĐẾM

Mọi chữ ký là `HMAC-SHA256(secret, message)` xuất **hex thường** (64 ký tự), so sánh thời gian hằng, cửa sổ thời gian **±300 s**. Khoá HMAC là chuỗi secret nguyên văn (byte UTF-8). Các chuỗi `v2|…` phải khớp từng byte giữa Backend (`devices/domain/signature-v2.ts`), firmware (`firmware/common/security_manager`) và `tests/security/lib_v2.sh` (bất biến 5).

| Giao diện | Bên ký | Secret | Chuỗi được ký |
|---|---|---|---|
| Số đo, lớp Node | Node | Node | `v2\|sn\|<sensor_id>\|<sn_timestamp>\|<sn_ctr>\|<sha256_hex(data_raw)>` |
| Số đo, lớp Gateway | Gateway | Gateway | `v2\|gw\|<gateway_id>\|<gw_timestamp>\|<gateway_ip hoặc rỗng>\|<sensor_id>\|<sn_ctr>\|<sn_hmac>` |
| Heartbeat | Gateway | Gateway | `v2\|hb\|<gateway_id>\|<ts>\|<ctr>\|<sha256_hex(body_raw)>` |
| Ack lệnh | Gateway | Gateway | `v2\|ack\|<gateway_id>\|<device_uid>\|<command_id>\|<status>\|<power: 1/0/rỗng>\|<ts>` |
| Sự kiện camera | Gateway | Gateway | `v2\|evt\|<gateway_id>\|<camera_id>\|<type>\|<ts>\|<snapshot_id hoặc rỗng>` |
| Ảnh Camera → Gateway | Camera | Camera | `v2\|cam-up\|<cam_id>\|<ts>\|<ctr>\|<trigger>\|<command_id hoặc rỗng>` |
| Luồng Gateway → Camera | Gateway | Camera | `v2\|cam-stream\|<cam_id>\|<ts>\|<ctr>\|<fs>\|<q>` |
| Lệnh thiết bị / phiên camera | Backend | Gateway | `<command_id>:<device_id>:<action>:<ts>` |
| Lệnh gateway | Backend | Gateway | `<command_id>:<gateway_id>:<action>:<ts>` |
| Lệnh OTA | Backend | Gateway | `<job_id>:<version>:<ts>` |
| Ảnh Gateway → Server | Gateway | Gateway | `<gateway_id>:<ts>:<device_id>:<trigger>:<command_id hoặc rỗng>:<sha256_hex(body)>` |
| Uplink xem trực tiếp | Gateway | Gateway | `<gateway_id>:<ts>:<device_id>:<session_id>` |

- **Bộ đếm `ctr`:** tăng ngặt, xấp xỉ unix mili giây; firmware dùng chung `sm_counter` cho Node, Gateway, Camera, mức sàn NVS `sec/ctr_floor` đặt trước 10 phút để mất điện không tụt ngược. Backend lưu `devices.last_ctr` và giành nguyên tử: số đo dùng dòng Node (`sn_ctr`), heartbeat dùng dòng Gateway. `ctr ≤ last_ctr` → 401 `SENSOR_AUTH_FAIL {reason: "REPLAYED"}` (audit `REPLAY_ATTACK`); `ctr > now + 1 ngày` → `COUNTER_OUT_OF_RANGE`.
- **Gateway không giữ secret Node**: chữ ký Node chỉ Backend kiểm, nên Gateway bị chiếm cũng không giả được số đo của Node.
- Dạng cũ `<device_id>:<unix_ts>` không còn trong firmware; Backend chỉ nhận khi `DEVICE_HMAC_V1=true` (mặc định tắt → 401 `PROTOCOL_V1_DISABLED`).
- Chặng Node → Gateway xác thực bằng CCMP (LMK) + `ts` + `ctr`; heartbeat Node qua ESP-NOW không ký HMAC.

Code: `backend/src/modules/devices/domain/{signature-v2,hmac.service}.ts`, `backend/src/modules/telemetry/domain/ingest-auth.ts`, `firmware/common/security_manager/{security_manager.c,sm_counter.c}`, `tests/security/lib_v2.sh`.

---

## 10. GIAO DIỆN PHẦN CỨNG

Giá trị dưới đây là **mặc định trong code** (menuconfig/Kconfig hoặc `#define`); đổi bằng `idf.py menuconfig` của từng project.

### 10.1. Gateway — Waveshare ESP32-S3-Touch-LCD-4.3B (BOX)

| Khối | Giao tiếp | Chân / địa chỉ | Ghi chú |
|---|---|---|---|
| Màn hình LCD 4,3" 800×480 | RGB565 song song 16 bit | VSYNC 3, HSYNC 46, DE 5, PCLK 7; DATA0–15 = 14, 38, 18, 17, 10, 39, 0, 45, 48, 47, 21, 1, 2, 42, 41, 40 | LVGL, font tiếng Việt riêng |
| Bus I2C chung | I2C0, 400 kHz | SDA 8, SCL 9 | Cảm ứng GT911 `0x5D`, bộ mở rộng IO CH422G `0x24`/`0x38` (đèn nền), RTC PCF85063 `0x51` |
| RTC PCF85063 | I2C0 | `0x51` | Cho giờ lúc khởi động trước khi có SNTP; được ghi lại mỗi lần SNTP cập nhật |
| Wi-Fi STA | 2,4 GHz | — | Nối router (NVS `wifi/*`) → MQTT/HTTPS lên Server |
| Wi-Fi Local AP | 2,4 GHz, WPA2 | kênh 1 khi chưa nối router | Cho Camera, tối đa 2 kết nối |
| ESP-NOW | Wi-Fi | — | Node và Camera |
| Đồng hồ | SNTP `pool.ntp.org` | — | Cấp giờ cho Node/Camera qua TIME_SYNC |

Code: `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting/components/drivers/src/lcd/waveshare_rgb_lcd_port.h`, `components/drivers/include/{gw_i2c,gw_rtc}.h`, `components/services/Kconfig.projbuild`.

### 10.2. Node phòng khách — ESP32-S3

| Khối | Linh kiện | Giao tiếp | Chân mặc định |
|---|---|---|---|
| Màn hình | TFT 3,5" ILI9488 480×320 | SPI 40 MHz (chân IOMUX SPI2) | SCLK 12, MOSI 11, CS 10, DC 9, RST 14, BL 17 |
| Cảm ứng | XPT2046 | SPI chung bus | T_CS 8, T_DO (MISO) 13, T_IRQ 18 |
| Nhiệt độ, độ ẩm | SHT31 (đọc 2 s/lần) | I2C | SDA 15, SCL 16 (kéo lên trong chip) |
| Đèn | Net RELAY1 ra header → IN1 của module relay rời 2 kênh 12 VDC (jumper H/L đặt High) | GPIO, mức cao = đóng | 1 (cách nhau ≥ 500 ms giữa 2 lần đóng/cắt) |
| Quạt | Net RELAY2 ra header → IN2 của module relay rời (jumper High) | GPIO, mức cao = đóng | 2 |
| Điều hoà | Mắt thu VS1838B + LED IR 940 nm | RMT, mã NEC | RX 21, TX 47 |
| LED trạng thái | WS2812 (PCB hiện tại không có, mặc định tắt) | 1 dây | — (gắn thêm: mặc định 48, độ sáng 10 %) |
| Loa | Ampli I2S MAX98357A | I2S | BCLK 42, LRC 41, DIN 40, SD 39 (âm lượng 60 %) |
| Micro (tắt mặc định) | INMP441 | I2S | SCK 4, WS 5, SD 6 |

Theo sơ đồ nguyên lý 2026-12-06; GPIO 7, 38, 48 để trống. Tiếp điểm tải nằm trên module relay, không nằm trên PCB Node; GPIO 3,3 V có đủ kích module ở chế độ High hay không **cần thử trên mạch** (chưa có số đo). Driver có sẵn nhưng không dùng trong cấu hình hiện tại: AHT20, BH1750. Mã IR đã học và trạng thái tải lưu NVS (khôi phục đèn/quạt khi có điện lại).

Code: `firmware/esp32_s3_firmware_node/components/board/Kconfig.projbuild`, `components/application/Kconfig.projbuild`, `components/drivers/`, `components/board/src/`.

### 10.3. ESP32-CAM (AI-Thinker)

| Khối | Chân / cấu hình |
|---|---|
| Cảm biến ảnh (OV2640) | PWDN 32, XCLK 0, SIOD 26, SIOC 27, D0–D7 = 5, 18, 19, 21, 36, 39, 34, 35, VSYNC 25, HREF 23, PCLK 22 |
| Đèn flash | GPIO 4 (nháy 100 ms mỗi 1 s, 20 %) |
| Cảm biến chuyển động PIR | GPIO 13 (bỏ qua 30 s đầu, cách nhau ≥ 10 s) — có trong code, **board demo không gắn PIR** |
| Wi-Fi | STA vào Local AP của Gateway (NVS `wifi/*`); HTTP server cổng 80 cho `/stream` |
| ESP-NOW | Heartbeat mỗi 30 s, EVENT, CMD/CMD_ACK |

Code: `firmware/esp32_cam/components/drivers/src/cam_camera.c`, `components/drivers/Kconfig.projbuild`, `components/services/Kconfig.projbuild`.

---

## 11. DỮ LIỆU, CẤU HÌNH VÀ VẬN HÀNH

### 11.1. Cơ sở dữ liệu (PostgreSQL 16, UTC)

30 bảng + view `v_behavior_training`; baseline `infra/postgres/migrations/001_schema.sql`, migration runtime append-only ở `backend/src/infrastructure/database/migrate.ts` (bảng `_migrations`). Mỗi bảng có **một** module chủ — module khác không ghi vào (ngoại lệ có chủ đích: `simulator` ghi trạng thái thiết bị ảo `is_simulated`).

| Module | Bảng |
|---|---|
| identity | `users`, `customers`, `refresh_tokens` |
| homes | `smart_homes`, `rooms`, `smart_home_members`, `operator_home_access`, `activation_tokens`, `activation_logs` |
| devices | `devices`, `device_tokens` |
| telemetry | `sensor_data`, `telemetry_history` (tổng hợp khí hậu theo giờ) |
| camera | `camera_snapshots` (file JPEG ở `backend/storage/snapshots`) |
| control | `device_commands`, `user_behavior_logs` |
| automation | `automation_rules`, `automation_history` |
| schedules | `scheduled_actions` |
| agent | `agent_requests` (không lưu audio/câu nói) |
| recommendations | `recommendation_history`, `user_feedback` |
| notifications | `notifications` |
| ota | `firmware`, `ota_jobs`, `ota_history` |
| audit | `audit_log` |
| ai-usage | `ai_usage_logs`, `ai_model_prices`, `ai_usage_settings` |

`devices.secret_key` lưu bản mã AES-256-GCM khi có `DEVICE_SECRET_KEY`. Dữ liệu cho AI: `v_behavior_training` (từ `user_behavior_logs`), xuất CSV bằng `npm run export:behavior`.

Chi tiết cột: [DATABASE_REFACTOR_SMARTHOME](architecture/DATABASE_REFACTOR_SMARTHOME.md) §7.

### 11.2. NVS của thiết bị (nạp từ `nvs_dev.csv`, file gitignored — mẫu ở `nvs_dev.csv.example`)

| Thiết bị | Namespace / khoá |
|---|---|
| Gateway | `identity/device_uuid`, `identity/device_secret` · `wifi/ssid`, `wifi/password` · `local_ap/ssid`, `local_ap/password` · `cloud/mqtt_uri`, `cloud/api_url`, `cloud/home_id`, `cloud/mqtt_cert`, `cloud/mqtt_key` · `nodes/count`, `nodes/<i>_kind`, `<i>_id`, `<i>_mac`, `<i>_lmk` (camera thêm `<i>_secret`; Node **không** có secret ở Gateway) |
| Node | `identity/device_uuid`, `identity/device_secret` · `pairing/gateway_mac`, `pairing/session_key` (LMK) |
| Camera | `identity/device_uuid`, `identity/device_secret` · `wifi/ssid`, `wifi/password` (của Local AP) · `pairing/gateway_mac`, `pairing/session_key` |
| Chung | `sec/ctr_floor` (mức sàn bộ đếm) |

Gateway mặc định: `mqtts://192.168.1.100:8883`, `https://192.168.1.100` (NVS `cloud/*` ghi đè). Các tuỳ chọn `[DEV]` (ESP-NOW không mã hoá, `mqtt://`/`http://`) mặc định **tắt**.

### 11.3. Biến môi trường

| Dịch vụ | Biến |
|---|---|
| Backend (`backend/.env`) | Bắt buộc: `DB_HOST`, `DB_USER`, `DB_PASS`, `DB_NAME`, `JWT_SECRET` (≥ 32 ký tự), `PORT`. Tuỳ chọn: `DB_PORT`, `MOBILE_JWT_SECRET`, `ACTIVATION_QR_SECRET` (thiếu → dẫn xuất từ `JWT_SECRET`), `FRONTEND_URL` (CORS + kiểm `Origin`), `TRUST_PROXY` (số hop/subnet, không nhận `true`), `COOKIE_SECURE`, `SERVICE_API_TOKEN`, `DEVICE_SECRET_KEY` (64 hex, bắt buộc ở production), `DEVICE_HMAC_V1` (mặc định `false`), `MQTT_HOST`, `MQTT_PORT`, `MQTT_CA_FILE`, `MQTT_CLIENT_CERT_DIR`, `DEVICE_SIMULATOR`, `SEED_DEMO_DATA`, `ACTIVATION_CODE_TTL_DAYS` (180), `TELEMETRY_RETENTION_DAYS` (8), `CAMERA_SNAPSHOT_RETENTION_DAYS` (7), `FIRMWARE_STORAGE_DIR`, `SNAPSHOT_STORAGE_DIR`, `AI_PRICING_SOURCE_URL`, `ADMIN_USERNAME`, `ADMIN_PASSWORD` |
| AI Agent (`agent/.env`) | `AGENT_ENV`, `AGENT_HOST`, `AGENT_PORT`, `AGENT_LOG_LEVEL`, `AGENT_CORS_ORIGINS`, `OPENAI_API_KEY` (bắt buộc ở production), `OPENAI_MODEL`, `OPENAI_BASE_URL`, `OPENAI_ORG_ID`, `OPENAI_PROJECT_ID`, `OPENAI_TIMEOUT_S`, `OPENAI_MAX_OUTPUT_TOKENS`, `OPENAI_REASONING_EFFORT`, `AGENT_MAX_TOOL_ROUNDS`, `AGENT_MAX_CLARIFICATIONS`, `AGENT_RATE_LIMIT_PER_MIN`, `AGENT_DAILY_LIMIT_PER_HOME`, `AGENT_REQUEST_TIMEOUT_S`, `BACKEND_URL`, `BACKEND_TIMEOUT_S`, `BACKEND_SERVICE_TOKEN`, `STT_PROVIDER`, `STT_LANGUAGE`, `STT_OPENAI_MODEL`, `STT_MAX_AUDIO_SECONDS` |
| Web (lúc `next dev`/`next build`) | `BACKEND_URL` (rewrite `/api/*`), `AGENT_URL` (rewrite `/api/agent/*` → `<AGENT_URL>/v1/*`), `NEXT_PUBLIC_LIVE_WS_ORIGIN` (dev: nối WebSocket camera thẳng backend) |
| Mobile (`--dart-define`) | `API_BASE_URL`, `AGENT_BASE_URL`, `API_CA_PEM_BASE64`, `USE_MOCK` |

Không đọc/in/commit file chứa giá trị thật (`backend/.env`, `agent/.env`, `frontend/.env.local`, `nvs_dev.csv`, khoá trong `infra/mosquitto/certs/`) — bất biến 2, 3.

### 11.4. Cổng, nginx và Docker

| Dịch vụ (compose) | Cổng | Ghi chú |
|---|---|---|
| `nginx` | 80 → 301 HTTPS; **443** | Chỉ HTTPS, chứng chỉ `web.crt` riêng |
| `backend` | 5000 (dev publish) | Express + WebSocket |
| `mqtt-broker` | **8883** | TLS + mTLS, không có cổng 1883 |
| `postgres` | `127.0.0.1:5433` → 5432 | Không mở ra LAN |
| `frontend` | 3000 (dev) | Next.js standalone — 1 app, 3 cổng (`/`, `/admin`, `/operator`) |
| `agent` | `127.0.0.1:8000` (dev); prod không publish | Chỉ vào qua nginx |

| Server nginx (443) | Route |
|---|---|
| `localhost`, `user.localhost` (mặc định — cũng là `https://<IP>` cho Mobile và Gateway) | `/api/service` → 404 · `/api/dashboard` → 404 (host khách không phục vụ kênh Admin/Operator) · `/api/device/` → backend (thân ≤ 512 KB) · `/api/` → backend · `/api/agent/` → agent (≤ 2 MB, 30 req/phút/IP; có Bearer → bỏ `Cookie`, không Bearer → chỉ chuyển cookie `sh_user`) · `/admin*`, `/operator*` → 302 sang host console · `/` → web cổng khách |
| `admin.localhost` | `/api/service` → 404 · `/api/portal`, `/api/mobile`, `/api/device` → 404 (chỉ `/api/dashboard/**`) · `/api/` → backend (ẩn CORS; `Origin` khác host → 403) · `/api/agent/` → 404 · `/` → 302 `/admin/` · `/admin/*`, `/_next`, file tĩnh → web (cổng Admin) · đường dẫn của cổng khác → 302 sang host đúng |
| `operator.localhost` | như `admin.localhost` nhưng `/operator/*` → web (cổng Operator) |

Cả 3 host cùng một upstream `frontend` (1 container); tách host để mỗi cổng một origin (cookie host-only).

nginx phân giải tên `agent` khi có request (không `depends_on`), nên Agent lỗi chỉ làm `/api/agent/` trả 502.

Code: `compose.yaml`, `compose.prod.yaml`, `compose.override.yaml`, `infra/nginx/nginx.conf`.

### 11.5. Lệnh vận hành

| Lệnh | Việc |
|---|---|
| `make dev` · `make prod` | Chạy stack dev / prod |
| `make certs` (`infra/pki/gen_mqtt_certs.sh <IP>`) | Sinh CA, cert broker, cert web (nginx), 4 cert client backend, CRL |
| `make gateway-cert GW=<id>` · `make revoke-gateway GW=<id>` | Cấp / thu hồi chứng chỉ client MQTT của gateway (`infra/pki/gen_mqtt_client.sh`) |
| `make test-mqtt-acl GW=<id>` | Kiểm mTLS + ACL của broker đang chạy |
| `make test-security` | Kịch bản tấn công demo (`tests/security/attack_demo*.sh`) |
| `make agent-venv` · `make agent-test` | Tạo venv / chạy ruff + pytest của Agent |
| `npm run hw:register` (backend) | Đăng ký phần cứng thật từ dòng lệnh |
| `npm run hw:rotate` | Xoay secret thiết bị |
| `npm run export:behavior` | Xuất `user_behavior_logs` ra CSV |
| `npm run seed` / `seed:dev` | Seed tài khoản demo |
| `idf.py build flash monitor` | Build/nạp firmware trong thư mục từng project |

Hướng dẫn: [CHAY_LOCAL](guides/CHAY_LOCAL.md), [LEN_SERVER](guides/LEN_SERVER.md), [MQTT_TLS](guides/MQTT_TLS.md), [ESP_IDF_BUILD](guides/ESP_IDF_BUILD.md), [NAP_CAMERA_GATEWAY](guides/NAP_CAMERA_GATEWAY.md).

### 11.6. Giao diện nội bộ giữa các module

| Tầng | Ranh giới | Quy tắc (kiểm tự động) |
|---|---|---|
| Backend | `modules/<domain>/index.ts` (facade) | Module khác chỉ import qua `index.ts`; mỗi module gắn route qua móc `api`/`device`/`dashboard`/`customer`/`service` và khai báo worker — `npm run check:arch` |
| Backend | Event bus trong tiến trình | 6 sự kiện: `telemetry`, `device_state`, `notification`, `home_changed`, `camera_snapshot`, `appliance_changed`. Phát: telemetry, control, devices, homes, camera, notifications. Nghe: WebSocket hub, automation engine, ghi hành vi |
| Web | Module `@shh/*` + slot `render*` | Module không import module khác (trừ `@shh/auth`); trang app ghép tính năng qua slot — `npm run check:arch` |
| Mobile | Barrel `modules/<m>/<m>.dart` + named route | Module khác chỉ qua barrel; trang của tính năng khác mở bằng named route — `dart run tool/check_architecture.dart` |
| Firmware | `components/{drivers,board,services,application,ui}` | Tầng trên gọi tầng dưới qua header `include/`; `ui` chỉ báo ý định qua callback, `application` thực hiện rồi đẩy trạng thái thật về |

Worker nền của Backend: `deviceMonitor` (15 s), `gatewayHeartbeat`, `secretSealer`, `mqttDataService`, `retentionJob`, `telemetryRollup`, `cameraEventConsumer`, `snapshotRetention`, `commandAckListener`, `behaviorRecorder`, `automationEngine`, `scheduleRunner` (5 s), `habitSuggestionJob`, `refreshTokenRetention`, `simulator`.

Code: `backend/src/modules/README.md`, `backend/src/shared/events/event-bus.ts`, `frontend/README.md`, `mobile/README.md`.

---

## 12. GIỚI HẠN HIỆN TẠI

Những điểm nối có khung trong code nhưng **chưa hoạt động đầu-cuối** — đừng dựa vào chúng khi demo:

| Giao diện | Hiện trạng trong code |
|---|---|
| OTA (`…/ota/command`) | Backend tạo đợt triển khai và publish lệnh có chữ ký; Gateway nhận nhưng **chưa làm** (TODO tải ảnh, kiểm checksum, ghi slot) |
| `factory_reset` gateway | Backend gửi được; Gateway chỉ log "not supported yet" |
| Chụp ảnh theo lệnh từ Server | Gateway và Camera hỗ trợ `snapshot` qua ESP-NOW, nhưng Backend **không có** API gửi lệnh này; ảnh hiện chỉ đến từ sự kiện chuyển động |
| Ghép nối ESP-NOW tự động (`PAIR_*` 0x30–0x33) | Chưa làm; ghép nối bằng cách nạp MAC + LMK vào NVS (`nvs_dev.csv`) |
| Provisioning Wi-Fi qua BLE/SoftAP | Chưa làm (thiết kế ở [SMART_HOME_WIFI_PROVISIONING](firmware/SMART_HOME_WIFI_PROVISIONING.md)) |
| Quên mật khẩu | Chỉ là trang hướng dẫn trên Web/Mobile, không có API đặt lại |
| Web khách realtime | Không có WebSocket realtime cho web — dùng polling (mục 3.2) |
| `contracts/{asyncapi.yaml,datapoints.yaml,openapi.json}` | Bản tạm, chưa code nào đọc; hợp đồng thật vẫn ở tài liệu này và [API_DESIGN](API_DESIGN.md) |
| Ảnh Camera → Gateway | Chỉ ký HMAC, không băm nội dung, không mã hoá tầng ứng dụng — toàn vẹn dựa vào WPA2 của Local AP |
| `v2\|ack` và `v2\|evt` | Không có `ctr`; về lý thuyết phát lại được trong cửa sổ ±300 s (ack chỉ khớp lệnh đang chờ, một lần; sự kiện camera chống lặp 60 s) |
| Mobile | Chưa chạy trên máy thật / backend thật / phần cứng |
| Firmware trong repo | Build kiểm đạt, **chưa nạp lại lên board** (chữ ký v2, loa MAX98357A) |

---

## PHỤ LỤC A — KIỂU DỮ LIỆU CHÍNH

Định nghĩa đầy đủ: phía web `frontend/packages/api-client/src/portal/types.ts` (kênh khách) và `frontend/packages/api-client/src/dashboard/types.ts` (console); phía Backend `backend/src/shared/events/event-payloads.ts` và `modules/*/domain/*.types.ts`; phía Mobile `mobile/lib/modules/*/domain/`.

| Kiểu | Trường chính |
|---|---|
| `Home` | `id, name, address, package (KIT_A\|KIT_B), status (unclaimed\|active\|suspended), timezone, owner_customer_id, gateway_id, activated_at, created_at` |
| `MyHome` | `home: Home, role, device_count, online_count` |
| `HomeOverview` | `home, role, gateway{id, uid, status, last_seen}, rooms: RoomSummary[], devices: CustomerDevice[], open_alerts, pending_suggestions, unread_notifications` |
| `RoomSummary` | `id, home_id, name, room_type, sort_order, temperature, humidity, has_climate_data, climate_updated_at, device_count, online_count, on_count` |
| `CustomerDevice` | `id, device_uid, device_name, category (gateway\|sensor\|relay\|camera\|door_contact), home_id, room_id, room_name, status (active\|inactive\|blocked), online, last_seen, power, latest: Reading, can_control, appliance (lamp\|fan\|ac), ac_setpoint, ac_codes` |
| `Reading` | `temperature, humidity, door_open, received_at` |
| `DeviceCommandResult` | `command{id, action, status: "acked", issued_at, acked_at}, device: CustomerDevice` |
| `Telemetry` | `device_id, range, bucket_seconds (300\|3600), points[{t, temperature, humidity}], latest` |
| `Schedule` | `id, home_id, timezone, device_id, device_name, room_name, appliance, action, temperature, action_label, run_at, status (scheduled\|running\|done\|skipped\|failed\|cancelled\|missed), origin (user\|ai_agent), channel (web\|mobile), created_by_*, error_code, executed_at, cancelled_at, created_at, can_cancel` |
| `AutomationRule` | `id, home_id, name, enabled, trigger_type (sensor_threshold\|schedule), trigger_room_id, trigger_metric, trigger_operator, trigger_threshold, schedule_time, schedule_days, action_device_id, action_command, origin (user\|ai_suggested), last_triggered_at, can_edit, can_delete` |
| `HabitSuggestion` | `id, home_id, device_id, device_name, room_name, action, time_of_day, days_matched, window_days, status (pending\|accepted\|dismissed), rule_id` |
| `PortalMember` | `id, home_id, user_id, name, initials, email (chỉ OWNER thấy), role, is_me, pending, invite_expires_at, joined_at` |
| `CustomerNotification` | `id, home_id, home_name, type, title, message, severity (critical\|warning\|info\|success), is_read, created_at` |
| `AgentPending` | `request_id, request_hash (sha256 hex của các bước — gửi lại nguyên văn khi xác nhận), expires_at, steps[{index, device_id, device_name, room_name, action_label, run_at, reason}]` |
| `ConsoleDevice` | `CustomerDevice` phía console + `device_type, last_ip, fail_count, gateway_id, gateway_uid, node_uid, firmware_version, is_simulated, sim_online, location` |
| `Gateway` | `id, uid, home_id, home_name, status, device_status, firmware_version, wifi_ssid, rssi, mqtt_status, last_seen, last_ip, provision_status, node_count, paired_count, device_count, is_simulated` |
| `LogEntry` | `id, category, severity, event_type, timestamp, home_id, home_name, gateway_uid, device_uid, actor_username, ip_address, message, details` |

---

## PHỤ LỤC B — MÃ LỖI THƯỜNG GẶP

| HTTP | Mã | Khi nào |
|---|---|---|
| 400 | `MISSING_FIELDS`, `INVALID_INPUT`, `NOT_CONTROLLABLE` | Thiếu/sai dữ liệu; thiết bị không điều khiển được bằng thao tác này |
| 401 | `NO_TOKEN`, `INVALID_TOKEN`, `INVALID_CREDENTIALS`, `INVALID_SERVICE_TOKEN` | Chưa đăng nhập, token sai/hết hạn, sai mật khẩu, sai token dịch vụ |
| 401 | `GATEWAY_AUTH_FAIL`, `SENSOR_AUTH_FAIL`, `PROTOCOL_V1_DISABLED` | Chữ ký thiết bị sai / phát lại / lệch giờ; dạng chữ ký cũ bị tắt |
| 403 | `FORBIDDEN`, `USE_DASHBOARD`, `CSRF_CHECK_FAILED`, `ACCOUNT_LOCKED`, `ACCESS_GRANT_REQUIRED`, `OWNER_CANNOT_LEAVE`, `TRANSFER_REQUIRES_ADMIN`, `ORIGIN_NOT_ALLOWED` | Đúng nhà nhưng thiếu quyền; sai kênh; thiếu `X-Portal`; tài khoản bị khoá; Operator chưa có grant |
| 403 | `DEVICE_BLOCKED`, `DEVICE_NOT_ACTIVE`, `INVALID_DEVICE_TYPE` | (kênh thiết bị) Thiết bị bị khoá/không hoạt động/sai loại |
| 404 | `NOT_FOUND`, `HOME_NOT_FOUND`, `LIVE_SESSION_NOT_FOUND` | Không tồn tại **hoặc** không thuộc quyền (bất biến 6) |
| 409 | `HOME_SUSPENDED`, `DEVICE_OFFLINE`, `DEVICE_BLOCKED`, `ALREADY_CLAIMED`, `ALREADY_USED`, `GATEWAY_NOT_ASSIGNED`, `SCHEDULE_LIMIT`, `SCHEDULE_NOT_CANCELLABLE`, `DEVICE_IN_OTHER_HOME`, `LIVE_UPLINK_BUSY` | Trạng thái không cho phép |
| 413 / 415 | `PAYLOAD_TOO_LARGE`, `AUDIO_TOO_LARGE`, `MESSAGE_TOO_LARGE` / `UNSUPPORTED_AUDIO` | Thân quá lớn / sai định dạng |
| 429 | `TOO_MANY_REQUESTS`, `RATE_LIMITED`, `TOO_MANY_AUTH_FAILURES` | Vượt giới hạn tần suất (mục 2.3) |
| 502 / 504 | `COMMAND_FAILED` / `TIMEOUT` | Thiết bị báo lỗi / không ack đúng hạn |
| 503 | `SERVICE_CHANNEL_DISABLED`, `AGENT_UNAVAILABLE` | Kênh dịch vụ chưa cấu hình token; Agent/LLM không sẵn sàng |
| 500 | `INTERNAL_ERROR` | Lỗi lạ — ghi audit `UNHANDLED_ERROR` |

Danh sách mã lỗi theo từng API (kể cả `error_code` của lịch hẹn giờ và `rejected[].code` của Trợ lý): [API_DESIGN](API_DESIGN.md) mục 2.3, 5.1.
