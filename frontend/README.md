# Frontend — một app web, 3 cổng theo role

Monorepo npm workspaces theo kiểu micro-frontend: **một app Next.js 16 mỏng** (`apps/web`, package `@shh/web`, chỉ có route + layout + config) ghép từ các **module nghiệp vụ** đóng gói thành package riêng (`@shh/devices`, `@shh/homes`, …) trên nền `@shh/ui`, `@shh/api-client`, `@shh/utils`. App phục vụ **3 cổng** (mỗi role hệ thống một cổng), tách nhau bằng **tiền tố đường dẫn** chứ không bằng app/cổng mạng riêng. Backend được gọi bằng **API thật**: Admin/Operator qua `/api/dashboard/**`, cổng khách hàng qua `/api/portal/**`. Không còn màn hình mock nào trên Admin/Operator — xem [Còn là mock](#còn-là-mock).

| Cổng | Tiền tố đường dẫn | Trang đăng nhập | Role | Cookie phiên | Kênh API | Tài khoản demo |
|---|---|---|---|---|---|---|
| Khách hàng | `/` (gốc: `/home`, `/rooms`, `/devices`, …) | `/login` | `USER` | `sh_user` | `/api/portal/**` | `user01@smarthome.local / user123` |
| Admin console | `/admin` (`/admin/dashboard`, …) | `/admin/login` | `ADMIN` | `sh_admin` | `/api/dashboard/**` | `admin / admin123` |
| Operator console | `/operator` (`/operator/dashboard`, …) | `/operator/login` | `OPERATOR` | `sh_operator` | `/api/dashboard/**` | `operator01 / operator123` |

- **Dev**: `npm run dev` chạy một server `http://localhost:3000` — khách ở `http://localhost:3000`, Admin ở `http://localhost:3000/admin`, Operator ở `http://localhost:3000/operator`, cùng một origin (cookie khác tên nên ba phiên không ghi đè nhau).
- **Qua nginx** (Docker, HTTPS): mỗi cổng một host — `localhost` (khách), `admin.localhost`, `operator.localhost` — nên cookie (host-only) vẫn cô lập phiên giữa các cổng. Nginx tự chuyển 302 chéo host theo tiền tố (đường dẫn `/admin…` mở ở host khác `admin.localhost` sẽ được chuyển sang `admin.localhost`, tương tự `/operator`); cấu hình ở `infra/nginx/nginx.conf`. Vì vậy **mọi link trong app chỉ dùng đường dẫn tương đối**, không hard-code host/cổng.
- **Chuyển sang cổng khác luôn là tải lại trang đầy đủ** (thẻ `<a href>` thường, không dùng `next/link`, `AppLink` hay `window.location`): mỗi cổng có `AuthProvider`, phiên và cache SWR riêng.

Mỗi app chỉ nhận phiên đúng role của mình: đăng nhập nhầm cổng bị từ chối, kèm hướng dẫn sang đúng cổng. Tài khoản khách hàng không đăng nhập được Admin/Operator (backend trả `USE_MOBILE_APP`, FR-1.4) — họ dùng cổng khách hàng hoặc app di động.

## Cấu trúc

```
frontend/
├── package.json                workspaces: apps/*, packages/*, packages/modules/* + script chung
├── eslint.config.mjs           lint toàn workspace
├── scripts/
│   └── check-architecture.mjs  kiểm quy tắc phụ thuộc (npm run check:arch)
├── apps/
│   └── web/                    @shh/web — app duy nhất: chỉ route, layout, config, không gọi API, không chứa logic nghiệp vụ
│       ├── next.config.ts      rewrites /api/agent/* → AGENT_URL/v1/* (đặt trước), /api/* → BACKEND_URL/api/*
│       └── src/
│           ├── app/layout.tsx  html + ThemeProvider (không có AuthProvider); not-found / error / loading dùng chung
│           ├── app/(customer)/ cổng khách ở GỐC: layout (AuthProvider CUSTOMER + BasePathProvider ""), (account)/ login, register,
│           │                   forgot-password, (private)/ home, rooms, devices, schedules, automation, notifications, members, claim, profile
│           ├── app/admin/      cổng Admin dưới /admin: layout (AuthProvider ADMIN + BasePathProvider "/admin"), (account)/ login,
│           │                   forgot-password, (private)/ dashboard, customers, smart-homes, gateways (+ register), devices, ota, ai-usage,
│           │                   notifications, logs/[category], team (+ access, chỉ Admin)
│           ├── app/operator/   như Admin nhưng không có team, dashboard = OperatorDashboardPage, chỉ 5 loại log
│           ├── config/portals.ts   CUSTOMER / ADMIN / OPERATOR: role, tên, basePath, homePath, loginPath (đường dẫn đầy đủ)
│           ├── config/nav/{customer,admin,operator}.ts   menu sidebar + nhãn breadcrumb (href theo cổng, vd "/dashboard")
│           ├── widgets/{CustomerShell,ConsoleShell}.tsx  khung + chuông + huy hiệu (ConsoleShell chọn menu admin/operator theo prop `role`)
│           └── proxy.ts        một proxy cho cả 3 cổng (createPortalProxy)
└── packages/
    ├── config/                 @shh/config      tsconfig.base.json
    ├── utils/                  @shh/utils       cn, định dạng ngày/giờ/nhiệt độ, hook nhỏ (debounce, now), parseRouteId
    ├── api-client/             @shh/api-client  http.ts (api() — cookie, X-Portal, 401) + FetchError
    │   └── src/{dashboard,portal}/  cửa ra theo kênh "@shh/api-client/dashboard" | "/portal":
    │                           client SWR, DTO, câu lỗi tiếng Việt, nhãn enum, khoá/tra cứu dùng chung
    ├── ui/                     @shh/ui          design system + khung giao diện (ShellFrame, NotificationBell,
    │                                            PageStates…) + BasePathProvider/AppLink/useAppRouter (tiền tố cổng)
    │                                            + styles/theme.css (design token)
    └── modules/                mỗi thư mục là một package @shh/<tên>
        ├── auth/               đăng nhập, phiên, guard, quyền console; nhà đang chọn + role trong nhà; hồ sơ
        ├── homes/              Smart Home (console: danh sách, chi tiết, đăng ký gateway thật) · tổng quan, phòng,
        │                       thành viên, lời mời, kích hoạt (khách)
        ├── devices/            thiết bị, gateway, bộ mô phỏng · danh sách, chi tiết, điều khiển (khách)
        ├── telemetry/          biểu đồ/bảng số đo cảm biến
        ├── automation/         quy tắc tự động hoá + gợi ý thói quen · hẹn giờ một lần (khách: trang /schedules +
        │                       mục "Hẹn giờ" ở chi tiết thiết bị)
        ├── notifications/      trung tâm thông báo (console), thông báo theo nhà (khách) + popup trình duyệt khi tab ẩn
        ├── audit/              log theo loại + tab Log của Smart Home
        ├── ota/                firmware + triển khai OTA (tab OTA & Firmware của Admin/Operator)
        ├── users/              khách hàng, Team, quyền truy cập nhà của Operator
        ├── ai/                 AI Usage (console): chi phí/token/độ trễ/lỗi của LLM mà AI Agent dùng, bảng giá model,
        │                       ngân sách ngày, tỷ giá VNĐ (số liệu thật, không mock) · Trợ lý AI giọng nói/chữ
        │                       (khách: nút micro ở header cổng khách hàng, feature `assistant`)
        └── stats/              Dashboard Admin/Operator + huy hiệu sidebar
```

### Bên trong một module

```
packages/modules/devices/
├── package.json        "name": "@shh/devices", "exports": { ".": "./src/index.ts" }
└── src/
    ├── index.ts        cửa ra duy nhất: feature + kiểu công khai
    ├── api/            nơi duy nhất gọi API của module: khoá SWR, hàm gọi, hook (useDeviceDetail, useDevicePower, …)
    ├── model/          kiểu, chuyển dữ liệu API → UI, câu lỗi riêng của module
    ├── ui/             component nhận props và hiển thị, không gọi API (DeviceCard, SimulatorControls, …)
    └── features/       mỗi thư mục = một ca sử dụng hoàn chỉnh, có index.ts riêng
        ├── device-list/       (console) danh sách thiết bị
        ├── device-detail/     (console) chi tiết — nhận slot renderTelemetry
        ├── gateway-detail/    (console) chi tiết gateway — nhận slot renderLogs
        ├── home-device-list/  (khách) thiết bị theo phòng của nhà đang chọn
        └── device-grid/       (khách) lưới thẻ có công tắc — trang Tổng quan/Phòng của homes ghép vào
```

Feature của console và của cổng khách cùng domain nằm chung module; feature của khách đặt tiền tố `home-` (`home-device-list`, `home-automation`, …). App có `src/config/portals.ts` (mỗi cổng: role, tên, `basePath`, `homePath`, `loginPath`), `src/config/nav/<cổng>.ts` (menu sidebar, nhãn breadcrumb), `src/widgets/{CustomerShell,ConsoleShell}.tsx` (ghép khung + chuông + huy hiệu) và `src/proxy.ts`. Trang của Admin/Operator vẫn là file re-export một dòng, hai thư mục riêng `app/admin/` và `app/operator/` (không dùng segment động) nên mỗi cổng có layout, metadata và guard riêng. `@/` chỉ trỏ vào `src/` của app; trong package dùng đường dẫn tương đối, sang package khác dùng tên package (`@shh/devices`) — không đi sâu vào `src/` của package khác.

### Quy tắc phụ thuộc

Kiểm tự động bằng `npm run check:arch` ([scripts/check-architecture.mjs](scripts/check-architecture.mjs), chạy trong CI):

| Mã | Quy tắc |
|---|---|
| R1 | App (`apps/web`) chỉ import package qua cửa ra công khai; không import `@shh/api-client` hay `swr` — app không gọi API trực tiếp, không chứa logic nghiệp vụ. |
| R2 | Trong module: `features/` dùng `api/`, `model/`, `ui/` của chính module; `api/` → `api/`, `model/`; `ui/` → `ui/`, `model/` (ui không gọi API); `model/` → `model/`. Ngoài module được dùng `@shh/ui`, `@shh/api-client`, `@shh/utils`. |
| R3 | `features/<a>` không import `features/<b>`, kể cả trong cùng module — cần ghép thì ghép ở trang của app. |
| R4 | Module không import module khác, trừ `@shh/auth` (người dùng hiện tại, nhà đang chọn, role-gate). |
| R5 | `@shh/ui` không import `modules/`; `@shh/api-client` chỉ dùng `@shh/utils`; `@shh/utils` không dùng `@shh/*`. |
| R6 | Sang package khác chỉ qua cửa ra trong `"exports"`; import tương đối không thoát khỏi package. |
| R7 | Module (trừ `@shh/auth`) không tự điều hướng bằng API Next/trình duyệt — dùng `AppLink` / `useAppRouter` của `@shh/ui` để đường dẫn tự mang tiền tố cổng. Cấm: import `next/link`, `next/router`, mọi spec `next/dist/…`; từ `next/navigation` cấm `useRouter`, `redirect`, `permanentRedirect`, import namespace/default (`import * as nav`) hoặc `import()` động, và mọi `export … from "next/navigation"`; cấm `window.location` / `document.location` / `globalThis.location` (kể cả `location.*` trần) trừ khi ĐỌC `pathname`, `search`, `hash`, `origin`, `host`, `hostname`, `protocol` (không gán) — tức `.href`, `.assign()`, `.replace()`, `window.location = …` đều bị chặn. `usePathname`, `useParams`, `useSearchParams`, `notFound` vẫn dùng trực tiếp. Import/export chỉ-kiểu (`import type`) không bị tính. |

Ẩn feature theo vai trò (`usePermissions`, `permissionsFor`) chỉ để giao diện gọn — quyền thật luôn do backend kiểm tra.

### Tiền tố cổng (BasePath)

Cùng một module chạy ở cả 3 cổng nên module chỉ viết đường dẫn **theo cổng** (`/devices`, `/smart-homes/3`, `/logs/error`), còn tiền tố (`""`, `/admin`, `/operator`) do layout của cổng đặt bằng `<BasePathProvider base="/admin">` (`@shh/ui`):

- `AppLink` thay `next/link`: tự thêm tiền tố cho href bắt đầu bằng `/` (href đã mang tiền tố thì giữ nguyên; URL ngoài, `#…`, `?…` không đổi). `useAppRouter()` thay `useRouter()` cho `push/replace/prefetch`. Hàm gốc: `withBase(base, href)`, `stripBase(base, pathname)`, `useBasePath()`. Base `""` (cổng khách) không đổi gì.
- `Sidebar` nhận menu theo cổng (`href: "/dashboard"`), so khớp mục đang chọn sau khi bỏ tiền tố khỏi `pathname`; `Breadcrumb` cũng bỏ tiền tố trước khi dựng crumb; `NotificationBell` (`viewAllHref`), `NotFoundView` / `ErrorView` (`homeHref`) và `PageError` (`backHref`) đi qua `AppLink`.
- `@shh/auth` nhận `PortalConfig.basePath`; `homePath` / `loginPath` là đường dẫn **đầy đủ** (`/admin/dashboard`, `/admin/login`) nên guard/provider dùng `useRouter` trực tiếp (R7 miễn trừ `@shh/auth`). `AuthProvider` nhớ cổng đã cấu hình trong tab; nếu lỡ chuyển mềm sang cổng khác thì xoá cache SWR mặc định trước khi `configureApi`.
- Đăng nhập nhầm cổng (`WRONG_PORTAL` / `USE_DASHBOARD` / `USE_MOBILE_APP`): thông báo tiếng Việt kèm liên kết `<a>` (tải lại trang) tới trang đăng nhập đúng cổng theo `role` backend gửi kèm lỗi (đường dẫn lấy từ `LOGIN_PATHS` trong `apps/web/src/config/portals.ts` — nguồn duy nhất, dựng từ `loginPath` của từng cổng, truyền vào `<AuthProvider loginPaths={LOGIN_PATHS}>` và đọc lại bằng `useAuth().loginPaths`: admin → `/admin/login`, operator → `/operator/login`, user → `/login`).
- `not-found` / `error` gốc nằm ngoài layout của từng cổng nên chọn "Về trang chủ" theo tiền tố của URL (`homePathFor` trong `config/portals.ts`, hook `widgets/useHomePath.ts`).

**Ghép ở trang của app (slot).** Feature cần phần của module khác thì nhận prop `render*`, trang của app nối hai bên:

```tsx
// apps/web/src/app/admin/(private)/devices/[id]/page.tsx
"use client";
import { DeviceDetailPage } from "@shh/devices";
import { DeviceTelemetryPanel } from "@shh/telemetry";

export default function Page() {
  return <DeviceDetailPage renderTelemetry={(p) => <DeviceTelemetryPanel {...p} />} />;
}
```

Các slot hiện có: thiết bị ← số đo (`renderTelemetry`, console + khách); chi tiết thiết bị của khách ← camera (`renderCamera`: `HomeCameraLive` xem trực tiếp + `HomeCameraSnapshots` ảnh chụp) và ← hẹn giờ (`renderSchedule`: `DeviceSchedule` của `@shh/automation`, chỉ relay đèn/quạt/điều hoà mà tài khoản điều khiển được); gateway ← bảng log và Smart Home ← tab Log (`renderLogs`); Tổng quan/Phòng của khách ← `DeviceGrid` (`renderDevices`); Thành viên ← lời mời của tôi (`invitationsSlot`); màn hình "chưa có nhà" của `HomeGate` ← lời mời (`CurrentHomeProvider noHomeSlot`, ở `apps/web/src/app/(customer)/(private)/layout.tsx`). Trang không cần ghép thì chỉ re-export: `export { DevicesPage as default } from "@shh/devices";`.

**Lựa chọn có chủ đích** (để giữ R3/R4 mà không chép code):

- *Nhà đang chọn* (`CurrentHomeProvider`, `HomeGate`, `useCurrentOverview`) và ma trận quyền theo role trong nhà (`permissionsFor`) nằm ở `@shh/auth` — đây là role-gate tầng 2 mà mọi module của cổng khách cần. Role trong nhà chỉ có 2 giá trị: `OWNER` (Chủ nhà — quản lý thành viên, sửa mọi quy tắc) và `MEMBER` (Thành viên — xem, điều khiển, đổi tên, tạo/sửa quy tắc của mình, hẹn giờ, rời nhà); lời mời chỉ gửi `{ email, name }` và luôn thành Thành viên, không còn sửa vai trò, hạn truy cập hay thiết bị riêng.
- Thứ thuộc **hợp đồng API** mà nhiều module cùng cần nằm ở `@shh/api-client` (đóng vai client sinh từ OpenAPI): DTO, nhãn tiếng Việt của enum (`CATEGORY_LABELS`, `logCategoryLabel`, …), tra cứu dùng chung (`useHomeOptions`, `useHomeRooms`, `useCustomerSearch`, `useHomeOverview`) và khoá SWR của tài nguyên mà module khác phải làm mới (`homesKey`, `overviewKey`, `roomsPrefix`, …). Khoá trùng với module sở hữu nên dùng chung cache.
- `@shh/ui` dùng `@shh/api-client` chỉ để đổi lỗi API thành câu tiếng Việt (`PageError`, `ConfirmModal`, `ErrorPanel`).
- Widget có trạng thái dùng ở nhiều feature của cùng module tách thành hook ở `api/` + view ở `ui/`: `useAssignOwner` + `AssignOwnerModal` (3 feature của homes), `useSimulatorControls` + `SimulatorControls` (thiết bị + gateway).

**Khác với kiến trúc tham khảo** (chưa làm, có thể làm dần từng module): dữ liệu vẫn dùng SWR (chưa chuyển TanStack Query), chưa có schema zod; `@shh/api-client` viết tay vì `contracts/openapi.json` còn là bản tạm; chưa có `@shh/realtime` vì web chưa dùng WebSocket (polling); chạy script bằng npm workspaces, không dùng turbo; tên file giữ quy ước cũ (Component PascalCase, hook camelCase).

## Lệnh

```bash
npm install                 # chạy ở frontend/ — cài chung cho mọi workspace
npm run dev                 # app web http://localhost:3000 (khách /, Admin /admin, Operator /operator)
npm run typecheck           # tsc cho mọi workspace (1 app + 15 package)
npm run check:arch          # quy tắc phụ thuộc R1–R7 (tuỳ chọn: -- --package devices)
npm run lint                # eslint toàn bộ
npm run build               # next build app web
```

**Thêm module mới:** tạo `packages/modules/<tên>/` (chép `package.json` + `tsconfig.json` của một module có sẵn, đổi `name`), viết `src/index.ts`, thêm `"@shh/<tên>": "*"` vào `dependencies` của app dùng nó rồi `npm install`. `next.config.ts` tự transpile mọi `@shh/*` theo đồ thị `dependencies`; `globals.css` đã `@source "../../../../packages"` nên Tailwind quét được class trong package mới.

## Chạy với backend thật

1. Chạy backend Express (cổng `5000`, cần PostgreSQL; xem `docs/guides/CHAY_LOCAL.md`). Backend tự seed dữ liệu demo khi `NODE_ENV` khác `production` (hoặc `SEED_DEMO_DATA=true`) — xem bảng tài khoản và mã kích hoạt bên dưới.
2. Chạy frontend: `npm run dev`, rồi mở `http://localhost:3000` (khách), `http://localhost:3000/admin`, `http://localhost:3000/operator`.
3. Backend ở chỗ khác `http://localhost:5000` thì đặt `BACKEND_URL` (biến môi trường của shell hoặc `frontend/.env.local`), VD `BACKEND_URL=http://192.168.1.10:5000 npm run dev`. Chỉ ghi gốc URL, không kèm `/api`.

> `BACKEND_URL` được đọc lúc `next dev` khởi động và lúc `next build` (rewrites được ghi vào bản build) — đổi giá trị thì khởi động lại / build lại. Khi chạy bằng Docker, nginx route `/api/` thẳng tới backend nên rewrites chỉ là phương án dự phòng.

### Web nói chuyện với backend thế nào

- **Một origin.** Trình duyệt chỉ gọi `/api/*` cùng origin. `next.config.ts` của app có `rewrites` `/api/:path*` → `${BACKEND_URL ?? "http://localhost:5000"}/api/:path*`, nên không cần CORS và cookie đi kèm tự động. Cùng file có thêm rewrite `/api/agent/:path*` → `${AGENT_URL ?? "http://localhost:8000"}/v1/:path*` (AI Agent — Trợ lý giọng nói/chữ), **đặt trước** rewrite `/api/:path*`; `AGENT_URL` cũng được đọc lúc `next dev` / `next build` (Dockerfile có build arg `AGENT_URL`, mặc định `http://agent:8000`), trong Docker nginx route `/api/agent/` thẳng tới agent.
- **Cookie phiên HttpOnly theo cổng:** `sh_admin`, `sh_operator`, `sh_user`. Khi dev, 3 cổng chung một origin (`localhost:3000`) nên mỗi role một tên cookie để không ghi đè phiên của nhau; qua nginx mỗi cổng còn một host riêng. JS phía client không đọc được token.
- **Header `X-Portal: admin|operator|user`** do `packages/api-client/src/http.ts` gắn vào MỌI request. Backend dùng nó để chọn cookie của đúng cổng, đồng thời coi đó là lớp chống CSRF: request ghi (POST/PUT/PATCH/DELETE) thiếu header bị từ chối `403 CSRF_CHECK_FAILED`.
- **Lỗi** ném `FetchError(status, body)`, `body.error` là mã lỗi backend. UI luôn đổi sang câu hướng dẫn tiếng Việt (`errorMessage` / `portalErrorMessage` của `@shh/api-client/dashboard|portal`, lỗi đăng nhập ở `packages/modules/auth/src/model/errors.ts`), không hiện mã thô. `401` ở request thường → `AuthProvider` kết thúc phiên và đưa về `/login?reauth=expired`.
- **`src/proxy.ts`** (Next 16 `proxy`, dùng `createPortalProxy` từ `@shh/auth/proxy`) là cổng UX: chọn cổng theo tiền tố dài nhất của đường dẫn (`/admin`, `/operator`, còn lại là khách) rồi kiểm cookie của cổng đó — chưa có cookie phiên mà vào trang riêng tư → chuyển trang đăng nhập của cổng (`/login`, `/admin/login`, `/operator/login`); đã có cookie mà vào trang đăng nhập (hoặc `/register` ở cổng khách) → chuyển trang chủ của cổng; bỏ qua `/api`, `/_next` và file tĩnh. Proxy **không xác thực** — backend kiểm tra JWT ở mọi request `/api/**`; cookie giả/hết hạn vẫn nhận 401 và bị đưa về trang đăng nhập (`?reauth=` chặn vòng lặp chuyển hướng).
- **WebSocket chỉ dùng cho xem trực tiếp camera** (`@shh/devices` → `HomeCameraLive`, WS `/api/portal/cameras/:deviceId/live`, khung JPEG vẽ lên canvas, chỉ mở khi người dùng bấm; dev có thể đặt `NEXT_PUBLIC_LIVE_WS_ORIGIN=ws://localhost:5000` vì Next rewrites có thể không chuyển tiếp WS; khi đặt như vậy phải thêm origin của web (vd `http://localhost:3000`) vào `FRONTEND_URL` của backend, nếu không backend trả 403 Origin; lỗi 401/403/429 trước upgrade trình duyệt chỉ thấy mã 1006 nên web hiện "Không kết nối được máy chủ. Hãy tải lại trang hoặc đăng nhập lại." sau 3 lần thử lại). Còn lại cập nhật bằng polling SWR: tổng quan nhà / thiết bị 2 s, thông báo 15 s, log 30 s, danh sách console 10 s. Mobile dùng WebSocket cho sự kiện realtime.
- Cổng khách: cache SWR riêng cho mỗi lần đăng nhập (`PortalSwrProvider` của `@shh/auth`) để tài khoản đăng nhập sau không thấy dữ liệu của tài khoản trước.

### Tài khoản demo (backend seed)

Seed chỉ tạo tài khoản — không có nhà, thiết bị mô phỏng, firmware, thông báo hay log giả (từ 2026-11-13; DB còn dữ liệu của seed cũ được backend tự dọn một lần khi khởi động, nhà có gateway thật được giữ).

| Cổng | Tài khoản | Mật khẩu |
|---|---|---|
| Admin | `admin` | `admin123` |
| Operator | `operator01`, `operator02` | `operator123` |
| Khách hàng | `user01@smarthome.local` (Nguyễn Hoàng Đạt, `dat#4821`) | `user123` |

Tài khoản khách khác: tạo ở cổng khách hàng (`/register`) hoặc ứng dụng di động.

### Đăng ký gateway thật cho khách (Admin + Operator)

Trang **Đăng ký Gateway** (`/admin/gateways/register`, `/operator/gateways/register`; `@shh/homes` → `GatewayRegistrationPage`) gắn phần cứng đã nạp NVS vào **bất kỳ tài khoản khách hàng nào**: chọn khách → tên nhà (trùng tên nhà khách đang có thì thêm/cập nhật vào nhà đó, tên mới thì tạo nhà mới đã có chủ) → Device ID + Secret của gateway và từng node/camera (nút **Điền từ file NVS (.csv)** đọc `nvs_dev.csv` ngay trên trình duyệt, chỉ lấy `identity`/`nodes`). Backend `POST /api/dashboard/smart-homes/register-gateway` tạo nhà + phòng + thiết bị trong một transaction, cùng mô hình với `npm run hw:register`: mỗi node cảm biến có cảm biến nhiệt/ẩm và 3 thiết bị con: Đèn, Quạt (relay do Node điều khiển), Điều hòa (IR thật). Secret ô nhập dạng password, không hiển thị lại, xoá khỏi state sau khi gửi.

- Thiết bị đang thuộc nhà khác → Admin được hỏi xác nhận **chuyển** (thiết bị — chuyển gateway thì cả nhóm thiết bị nối qua nó — bị xoá khỏi nhà cũ cùng số đo/ảnh/lịch sử rồi đăng ký vào nhà mới; chủ nhà cũ được báo); Operator chỉ nhận hướng dẫn liên hệ Admin, không thấy tên nhà kia.
- Operator thêm thiết bị vào nhà khách **đã có** cần quyền truy cập nhà đó (grant, FR-9.6); tạo nhà mới thì không cần.
- Xong: ghi `cloud/home_id` hiển thị trên trang vào NVS gateway (heartbeat, sự kiện camera) — xem [LEN_SERVER](../docs/guides/LEN_SERVER.md) §5.

### Tab AI Usage (Admin + Operator xem; Admin sửa giá, ngân sách, tỷ giá)

`/admin/ai-usage`, `/operator/ai-usage` (`@shh/ai` → `AiUsagePage`) đọc `/api/dashboard/ai-usage/**`. Số liệu đến từ AI Agent qua `POST /api/service/ai-usage` (backend `SERVICE_API_TOKEN` = agent `BACKEND_SERVICE_TOKEN`); chưa có lượt gọi nào thì tab hiện hướng dẫn kết nối, không có dữ liệu mẫu. Gồm: thẻ KPI (chi phí USD + VNĐ, lượt gọi/yêu cầu, tỉ lệ lỗi, token vào/ra/cache, độ trễ TB/p50/p95/token đầu, chi phí mỗi yêu cầu), thanh ngân sách hôm nay, 3 biểu đồ một trục (chi phí, token vào/ra, p95 — cặp màu đã kiểm CVD), bảng theo model/mục đích/nhà, 50 lượt gọi gần nhất, bảng giá model. Giá mặc định tra ngày 2026-11-13 trên trang giá chính thức OpenAI/Anthropic (có link nguồn); nút **Đồng bộ giá** (xem trước danh sách thay đổi rồi mới áp dụng) lấy từ kho giá LiteLLM, giữ giá Admin nhập tay.

### Hẹn giờ một lần + popup thông báo (cổng khách hàng)

- **Hẹn giờ** (`/schedules`, `@shh/automation` → `SchedulesPage`; mục "Hẹn giờ" ở chi tiết thiết bị = `DeviceSchedule`): hẹn bật/tắt đèn/quạt, bật/tắt/đặt nhiệt độ điều hoà (16–30 °C) **một lần**, "Lúc HH:MM" (lần tới / ngày mai / chọn ngày) hoặc "Sau N phút" (1–10080, tối đa 7 ngày). Khác "Tự động hoá" (quy tắc lặp hằng tuần / theo ngưỡng cảm biến). API: `GET/POST /api/portal/homes/:id/schedules?scope=upcoming|history`, `POST /api/portal/schedules/:id/cancel` (hợp đồng ở `docs/API_DESIGN.md`); SWR "sắp chạy" 10 s, "đã chạy" 30 s. Giờ hiển thị và xem trước theo múi giờ của nhà (`Schedule.timezone`), không theo trình duyệt; backend mới là nơi quy đổi `run_at`. Mọi thành viên của nhà đều tạo được hẹn giờ; thiết bị phải có `appliance` do backend gán (không đoán theo tên). Lịch do Trợ lý AI tạo (`origin = ai_agent`) có huy hiệu riêng. Hộp thoại tạo (`ui/CreateScheduleDialog`) nhận `onSubmit` từ feature nên dùng chung cho cả hai nơi mà không vi phạm R3.
- **Popup thông báo** (`@shh/notifications`): `useHomeNotifications` (chuông + trang Thông báo) nhớ id thông báo đã thấy; thông báo chưa đọc mới xuất hiện sau lần tải đầu → tab ẩn: `new Notification(...)` của hệ điều hành (cần người dùng đã cấp quyền), tab đang xem: toast. Quyền chỉ được xin khi bấm **Bật thông báo trên trình duyệt** ở `/notifications` (`BrowserNotificationToggle`; hiện hướng dẫn khi không hỗ trợ / không phải HTTPS hoặc localhost / đã chặn). Popup hoạt động cả khi tab ẩn nhờ poll 15 s của danh sách thông báo nhà (`refreshWhenHidden: true` ở `useNotificationList`, chỉ riêng danh sách này; mỗi id chỉ báo 1 lần, không báo lại backlog). Điều kiện: tab vẫn còn mở (không có Service Worker / Web Push nên đóng tab hoặc trình duyệt thì không có popup; trình duyệt có thể làm chậm timer của tab nền) và trang chạy trên HTTPS hoặc localhost.

### Trợ lý AI giọng nói/chữ (cổng khách hàng)

Nút **micro** ở header (`@shh/ai` → `AssistantLauncher`, ghép trong `apps/web/src/widgets/CustomerShell.tsx`, ẩn khi chưa có nhà) mở ngăn kéo hội thoại cho **nhà đang chọn**; đổi nhà thì hội thoại mới. Hội thoại (bong bóng, thẻ chờ xác nhận) giữ trong bộ nhớ trình duyệt, không lưu câu nói hay âm thanh ở đâu cả; đóng/mở ngăn kéo không mất, tải lại trang thì mất (lịch đã hẹn vẫn ở `/schedules`).

- **Nhập**: ô ghi âm lớn (bấm để nói / bấm để dừng, đồng hồ giây, tự dừng ở 30 s) hoặc gõ chữ (≤ 500 ký tự). Ghi âm bằng `MediaRecorder` (`api/useVoiceRecorder.ts`), chọn định dạng đầu tiên trình duyệt hỗ trợ trong `audio/webm;codecs=opus`, `audio/webm`, `audio/mp4`, `audio/ogg;codecs=opus`; chỉ xin quyền micro khi bấm nút, tắt track micro ngay sau khi dừng; không phải HTTPS/localhost, bị chặn quyền, không có micro, thiếu `MediaRecorder` → câu hướng dẫn tiếng Việt (gợi ý gõ chữ). Lần mở đầu tiên có dòng "Giọng nói, câu bạn gõ và tên phòng/thiết bị được gửi tới OpenAI để xử lý. Ứng dụng không lưu giọng nói hay câu nói của bạn." (cờ `assistant:openai_notice_seen_v2` trong localStorage, bọc try/catch; đổi câu thì tăng hậu tố để người đã xem thấy lại).
- **API** (`api/assistant.api.ts`): `POST /api/agent/homes/:homeId/voice?conversation_id=` (body = audio thô, header `Content-Type` = mime của recorder + `X-Audio-Duration-Ms`) và `POST /api/agent/homes/:homeId/messages` `{text, conversation_id?}` → `AgentReply`; `POST /api/portal/agent/requests/:id/confirm|reject` (xác nhận gửi `request_hash` nguyên văn + `step_indexes`); `POST /api/portal/schedules/:id/cancel` để huỷ lịch Trợ lý đã hẹn. `api()` tự gắn `X-Portal: user`, cookie `sh_user` đi kèm; 401 → luồng đăng nhập chung. DTO (`AgentReply`, `AgentPending`, `AgentPendingStep`, `AgentRequestDetail`, `AgentConfirmResult`…) ở `@shh/api-client/portal` types. Sau khi hẹn/xác nhận/huỷ làm mới SWR: lịch (`schedulesPrefix(homeId)`, khoá chung ở `@shh/api-client`, `@shh/automation` dùng lại), tổng quan, thiết bị, phòng, thông báo.
- **Hiển thị theo `AgentReply.type`**: `reply` là bong bóng Trợ lý; `clarification.options` → chip (bấm = gửi chữ đó trong cùng `conversation_id`); `executed` (type `done`, lệnh nói/gõ rõ ràng mà backend đã chạy ngay, không cần xác nhận) → thẻ **Đã thực hiện** (`ui/ExecutedList.tsx` + `ui/StepResults.tsx`, dùng chung với kết quả sau khi xác nhận: icon/nhãn/lý do theo `Schedule.status` + `error_code`; có `executed` thì làm mới lịch, tổng quan, thiết bị, phòng, thông báo); `scheduled` → khối **Đã hẹn** (giờ theo múi giờ của lịch, nhãn do backend sinh, nút Huỷ, link "Xem lịch hẹn" → `/schedules`); `pending` → thẻ **Cần xác nhận**, chỉ còn cho lệnh chưa rõ (checkbox từng bước mặc định chọn hết, đếm ngược tới `expires_at`, Huỷ/Xác nhận; sau đó tiêu đề đổi theo kết cục: "Đã thực hiện" kèm kết quả từng bước, "Đã huỷ", "Không còn hiệu lực"; hết hạn → khoá nút + "Yêu cầu đã hết hạn, bạn nói lại giúp mình nhé."); `rejected` → danh sách câu giải thích. Lỗi agent (`EMPTY_AUDIO`, `AUDIO_TOO_LARGE`, `UNSUPPORTED_AUDIO`, `RATE_LIMITED`, `LLM_DISABLED`, `STT_DISABLED`, `AGENT_UNAVAILABLE`, `HOME_NOT_FOUND`, 5xx không rõ) và lỗi xác nhận (`REQUEST_NOT_PENDING|EXPIRED|CHANGED`) đều đổi sang câu tiếng Việt (`model/assistant.ts`); agent tắt/thiếu key → "Trợ lý đang tạm bận. Bạn vẫn có thể bật/tắt hoặc hẹn giờ thủ công."
- Quyền và luật ("lệnh rõ → làm ngay hoặc tự hẹn giờ; lệnh chưa rõ → hỏi lại / chờ xác nhận") do **backend + agent** quyết định; web chỉ hiển thị kết quả. Chưa kiểm với agent/backend thật (hai tầng được viết song song theo hợp đồng giai đoạn 2).

## Còn là mock

Không còn trên Admin/Operator: đã gỡ AI Dashboard mock (tên package `@shh/ai` nay dùng cho tab AI Usage số liệu thật) và Admin Settings (`@shh/settings`) cùng các trang không thuộc bản cơ bản (Provisioning KIT mô phỏng, Automation Rules của console). Backend vẫn giữ các API tương ứng (`POST /smart-homes` tạo KIT, `/automation`). Tab **OTA & Firmware** được giữ (API thật, chỉ còn dữ liệu thật — firmware giả của seed cũ đã bị dọn) để phát triển OTA sau này. Đèn, quạt, điều hoà của node phòng khách là thiết bị thật do Node điều khiển; nhãn "Mô phỏng" chỉ hiện với thiết bị có `is_simulated`.

## Việc còn lại

Chuyển từ nhật ký tiến độ cũ (`docs/06_FRONTEND_REFACTOR_PROGRESS.md`, đã gỡ — còn trong lịch sử git). Thiết kế đích ở [Frontend](../docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md).

- **Responsive mobile** ([Frontend](../docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md) §16.2, Phase 8): Sidebar mới chỉ collapse icon-only, chưa có chế độ hamburger + overlay trên màn hẹp; bảng mật độ cao (Logs, Gateways) chưa chuyển sang dạng card.
- **Trang đăng nhập console** ([Frontend](../docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md) §9.15): chưa có dòng "Cổng quản trị nội bộ — khách hàng dùng Mobile App". Tài khoản khách đăng nhập nhầm cổng vẫn nhận hướng dẫn (`packages/modules/auth/src/model/errors.ts`).
- **Gán thiết bị đã có vào phòng** ([Frontend](../docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md) §9.5): tab Rooms của Smart Home Detail chỉ xem thiết bị theo phòng; thiết bị mới chỉ tạo được qua trang Đăng ký Gateway (phòng theo tên nhập cho từng node).
- **Biểu đồ theo `sensor_type`** ([Frontend](../docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md) §9.6): `packages/modules/telemetry/src/ui/TelemetryChart.tsx` vẫn chỉ vẽ 2 trường cố định `temperature`/`humidity`.
- **Automation kéo-thả** ([Frontend](../docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md) §9.12, Phase 9): chưa làm, đúng khuyến nghị — chỉ đầu tư khi tập trigger/action đã phong phú hơn form IF/THEN.
- **Điều hòa** (cổng khách hàng, `@shh/devices`, chỉ khi `device.appliance === "ac"`): thẻ thiết bị có nhiệt độ đặt 16–30°C (nút −/+, debounce 600 ms, optimistic, `{action:"set_temp"}`). Trang chi tiết có bảng `ui/AcControlPanel.tsx` giống màn TFT của Node: BẬT/TẮT riêng, nhiệt độ cỡ lớn, lưới 16 ô mã IR (TẮT, 16–30°C; ô đã học theo bitmask `ac_codes` bấm để phát mã) và chế độ "Học mã" (`{action:"learn_code", slot}`, đếm ngược 10 s, timeout client riêng 20 s `LEARN_TIMEOUT_MS`, khoá điều khiển khác trong lúc học — hook `api/useAcLearn.ts`). Trạng thái là "lệnh Node đã phát" (IR một chiều). Chưa có chế độ lạnh/quạt, chưa có "giữ lâu để phát thử" (bấm ô đã học là phát luôn). Phụ thuộc backend: lệnh `set_temp`/`learn_code` và các trường `appliance`, `ac_setpoint`, `ac_codes` trong `CustomerDevice`.

- **Trợ lý AI** (cổng khách hàng): chưa chạy thử với agent/backend thật; chưa có Trợ lý ở Mobile (agent nhận Bearer sẵn); hội thoại không lưu qua lần tải lại trang; chưa có nhận dạng giọng nói cục bộ (STT chỉ qua OpenAI); trang `/schedules` đã hiện huy hiệu "Trợ lý AI" cho lịch `origin = ai_agent`. Hàm thời gian (`formatRunAt`, nhãn/lý do lịch) được chép nhỏ ở `@shh/ai/model/scheduleView.ts` vì module không import nhau — có thể gom về `@shh/utils`/`@shh/api-client` nếu cần thêm nơi dùng.

**Lệch PRD:** cổng web khách hàng (route gốc của `apps/web/`) nằm ngoài phạm vi PRD V2 — `docs/PRD_SMART_HOME.md` §2.2 và FR-1.4 quy định khách hàng chỉ dùng Mobile. App được làm theo yêu cầu trực tiếp; nếu giữ hướng này cần cập nhật PRD và `docs/SMART_HOME_PRODUCT_ARCHITECTURE.md`, `docs/architecture/FRONTEND_REFACTOR_SMARTHOME.md`.

## Docker

`Dockerfile` / `Dockerfile.dev` build app `apps/web` (build arg `APP`, mặc định `web`; stage `manifests` chỉ gom `package.json` của mọi workspace nên layer `npm ci` không chạy lại khi chỉ sửa code). Chỉ còn **một** container frontend (cổng 3000 trong container) phục vụ cả 3 cổng; nginx vẫn route theo host — `localhost` → khách, `admin.localhost` → Admin, `operator.localhost` → Operator — và chuyển 302 chéo host theo tiền tố đường dẫn; `/api/` → backend. Chi tiết service/compose xem `compose.yaml`, `compose.prod.yaml`, `infra/nginx/nginx.conf`.

Compose dev bind-mount `frontend/` và giữ `node_modules` trong anonymous volume: sau khi đổi phụ thuộc (thêm module, đổi `package.json`) chạy `docker compose up --build --renew-anon-volumes` (hoặc `make dev`), nếu không container vẫn dùng `node_modules` cũ và báo thiếu `@shh/*`. Image production chạy bằng user `node`, chỉ chứa output standalone (`apps/web/server.js`); `BACKEND_URL` cho rewrites là build arg (mặc định `http://backend:5000`).

## Lưu ý

- Next.js 16 có breaking change so với kiến thức phổ biến — đọc `node_modules/next/dist/docs/` trước khi dùng API chưa chắc (xem `AGENTS.md`). `middleware` đã đổi tên thành `proxy` (`src/proxy.ts`).
- Không bao giờ hiển thị secret thiết bị / gateway và không log mật khẩu, token (CLAUDE.md, bất biến 1–2). Activation Code của khách chỉ nằm trong state của trang Thêm Smart Home, không lưu và không ghi log.
- Lỗi hiển thị bằng câu hướng dẫn tiếng Việt (NFR-U2), không mã thô.
- Dev server (`next dev`) và `next build` dùng chung thư mục app — đừng build khi dev server đang chạy cùng app.
