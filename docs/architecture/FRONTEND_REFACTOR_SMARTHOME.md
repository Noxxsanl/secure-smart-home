
# FRONTEND_REFACTOR_SMARTHOME.md — Kiến trúc Web (Admin, Operator, Cổng khách hàng)

> **Phạm vi.** Giao diện web **đang chạy** trong `frontend/` (đọc lại 4 package nền và 11 module `@shh/*` ngày
> 2026-11-24; từ 2026-12-05 gộp 3 app thành **1 app** `apps/web` với 3 cổng theo tiền tố đường dẫn) và phần thiết kế đích **chưa làm** (ghi "**Chưa làm**", gom ở §17). Code là nguồn sự thật cho hiện trạng.
>
> **Đọc kèm.** Lệnh, cổng, tài khoản demo, từng tính năng: [`frontend/README.md`](../../frontend/README.md) · giải thích
> code từng đoạn: [docs/code/WEB.md](../code/WEB.md) · API mà web gọi: [Backend](BACKEND_REFACTOR_SMARTHOME.md) §9 và
> [API_DESIGN](../API_DESIGN.md) · app Mobile: [Mobile](MOBILE_APP_ARCHITECTURE.md).
>
> **Lịch sử.** Bản 2026-10 review một app Next.js duy nhất (`frontend/src/features/*`, sidebar 4 mục, bảng thiết bị phẳng,
> hiện secret dạng rõ) và thiết kế IA mới cho Admin/Operator. Từ 2026-11-01 frontend thành **monorepo micro-frontend** (lúc đó 3 app `apps/{admin,operator,user}`),
> nối API thật, rồi thêm cổng khách hàng (ngoài phạm vi PRD V2 — §3). Từ 2026-12-05 3 app gộp thành `apps/web`
> (Admin `/admin/*`, Operator `/operator/*`, khách ở gốc); nginx vẫn tách host để giữ cô lập origin (§3, §8.5). Nội dung review
> cũ xem lịch sử git.

---

## MỤC LỤC

