# Web (3 app Next.js) — giải thích code chi tiết

> `frontend/` — Next.js 16.2 (App Router), React 19 (React Compiler bật), Tailwind CSS v4, SWR, TypeScript, npm
> workspaces. README (cổng, tài khoản demo, từng tính năng, việc còn lại): [`frontend/README.md`](../../frontend/README.md).

Mục lục:
[1. Tổng quan](#1-ba-app-một-bộ-module) ·
[2. Thư mục](#2-cấu-trúc-monorepo) ·
[3. App mỏng, module dày](#3-app-mỏng-module-dày-và-slot) ·
[4. Bên trong một module](#4-bên-trong-một-module) ·
[5. Gọi API](#5-gọi-api-shhapi-client) ·
[6. Phiên đăng nhập](#6-phiên-đăng-nhập-phía-web) ·
[7. Nhà đang chọn, quyền](#7-nhà-đang-chọn-và-quyền-trong-nhà) ·
[8. Dữ liệu với SWR](#8-dữ-liệu-với-swr) ·
[9. Điều khiển thiết bị](#9-điều-khiển-thiết-bị-cập-nhật-lạc-quan) ·
[10. Camera trực tiếp](#10-camera-xem-trực-tiếp) ·
[11. Trợ lý AI](#11-trợ-lý-ai-trên-web) ·
[12. Tính năng console](#12-tính-năng-của-console-adminoperator) ·
[13. Giao diện](#13-giao-diện-design-system) ·
[14. Build, deploy](#14-build-chạy-deploy) ·
[15. Hỏi–đáp](#15-câu-hỏi-dễ-gặp)

---

## 1. Ba app, một bộ module

| App | Thư mục | Cổng dev | Domain qua nginx | Ai dùng | Cookie | Kênh API |
|---|---|---|---|---|---|---|
| Admin console | `apps/admin/` | 3001 | `admin.localhost` | `ADMIN` | `sh_admin` | `/api/dashboard/**` |
| Operator console | `apps/operator/` | 3002 | `operator.localhost` | `OPERATOR` | `sh_operator` | `/api/dashboard/**` |
| Cổng khách hàng | `apps/user/` | 3003 | `user.localhost` | `USER` | `sh_user` | `/api/portal/**` + `/api/agent/**` |

Vì sao **3 app riêng** thay vì 1 app ẩn/hiện menu theo role:

- Mỗi bản build chỉ chứa trang của role đó → code trang quản trị không bao giờ tải xuống trình duyệt khách hàng.
- Mỗi app một **subdomain** → khác origin → cookie, localStorage của cổng khách không chạm tới console.
- Deploy, scale, khoá riêng từng app được (VD chỉ cho IP công ty vào console).

Nhưng logic nghiệp vụ không bị chép 3 lần: nó nằm trong **module dùng chung** `@shh/*`, app chỉ ghép lại.

## 2. Cấu trúc monorepo

```
frontend/
├── package.json             workspaces: apps/*, packages/*, packages/modules/*
├── Dockerfile               1 file cho cả 3 app (--build-arg APP=admin|operator|user), output standalone
├── eslint.config.mjs
├── scripts/
│   ├── dev-all.mjs          chạy cả 3 app cùng lúc
│   └── check-architecture.mjs   luật R1–R6 (npm run check:arch)
├── apps/<app>/
│   ├── next.config.ts       rewrites /api → backend, transpile @shh/*, output standalone
│   └── src/
│       ├── app/             App Router: (account)/login…  (private)/<trang>/page.tsx  layout.tsx
│       ├── config/portal.ts role, tên cổng, trang chủ sau đăng nhập
│       ├── config/nav.ts    menu sidebar, nhãn breadcrumb
│       ├── widgets/PortalShell.tsx   khung trang: sidebar + header + chuông + (app user) nút Trợ lý
│       └── proxy.ts         Next 16 "proxy" (middleware): chuyển hướng theo cookie
└── packages/
    ├── config/              @shh/config     tsconfig.base.json
    ├── utils/               @shh/utils      cn(), định dạng ngày giờ/nhiệt độ, hook nhỏ (useDebouncedValue, useNow, useBeforeUnload), parseRouteId
    ├── api-client/          @shh/api-client http.ts + FetchError; cửa ra "/dashboard" và "/portal"
    ├── ui/                  @shh/ui         Button, Card, Modal, Table, Toast, PageStates, ShellFrame, NotificationBell, theme.css
    └── modules/             11 module: auth, homes, devices, telemetry, automation, notifications, audit, ota, users, ai, stats
```

Danh sách trang:

| App | Trang (`src/app/(private)/…`) |
|---|---|
| Admin | `dashboard`, `customers` (+ `[id]`), `smart-homes` (+ `[id]`), `gateways` (+ `[id]`, `register`), `devices` (+ `[id]`), `ota`, `ai-usage`, `notifications`, `logs/[category]`, `team` (+ `access`) |
| Operator | như Admin trừ `team` |
| User | `home`, `rooms` (+ `[id]`), `devices` (+ `[id]`), `schedules`, `automation`, `notifications`, `members`, `claim`, `profile` |
| Chung | `(account)/login`, `forgot-password`; app user thêm `register` |

## 3. App mỏng, module dày và "slot"

Trang của app gần như không có code. Trang không cần ghép gì thì chỉ re-export:

```tsx
// apps/user/src/app/(private)/schedules/page.tsx
export { SchedulesPage as default } from "@shh/automation";
```

Trang cần phần của **hai** module thì nối qua prop `render*` (gọi là **slot**):

```tsx
// apps/admin/src/app/(private)/devices/[id]/page.tsx
"use client";
import { DeviceDetailPage } from "@shh/devices";
import { DeviceTelemetryPanel } from "@shh/telemetry";

export default function Page() {
  return <DeviceDetailPage renderTelemetry={(p) => <DeviceTelemetryPanel {...p} />} />;
}
```

Lý do: luật R4 cấm module import module khác (trừ `@shh/auth`). Nếu `@shh/devices` tự import `@shh/telemetry`, các module
sẽ dính chùm và không tách/thay được. Slot giữ module độc lập; **trang** là nơi duy nhất biết "thiết bị thì hiện kèm biểu
đồ". Slot hiện có:

| Slot | Chủ | Được ghép bằng |
|---|---|---|
| `renderTelemetry` | chi tiết thiết bị (console + khách) | `@shh/telemetry` biểu đồ số đo |
| `renderCamera` | chi tiết thiết bị khách | `HomeCameraLive` + `HomeCameraSnapshots` |
| `renderSchedule` | chi tiết thiết bị khách | `DeviceSchedule` của `@shh/automation` |
| `renderLogs` | chi tiết gateway, chi tiết Smart Home | bảng log của `@shh/audit` |
| `renderDevices` | Tổng quan, Phòng của khách | `DeviceGrid` của `@shh/devices` |
| `invitationsSlot`, `noHomeSlot` | Thành viên; màn hình "chưa có nhà" | lời mời của `@shh/homes` |

Layout riêng tư của app user (`apps/user/src/app/(private)/layout.tsx`) cho thấy các lớp bọc:

```tsx
<AuthGuard>                                   {/* chưa đăng nhập → /login */}
  <PortalSwrProvider>                          {/* cache SWR riêng theo phiên đăng nhập */}
    <ToastProvider>
      <CurrentHomeProvider noHomeSlot={<MyInvitations />}>   {/* nhà đang chọn */}
        <PortalShell>{children}</PortalShell>
      </CurrentHomeProvider>
    </ToastProvider>
  </PortalSwrProvider>
</AuthGuard>
```

## 4. Bên trong một module

```
packages/modules/devices/
├── package.json        "name": "@shh/devices", "exports": { ".": "./src/index.ts" }
└── src/
    ├── index.ts        cửa ra duy nhất (feature + kiểu công khai)
    ├── api/            NƠI DUY NHẤT gọi API: devices.api.ts, portalDevices.api.ts, useDevicePower.ts,
    │                   useCameraLive.ts, useAcLearn.ts, useDeviceSnapshots.ts, useSimulatorControls.ts…
    ├── model/          kiểu, chuyển dữ liệu API → UI, câu lỗi (errors.ts), appliance.ts, cameraLive.ts…
    ├── ui/             component chỉ nhận props: DeviceCard, AcControlPanel, SimulatorControls…
    └── features/       ca sử dụng hoàn chỉnh:
        ├── device-list/        (console) danh sách thiết bị
        ├── device-detail/      (console) chi tiết — nhận slot renderTelemetry
        ├── gateway-detail/     (console)
        ├── home-device-list/   (khách) thiết bị theo phòng
        └── device-grid/        (khách) lưới thẻ có công tắc
```

Luật R2 trong module: `features/` dùng `api/`, `model/`, `ui/`; `ui/` chỉ dùng `ui/`, `model/` (**component hiển thị
không gọi API**); `api/` chỉ dùng `api/`, `model/`. R3: feature không import feature khác — cần ghép thì ghép ở trang.

Feature của console và của khách cùng domain nằm chung module; feature khách có tiền tố `home-`.

Bảng luật đầy đủ (`npm run check:arch`):

| Mã | Luật |
|---|---|
| R1 | App chỉ import package qua cửa ra công khai; không import `@shh/api-client` hay `swr` (app không gọi API) |
| R2 | Hướng phụ thuộc trong module như trên |
| R3 | `features/<a>` không import `features/<b>` |
| R4 | Module không import module khác, trừ `@shh/auth` |
| R5 | `@shh/ui` không import module; `@shh/api-client` chỉ dùng `@shh/utils`; `@shh/utils` không dùng `@shh/*` |
| R6 | Sang package khác chỉ qua `"exports"`; import tương đối không thoát khỏi package |

## 5. Gọi API (`@shh/api-client`)

`packages/api-client/src/http.ts` có đúng một hàm gọi mạng:

```ts
export async function api<T>(path: string, options: ApiOptions = {}): Promise<T> {
  const headers = { Accept: "application/json", ...options.headers };
  if (portalRole) headers["X-Portal"] = portalRole;           // admin | operator | user — gắn vào MỌI request
  ...
  res = await fetch(buildUrl(path, options.query), {
    method, headers, body,
    credentials: "same-origin",                               // cookie HttpOnly tự đi kèm
    cache: "no-store",
    signal: options.signal,                                   // để huỷ khi quá thời gian
  });
  // mất mạng → FetchError(0, {error:"NETWORK_ERROR"}); 204 → undefined
  if (!res.ok) {
    if (res.status === 401 && !options.skipAuthRedirect) unauthorizedHandler?.();   // hết phiên → AuthProvider xử lý
    throw new FetchError(res.status, data);                   // data = {error:"MA_LOI", detail?}
  }
  return data as T;
}
```

- **Cùng origin**: trình duyệt chỉ gọi `/api/...` trên domain của chính app. Qua Docker thì nginx chuyển `/api/` tới
  backend; chạy `next dev` thẳng thì `next.config.ts` có rewrites:

  ```ts
  async rewrites() {
    return [
      { source: "/api/agent/:path*", destination: `${agentUrl}/v1/:path*` },   // PHẢI đứng trước (khớp hẹp hơn)
      { source: "/api/:path*",       destination: `${backendUrl}/api/:path*` },
    ];
  }
  ```

  Không cần CORS, cookie đi kèm tự nhiên. Lưu ý: rewrites được tính lúc `next dev` khởi động / lúc `next build` — đổi
  `BACKEND_URL` phải khởi động lại hoặc build lại.
- **`X-Portal`** cho backend biết đọc cookie nào và là lớp chống CSRF ([BACKEND.md §6.5](BACKEND.md#65-chống-csrf-trên-kênh-cookie)).
- **Cửa ra theo kênh**: `@shh/api-client/dashboard` và `@shh/api-client/portal` chứa DTO (kiểu dữ liệu backend trả), nhãn
  tiếng Việt của enum (`CATEGORY_LABELS`…), hàm tra cứu dùng chung (`useHomeOptions`, `useHomeOverview`…), **khoá SWR**
  dùng chung (`homesKey`, `overviewKey`, `deviceKey`, `schedulesPrefix`…) và hàm đổi mã lỗi thành câu tiếng Việt
  (`errorMessage`, `portalErrorMessage`). Viết tay vì `contracts/openapi.json` còn là bản tạm.
- **Lỗi luôn thành câu hướng dẫn** (bất biến 10): `{error:"DEVICE_OFFLINE"}` → "Thiết bị đang offline nên không nhận lệnh."

## 6. Phiên đăng nhập phía web

- Token nằm trong **cookie HttpOnly** do backend đặt → JavaScript (kể cả mã độc chèn qua XSS) không đọc được.
- `src/proxy.ts` của mỗi app (Next 16 gọi middleware là "proxy"):

  ```ts
  export const proxy = createSessionProxy(PORTAL, { guestOnlyPaths: ["/register"], publicPaths: ["/forgot-password"] });
  export const config = { matcher: ["/((?!api/|_next/|.*\\..*).*)"] };
  ```

  Chưa có cookie mà vào trang riêng tư → chuyển `/login`; đã có cookie mà vào `/login` → về trang chủ. Đây chỉ là **cổng
  UX**: proxy không kiểm chữ ký token. Cookie giả vẫn vào được trang, nhưng mọi request `/api/**` bị backend trả 401 →
  `AuthProvider` đưa về `/login?reauth=expired` (`?reauth=` chặn vòng lặp chuyển hướng).
- `AuthProvider` (`@shh/auth`): giữ `user`, `login`, `logout`, `register`. Chi tiết đáng chú ý trong code:
  - nhiều request SWR cùng nhận 401 thì chỉ xử lý hết phiên **một lần** (`expiringRef`);
  - cookie HttpOnly JS không xoá được → nhờ backend `logout` xoá (best effort); đăng nhập mới **chờ** lời gọi logout cũ
    xong (`pendingLogoutRef`), nếu không `Set-Cookie` xoá phiên cũ có thể về sau và xoá luôn phiên vừa tạo;
  - hết phiên thì xoá toàn bộ cache SWR để người đăng nhập sau không thấy dữ liệu cũ.
- `AuthGuard` / `GuestGuard` bọc layout riêng tư / trang đăng nhập.

## 7. Nhà đang chọn và quyền trong nhà

Khách có thể là thành viên nhiều nhà. `CurrentHomeProvider` (`@shh/auth/src/api/CurrentHomeProvider.tsx`):

- tải `GET /api/portal/homes` (danh sách nhà + vai trò của tôi);
- nhớ nhà đang chọn trong `localStorage` theo **từng user** (`portal:selected_home:<userId>`), bọc `try/catch` (chế độ
  riêng tư chặn storage thì chỉ nhớ trong phiên);
- nhà đã chọn không còn (bị gỡ, rời nhà, GUEST hết hạn) → tự về nhà đầu tiên;
- tính `permissions = permissionsFor(role)` — bản sao ma trận quyền của backend, **chỉ để ẩn/khoá nút**;
- chưa có nhà nào → `HomeGate` hiện hướng dẫn kích hoạt nhà + `noHomeSlot` (lời mời đang chờ).

Mọi trang của cổng khách làm việc trên "nhà đang chọn"; đổi nhà ở `HomeSwitcher` trên header.

## 8. Dữ liệu với SWR

SWR = "stale-while-revalidate": hiển thị dữ liệu cache ngay, đồng thời tải lại ngầm. Mỗi tài nguyên có một **khoá**
(thường là đường dẫn API); hai component dùng cùng khoá thì chung một bản dữ liệu, chung một request.

| Dữ liệu | Chu kỳ tải lại |
|---|---|
| Tổng quan nhà, trạng thái thiết bị | 2 s |
| Lịch hẹn "sắp chạy" / "đã chạy" | 10 s / 30 s |
| Thông báo | 15 s (cả khi tab ẩn — để popup trình duyệt) |
| Log | 30 s |
| Danh sách ở console | 10 s |

Web **không dùng WebSocket cho realtime** (chỉ dùng cho camera) — polling đơn giản, đủ cho demo; Mobile mới dùng
WebSocket. Sau một thao tác (bật đèn, hẹn giờ, xác nhận Trợ lý), code gọi `useRevalidate()` với các khoá liên quan
(`deviceKey(id)`, `overviewKey(homeId)`, `roomsPrefix`, `schedulesPrefix(homeId)`…) để làm mới ngay, không chờ chu kỳ.

`PortalSwrProvider` tạo cache SWR **mới cho mỗi lần đăng nhập** ở cổng khách — tránh trường hợp đăng xuất rồi đăng nhập
tài khoản khác trên cùng máy vẫn thoáng thấy dữ liệu nhà cũ.

## 9. Điều khiển thiết bị: cập nhật lạc quan

`packages/modules/devices/src/api/useDevicePower.ts`:

```ts
async function setPower(device: CustomerDevice, next: boolean) {
  if (!canToggle(device) || powerOf(device) === next) return;
  setOptimistic((prev) => ({ ...prev, [device.id]: next }));        // 1. công tắc đổi NGAY trên màn hình

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), COMMAND_TIMEOUT_MS);   // 2. huỷ nếu quá 8 s
  try {
    await sendDeviceCommand(device.id, next ? "turn_on" : "turn_off", controller.signal);  // backend chờ ack ≤ 5 s
  } catch (err) {
    showToast(commandErrorMessage(err), false);                       // 3. lỗi → toast tiếng Việt
  } finally {
    clearTimeout(timer);
    await revalidateDevice(device);                                   // 4. lấy trạng thái THẬT từ server
    setOptimistic((prev) => withoutKey(prev, device.id));             // 5. rồi mới bỏ giá trị tạm (không nháy)
  }
}
```

- `blockReason(device)` trả lý do không điều khiển được (không phải relay, vai trò không có quyền, nhà tạm ngưng, thiết bị
  bị khoá, offline) → nút bị khoá kèm gợi ý.
- Đang chờ ack thì khoá nút (`isPending`) — không bấm liên tục được.
- **Điều hoà**: bấm −/+ liên tục chỉ gửi **một** lệnh `set_temp` sau 600 ms yên lặng (debounce); trong lúc đó khoá công
  tắc để lệnh bật/tắt không chen vào.
- **Học mã IR** (`useAcLearn.ts`): đếm ngược 10 s, timeout riêng 20 s, khoá điều khiển khác trong lúc học.
- Trạng thái điều hoà là "lệnh Node đã phát" (IR một chiều, không đọc lại được từ máy lạnh).

## 10. Camera xem trực tiếp

`packages/modules/devices/src/api/useCameraLive.ts` mở WebSocket `/api/portal/cameras/:deviceId/live`:

- chỉ mở khi người dùng bấm "Xem trực tiếp" (tiết kiệm băng thông gateway);
- nhận khung nhị phân JPEG → `createImageBitmap` → vẽ lên `<canvas>`; đang giải mã thì chỉ giữ **một** khung chờ (mới
  nhất), khung cũ bị bỏ — không bao giờ trễ dần;
- nhận khung chữ `{type:"state", state}` (`connecting`, `streaming`, `reconnecting`, `camera_unavailable`) → câu tiếng Việt;
- tab bị ẩn → đóng WebSocket; hiện lại → nối lại (`visibilitychange`);
- rớt bất thường → thử lại sau 1/2/4 s; lỗi trước khi nâng cấp WebSocket trình duyệt chỉ thấy mã 1006 nên sau 3 lần hiện
  "Không kết nối được máy chủ. Hãy tải lại trang hoặc đăng nhập lại.";
- đếm FPS hiển thị.

Cookie `sh_user` tự đi kèm khi mở WebSocket cùng origin; backend kiểm thêm **Origin** (chống Cross-Site WebSocket
Hijacking) vì WebSocket của trình duyệt không gửi được header `X-Portal`.

## 11. Trợ lý AI trên web

Module `@shh/ai`, feature `assistant`:

| File | Việc |
|---|---|
| `features/assistant/AssistantLauncher.tsx` | Nút micro ở header (ẩn khi chưa có nhà), mở ngăn kéo hội thoại cho nhà đang chọn |
| `features/assistant/AssistantPanel.tsx` | Bong bóng chat, ô nhập chữ (≤ 500 ký tự), nút ghi âm, thẻ kết quả |
| `api/useVoiceRecorder.ts` | `MediaRecorder`: chọn định dạng đầu tiên trình duyệt hỗ trợ (`audio/webm;codecs=opus`, `audio/webm`, `audio/mp4`, `audio/ogg;codecs=opus`); xin quyền micro chỉ khi bấm; tắt track micro ngay khi dừng; tự dừng ở 30 s |
| `api/assistant.api.ts` | `POST /api/agent/homes/:id/voice?conversation_id=` (thân = audio thô, header `X-Audio-Duration-Ms`), `POST …/messages {text, conversation_id}`, `POST /api/portal/agent/requests/:id/confirm|reject`, huỷ lịch |
| `api/useAssistantChat.ts` | Trạng thái hội thoại trong bộ nhớ (đóng/mở ngăn kéo không mất, tải lại trang thì mất) |
| `ui/ExecutedList.tsx`, `PendingCard.tsx`, `ClarifyChips.tsx`, `RejectedList.tsx`, `ChatBubble.tsx`, `MicButton.tsx` | Hiển thị theo `AgentReply.type` |
| `model/assistant.ts` | Đổi mã lỗi agent sang câu tiếng Việt |

Hiển thị theo kết quả:

- `executed` → thẻ **Đã thực hiện** với icon/kết quả từng bước;
- `scheduled` → khối **Đã hẹn** (giờ theo múi giờ của nhà, nút Huỷ, link "Xem lịch hẹn");
- `pending` → thẻ **Cần xác nhận**: checkbox từng bước (mặc định chọn hết), đếm ngược tới `expires_at`, Huỷ/Xác nhận. Xác
  nhận gửi `request_hash` **nguyên văn** + `step_indexes`; hết hạn → khoá nút;
- `clarification.options` → chip, bấm là gửi chữ đó trong cùng `conversation_id`.

Lần mở đầu tiên hiện dòng báo giọng nói/câu gõ/tên thiết bị được gửi tới OpenAI (cờ `assistant:openai_notice_seen_v2`
trong localStorage). Sau mỗi hành động thành công làm mới SWR: lịch, tổng quan, thiết bị, phòng, thông báo. Web **không
quyết định** gì — chỉ hiển thị kết quả backend + agent trả.

## 12. Tính năng của console (Admin/Operator)

- **Đăng ký Gateway** (`@shh/homes` → `GatewayRegistrationPage`, `/gateways/register`): chọn khách hàng → tên nhà (trùng
  nhà đang có thì thêm vào, khác thì tạo mới) → Device ID + Secret của gateway và từng node/camera. Nút "Điền từ file NVS
  (.csv)" đọc `nvs_dev.csv` **ngay trong trình duyệt** (không upload file). Ô secret dạng password, xoá khỏi state sau khi
  gửi. Backend `POST /api/dashboard/smart-homes/register-gateway` tạo nhà + phòng + thiết bị trong một transaction. Thiết bị
  đang thuộc nhà khác: Admin được hỏi xác nhận chuyển; Operator chỉ nhận hướng dẫn liên hệ Admin (không thấy tên nhà kia).
- **AI Usage** (`@shh/ai` → `AiUsagePage`): KPI chi phí USD/VNĐ, lượt gọi, tỉ lệ lỗi, token, độ trễ p50/p95; 3 biểu đồ; bảng
  theo model/mục đích/nhà; 50 lượt gọi gần nhất; bảng giá model (nút "Đồng bộ giá" lấy từ kho giá LiteLLM, xem trước thay
  đổi, giữ giá nhập tay); ngân sách ngày; tỷ giá. Admin sửa, Operator chỉ xem.
- **Log Center** (`@shh/audit`, `/logs/[category]`): log theo loại (bảo mật, thiết bị, người dùng…), Operator thấy 5 loại.
- **Team + Operator Access** (Admin): tạo tài khoản Operator, cấp quyền Operator vào từng nhà đã có chủ.
- **OTA & Firmware** (`@shh/ota`): upload firmware, tạo đợt triển khai — giữ cho phát triển sau (firmware chưa làm OTA thật).

## 13. Giao diện (design system)

- `@shh/ui/src/styles/theme.css`: **design token** (màu, khoảng cách, bo góc) dạng biến CSS, có chế độ tối; Tailwind v4
  quét class trong mọi package (`@source "../../../../packages"` trong `globals.css`).
- Component dùng chung: `ShellFrame` (khung sidebar + header), `PageStates` (đang tải / lỗi / trống), `ConfirmModal`,
  `ErrorPanel`, `PageError` (đổi lỗi API thành câu tiếng Việt), `NotificationBell`, `ToastProvider`.
- Văn bản giao diện tiếng Việt toàn bộ (bất biến 10).

## 14. Build, chạy, deploy

```bash
cd frontend
npm install                       # cài chung cho mọi workspace
npm run dev                       # cả 3 app (hoặc dev:admin / dev:operator / dev:user)
npm run typecheck                 # tsc cho 3 app + 14 package
npm run check:arch                # R1–R6
npm run lint
npm run build                     # next build cả 3 app
```

`next.config.ts` tự tìm mọi `@shh/*` mà app phụ thuộc (đi theo `dependencies` đệ quy) để transpile — package xuất mã
nguồn TypeScript, không build sẵn. `output: "standalone"` gom app thành `server.js` + `.next` tối thiểu.

`Dockerfile` (production) có 4 giai đoạn: gom `package.json` của mọi workspace (để layer `npm ci` chỉ chạy lại khi phụ
thuộc đổi) → `npm ci` → `npm run build -w @shh/<app>` → image chạy chỉ chứa output standalone, user `node`. Build arg
`BACKEND_URL`, `AGENT_URL` được ghi vào bản build (rewrites). Trong compose, nginx route `/api/` trực tiếp nên rewrites chỉ
là đường dự phòng.

Chưa có: test tự động, responsive cho màn hẹp (sidebar chưa có chế độ hamburger), Web Push (popup thông báo chỉ khi tab còn
mở), biểu đồ theo `sensor_type` (mới vẽ nhiệt độ/độ ẩm). App `user` nằm ngoài phạm vi PRD V2 (PRD nói khách chỉ dùng
Mobile) — làm theo yêu cầu trực tiếp.

## 15. Câu hỏi dễ gặp

| Câu hỏi | Trả lời |
|---|---|
| Sao không lưu token trong localStorage? | localStorage đọc được bằng JS → XSS lấy được phiên; cookie HttpOnly thì không |
| Sửa code web để hiện nút "Xoá nhà" cho VIEWER thì sao? | Nút hiện nhưng backend trả 403 — quyền thật ở backend |
| `proxy.ts` có phải lớp bảo mật? | Không, chỉ chuyển hướng cho tiện; backend kiểm token ở mọi `/api/**` |
| Vì sao 3 app mà không chép code? | Logic ở module `@shh/*`, app chỉ ghép trang qua slot |
| Web có realtime không? | Polling SWR 2–30 s; WebSocket chỉ dùng cho camera trực tiếp |