0. [Tóm tắt](#0-tóm-tắt)
1. [Hiện trạng giao diện](#1-hiện-trạng-giao-diện)
2. [Đối chiếu 19 vấn đề của giao diện cũ](#2-đối-chiếu-19-vấn-đề-của-giao-diện-cũ)
3. [Nguyên tắc thiết kế](#3-nguyên-tắc-thiết-kế)
4. [Kiến trúc thông tin & sitemap](#4-kiến-trúc-thông-tin--sitemap)
5. [Sidebar](#5-sidebar)
6. [Luồng Admin / Operator / Khách hàng](#6-luồng-admin--operator--khách-hàng)
7. [Wireframe dạng chữ](#7-wireframe-dạng-chữ)
8. [Kiến trúc mã nguồn & cây component](#8-kiến-trúc-mã-nguồn--cây-component)
9. [Chi tiết từng trang](#9-chi-tiết-từng-trang)
10. [Component dùng chung](#10-component-dùng-chung)
11. [Màu sắc](#11-màu-sắc)
12. [Chữ](#12-chữ)
13. [Khoảng cách & bố cục](#13-khoảng-cách--bố-cục)
14. [Icon](#14-icon)
15. [Design system tổng hợp](#15-design-system-tổng-hợp)
16. [Responsive](#16-responsive)
17. [Việc còn lại](#17-việc-còn-lại)

---

## 0. TÓM TẮT

| Khía cạnh | Hiện trạng |
|---|---|
| Công nghệ | Next.js **16.2.5** (App Router, `proxy.ts`), React 19.2, Tailwind CSS v4, SWR, TypeScript, `lucide-react`, `recharts`, `next-themes`, npm workspaces |
| Ứng dụng | **1 app** Next.js `frontend/apps/web` (`@shh/web`, dev `http://localhost:3000`, 1 container `frontend`) với **3 cổng theo tiền tố đường dẫn**: khách ở gốc (`/login`, `/home`, …), Admin `/admin/*`, Operator `/operator/*`; mỗi cổng một `AuthProvider` riêng trong layout của segment. nginx (Docker) tách host: `localhost` (cổng khách), `admin.localhost`, `operator.localhost` |
| Tổ chức mã | Micro-frontend: app chỉ có route + layout + config; nghiệp vụ nằm ở **11 module** `@shh/{auth,homes,devices,telemetry,automation,notifications,audit,ota,users,ai,stats}` trên 4 package nền `@shh/{ui,api-client,utils,config}`; luật R1–R7 kiểm bằng `npm run check:arch` |
| Dữ liệu | API thật: Admin/Operator → `/api/dashboard/**`, khách → `/api/portal/**` + `/api/agent/**` (Trợ lý). Một origin cho mỗi host (nginx hoặc Next rewrites), cookie HttpOnly theo cổng (`sh_admin`, `sh_operator`, `sh_user`), header `X-Portal` |
| Realtime | Polling SWR (tổng quan nhà 2 s, thông báo 15 s, log 30 s, console 10 s); WebSocket **chỉ** cho camera xem trực tiếp |
| Tính năng nổi bật | Console: Đăng ký Gateway thật cho khách, Smart Home 8 tab, Log Center 10 loại, Operator Access, AI Usage. Khách: điều khiển lạc quan, điều hoà IR + học mã, camera trực tiếp, hẹn giờ, tự động hoá + gợi ý, Trợ lý AI giọng nói/chữ |
| Không còn mock | Đã gỡ AI Dashboard mock, Settings, Provisioning KIT mô phỏng, Automation console (2026-11-13). Tab OTA giữ (API thật) |
| Chưa làm | Responsive màn hẹp (sidebar hamburger, bảng → thẻ), biểu đồ theo loại cảm biến, Web Push, scene, kéo-thả automation, test tự động, global search |

---

## 1. HIỆN TRẠNG GIAO DIỆN

### 1.1. Sidebar & điều hướng — `@shh/ui` `ShellFrame` + `Sidebar`, cấu hình menu từng cổng (`nav`)

| Tiêu chí | Hiện trạng |
|---|---|
| Nguồn menu | **Một nguồn duy nhất** mỗi cổng: file cấu hình `nav` của cổng (mục, icon, `badgeKey`, nhãn breadcrumb). Không còn danh sách trùng |
| Cấu trúc | Nhóm có tiêu đề (section) theo **thực thể nghiệp vụ**: Khách hàng → Smart Home → Thiết bị → AI → Giám sát → Quản trị (§5) |
| Huy hiệu | `badgeKey` lấy từ `GET /api/dashboard/stats/badges` (gateway offline, OTA đang chạy, thông báo chưa đọc) hoặc từ dữ liệu nhà (gợi ý chờ, thông báo chưa đọc ở cổng khách) |
| Thu gọn | Có (rộng `w-60` ↔ chỉ icon `w-16`) |
| Theo role | Mỗi cổng có sidebar riêng; Log Center của Operator chỉ 5 loại |
| Còn thiếu | Chế độ hamburger + overlay trên màn hẹp (§16) |

### 1.2. Header — `@shh/ui` `Header`, `NotificationBell`, `Breadcrumb`, `ThemeToggle`

| Tiêu chí | Hiện trạng |
|---|---|
| Thành phần | Breadcrumb sinh từ file menu (`config/nav/*.ts`) + tham số route, chuông thông báo (cả Admin **và** Operator), đổi giao diện sáng/tối, menu tài khoản |
| Cổng khách | Thêm `HomeSwitcher` (đổi nhà đang chọn) và nút micro **Trợ lý AI** (`AssistantLauncher`, ẩn khi chưa có nhà) |
| Đã bỏ | Đồng hồ realtime cỡ lớn của bản cũ |
| Còn thiếu | Ô tìm kiếm toàn cục (theo `home_id`, `gateway_id`, tên/mã khách) — hiện tìm trong từng trang danh sách |

### 1.3. Đăng nhập — `@shh/auth` `LoginPage`, `RegisterPage`, `ForgotPasswordPage`

| Tiêu chí | Hiện trạng |
|---|---|
| Thẩm mỹ | Form trung tính theo token (bỏ nền gradient tím-hồng, input bo 999px, font Poppins của bản cũ) |
| Console | `username` + mật khẩu; đăng nhập nhầm cổng → câu hướng dẫn sang đúng cổng (`WRONG_PORTAL`, `USE_MOBILE_APP` → `packages/modules/auth/src/model/errors.ts`) |
| Cổng khách | Email **hoặc** mã người dùng (`dat#4821`) + mật khẩu; có trang Đăng ký; "Quên mật khẩu" là trang hướng dẫn liên hệ (chưa có luồng email) |
| Hết phiên | 401 → `AuthProvider` đưa về `/login?reauth=expired` một lần (chặn vòng lặp) |
| Còn thiếu | Dòng "Cổng quản trị nội bộ — khách hàng dùng cổng khách/Mobile" ngay trên form console |

### 1.4. Dashboard — `@shh/stats` `AdminDashboardPage`, `OperatorDashboardPage`

| Tiêu chí | Hiện trạng |
|---|---|
| Tách role | **Hai dashboard riêng**: Admin (kinh doanh + sức khoẻ hệ thống), Operator (vận hành + hỗ trợ) — `GET /api/dashboard/stats/admin|operator` |
| KPI Admin | Customers, Smart Homes (theo trạng thái: Chờ kích hoạt / Đang hoạt động / Tạm ngưng), Gateway Online/Offline, Device Online, Open Alerts (critical 24 h), Kích hoạt gần đây, Lỗi nghiêm trọng gần đây, Hoạt động gần đây |
| KPI Operator | Nhà đang hỗ trợ (grant hiệu lực), Gateway offline, Ticket mở (thông báo hỗ trợ chưa đọc), Sự kiện vận hành gần đây |
| Đã bỏ | Nút "+ Add Device" trên trang tổng quan; thẻ "Recent events" rỗng |

### 1.5. Thiết bị & đăng ký phần cứng — `@shh/devices` `DevicesPage`, `@shh/homes` `GatewayRegistrationPage`

| Tiêu chí | Hiện trạng |
|---|---|
| Danh sách | Thiết bị **có cột Nhà / Phòng / Gateway**, lọc theo nhà, loại (`category`), trạng thái; thiết bị mô phỏng có nhãn "Mô phỏng" |
| Phạm vi Operator | Dữ liệu nhà đã claim chỉ hiện khi có grant (backend `loadStaffScope`); UI có `AccessGrantNotice` báo "đang xem trong phạm vi quyền tạm thời, hết hạn lúc…" |
| Đăng ký | Trang **Đăng ký Gateway** (`/gateways/register`) thay cho modal thêm thiết bị cũ: chọn khách → tên nhà → Device ID + Secret của gateway, từng node, camera (nút "Điền từ file NVS (.csv)" đọc file **ngay trên trình duyệt**, chỉ lấy namespace `identity`/`nodes`) |
| **Secret** | **Không bao giờ hiển thị secret trên Dashboard** (bất biến 1): ô nhập kiểu password, không hiển thị lại, xoá khỏi state sau khi gửi; backend không trả secret. `RegisterModal`/`AddDeviceModal` hiện secret dạng rõ của bản cũ đã xoá |
| Thao tác | Khoá/Mở khoá (`PATCH /devices/:id/status`), sửa, xoá (Admin), gán phòng (`AssignDeviceDialog`) |

### 1.6. Chi tiết thiết bị — `DeviceDetailPage` (console), `HomeDeviceDetailPage` (khách)

| Tiêu chí | Hiện trạng |
|---|---|
| Ngữ cảnh | Breadcrumb Nhà → Phòng → Thiết bị; dark mode đầy đủ |
| Số đo | Slot `renderTelemetry` ← `@shh/telemetry` (`recharts`, biểu đồ + bảng 7 ngày) |
| Khách — điều khiển | Công tắc lạc quan; điều hoà: `AcControlPanel` (BẬT/TẮT, nhiệt độ 16–30 °C, lưới 16 ô mã IR, chế độ "Học mã") |
| Khách — camera | Slot `renderCamera` ← `HomeCameraLive` (WebSocket) + `HomeCameraSnapshots` |
| Khách — hẹn giờ | Slot `renderSchedule` ← `DeviceSchedule` của `@shh/automation` |
| Còn thiếu | Biểu đồ theo loại cảm biến động (hiện cố định `temperature`/`humidity`); lịch sử OTA của thiết bị; nút "chụp ảnh ngay" cho camera |

### 1.7. Khách hàng & nhân viên — `@shh/users`

| Tiêu chí | Hiện trạng |
|---|---|
| Tách khái niệm | **Customers** (khách hàng, `/customers`) tách khỏi **Team & Roles** (nhân viên nội bộ, `/team`, chỉ Admin) |
| Team | Tạo Operator (`CreateOperatorModal`), đặt lại mật khẩu (`ResetPasswordModal`), khoá/xoá |
| Operator Access | `/team/access`: cấp/thu hồi grant theo nhà (lý do + hạn) — màn RBAC quan trọng nhất của bản thiết kế 2026-10, **đã có** |

### 1.8. Log Center — `@shh/audit` `LogCategoryPage`, `HomeLogPanel`

| Tiêu chí | Hiện trạng |
|---|---|
| Phân loại | 10 loại theo `category` của backend (`gateway`, `device`, `provision`, `mqtt`, `security`, `auth`, `activity`, `automation`, `ota`, `error`), mỗi loại một trang `/logs/[category]`; Operator thấy 5 loại vận hành |
| Hiển thị | Lọc, phân trang, `SeverityBadge` theo severity chuẩn hoá (critical/warning/info/success), xoá theo loại (Admin) |
| Trong ngữ cảnh | Tab "Log" của Smart Home và bảng log của Gateway (slot `renderLogs`) |
| Còn thiếu | Backend chưa lọc log theo grant của Operator (V-04); danh mục category vẫn chép ở frontend (`categories.ts`) |

### 1.9. Thông báo — `@shh/notifications`

| Tiêu chí | Hiện trạng |
|---|---|
| Console | Trang **Notification Center** (`/notifications`) + chuông cho cả Admin và Operator; đánh dấu đã đọc từng cái / tất cả |
| Cổng khách | Trang Thông báo theo nhà + popup: tab đang xem → toast; tab ẩn → `Notification` của trình duyệt (xin quyền khi bấm "Bật thông báo trên trình duyệt") |
| Loại | Theo `type` của backend (claim, thành viên, camera chuyển động, lịch hẹn, gợi ý, Trợ lý, OTA…) |
| Còn thiếu | Web Push (Service Worker) — đóng tab thì không có popup |

### 1.10. Design token — `packages/ui/styles/theme.css`

| Tiêu chí | Hiện trạng |
|---|---|
| Màu | **Có token thương hiệu và trạng thái** (`--brand`, `--success`, `--warning`, `--critical`, `--info`, `--surface`, `--canvas` + bản `-soft`), định nghĩa cho cả sáng và tối, ánh xạ sang lớp Tailwind (`bg-brand`, `text-critical`…) — §11 |
| Dark mode | `next-themes` gắn lớp `.dark`, `@custom-variant dark` |
| Còn thiếu | Một phần component vẫn dùng màu Tailwind thô (`text-gray-900`, `bg-[#F6F8FB]` ở `layout.tsx`); chưa có token cỡ chữ/khoảng cách (§12–13) |

---

## 2. ĐỐI CHIẾU 19 VẤN ĐỀ CỦA GIAO DIỆN CŨ

| # | Vấn đề (bản 2026-10) | Trạng thái | Hiện trạng |
|---|---|---|---|
| 1 | Một dashboard chung | **Đã xử lý** | `AdminDashboardPage` / `OperatorDashboardPage` |
| 2 | Sidebar theo thiết bị mạng | **Đã xử lý** | Nhóm theo Khách hàng / Smart Home / Thiết bị / Giám sát (§5) |
| 3 | Thiết bị không thuộc Nhà/Phòng | **Đã xử lý** | Cột Nhà/Phòng; tạo thiết bị qua Đăng ký Gateway (có phòng) |
| 4 | Secret hiện dạng rõ | **Đã xử lý** | Bỏ modal cũ; ô password, không hiển thị lại |
| 5 | Hai nguồn khai báo menu | **Đã xử lý** | Một file menu (`nav`) mỗi cổng |
| 6 | `/logs` là trang chết | **Đã xử lý** | Log Center 10 loại |
| 7 | Thông báo chỉ dropdown, chỉ Admin | **Đã xử lý** | Notification Center + chuông cho Admin và Operator |
| 8 | Không có module Customer | **Đã xử lý** | `/customers`, `/customers/[id]` |
| 9 | Không có Provisioning/Activation UI | **Một phần** | Mã kích hoạt + in tem/QR (`HomeActivationPanel`, `ActivationPrintLabel`), Đăng ký Gateway; Wizard KIT 5 bước đã gỡ khỏi console bản cơ bản |
| 10 | Không có Automation UI | **Một phần** | Cổng khách: luật IF/THEN + gợi ý + lịch sử; console: tab Automation (chỉ xem) trong Smart Home. Kéo-thả chưa làm |
| 11 | Không có OTA UI | **Đã xử lý (UI)** | `/ota`: upload, triển khai, rollback (firmware chưa tải thật) |
| 12 | "Users" nhầm với khách | **Đã xử lý** | Team & Roles tách khỏi Customers |
| 13 | Không có UI `operator_home_access` | **Đã xử lý** | `/team/access`, `AccessRequestDialog`, `AccessGrantNotice` |
| 14 | Login lệch tông | **Đã xử lý** | Form theo token trung tính |
| 15 | Không có token màu thương hiệu | **Đã xử lý** | `theme.css` (§11) |
| 16 | Chi tiết thiết bị thiếu dark mode | **Đã xử lý** | Viết lại bằng component dùng chung |
| 17 | Hard-code `temperature`/`humidity` | **Chưa** | `TelemetryChart.tsx` vẫn 2 trường cố định |
| 18 | Không có global search | **Chưa** | Chỉ tìm trong từng danh sách |
| 19 | Dashboard trộn hành động nghiệp vụ | **Đã xử lý** | Dashboard chỉ xem |

Tổng: 15 đã xử lý · 2 một phần · 2 chưa.

---

## 3. NGUYÊN TẮC THIẾT KẾ

**Đang áp dụng:**

1. **Một app, mỗi role hệ thống một cổng.** Cổng khách ở gốc, Admin `/admin/*`, Operator `/operator/*`; mỗi cổng có
   `AuthProvider` + layout + menu riêng, cookie riêng (`sh_user`/`sh_admin`/`sh_operator`). Cô lập origin do **nginx tách
   host** (`localhost` / `admin.localhost` / `operator.localhost`, mỗi host chỉ phục vụ tiền tố của mình, gõ sai host → 302
   sang host đúng): cookie host-only nên phiên console không đi kèm request từ origin cổng khách → XSS ở cổng khách không
   lấy được phiên console; có thể khoá riêng host console (vd chỉ cho IP nội bộ). Dev chạy thẳng `next dev` `:3000` thì 3
   cổng chung một origin — chỉ dùng cho phát triển. Chuyển cổng = tải lại trang.
2. **Đơn vị điều hướng là thực thể nghiệp vụ**: `Customer → Smart Home → Room → Device`; Gateway là chi tiết kỹ thuật bên
   trong Smart Home.
3. **Admin nhìn kinh doanh + sức khoẻ hệ thống, Operator nhìn vận hành + hỗ trợ.**
4. **RBAC hiện trên UI nhưng backend mới cưỡng chế.** Ẩn/khoá nút theo `permissionsFor(role)` (bản sao ma trận quyền
   trong nhà) và theo role console; mọi quyết định thật ở backend (403/404).
5. **Không hiển thị secret/credential** trên bất kỳ màn hình nào; mã kích hoạt bản rõ chỉ nằm trong state của hộp thoại tạo mã.
6. **App mỏng, module dày**: app không gọi API, không chứa nghiệp vụ; trang ghép module qua slot `render*`.
7. **Lỗi luôn là câu hướng dẫn tiếng Việt** (bất biến 10): `errorMessage` / `portalErrorMessage` đổi mã backend thành câu.
8. **Thẩm mỹ "Enterprise IoT"**: nền xám nhạt, ít màu; màu đỏ/cam/vàng/xanh lá chỉ cho trạng thái; màu thương hiệu cam
   cho hành động chính.
9. **Lạc quan nhưng trung thực**: công tắc đổi ngay khi bấm, hoàn tác nếu thiết bị không ack; trạng thái cuối luôn lấy từ server.

**Lệch PRD có chủ đích:** cổng web khách hàng (gốc `/` của `apps/web`) nằm ngoài phạm vi PRD V2 (§2.2, FR-1.4 quy định khách chỉ dùng
Mobile). App được làm theo yêu cầu trực tiếp và dùng chung handler backend với Mobile (`customer(router, channel)`).

---

## 4. KIẾN TRÚC THÔNG TIN & SITEMAP

```mermaid
flowchart LR
  subgraph ADM["Admin (/admin, host admin.localhost)"]
    A1["Dashboard"] --- A2["Customers"] --- A3["Smart Homes"] --- A4["Gateways · Đăng ký Gateway · Devices · OTA"]
    A4 --- A5["AI Usage · Notifications · Logs"] --- A6["Team · Operator Access"]
  end
  subgraph OPS["Operator (/operator, host operator.localhost)"]
    O1["như Admin, bỏ Team/Access; Logs 5 loại"]
  end
  subgraph USR["Khách (gốc /, host localhost)"]
    U1["Tổng quan · Phòng · Thiết bị"] --- U2["Hẹn giờ · Tự động hoá · Thông báo"] --- U3["Thành viên · Thêm Smart Home · Hồ sơ"]
  end
```

### 4.1. Sitemap (route trong `apps/web/src/app`)

Đường dẫn dưới đây tính **sau tiền tố cổng**: Admin thêm `/admin`, Operator thêm `/operator` (vd `/admin/dashboard`,
`/operator/login`); khách ở gốc.

| Cổng | Route riêng tư `(private)` | Route tài khoản `(account)` |
|---|---|---|
| Admin (`/admin/*`) | `/dashboard` · `/customers`, `/customers/[id]` · `/smart-homes`, `/smart-homes/[id]` · `/gateways`, `/gateways/[id]`, `/gateways/register` · `/devices`, `/devices/[id]` · `/ota` · `/ai-usage` · `/notifications` · `/logs/[category]` · `/team`, `/team/access` | `/login`, `/forgot-password` |
| Operator (`/operator/*`) | Như Admin, **trừ** `/team`, `/team/access` | `/login`, `/forgot-password` |
| Khách (gốc) | `/home` · `/rooms`, `/rooms/[id]` · `/devices`, `/devices/[id]` · `/schedules` · `/automation` · `/notifications` · `/members` · `/claim` · `/profile` | `/login`, `/register`, `/forgot-password` |

`src/proxy.ts` (Next 16 `proxy`, `createPortalProxy` của `@shh/auth/proxy`; chọn cookie và trang đăng nhập theo tiền tố cổng):
chưa có cookie mà vào trang riêng tư → `/login` của cổng đó (`/admin/login`, `/operator/login`); có cookie mà vào `/login`
(hoặc `/register`) → trang chủ của cổng; bỏ qua `/api`, `/_next`, file tĩnh. Đây là **cổng UX**,
không phải lớp bảo mật — backend kiểm JWT ở mọi `/api/**`.

---

## 5. SIDEBAR

### 5.1. Nguyên tắc

- Một nguồn khai báo mỗi cổng (`config/nav/<cổng>.ts`), nhóm có tiêu đề, icon `lucide-react`, huy hiệu đếm theo `badgeKey`.
- Mục con (Logs) sinh từ danh mục category theo role (`logNavChildren(role)`).
- Thu gọn chỉ icon; nhãn breadcrumb lấy từ cùng file menu.

### 5.2. Admin

| Nhóm | Mục (route) | Huy hiệu |
|---|---|---|
| Tổng quan | Dashboard (`/dashboard`) | |
| Khách hàng | Customers (`/customers`) · Smart Homes (`/smart-homes`) | |
| Thiết bị | Đăng ký Gateway (`/gateways/register`) · Gateways (`/gateways`) · Devices (`/devices`) · OTA & Firmware (`/ota`) | gateway offline · OTA đang chạy |
| Trí tuệ nhân tạo | AI Usage (`/ai-usage`) | |
| Giám sát & Nhật ký | Notification Center (`/notifications`) · Logs ▸ 10 loại (`/logs/<category>`) | thông báo chưa đọc |
| Quản trị hệ thống | Team & Roles (`/team`) · Operator Access (`/team/access`) | |

### 5.3. Operator

| Nhóm | Mục | Khác Admin |
|---|---|---|
| Tổng quan | Dashboard | KPI vận hành |
| Hỗ trợ khách hàng | Customers · Smart Homes | Nhà đã claim cần grant |
| Thiết bị | Đăng ký Gateway · Gateways · Devices · OTA & Firmware | Không chuyển thiết bị giữa nhà; OTA phạm vi nhà |
| Trí tuệ nhân tạo | AI Usage | Chỉ xem (không sửa giá, ngân sách) |
| Giám sát | Notification Center · Logs ▸ **5 loại**: `gateway`, `device`, `provision`, `automation`, `ota` | Không có security/auth/activity/mqtt/error |
| — | (không có Quản trị hệ thống) | |

### 5.4. Cổng khách hàng

| Nhóm | Mục | Huy hiệu |
|---|---|---|
| Nhà của tôi | Tổng quan (`/home`) · Phòng (`/rooms`) · Thiết bị (`/devices`) | |
| Tiện ích | Hẹn giờ (`/schedules`) · Tự động hoá (`/automation`) · Thông báo (`/notifications`) | gợi ý chờ · thông báo chưa đọc |
| Gia đình | Thành viên (`/members`) · Thêm Smart Home (`/claim`) | |
| Tài khoản | Hồ sơ (`/profile`) | |

---

## 6. LUỒNG ADMIN / OPERATOR / KHÁCH HÀNG

### 6.1. Admin — vận hành nền tảng hằng ngày

1. Dashboard: gateway offline, cảnh báo critical 24 h, nhà chờ kích hoạt.
2. Khách mới mua bộ thiết bị → **Đăng ký Gateway** cho tài khoản khách; với nhà chưa claim thì phát mã kích hoạt + in tem
   QR ở tab Thông tin (tạo nhà KIT chỉ còn qua API `POST /api/dashboard/smart-homes`, nút tạo đã gỡ khỏi bản cơ bản).
3. Gateway offline → Gateway detail (IP, lần cuối thấy, node, log) → Restart.
4. Thiết bị bị khoá vì sai chữ ký → Log Center `security` → xác minh → mở khoá.
5. Cấp grant cho Operator hỗ trợ một nhà (lý do + hạn) ở Operator Access.
6. Theo dõi chi phí Trợ lý AI ở AI Usage; cập nhật giá model, ngân sách ngày.

### 6.2. Operator — hỗ trợ khách hàng

1. Nhận yêu cầu hỗ trợ (thông báo) → tìm khách ở Customers.
2. Nhà đã claim → xin quyền truy cập (`AccessRequestDialog`, 1–24 h, có lý do) hoặc chờ Admin cấp.
3. Trong phạm vi grant (thanh `AccessGrantNotice` hiện hạn): xem thiết bị, log 5 loại, restart gateway.
4. Lắp đặt cho khách: Đăng ký Gateway (nhà mới không cần grant; thêm vào nhà có sẵn cần grant).

### 6.3. Khách hàng — cổng web (cùng tính năng với app Mobile)

1. Đăng ký → (chưa có nhà) `HomeGate` hướng dẫn **Thêm Smart Home** bằng mã/QR, hoặc chấp nhận lời mời.
2. Tổng quan: thẻ trạng thái, "Điều khiển nhanh", lưới phòng; camera (ảnh mới nhất, xem trực tiếp).
3. Điều khiển: bấm công tắc (lạc quan), đặt nhiệt độ điều hoà, học mã IR.
4. Hẹn giờ một lần, tạo luật tự động, chấp nhận/bỏ gợi ý thói quen.
5. Mời thành viên (nhập email + tên; người được mời luôn là Thành viên).
6. Trợ lý AI: nói/gõ "tắt đèn phòng khách lúc 10 giờ tối" → đã làm / đã hẹn / cần xác nhận.

---

## 7. WIREFRAME DẠNG CHỮ

Wireframe phản ánh **bố cục đang chạy**. Ký hiệu: `[ ]` nút, `( )` ô chọn, `▸` mở rộng.

### 7.1. Admin Dashboard (`/dashboard`)

```
┌ Sidebar ┬──────────────────────────────────────────────────────────────────────┐
│         │ Tổng quan › Dashboard                          (☾) (🔔3) (Admin ▾)  │
│         ├──────────────────────────────────────────────────────────────────────┤
│         │ [Customers 12] [Smart Homes 15] [Gateway Online 13/15] [Device Online]│
│         │ [Open Alerts 2 — critical 24 h]                                       │
│         │ ┌ Smart Home theo trạng thái ─────┐ ┌ Kích hoạt gần đây ───────────┐ │
│         │ │ Chờ kích hoạt ███ 3             │ │ Nhà A · user01 · 10 phút trước│ │
│         │ │ Đang hoạt động ████████ 11      │ │ …                             │ │
│         │ │ Tạm ngưng █ 1                   │ └───────────────────────────────┘ │
│         │ └─────────────────────────────────┘ ┌ Lỗi nghiêm trọng gần đây ─────┐ │
│         │ ┌ Hoạt động gần đây ──────────────┐ │ DEVICE_BLOCKED · node-…       │ │
│         │ └─────────────────────────────────┘ └───────────────────────────────┘ │
└─────────┴──────────────────────────────────────────────────────────────────────┘
```

### 7.2. Operator Dashboard

```
[Nhà đang hỗ trợ 2 — grant hiệu lực] [Gateway offline 1] [Ticket mở 4]
┌ Sự kiện vận hành gần đây (gateway/device/provision/automation/ota) ──────────┐
└──────────────────────────────────────────────────────────────────────────────┘
```

### 7.3. Smart Homes — danh sách (`/smart-homes`)

```
Smart Homes          (nhà mới tạo qua "Đăng ký Gateway"; nút tạo nhà KIT đã gỡ khỏi bản cơ bản, API còn)
(Tìm tên nhà / khách)  [Tất cả | Chờ kích hoạt | Đang hoạt động | Tạm ngưng]
┌ Tên nhà │ Chủ nhà (mã) │ Gói │ Trạng thái │ Gateway │ Thiết bị │ Tạo lúc ┐
│ Nhà demo│ dat#4821     │KIT_A│ ● Hoạt động│ 1 online│ 7        │ …       │
```

### 7.4. Smart Home Detail (`/smart-homes/[id]`) — 8 tab

```
Smart Homes › Nhà demo phần cứng               [Đổi tên] [Gán chủ] [Xin quyền truy cập]
⚠ Đang xem trong phạm vi quyền tạm thời — hết hạn 18:30 (lý do: hỗ trợ lắp đặt)     ← Operator
[Thông tin] [Rooms] [Devices] [Members] [Automation] [Camera] [History] [Log]
Thông tin: trạng thái, gói, múi giờ, chủ nhà, mã kích hoạt (phát / thu hồi / in tem QR)
Rooms: danh sách phòng + thiết bị theo phòng · Devices: bảng thiết bị của nhà
Members: thành viên + role · Automation: luật của khách (chỉ xem; Admin bật/tắt ở API)
Camera: ảnh chụp gần nhất · History: lịch sử kích hoạt/claim · Log: slot renderLogs (audit theo nhà)
```

### 7.5. Phòng (cổng khách, `/rooms/[id]`)

```
Phòng › Phòng khách                                         [✎ Đổi tên]
[28.4 °C] [61 %]     (số đo mới nhất của node trong phòng)
┌ Đèn ● Bật [⏻] ┐ ┌ Quạt ○ Tắt [⏻] ┐ ┌ Điều hoà 24 °C [−][+][⏻] ┐
```

### 7.6. Gateway Detail (`/gateways/[id]`)

```
Gateways › gw-s3-demo-01   ● Online                 [Restart Gateway] [Factory Reset Gateway]
Firmware │ IP gần nhất │ Last seen │ MQTT │ RSSI │ WiFi SSID │ Provision │ Pair status │ Tạo lúc
┌ Node ─────────────────────────────────────────────┐  ┌ Gateway & Provision Log ───────┐
│ node-living-01 ● online · camera-01 ● online      │  │ (slot renderLogs)               │
```

### 7.7. Đăng ký Gateway (`/gateways/register`) — thay "Provisioning Wizard 5 bước"

```
Bước 1  Khách hàng: (Tìm email / mã dat#4821 ▾)
Bước 2  Tên nhà: (Nhà demo phần cứng)   ← trùng nhà đang có thì thêm vào nhà đó
Bước 3  Gateway: Device ID (gw-s3-demo-01)  Secret (••••••••)   [Điền từ file NVS (.csv)]
        Node:    + node-living-01 · phòng (Phòng khách) · Secret (••••)
        Camera:  + camera-01 · Secret (••••)
[Đăng ký]  →  Kết quả: danh sách thiết bị đã tạo + "Ghi cloud/home_id = 5 vào NVS gateway"
Thiết bị đang thuộc nhà khác: Admin → hộp xác nhận chuyển; Operator → hướng dẫn liên hệ Admin
```

### 7.8. Customer Detail (`/customers/[id]`)

```
Customers › Nguyễn Hoàng Đạt (dat#4821)   user01@smarthome.local · SĐT · địa chỉ
┌ Nhà của khách ─────────────────────────────┐ ┌ Hoạt động gần đây ──────────────┐
│ Nhà demo phần cứng · OWNER · ● Hoạt động   │ │ (che nếu Operator không có grant)│
```

### 7.9. Log Center (`/logs/[category]`)

```
Logs › Security
(Khoảng thời gian ▾) (Severity ▾) (Tìm người thực hiện)                 [Xoá loại này] ← Admin
┌ Thời gian │ Severity │ Sự kiện │ Thiết bị │ Nhà │ Người │ IP │ Chi tiết ▸ ┐
```

### 7.10. Notification Center (`/notifications`)

```
Thông báo                                   [Đánh dấu tất cả đã đọc]
● critical  Gateway offline · gw-… · 5 phút trước
○ info      Operator operator01 đăng nhập · …
```

### 7.11. Tự động hoá (cổng khách, `/automation`)

```
Gợi ý cho bạn (2)                                     ← gợi ý thói quen
 "Bạn thường bật Đèn phòng khách lúc 19:05 (5/7 ngày)"   [Tạo quy tắc] [Bỏ qua]
Quy tắc                                                [+ Tạo quy tắc]
 ● Bật quạt khi phòng khách > 30 °C    (bật/tắt) [Lịch sử ▸] [Sửa] [Xoá]
 ● 22:00 T2–T6: Tắt đèn                 (Do gợi ý AI)
Hộp tạo: NẾU (Giờ HH:MM + thứ | Nhiệt độ/Độ ẩm phòng X > < = N) THÌ (Bật/Tắt thiết bị)
```

### 7.12. OTA & Firmware (`/ota`)

```
Firmware                                        [Upload firmware] ← Admin
┌ Loại │ Phiên bản │ Kích thước │ SHA-256 │ Ổn định │ Ghi chú ┐
Đợt triển khai                                  [Triển khai]
┌ Firmware │ Phạm vi (toàn hệ thống / nhà) │ Trạng thái │ Tiến độ ███░ 60 % │ [Rollback] ┐
```

### 7.13. Tổng quan nhà (cổng khách, `/home`)

```
[Nhà demo ▾]                                             (🎤 Trợ lý) (🔔) (☾)
[Thiết bị online 5/6] [Thiết bị đang bật 2] [Cảnh báo chưa xử lý 0] [Phòng 2]
Điều khiển nhanh: [Đèn ⏻] [Quạt ⏻] [Điều hoà 24 °C]
Phòng: ┌ Phòng khách 28 °C · 2 đang bật ┐ ┌ Camera ┐
```

### 7.14. Chi tiết thiết bị điều hoà (cổng khách)

```
Thiết bị › Điều hòa phòng khách  ● Online
┌ BẬT │ TẮT ┐      24 °C   [−] [+]        (lệnh đã phát — IR một chiều)
Mã IR: [TẮT✓][16][17]…[24✓]…[30]   [Học mã] → "Hướng remote vào Node và bấm nút… 10 s"
Hẹn giờ ▸ (slot renderSchedule)   ·   Số đo ▸ (slot renderTelemetry)
```

### 7.15. Hẹn giờ (`/schedules`)

```
[Sắp chạy] [Đã chạy]                                    [+ Hẹn giờ]
 21:30 hôm nay · Tắt Đèn phòng khách · bởi bạn                 [Huỷ]
 22:00 hôm nay · Tắt Quạt · (Trợ lý AI)                         [Huỷ]
Hộp tạo: Thiết bị ▾ · Hành động (Bật/Tắt/Mở %/Nhiệt độ) · (Lúc HH:MM [hôm nay/mai/ngày…] | Sau N phút)
```

### 7.16. Trợ lý AI (ngăn kéo từ header)

```
┌ Trợ lý · Nhà demo ─────────────────────────────── [×] ┐
│ ⓘ Giọng nói và câu gõ được gửi tới OpenAI để xử lý…    │
│                         "tắt đèn phòng khách lúc 10h tối" │
│ ✔ Đã hẹn: 22:00 Tắt Đèn phòng khách  [Huỷ] [Xem lịch]   │
│ ? Cần xác nhận (còn 4:52): ☑ Bật quạt  [Huỷ][Xác nhận]   │
│ (🎤 Bấm để nói)   (Gõ yêu cầu…)                  [Gửi]  │
└────────────────────────────────────────────────────────┘
```

---

## 8. KIẾN TRÚC MÃ NGUỒN & CÂY COMPONENT

### 8.1. Monorepo

```
frontend/
├── package.json                 workspaces: apps/*, packages/*, packages/modules/*
├── scripts/check-architecture.mjs   luật R1–R7
├── Dockerfile / Dockerfile.dev  build 1 app `apps/web`, output standalone (1 container `frontend`)
├── apps/web/                    MỘT app, 3 cổng theo tiền tố: khách ở gốc · admin/ · operator/
│   ├── next.config.ts           rewrites /api → BACKEND_URL (/api/agent → AGENT_URL/v1 đặt TRƯỚC), transpile @shh/*
│   └── src/
│       ├── app/                 (customer)/ · admin/ · operator/ — mỗi cổng một segment + layout riêng
│       │                        (admin/operator: AuthProvider + BasePathProvider của cổng): (account)/login… ·
│       │                        (private)/<trang>/page.tsx · layout.tsx; chung: layout.tsx · globals.css · error/not-found
│       ├── config/portals.ts    CUSTOMER / ADMIN / OPERATOR: role, tên, basePath, trang chủ, trang đăng nhập
│       ├── config/nav/          menu sidebar + nhãn breadcrumb: customer.ts · admin.ts · operator.ts
│       ├── widgets/             CustomerShell (ShellFrame + chuông + HomeSwitcher + Trợ lý) · ConsoleShell (huy hiệu console)
│       └── proxy.ts             createPortalProxy: chuyển hướng theo cookie của từng cổng (cổng UX)
└── packages/
    ├── config/      @shh/config      tsconfig.base.json
    ├── utils/       @shh/utils       cn(), định dạng ngày/giờ/nhiệt độ, useDebouncedValue, useNow, useBeforeUnload, parseRouteId
    ├── api-client/  @shh/api-client  http.ts (api(), FetchError) · cửa ra "/dashboard" và "/portal": DTO, nhãn enum,
    │                                 khoá SWR dùng chung, câu lỗi tiếng Việt, tra cứu (useHomeOptions, useHomeOverview…)
    ├── ui/          @shh/ui          27 component + 12 thành phần layout + styles/theme.css
    └── modules/     11 module @shh/<tên>: src/{index.ts, api/, model/, ui/, features/}
```

### 8.2. Luật phụ thuộc (`npm run check:arch`)

| Mã | Luật |
|---|---|
| R1 | App chỉ import package qua cửa ra công khai; **không** import `@shh/api-client` hay `swr` (app không gọi API) |
| R2 | Trong module: `features/` → `api/`, `model/`, `ui/`; `api/` → `api/`, `model/`; `ui/` → `ui/`, `model/` (component hiển thị không gọi API); `model/` → `model/` |
| R3 | `features/<a>` không import `features/<b>` — ghép ở trang của app |
| R4 | Module không import module khác, trừ `@shh/auth` (người dùng, nhà đang chọn, role-gate) |
| R5 | `@shh/ui` không import module; `@shh/api-client` chỉ dùng `@shh/utils`; `@shh/utils` không dùng `@shh/*` |
| R6 | Sang package khác chỉ qua `"exports"`; import tương đối không thoát khỏi package |
| R7 | Module không import thẳng `next/link` / `useRouter` (`next/navigation`) mà dùng `AppLink` / `useAppRouter` của `@shh/ui` — tự thêm tiền tố cổng (`/admin`, `/operator`) qua `BasePathProvider`; ngoại lệ `@shh/auth` |

### 8.3. Module → feature

| Module | Feature (console) | Feature (khách, tiền tố `home-` hoặc riêng) |
|---|---|---|
| `@shh/auth` | login, guards, forgot-password | register, profile, home-gate, home-switcher, portal-cache · `CurrentHomeProvider`, `permissionsFor` |
| `@shh/homes` | smart-home-list, smart-home-detail, gateway-registration | home-overview, room-list, room-detail, members, my-invitations, claim |
| `@shh/devices` | device-list, device-detail, gateway-list, gateway-detail | home-device-list, home-device-detail, device-grid, camera-live, home-camera-snapshots |
| `@shh/telemetry` | device-telemetry | home-device-telemetry |
| `@shh/automation` | rule-list (component cho tab Smart Home) | home-automation (luật + gợi ý + lịch sử), home-schedules, device-schedule |
| `@shh/notifications` | notification-center | home-notifications |
| `@shh/audit` | log-category, home-logs (tab Log) | — |
| `@shh/ota` | ota-management | — |
| `@shh/users` | customer-list, customer-detail, team, operator-access | — |
| `@shh/ai` | ai-usage | assistant |
| `@shh/stats` | admin-overview, operator-overview | — |

### 8.4. Slot — ghép hai module ở trang của app

| Slot | Chủ | Được ghép bằng |
|---|---|---|
| `renderTelemetry` | chi tiết thiết bị (console + khách) | `@shh/telemetry` |
| `renderCamera` | chi tiết thiết bị khách | `HomeCameraLive` + `HomeCameraSnapshots` (`@shh/devices`) |
| `renderSchedule` | chi tiết thiết bị khách | `DeviceSchedule` (`@shh/automation`) |
| `renderLogs` | chi tiết gateway, chi tiết Smart Home | `@shh/audit` |
| `renderDevices` | Tổng quan, Phòng của khách | `DeviceGrid` (`@shh/devices`) |
| `invitationsSlot`, `noHomeSlot` | Thành viên; màn hình "chưa có nhà" | `MyInvitations` (`@shh/homes`) |

```tsx
// apps/web/src/app/admin/(private)/devices/[id]/page.tsx
"use client";
import { DeviceDetailPage } from "@shh/devices";
import { DeviceTelemetryPanel } from "@shh/telemetry";
export default function Page() {
  return <DeviceDetailPage renderTelemetry={(p) => <DeviceTelemetryPanel {...p} />} />;
}
```

### 8.5. Gọi API, phiên, dữ liệu

| Chủ đề | Cách làm |
|---|---|
| Một origin | Trình duyệt chỉ gọi `/api/*` của chính host đang mở; nginx (Docker) hoặc Next rewrites chuyển tới backend — không cần CORS, cookie tự đi kèm (host-only, không `Domain`, nên cookie console không gửi tới host khách) |
| `api()` | `packages/api-client/src/http.ts`: gắn `X-Portal: admin|operator|user` vào **mọi** request, `credentials: "same-origin"`, `cache: "no-store"`, `AbortSignal`; mất mạng → `FetchError(0, NETWORK_ERROR)`; 401 → handler hết phiên |
| Phiên | Cookie HttpOnly `sh_admin`/`sh_operator`/`sh_user` (JS không đọc được → XSS không lấy được phiên). `AuthProvider`: xử lý 401 **một lần** dù nhiều request cùng lỗi; đăng nhập mới chờ lệnh logout cũ xong; hết phiên xoá cache SWR |
| Nhà đang chọn | `CurrentHomeProvider`: tải `/api/portal/homes`, nhớ nhà theo user ở `localStorage` (`portal:selected_home:<userId>`, bọc try/catch), nhà mất quyền → về nhà đầu tiên, tính `permissionsFor(role)` |
| Cache | SWR; khoá = đường dẫn API; khoá dùng chung ở `@shh/api-client` (`homesKey`, `overviewKey`, `deviceKey`, `roomsPrefix`, `schedulesPrefix`) để module khác làm mới; `PortalSwrProvider` tạo cache mới mỗi lần đăng nhập |
| Chu kỳ tải lại | Tổng quan nhà/thiết bị 2 s · lịch "sắp chạy" 10 s, "đã chạy" 30 s · thông báo 15 s (cả khi tab ẩn) · log 30 s · danh sách console 10 s |
| Điều khiển | `useDevicePower`: đổi ngay (lạc quan) → `POST /devices/:id/commands` (huỷ sau 8 s; backend chờ ack ≤ 5 s) → lỗi thì toast tiếng Việt → luôn tải lại trạng thái thật rồi mới bỏ giá trị tạm. Điều hoà −/+ debounce 600 ms; học mã IR đếm ngược 10 s, timeout 20 s |
| Camera | `useCameraLive`: WS `/api/portal/cameras/:id/live` chỉ mở khi bấm; khung JPEG → `createImageBitmap` → `<canvas>`, chỉ giữ 1 khung chờ; tab ẩn → đóng, hiện lại → nối lại; thử lại 1/2/4 s |
| Lỗi | `FetchError.body.error` → `errorMessage`/`portalErrorMessage` → câu tiếng Việt; không hiện mã thô |

### 8.6. Cây component

```
apps/web/src/app/layout.tsx (ThemeProvider)
└── (customer)/layout.tsx                  BasePathProvider + AuthProvider cổng khách
    │                                      (cổng Admin/Operator: admin/layout.tsx · operator/layout.tsx, cùng kiểu, AuthProvider riêng)
    └── (private)/layout.tsx
        └── AuthGuard                      chưa đăng nhập → /login
            └── PortalSwrProvider          cache SWR theo phiên
                └── ToastProvider
                    └── CurrentHomeProvider noHomeSlot={<MyInvitations/>}
                        └── CustomerShell (widgets)
                            └── ShellFrame (@shh/ui)
                                ├── Sidebar(config/nav/customer.ts, badges)
                                ├── Header: Breadcrumb · HomeSwitcher · AssistantLauncher · NotificationBell · ThemeToggle
                                └── <page> = feature của module (+ slot render*)
                                     └── ui/ của module (DeviceCard, AcControlPanel…) + @shh/ui (Panel, Switch, PageStates…)
```

Console giống vậy nhưng không có `CurrentHomeProvider`/`HomeSwitcher`/Trợ lý; `ConsoleShell` gọi `useConsoleBadges()`
(`@shh/stats`) cho huy hiệu sidebar.

---

## 9. CHI TIẾT TỪNG TRANG

Mỗi trang: **mục đích · dữ liệu (API) · thao tác · còn thiếu**.

### 9.1. Admin Dashboard

- Dữ liệu: `GET /api/dashboard/stats/admin` (+ `badges`). KPI §1.4.
- Còn thiếu: biểu đồ xu hướng theo ngày (kích hoạt, thiết bị online), trạng thái broker/MQTT.

### 9.2. Operator Dashboard

- Dữ liệu: `GET /api/dashboard/stats/operator`. Nhà đang hỗ trợ (grant còn hạn), gateway offline trong phạm vi, ticket mở.
- Còn thiếu: hàng đợi ticket thật (hiện là thông báo hỗ trợ chưa đọc).

### 9.3. Smart Homes — danh sách

- `GET /api/dashboard/smart-homes` (lọc trạng thái, tìm tên/khách). Operator thấy nhà chưa claim + nhà có grant (nhà khác bị
  che thông tin khách).

### 9.4. Smart Home Detail — 8 tab

| Tab | Nội dung | API |
|---|---|---|
| Thông tin | Trạng thái, gói, múi giờ, chủ nhà; phát/thu hồi mã kích hoạt, in tem QR (`ActivationPrintLabel`, `QrCode`); gán chủ (`AssignOwnerModal`); đổi tên | `GET/PATCH /smart-homes/:id`, `POST …/activation-codes[/revoke]`, `POST …/assign-owner` |
| Rooms | Phòng + thiết bị theo phòng | trong chi tiết nhà |
| Devices | Bảng thiết bị của nhà | trong chi tiết nhà |
| Members | Thành viên + role | trong chi tiết nhà |
| Automation | Luật của khách (`@shh/automation` rule-list), chỉ xem | `GET /automation` |
| Camera | Ảnh chụp gần nhất | — |
| History | Dòng thời gian: tạo nhà, mã kích hoạt, chủ nhà, thành viên, gateway | trong chi tiết nhà |
| Log | Slot `renderLogs` — audit theo nhà | `GET /logs/:category?home_id=` |

Operator trên nhà đã claim mà chưa có grant: các tab dữ liệu khách hiện `AccessGrantNotice` + nút **Xin quyền truy cập**
(`POST /smart-homes/:id/access-requests`, 1–24 h, bắt buộc lý do).

### 9.5. Phòng

- Console: tab Rooms (chỉ xem). Khách: `/rooms` (lưới `RoomTile`), `/rooms/[id]` (số đo + `DeviceGrid`), đổi tên phòng
  (`PATCH /rooms/:id`, quyền `rename`).
- Còn thiếu: gán thiết bị **đã có** sang phòng khác trên console (hiện chọn phòng lúc Đăng ký Gateway), tạo/xoá phòng.

### 9.6. Thiết bị

- Console: `/devices` (lọc nhà/loại/trạng thái), `/devices/[id]` (thông tin, khoá/mở, gán phòng, xoá, số đo; thiết bị mô
  phỏng có `SimulatorControls`).
- Khách: `/devices` (theo phòng), `/devices/[id]` (điều khiển theo `appliance`, camera, hẹn giờ, số đo); đổi tên.
- `blockReason(device)` giải thích vì sao không điều khiển được (không phải relay, role không có quyền, nhà tạm ngưng, thiết bị
  bị khoá, offline).
- Còn thiếu: biểu đồ theo loại cảm biến động; lịch sử lệnh (`device_commands`) trên UI.

### 9.7. Gateway

- `/gateways` (badge offline), `/gateways/[id]`: Firmware, IP, Last seen, MQTT, RSSI, Wi-Fi SSID, trạng thái provision/pair,
  danh sách node/camera, log gateway; **Restart** (`POST /gateways/:id/restart`, trả 202). **Factory Reset** có nút nhưng
  firmware chưa xử lý lệnh này.

### 9.8. Đăng ký Gateway & kích hoạt (thay "Provisioning Wizard")

- `/gateways/register` (`GatewayRegistrationPage` + `CustomerPicker` + `RegistrationResult`) — §7.7.
- Kích hoạt nhà: mã + QR ở tab Thông tin của Smart Home; khách nhập ở `/claim` (`ClaimHomePage`).
- **Chưa làm:** wizard provisioning Wi-Fi/ghép Node từ web hoặc app ([WiFi Provisioning](../firmware/SMART_HOME_WIFI_PROVISIONING.md)).

### 9.9. Khách hàng

- `/customers` (tìm theo tên/email/mã `user_tag`), `/customers/[id]` (hồ sơ, nhà, hoạt động — che với Operator không grant).

### 9.10. Notification Center

- Console `/notifications`: danh sách theo severity, đánh dấu đã đọc từng cái/tất cả (`PATCH /notifications/:id/read`,
  `/read-all`); chuông header hiển thị số chưa đọc.
- Khách `/notifications`: theo nhà; `BrowserNotificationToggle` bật popup hệ điều hành.

### 9.11. Log Center

- `/logs/[category]`: 10 trang (Admin), 5 trang (Operator); lọc thời gian/severity/người; xoá theo loại (Admin) — §1.8.

### 9.12. Tự động hoá

- Khách `/automation`: gợi ý thói quen (Tạo quy tắc / Bỏ qua), danh sách luật (bật/tắt, sửa, xoá, lịch sử), hộp tạo luật
  IF/THEN (giờ + thứ, hoặc ngưỡng nhiệt độ/độ ẩm phòng → bật/tắt một thiết bị). Luật do gợi ý có nhãn riêng.
- Console: chỉ xem trong tab Smart Home (trang Automation console đã gỡ khỏi bản cơ bản).
- **Chưa làm:** trình tạo kéo-thả, nhiều điều kiện/hành động, scene.

### 9.13. OTA & Firmware

- `/ota`: upload firmware (Admin, ≤ 4 MB), danh sách phiên bản (SHA-256, ổn định), tạo đợt triển khai (toàn hệ thống — Admin;
  theo nhà — Admin/Operator), tiến độ, rollback. Thiết bị thật chưa nhận OTA (chỉ simulator báo tiến độ) — [Backend](BACKEND_REFACTOR_SMARTHOME.md) §11.

### 9.14. Team & Operator Access

- `/team`: tạo Operator, đặt lại mật khẩu, khoá, xoá. `/team/access`: danh sách grant, cấp mới (Operator, nhà, lý do, hạn),
  thu hồi.

### 9.15. Đăng nhập

- `(account)/login` mỗi cổng (`/login`, `/admin/login`, `/operator/login`); console: username; khách: email hoặc mã người dùng. `GuestGuard` chặn người đã đăng nhập.
- **Còn thiếu:** dòng nhắc "Cổng quản trị nội bộ" trên form console; MFA cho Admin.

### 9.16. Cổng khách hàng — trang riêng

| Trang | Nội dung |
|---|---|
| `/home` | KPI (thiết bị online, đang bật, cảnh báo chưa xử lý, số phòng), Điều khiển nhanh, lưới phòng, đổi tên nhà |
| `/members` | Danh sách thành viên, mời (email + tên hiển thị; người được mời luôn là Thành viên — `InviteMemberForm`), xoá, rời nhà; lời mời của tôi. Role trong nhà chỉ còn OWNER ("Chủ nhà") / MEMBER ("Thành viên") từ 2026-12-04: không còn chọn role, hạn truy cập hay thiết bị, không còn sửa role |
| `/claim` | Nhập mã kích hoạt / dán nội dung QR |
| `/profile` | Thông tin cá nhân, đổi mật khẩu (tăng `token_version` → đăng xuất nơi khác) |
| `/schedules` | Hẹn giờ một lần: sắp chạy / đã chạy, tạo, huỷ; giờ theo múi giờ nhà; lịch của Trợ lý có huy hiệu |

### 9.17. Trợ lý AI (`@shh/ai` feature `assistant`)

- Nhập: ghi âm `MediaRecorder` (chọn định dạng trình duyệt hỗ trợ, tự dừng 30 s, chỉ xin quyền micro khi bấm, tắt micro ngay
  khi dừng) hoặc gõ chữ ≤ 500 ký tự.
- API: `POST /api/agent/homes/:id/voice?conversation_id=` (thân = audio, header `X-Audio-Duration-Ms`), `POST …/messages`,
  `POST /api/portal/agent/requests/:id/confirm|reject` (gửi `request_hash` nguyên văn + `step_indexes`), huỷ lịch.
- Hiển thị theo `AgentReply.type`: `executed` (Đã thực hiện), `scheduled` (Đã hẹn + Huỷ), `pending` (Cần xác nhận, đếm ngược),
  `clarification` (chip), `rejected` (giải thích).
- Thông báo quyền riêng tư lần đầu (cờ `assistant:openai_notice_seen_v2`); hội thoại chỉ trong bộ nhớ trình duyệt.

### 9.18. AI Usage (console)

- `/ai-usage`: KPI chi phí USD/VNĐ, lượt gọi, tỉ lệ lỗi, token vào/ra/cache, độ trễ TB/p50/p95/token đầu; thanh ngân sách
  ngày; 3 biểu đồ (chi phí, token, p95); bảng theo model/mục đích/nhà; 50 lượt gọi gần nhất; bảng giá (`PriceDialog`, nút
  **Đồng bộ giá** xem trước thay đổi); `SettingsDialog` (ngân sách, tỷ giá). Admin sửa, Operator xem.

---

## 10. COMPONENT DÙNG CHUNG

Package `@shh/ui` (`frontend/packages/ui/src/{components,layout}`):

| Nhóm | Component |
|---|---|
| Khung | `ShellFrame`, `Sidebar`, `Header`, `Breadcrumb`, `BackButton`, `NotificationBell`, `ThemeProvider` |
| Trạng thái trang | `PageStates` (`PageLoading`, `PageError` đổi lỗi API thành câu tiếng Việt, `InlineError`, `LoadErrorBar`), `LoadingView`, `ErrorView`, `NotFoundView`, `FullPageSpinner`, `Skeleton`, `EmptyState`, `ErrorPanel` |
| Nhập liệu | `Button`, `Input`, `Select`, `Switch`, `InlineEdit`, `Stepper` |
| Hộp thoại | `Dialog`, `ModalShell`, `ConfirmDialog`, `ConfirmModal` |
| Hiển thị | `Panel`, `StatsCard`, `InfoCell`, `StatusBadge`, `SeverityBadge`, `OnlineIndicator`, `ProgressBar`, `Timeline`, `QrCode`, `AccessGrantNotice` |
| Phản hồi | `Toast` (`ToastProvider`, `useToast`), `ThemeToggle` |

Component domain nằm trong `ui/` của module (vd `DeviceCard`, `AcControlPanel`, `CameraLivePlayer`, `RoomTile`,
`ActivationCodePanel`, `CreateScheduleDialog`) — chỉ nhận props, không gọi API (R2).

---

## 11. MÀU SẮC

### 11.1. Nguyên tắc

Nền xám rất nhạt, bề mặt trắng; **một màu thương hiệu** (cam) cho hành động chính và trạng thái được chọn; 4 màu trạng thái
(critical/warning/success/info) chỉ dùng cho trạng thái — mỗi màu có bản `-soft` làm nền nhãn. Mọi màu khai báo một lần ở
`packages/ui/styles/theme.css`, có bản cho chế độ tối.

### 11.2. Bảng token

| Token (lớp Tailwind) | Sáng | Tối | Dùng cho |
|---|---|---|---|
| `--background` (`bg-background`) | `#F6F8FB` | `#0f172a` | Nền trang |
| `--foreground` | `#111827` | `#f1f5f9` | Chữ chính |
| `--surface` (`bg-surface`) | `#FFFFFF` | `#111827` | Thẻ, panel |
| `--canvas` (`bg-canvas`) | `#F7F7F8` | `#0B0F17` | Vùng nền phụ |
| `--brand` / `--brand-soft` | `#F4600E` / `#FFF1E8` | `#FB8A45` / `#3A2416` | Nút chính, mục đang chọn, liên kết nhấn |
| `--critical` / `-soft` | `#D92D20` / `#FEF3F2` | `#F97066` / `#4C1D1B` | Lỗi, offline lâu, bị khoá, severity critical |
| `--warning` / `-soft` | `#F79009` / `#FFFAEB` | `#FDB022` / `#4A2E05` | Cảnh báo, sắp hết hạn grant |
| `--success` / `-soft` | `#079455` / `#ECFDF3` | `#47CD89` / `#0D3321` | Online, thành công, đang bật |
| `--info` | `#4B5563` | `#9CA3AF` | Thông tin trung tính |

### 11.3. Quy tắc dùng

- Trạng thái thiết bị: online = success, offline = xám, bị khoá = critical; nhà tạm ngưng = warning.
- Severity log/thông báo dùng đúng 4 màu trạng thái qua `SeverityBadge` (không tô theo từng loại sự kiện).
- Nút chính một màn hình chỉ có một nút `brand`; hành động phá huỷ (xoá, factory reset) dùng critical + hộp xác nhận.
- Biểu đồ AI Usage dùng cặp màu đã kiểm phân biệt được với người mù màu (CVD).
- **Còn nợ:** một số component còn lớp màu Tailwind thô (`text-gray-900`, `dark:text-slate-100`, `bg-[#F6F8FB]` ở `layout.tsx`)
  — chuyển dần sang token.

---

## 12. CHỮ

| Mục | Hiện trạng |
|---|---|
| Font | Token `--font-sans`/`--font-mono` trỏ tới Geist nhưng layout **chưa nạp** `next/font` → thực tế dùng font hệ thống (`ui-sans-serif, system-ui, Segoe UI…`) — đủ dấu tiếng Việt |
| Thang cỡ đang dùng | `text-sm` (chữ thân, bảng — phổ biến nhất), `text-xs` (nhãn phụ, badge), `text-[11px]`/`text-[10px]` (chú thích dày), `text-lg` (tiêu đề panel), `text-xl`/`text-2xl` (số KPI, tiêu đề trang) |
| Ngôn ngữ | Toàn bộ văn bản tiếng Việt (bất biến 10); một số nhãn menu console giữ tiếng Anh quen thuộc (Dashboard, Smart Homes, Devices, Logs) |
| Còn thiếu | Token thang chữ (`--text-*`) thay cỡ tuỳ ý `text-[11px]`; nạp font qua `next/font` nếu muốn đúng Geist |

---

## 13. KHOẢNG CÁCH & BỐ CỤC

| Mục | Hiện trạng |
|---|---|
| Khung | Sidebar `w-60` (thu gọn `w-16`), header cố định, nội dung cuộn; nền `background`, thẻ `surface` bo `rounded-lg`/`rounded-xl`, viền mảnh |
| Lưới | KPI 2–4 cột (`grid-cols-2 md:grid-cols-4`), trang chi tiết 2 cột trên màn rộng, 1 cột màn hẹp |
| Khoảng cách | Thang Tailwind mặc định nhất quán: `p-4`/`p-6` cho panel, `gap-3`/`gap-4` giữa thẻ, `space-y-6` giữa khối |
| Bảng | Mật độ cao (`text-sm`, hàng thấp) cho danh sách console; cuộn ngang khi hẹp |

---

## 14. ICON

Thư viện `lucide-react` (một bộ duy nhất). Ánh xạ chính:

| Khái niệm | Icon | | Khái niệm | Icon |
|---|---|---|---|---|
| Dashboard / Tổng quan | `LayoutDashboard` | | Gateway | `Server` |
| Khách hàng / Hồ sơ | `UserCircle` | | Thiết bị | `Cpu` (console), `Lightbulb` (khách) |
| Smart Home | `Home` | | Phòng | `DoorClosed` |
| Đăng ký Gateway | `CirclePlus` | | OTA | `UploadCloud` |
| AI Usage | `BrainCircuit` | | Thông báo | `Bell` |
| Logs | `ShieldAlert` | | Team / Thành viên | `Users` |
| Operator Access | `KeyRound` | | Hẹn giờ | `AlarmClock` |
| Tự động hoá | `Zap` | | Thêm Smart Home | `QrCode` |

Loại log có icon riêng (`Server`, `Cpu`, `QrCode`, `Radio`, `ShieldAlert`, `Fingerprint`, `Activity`, `Workflow`,
`UploadCloud`, `AlertOctagon`); loại thiết bị theo `categoryIcons.ts` của `@shh/devices`.

---

## 15. DESIGN SYSTEM TỔNG HỢP

| Lớp | Nguồn | Ghi chú |
|---|---|---|
| Token | `packages/ui/styles/theme.css` (`:root`, `.dark`, `@theme inline`) | App import ngay sau `@import "tailwindcss"` trong `globals.css`; `@source "../../../../packages"` để Tailwind quét class trong package |
| Component nền | `@shh/ui` (§10) | Không phụ thuộc module |
| Component domain | `ui/` của từng module | Chỉ props |
| Trạng thái chuẩn | `PageStates`, `EmptyState`, `Skeleton`, `ErrorPanel` | Mọi trang có loading / lỗi (câu tiếng Việt) / trống |
| Dark mode | `next-themes` (lớp `.dark`), `ThemeToggle` | Toàn bộ trang |
| Ngôn ngữ lỗi | `errorMessage`, `portalErrorMessage` (`@shh/api-client`), `model/errors.ts` từng module | Không hiện mã thô |

---

## 16. RESPONSIVE

### 16.1. Hiện trạng

- Lưới KPI và trang chi tiết co về 1 cột trên màn hẹp; thẻ thiết bị của cổng khách dùng tốt trên điện thoại.
- Sidebar chỉ có chế độ thu gọn icon (chưa ẩn hẳn); bảng mật độ cao (Logs, Gateways, Devices) cuộn ngang.
- Camera trực tiếp co theo chiều rộng khung.

### 16.2. Đề xuất (chưa làm)

1. Sidebar dạng hamburger + overlay dưới `md`, đóng khi chọn mục.
2. Bảng console chuyển thành thẻ dưới `md` (Logs, Gateways, Devices, Smart Homes).
3. Header gọn: gộp ThemeToggle vào menu tài khoản trên màn hẹp; Trợ lý mở toàn màn hình.
4. Kiểm vùng chạm ≥ 44 px cho công tắc thiết bị, nút −/+ điều hoà.

---

## 17. VIỆC CÒN LẠI

| Ưu tiên | Việc | Ghi chú |
|---|---|---|
| P1 | Test tự động (ít nhất `api()`, `useDevicePower`, `permissionsFor`, luồng đăng nhập) | Hiện chưa có test nào cho web |
| P1 | Responsive màn hẹp (§16.2) | |
| P2 | Biểu đồ theo loại cảm biến động (`TelemetryChart.tsx` đang cố định nhiệt độ/độ ẩm) | Phụ thuộc mô hình `sensor_types` ([Database](DATABASE_REFACTOR_SMARTHOME.md) §7.5) |
| P2 | Gán thiết bị đã có sang phòng khác, tạo/xoá phòng trên console | |
| P2 | Web Push (Service Worker) cho thông báo khi đã đóng tab | |
| P2 | Lịch sử lệnh thiết bị, lịch sử OTA trên chi tiết thiết bị | |
| P2 | Dòng nhắc "Cổng quản trị nội bộ" ở login console; CSP + HSTS ở nginx (V-08) | |
| P3 | Global search ở header | |
| P3 | Scene, trình tạo automation kéo-thả, luật nhiều điều kiện | Phụ thuộc backend §12 |
| P3 | Realtime qua WebSocket cho web (thay polling 2 s) — có thể dùng lại kênh sự kiện như Mobile | |
| P3 | Chuyển dần màu Tailwind thô sang token; token thang chữ; nạp font Geist | §11.3, §12 |
| P3 | Sinh `@shh/api-client` từ OpenAPI khi `contracts/openapi.json` thành hợp đồng thật; schema zod cho DTO | |
| — | Cập nhật PRD nếu giữ cổng web khách hàng (gốc `/` của `apps/web`) | Lệch PRD §2.2, FR-1.4 |

