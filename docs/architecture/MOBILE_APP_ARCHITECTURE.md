
# MOBILE_APP_ARCHITECTURE.md — Kiến trúc App Mobile (Flutter, khách hàng)

> **Phạm vi.** App Flutter **đang có** trong `mobile/` (đọc lại `lib/`, `test/`, `tool/check_architecture.dart`,
> `pubspec.yaml` ngày 2026-11-24) và phần thiết kế đích **chưa làm** (ghi "**Chưa làm**", gom ở §18). Code là nguồn sự thật.
>
> **Trạng thái kiểm chứng.** `flutter analyze` sạch, `dart run tool/check_architecture.dart` đạt, `flutter test` **229 test**
> chạy trên backend giả trong bộ nhớ. **Chưa chạy trên điện thoại/máy ảo với backend thật, OpenAI thật hay phần cứng thật**
> (bàn giao: `mobile/TIEP_TUC.md`).
>
> **Đọc kèm.** Bảng module/route/quy ước: [`mobile/README.md`](../../mobile/README.md) · giải thích code: [docs/code/MOBILE.md](../code/MOBILE.md)
> · API: [Backend](BACKEND_REFACTOR_SMARTHOME.md) §9.3 và [API_DESIGN](../API_DESIGN.md) · cổng web khách hàng có cùng
> tính năng: [Frontend](FRONTEND_REFACTOR_SMARTHOME.md) §9.16.
>
> **Lịch sử.** Bản 2026-10 review app mockup tĩnh (không state management, không API, hard-code phòng/thiết bị, có cả màn
> OTA Bluetooth của Operator) và thiết kế đích Clean Architecture + Riverpod + `go_router`. Từ 2026-11-01 app được viết lại
> theo **module → feature** cùng ranh giới với backend/web; 2026-11-15 đạt tính năng tương đương cổng web khách hàng.

---

## MỤC LỤC

0. [Tóm tắt](#0-tóm-tắt)
1. [Hiện trạng app](#1-hiện-trạng-app)
2. [Kiến trúc app](#2-kiến-trúc-app)
3. [Hành trình người dùng](#3-hành-trình-người-dùng)
4. [Điều hướng](#4-điều-hướng)
5. [Kiến trúc thông tin](#5-kiến-trúc-thông-tin)
6. [Sitemap](#6-sitemap)
7. [Wireframe dạng chữ](#7-wireframe-dạng-chữ)
8. [Cây component](#8-cây-component)
9. [Danh sách tính năng](#9-danh-sách-tính-năng)
10. [Luồng API](#10-luồng-api)
11. [Luồng MQTT — vì sao app không dùng MQTT](#11-luồng-mqtt--vì-sao-app-không-dùng-mqtt)
12. [Luồng provisioning Wi-Fi](#12-luồng-provisioning-wi-fi)
13. [Luồng claim nhà](#13-luồng-claim-nhà)
14. [Luồng AI: gợi ý thói quen và Trợ lý](#14-luồng-ai-gợi-ý-thói-quen-và-trợ-lý)
15. [Luồng mất mạng](#15-luồng-mất-mạng)
16. [Luồng thông báo](#16-luồng-thông-báo)
17. [Luồng bảo mật](#17-luồng-bảo-mật)
18. [Lộ trình](#18-lộ-trình)

---

## 0. TÓM TẮT

| Khía cạnh | Hiện trạng |
|---|---|
| Đối tượng | Khách hàng (role `USER`), cùng tính năng với cổng web khách hàng (`apps/web`, gốc `/`) |
| Stack | Flutter (Dart SDK ^3.12), `flutter_riverpod` 3 (state + DI), `http`, `flutter_secure_storage`, `web_socket_channel`, `mobile_scanner` (QR), `record` (ghi âm) |
| Tổ chức mã | `lib/{app, core, mock, modules}`; **7 module** `auth, homes, devices, automation, notifications, ai, realtime` mỗi module `{domain, data, application, ui, features}` + barrel `<m>.dart`; luật A1–A6 kiểm bằng `dart run tool/check_architecture.dart` |
| Kênh backend | REST `/api/mobile/**` (Bearer access 15 phút + refresh 30 ngày xoay vòng, single-flight), WebSocket `/api/mobile/ws` (sự kiện) và `/api/mobile/cameras/:id/live` (camera), Trợ lý `/api/agent/**` qua nginx |
| Không MQTT | Cấm bằng luật A6 (bất biến 7) |
| Chạy không backend | `--dart-define=USE_MOCK=true`: mọi repository chạy trên `mock/mock_backend.dart` (nhà demo giống web) |
| Tính năng | Đăng nhập (email/mã người dùng), nhà/phòng/thiết bị, điều khiển lạc quan (đèn, quạt, điều hoà 16–30 °C + học mã IR), camera (ảnh + trực tiếp), hẹn giờ một lần, tự động hoá + gợi ý, thông báo, thành viên/lời mời, claim bằng mã/QR, Trợ lý AI giữ-để-nói |
| Chưa làm | Chạy trên máy thật; push FCM/APNs; provisioning Wi-Fi/ghép Node; `go_router` + deep link; tự đặt lại mật khẩu; mở khoá sinh trắc; dark mode; chỉ chấp nhận HTTPS ở bản release |

---

## 1. HIỆN TRẠNG APP

### 1.1. Cấu trúc thư mục

```
mobile/
├── pubspec.yaml
├── tool/check_architecture.dart    luật A1–A6
├── test/                           20 file, 229 test (đơn vị + widget, backend giả)
└── lib/
    ├── main.dart                   runApp(ProviderScope(child: SmartHomeApp()))
    ├── app/                        composition root — nơi DUY NHẤT biết trang của mọi module
    │   ├── app.dart                MaterialApp: theme, home = AppRoot, onGenerateRoute = router
    │   ├── router.dart             ghép route có tên: authRoute ?? homesRoute ?? devicesRoute …
    │   ├── app_root.dart           splash → đăng nhập → onboarding (chưa có nhà) → shell
    │   ├── shell/                  app_shell_page (4 tab + nút mic giữa), bottom_nav_bar, shell_providers
    │   └── realtime_controller.dart  nhận sự kiện WS → đổ vào notifier của module; WS rớt → poll REST 15 s
    ├── core/                       không phụ thuộc module
    │   ├── config/                 app_config.dart (--dart-define), trusted_ca_io.dart (tin CA nội bộ)
    │   ├── network/                api_client.dart, api_exception.dart, error_messages.dart, network_providers.dart
    │   ├── realtime/               realtime_source.dart (WebSocket + backoff 1→30 s)
    │   ├── storage/                session_storage.dart (flutter_secure_storage)
    │   ├── navigation/             app_routes.dart (tên route, tham số, AppNavigation)
    │   ├── theme/                  app_theme.dart (AppColors, ThemeData sáng)
    │   ├── widgets/                app_feedback, app_widgets, async_views, circular_gauge, option_picker, settings_tile
    │   └── utils/                  home_time.dart (giờ theo múi giờ NHÀ), png_encoder.dart (ảnh camera giả)
    ├── mock/                       mock_backend.dart, mock_providers.dart, mock_realtime_source.dart
    └── modules/<m>/                <m>.dart (barrel) · <m>_module.dart (trang cho app/) · domain/ · data/ · application/ · ui/ · features/
```

### 1.2. `pubspec.yaml`

| Package | Dùng cho |
|---|---|
| `flutter_riverpod` ^3.4 | State (`Notifier`, `AsyncNotifier`, `.family`, `.autoDispose`) + DI (override khi test) |
| `http` ^1.6 | REST (`ApiClient`) |
| `flutter_secure_storage` ^11.2 | Access/refresh token (Keychain iOS, Keystore Android) |
| `web_socket_channel` ^3.0 | `/api/mobile/ws`, camera trực tiếp |
| `mobile_scanner` ^7.4 | Quét QR kích hoạt nhà |
| `record` ^7.2 | Ghi âm PCM 16 kHz cho Trợ lý |
| `flutter_lints` ^6 (dev) | Lint |

Không có: MQTT (cấm), Firebase/FCM, `go_router`, thư viện biểu đồ ngoài (biểu đồ số đo vẽ bằng widget của app).

### 1.3. Kiến trúc

Module → feature giống backend và web (cùng tên module), mỗi module 5 lớp `domain → data → application → ui → features`
(§2). Repository là interface ở `domain/`, có hai cài đặt `Remote*` và `Mock*` ở `data/`; `application/` chọn theo
`AppConfig.useMock`.

### 1.4. Điều hướng

`Navigator` + **route có tên** (`core/navigation/app_routes.dart`) cho màn mở từ module khác; `app/router.dart` chuyển tên
route tới `<m>Route(settings)` của module chủ. Thanh đáy 4 tab + nút mic Trợ lý ở giữa (§4). `go_router` và deep link:
**chưa làm**.

### 1.5. Giao diện

| Mục | Hiện trạng |
|---|---|
| Theme | Material, `AppTheme.light` — màu chính xanh `#3A5CFF`, nền `#F4F6FC`, thành công `#1FA971`, cảnh báo `#F59E0B`, lỗi `#E5484D` (`core/theme/app_theme.dart`) |
| Dark mode | **Chưa làm** (chỉ theme sáng) |
| Ngôn ngữ | Tiếng Việt toàn bộ; lỗi qua `userMessageFor` |
| Thành phần chung | `async_views` (đang tải / lỗi / trống), `app_feedback` (snackbar), `circular_gauge` (nhiệt độ điều hoà), `option_picker`, `settings_tile` |
| Đồng bộ với web | Cùng luồng và cùng tên tính năng; màu thương hiệu khác web (web dùng cam `#F4600E`) — **chưa thống nhất** |

### 1.6. Hiệu năng, mở rộng, bảo trì

- Provider `.autoDispose` giải phóng state khi rời màn; `.family` theo `deviceId`/`homeId`.
- Một chỗ nhận sự kiện realtime (`realtime_controller.dart`) → không có nhiều kết nối WS song song.
- Thêm feature: tạo `features/<f>/`, provider ở `application/`, kèm mock; route có tên nếu mở từ nơi khác (mobile README §5).
- Luật kiến trúc chạy trong CI cùng `flutter analyze` và `flutter test`.

### 1.7. State management

Riverpod 3: `homesProvider`, `currentHomeProvider`, `homeOverviewProvider` (homes), `PendingCommandsNotifier`,
`SetpointDraftsNotifier` (devices), provider Trợ lý (ai)… Màn hình chỉ `ref.watch` để đọc và gọi notifier để hành động —
không tự gọi HTTP. Test override qua `ProviderScope(overrides: […])`: `appConfigProvider`, `sessionStorageProvider`,
`mockBackendProvider`, `realtimeEnabledProvider`, `qrScannerBuilderProvider`, `<x>RepositoryProvider`.

### 1.8. API, realtime, push, camera

| Mục | Hiện trạng |
|---|---|
| REST | `ApiClient` Bearer + refresh single-flight (§17) |
| Realtime | WebSocket `/api/mobile/ws` (khung `auth` đầu tiên), sự kiện `device_state`, `telemetry`, `notification`, `camera_snapshot`, `home_changed` |
| Push | **Chưa làm** (FCM/APNs) — thông báo chỉ đến khi app đang mở (qua WS) |
| Camera | Ảnh qua `ApiClient.getBytes` (kèm Bearer); trực tiếp qua `/api/mobile/cameras/:id/live` |

### 1.9. Đối chiếu 8 vấn đề của app mockup cũ

| # | Vấn đề (2026-10) | Trạng thái | Hiện trạng |
|---|---|---|---|
| 1 | Không có state management, network, MQTT, push, camera | **Phần lớn đã xử lý** | Riverpod, `ApiClient`, WebSocket, camera; MQTT cố ý không dùng; push chưa |
| 2 | Không hỗ trợ deep link | **Chưa** | Route có tên nội bộ; chưa `go_router`/deep link |
| 3 | Cấu trúc feature không nhất quán | **Đã xử lý** | 7 module cùng khuôn 5 lớp, luật A1–A6 |
| 4 | Lẫn vai trò Operator (OTA Bluetooth) | **Đã xử lý** | Đã gỡ; app chỉ cho khách |
| 5 | Phòng/thiết bị hard-code | **Đã xử lý** | Dữ liệu thật từ API (hoặc backend giả có cùng hợp đồng) |
| 6 | Text debug sót lại | **Đã xử lý** | |
| 7 | Không dark mode, không theo màu thương hiệu | **Chưa** | Theme sáng, màu riêng của app |
| 8 | `MockAuthService` phụ thuộc cứng | **Đã xử lý** | Interface + Remote/Mock, override khi test |

---

## 2. KIẾN TRÚC APP

### 2.1. Năm lớp trong một module

```
modules/devices/
├── devices.dart              barrel — cửa ra DUY NHẤT: domain/, application/, ui/, data/*_mapper.dart
├── devices_module.dart       trang cho app/ + devicesRoute(settings) — CHỈ app/ import
├── domain/                   entity (Device, CameraSnapshot…), interface DeviceRepository, logic thuần (ac_codes…)
├── data/                     device_mapper.dart (JSON ↔ entity), device_remote_repository.dart, device_mock_repository.dart,
│                             camera_live_ws_source.dart, camera_live_mock_source.dart
├── application/              device_providers.dart, device_control_providers.dart, camera_live_providers.dart
├── ui/                       DeviceTile, DeviceRow, CameraCard, DeviceListView (dùng ở ≥ 2 nơi)
└── features/
    ├── device_list/          trang "Thiết bị"
    └── device_detail/        chi tiết: điều khiển theo loại, biểu đồ, hẹn giờ, camera
```

| Lớp | Được import | Vai trò |
|---|---|---|
| `domain/` | domain (+ `core/utils/`) | Entity, interface repository, logic thuần (mô tả luật, chuẩn hoá mã claim, bitmask IR) |
| `data/` | domain, data | Mapper JSON ↔ entity, repository Remote/Mock, nguồn WS |
| `application/` | domain, data, application | Provider/notifier; chọn Remote hay Mock |
| `ui/` | domain, application, ui | Widget dùng chung |
| `features/<f>` | domain, application, ui, chính nó | Một màn hình + màn con chỉ nó mở |

### 2.2. Riverpod

| Khái niệm | Ví dụ | Ý nghĩa |
|---|---|---|
| `Provider` | `deviceRepositoryProvider`, `apiClientProvider` | Tạo một lần, ai cần thì `watch` |
| `Notifier` / `AsyncNotifier` | `PendingCommandsNotifier`, `homesProvider` | State đổi được; màn hình tự vẽ lại |
| `.family` / `.autoDispose` | provider theo `deviceId` | State theo tham số; tự huỷ khi không còn ai dùng |

### 2.3. Repository Remote / Mock

```dart
final deviceRepositoryProvider = Provider<DeviceRepository>((ref) {
  final config = ref.watch(appConfigProvider);
  if (config.useMock) return MockDeviceRepository(ref.watch(mockBackendProvider));
  return RemoteDeviceRepository(ref.watch(apiClientProvider));
});
```

- `test/contract_mapping_test.dart` kiểm mapper khớp hợp đồng API (cùng JSON mẫu backend trả).
- Backend giả: `user01@smarthome.local` có một nhà "Nhà của Nguyễn Hoàng Đạt" (Gateway, phòng "Phòng khách" với cảm biến,
  đèn, quạt, điều hoà; phòng "Camera"), thành viên Lan (CONTROLLER), Hoa (VIEWER), lời mời GUEST Minh, quy tắc, gợi ý,
  thông báo, hẹn giờ mẫu; camera giả 5 ảnh + luồng ~5 hình/giây (ảnh vẽ bằng Dart, mã hoá PNG thuần → chạy trong widget test).
- Quy ước: feature mới **luôn kèm mock**.

### 2.4. Module và phụ thuộc

| Module | Backend / web tương ứng | Feature | Công khai thêm qua barrel |
|---|---|---|---|
| `auth` | `identity` / `@shh/auth` | splash, login (+ Quên mật khẩu), register, profile (sửa hồ sơ, đổi mật khẩu, giới thiệu) | — |
| `homes` | `homes` / `@shh/homes` | onboarding, home_dashboard (+ sheet đổi nhà, Điều khiển nhanh, mục Camera), room_detail, members, my_invitations, claim (+ quét QR) | `roomIcon`, mapper |
| `devices` | `devices`, `telemetry`, `control`, `camera` / `@shh/devices`, `@shh/telemetry` | device_list, device_detail | `DeviceTile`, `DeviceRow`, `CameraCard`, `DeviceListView`, lệnh điều khiển |
| `automation` | `automation`, `recommendations`, `schedules` / `@shh/automation` | rules, schedules | `SuggestionCard`, mục Hẹn giờ ở chi tiết thiết bị |
| `notifications` | `notifications` | notification_center | mapper |
| `ai` | `agent` + dịch vụ `agent/` / `@shh/ai` | assistant | provider Trợ lý, `AgentReply`, `AssistantNavMic` |
| `realtime` | `realtime` | — | `realtimeSourceProvider`, `parseRealtimeEvent` |

Phụ thuộc qua barrel (grep import thật): `homes` → auth, devices, automation, notifications, realtime · `devices` → auth,
homes, automation · `automation` → auth, devices, homes · `ai` → auth, homes, devices, automation, notifications ·
`notifications` → auth, homes · `auth` → homes · `realtime` → devices, notifications. Vòng import hợp lệ trong Dart.

### 2.5. Luật kiến trúc (`dart run tool/check_architecture.dart`)

| Mã | Luật |
|---|---|
| A1 | Tầng: `core/` → core · `mock/` → core, mock, barrel module · `modules/` → core, mock (chỉ từ `data/`, `application/`), module khác qua barrel · `app/` → core, app, barrel + `<m>_module.dart` (không dùng mock) |
| A2 | Module khác chỉ qua `modules/<m>/<m>.dart`; `<m>_module.dart` chỉ `app/` import |
| A3 | Hướng phụ thuộc 5 lớp như §2.1; barrel không công khai repository |
| A4 | Feature không import feature khác; màn mở từ nhiều nơi → route có tên |
| A5 | Trong `lib/` dùng import tương đối |
| A6 | Không package MQTT (bất biến 7) |

---

## 3. HÀNH TRÌNH NGƯỜI DÙNG

```mermaid
flowchart LR
  A["Mở app"] --> B{"Có phiên lưu?"}
  B -- "có, refresh OK" --> D{"Có nhà?"}
  B -- "không" --> C["Đăng nhập / Đăng ký"] --> D
  D -- "chưa" --> E["Onboarding:<br/>nhập mã / quét QR / lời mời"] --> F
  D -- "có" --> F["Trang chủ nhà đang chọn"]
  F --> G["Điều khiển nhanh / Thiết bị / Camera"]
  F --> H["Tự động: Hẹn giờ | Tự động hoá"]
  F --> I["Mic: Trợ lý AI"]
```

| Bước | Màn | Ghi chú |
|---|---|---|
| 1 | Splash | Đọc phiên trong secure storage, thử refresh; lỗi mạng → nút Thử lại / Đăng xuất |
| 2 | Đăng nhập | Email hoặc mã người dùng (`ten#1234`); Quên mật khẩu = hướng dẫn (chưa tự đặt lại) |
| 3 | Onboarding | Chưa có nhà: claim bằng mã/QR hoặc mở "Lời mời của tôi" |
| 4 | Trang chủ | Thống kê, gợi ý, Điều khiển nhanh, Camera; sheet đổi nhà |
| 5 | Điều khiển | Lạc quan + hoàn tác; theo `appliance` |
| 6 | Hẹn giờ / Tự động | Tab Tự động có 2 tab con |
| 7 | Trợ lý | Giữ mic để nói, thả để gửi |
| 8 | Hồ sơ | Thành viên, lời mời, thêm nhà, đổi mật khẩu, đăng xuất |

---

## 4. ĐIỀU HƯỚNG

### 4.1. Navigator + route có tên (hiện tại) — `go_router` (đích)

| Route | Tham số | Module dựng trang | Mở từ |
|---|---|---|---|
| `register` | — | auth | đăng nhập |
| `claim` | — | homes | onboarding, sheet đổi nhà, hồ sơ |
| `myInvitations` | — | homes | onboarding, sheet đổi nhà, hồ sơ |
| `members` | `({int homeId})` | homes | hồ sơ |
| `roomDetail` | `({int homeId, int roomId})` | homes | trang Thiết bị (chạm tên phòng) |
| `deviceDetail` | `({int homeId, int deviceId})` | devices | trang chủ, chi tiết phòng |
| `cameraLive` | `({int homeId, int deviceId})` | devices | trang chủ (nút "Xem trực tiếp", tự phát) |
| `deviceList` | — | devices | trang chủ ("Tất cả thiết bị") |

`AppRoot` đổi màn theo `AuthStatus` (`checking` → Splash, `failed` → Splash có Thử lại, `unauthenticated` → Đăng nhập,
`authenticated` → Onboarding hoặc Shell); phiên kết thúc thì `popUntil(first)` để không còn màn dữ liệu cũ.

**Chưa làm:** chuyển sang `go_router` (chỉ chạm `core/navigation`, `<m>Route`, `app/router.dart`).

### 4.2. Thanh điều hướng đáy

```
┌──────────┬──────────┬────(🎤)────┬──────────┬──────────┐
│ Trang chủ│  Tự động │  Trợ lý    │ Thông báo│  Hồ sơ   │
└──────────┴──────────┴────────────┴──────────┴──────────┘
```

4 tab (key `nav-<nhãn>`) + nút mic Trợ lý giữa thanh (key `assistant-mic`, mép thanh nhô cong ôm nút). Đã bỏ tab "Phòng"
của bản cũ — phòng mở từ trang Thiết bị.

### 4.3. Deep link — **Chưa làm**

Đích: `smarthome://home/<id>/device/<id>`, `…/schedules`, `…/agent/requests/<id>` để thông báo đẩy mở đúng màn (phụ thuộc
FCM/APNs §16 và `go_router`).

---

## 5. KIẾN TRÚC THÔNG TIN

```mermaid
flowchart TD
  U["Tài khoản"] --> H["Nhà (chọn 1)"]
  H --> R["Phòng"] --> D["Thiết bị: đèn, quạt, điều hoà, cảm biến"]
  H --> C["Camera"]
  H --> S["Hẹn giờ một lần"]
  H --> A["Tự động hoá + gợi ý"]
  H --> N["Thông báo"]
  H --> M["Thành viên & lời mời"]
  U --> P["Hồ sơ, đổi mật khẩu"]
```

Mọi màn trong shell làm việc trên **nhà đang chọn** (`currentHomeProvider`); đổi nhà ở sheet trên Trang chủ. Quyền theo role
trong nhà (OWNER/CONTROLLER/VIEWER/GUEST) chỉ dùng để **ẩn/khoá nút**; backend cưỡng chế.

---

## 6. SITEMAP

| Khu vực | Màn | Màn con / sheet |
|---|---|---|
| Trước đăng nhập | Splash · Đăng nhập · Đăng ký · Quên mật khẩu | |
| Chưa có nhà | Onboarding | Claim (nhập mã / quét QR) · Lời mời của tôi |
| Trang chủ | Trang chủ | Sheet đổi nhà · Thiết bị (nhóm theo phòng, lọc Tất cả/Đang bật/Offline) · Chi tiết phòng · Chi tiết thiết bị · Camera trực tiếp |
| Tự động | Hẹn giờ \| Tự động hoá | Sheet tạo hẹn giờ · Tạo quy tắc · Lịch sử quy tắc |
| Trợ lý | Sheet Trợ lý | Thẻ xác nhận, đã làm, đã hẹn |
| Thông báo | Trung tâm thông báo | |
| Hồ sơ | Hồ sơ | Sửa hồ sơ · Đổi mật khẩu · Thành viên (mời, sửa role, xoá) · Lời mời · Thêm nhà · Giới thiệu |

---

## 7. WIREFRAME DẠNG CHỮ

### 7.1. Claim nhà (`homes/features/claim`)

```
┌ Thêm Smart Home ─────────────────────────┐
│ Nhập mã kích hoạt in trên hộp/tem        │
│ ( XXXX-XXXX-XXXX )                       │
│ [ Quét mã QR ]   (mobile_scanner)        │
│ [ Kích hoạt ]                            │
│ ⓘ Sai quá nhiều lần → "Thử lại sau N phút"│
└──────────────────────────────────────────┘
```

### 7.2. Provisioning Wi-Fi — **Chưa làm** (thiết kế giữ ở [WiFi Provisioning](../firmware/SMART_HOME_WIFI_PROVISIONING.md) §16)

```
Bước 1 Cắm Gateway → đèn chờ cấu hình   Bước 2 App tìm Gateway qua BLE/SoftAP
Bước 3 Chọn Wi-Fi nhà + nhập mật khẩu    Bước 4 Gateway kết nối, báo kết quả   Bước 5 Ghép Node (cửa sổ 60 s)
```

Hiện Wi-Fi và danh tính thiết bị nạp vào NVS bằng `nvs_dev.csv` khi nạp firmware, rồi đăng ký trên console (Đăng ký Gateway).

### 7.3. Trang chủ (`homes/features/home_dashboard`)

```
┌ Nhà của Nguyễn Hoàng Đạt ▾              (🔔) ┐
│ [Online 5/6] [Đang bật 2] [28.4 °C · 61 %]   │
│ ┌ Gợi ý: Bật đèn phòng khách lúc 19:05 ┐     │  ← SuggestionCard
│ │ [Tạo quy tắc] [Bỏ qua]                │     │
│ Điều khiển nhanh            [Tất cả thiết bị] │
│ [💡 Đèn ⏻] [🌀 Quạt ⏻] [❄ 24°C]               │
│ Camera                                        │
│ ┌ [ảnh mới nhất 4:3]  Camera · ● Online ┐    │  ← CameraCard
│ │ [▶ Xem trực tiếp]                     │    │
└──────────────────────────────────────────────┘
```

### 7.4. Chi tiết phòng (`homes/features/room_detail`)

```
‹ Phòng khách                         [✎]
28.4 °C · 61 %   (cảm biến của phòng)
Đèn ⏻ · Quạt ⏻ · Điều hoà 24 °C
```

### 7.5. Điều khiển theo loại (`devices/features/device_detail`)

| `appliance` | Điều khiển | Lệnh |
|---|---|---|
| `lamp`, `fan` | Công tắc | `turn_on` / `turn_off` |
| `ac` | BẬT/TẮT, −/+ 16–30 °C (gộp trong 600 ms thành 1 lệnh), đồng hồ tròn, lưới 16 ô mã IR, chế độ Học mã | `set_temp_<t>`, `learn_t<t>` / `learn_off` |
| `camera` (category) | Ảnh mới nhất 4:3 + dải thumbnail, "Xem trực tiếp" | — |
| cảm biến | Số đo + biểu đồ | — |

```
‹ Điều hòa phòng khách   ● Online
      ( 24 °C )   [−] [+]      [BẬT] [TẮT]
Mã IR: [TẮT✓][16][17]…[24✓]…[30]      [Học mã]
Hẹn giờ ▸   Số đo 7 ngày ▸
Offline → nút khoá, "Online lần cuối 10:42"
```

### 7.6. Thẻ gợi ý thói quen (`automation/ui/SuggestionCard`)

```
┌ ✨ Gợi ý ──────────────────────────────────────┐
│ Bạn thường bật Đèn phòng khách khoảng 19:05     │
│ (5 trong 7 ngày gần đây)                        │
│ [Tạo quy tắc]  [Bỏ qua]                         │
└─────────────────────────────────────────────────┘
```

### 7.7. Thành viên (`homes/features/members`)

```
Thành viên · Nhà của Nguyễn Hoàng Đạt               [+ Mời]
Đạt (bạn) · OWNER
Lan · CONTROLLER                    [Sửa] [Xoá]
Hoa · VIEWER                        [Sửa] [Xoá]
Minh · GUEST (đến 30/11) · Đèn phòng khách     (lời mời đang chờ)
Mời: email hoặc mã người dùng · role · GUEST: hạn ≤ 30 ngày + chọn thiết bị
```

### 7.8. Hẹn giờ (`automation/features/schedules`)

```
Tự động: [Hẹn giờ] [Tự động hoá]
[Sắp chạy] [Lịch sử]                                   [+]
21:30 hôm nay · Tắt Đèn phòng khách             [Huỷ]
22:00 · Tắt Quạt · (Trợ lý AI)                   [Huỷ]
Sheet: Thiết bị ▾ · Hành động · (Lúc HH:MM | Sau N phút) — giờ theo múi giờ NHÀ
```

### 7.9. Trợ lý AI (`ai/features/assistant`)

```
Giữ nút mic ≥ 0,3 s:      ┌ Đang nghe… 0:04 / 0:30 ┐   thả tay = gửi · kéo xa 80 dp rồi thả = huỷ
Sheet Trợ lý:
  "bật quạt và tắt đèn lúc 10 giờ tối"
  ✔ Đã thực hiện: Bật Quạt
  ⏰ Đã hẹn: 22:00 Tắt Đèn                [Huỷ]
  ? Cần xác nhận (4:52): ☑ Bật điều hoà   [Huỷ] [Xác nhận]
  (Gõ yêu cầu…)                       (🎤) [Gửi]
```

### 7.10. Camera trực tiếp (route `cameraLive`)

```
‹ Camera            ● Đang phát · 6 hình/giây
┌──────────────────────────────┐
│        (khung JPEG)          │   trạng thái: Đang kết nối / Đang phát / Đang nối lại / Camera không phản hồi
└──────────────────────────────┘
```

---

## 8. CÂY COMPONENT

```
main.dart → ProviderScope
└── SmartHomeApp (app/app.dart: MaterialApp, AppTheme.light, onGenerateRoute = router)
    └── AppRoot (app/app_root.dart)
        ├── SplashPage / LoginPage                       (auth)
        ├── OnboardingPage                               (homes) — chưa có nhà
        └── AppShellPage (app/shell)                     — có nhà; khởi động RealtimeController
            ├── IndexedStack
            │   ├── HomeDashboardPage                    (homes) → SuggestionCard (automation/ui), DeviceTile, CameraCard (devices/ui)
            │   ├── AutomationTabs: SchedulesPage | RulesPage   (automation)
            │   ├── NotificationCenterPage               (notifications)
            │   └── ProfilePage                          (auth)
            └── BottomNavBar + AssistantNavMic           (ai/ui/hold_to_talk_mic.dart)
Route có tên (router.dart) → DeviceListPage, DeviceDetailPage, CameraLivePage (devices) · RoomDetailPage, MembersPage,
                             MyInvitationsPage, ClaimPage (homes) · RegisterPage (auth)
```

---

## 9. DANH SÁCH TÍNH NĂNG

| Tính năng | FR (PRD) | Trạng thái | Ghi chú |
|---|---|---|---|
| Đăng nhập email / mã người dùng, đăng ký, đăng xuất | FR-1.x | **Có** | Refresh xoay vòng single-flight |
| Quên mật khẩu tự đặt lại | — | **Chưa** | Màn hướng dẫn |
| Mở khoá sinh trắc | — | **Chưa** | |
| Danh sách nhà, đổi nhà, tổng quan | FR-4.x | **Có** | |
| Phòng: xem, đổi tên | FR-4.x | **Có** | |
| Thiết bị: danh sách theo phòng, lọc, chi tiết, đổi tên | FR-5.x | **Có** | |
| Điều khiển lạc quan đèn/quạt/điều hoà, học mã IR | FR-5.3 | **Có** | |
| Biểu đồ số đo | FR-5.x | **Có** | Nhiệt độ/độ ẩm |
| Camera: ảnh chụp, xem trực tiếp | FR-5.8 | **Có** | |
| Hẹn giờ một lần | FR-5.10 | **Có** | |
| Tự động hoá (luật giờ/ngưỡng), lịch sử | FR-7.1–7.2 | **Có** | |
| Gợi ý thói quen (chấp nhận/bỏ qua) | FR-7.4–7.7 | **Có** | |
| Trợ lý AI giọng nói/chữ | FR-7.x | **Có** (chưa thử đầu-cuối) | |
| Thông báo trong app (realtime) | FR-8.x | **Có** | |
| Push khi app đóng | FR-8.x | **Chưa** | FCM/APNs |
| Thành viên, lời mời, GUEST có hạn + thiết bị | FR-6.x | **Có** | |
| Claim bằng mã / QR | FR-3.x | **Có** | |
| Provisioning Wi-Fi, ghép Node | FR-2.x | **Chưa** | §12 |
| Scene | — | **Chưa** | Backend chưa có |
| Dark mode, tablet | — | **Chưa** | |

---

## 10. LUỒNG API

### 10.1. Cấu hình (`--dart-define`)

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `API_BASE_URL` | `http://10.0.2.2:5000` (Android emulator) / `http://localhost:5000` | Origin backend, không kèm `/api`; REST = `<origin>/api/mobile` |
| `AGENT_BASE_URL` | `<API_BASE_URL>/api/agent` | Trợ lý (qua nginx; gọi thẳng `:5000` thì không có agent → báo "chưa sẵn sàng") |
| `API_CA_PEM_BASE64` | — | Base64 của `ca.crt` nội bộ khi nginx dùng cert do CA nội bộ cấp; thêm vào `SecurityContext` (vẫn kiểm chứng chỉ đầy đủ) |
| `USE_MOCK` | `false` | Chạy hoàn toàn trên backend giả |

Chạy qua nginx: `--dart-define=API_BASE_URL=https://<IP> --dart-define=API_CA_PEM_BASE64=<base64 ca.crt>` (nginx chỉ
HTTPS; cổng 80 chỉ chuyển hướng). Bản phát hành trên VPS + Let's Encrypt: chỉ cần `API_BASE_URL=https://user.<domain>`.

### 10.2. Endpoint app gọi

| Nhóm | Endpoint (`/api/mobile` trừ khi ghi khác) |
|---|---|
| Phiên | `POST /auth/register`, `/auth/login`, `/auth/refresh`, `/auth/logout`; `GET /auth/me` |
| Hồ sơ | `GET/PATCH /me/profile`, `POST /me/password` |
| Nhà, phòng | `GET /homes`, `GET /homes/:id/overview`, `PATCH /homes/:id`, `GET/PATCH /rooms/:id` |
| Thiết bị | `GET/PATCH /devices/:id`, `GET /devices/:id/telemetry`, `POST /devices/:id/commands` |
| Camera | `GET /devices/:id/snapshots`, `GET /snapshots/:id/image` (bytes + Bearer), WS `/api/mobile/cameras/:id/live` |
| Hẹn giờ | `GET/POST /homes/:id/schedules?scope=upcoming|history`, `POST /schedules/:id/cancel` |
| Tự động hoá | `GET/POST /homes/:id/automations`, `PATCH/DELETE /automations/:id`, `GET /automations/:id/history` |
| Gợi ý | `GET /homes/:id/suggestions`, `POST /suggestions/:id/accept|dismiss` |
| Thông báo | `GET /notifications`, `PATCH /notifications/read-all`, `PATCH /notifications/:id/read` |
| Thành viên | `GET /homes/:id/members`, `POST /homes/:id/members/invite`, `PATCH/DELETE /members/:id`, `POST /homes/:id/leave`, `GET /invitations`, `POST /invitations/:id/accept|decline` |
| Claim | `POST /claim` |
| Trợ lý | `POST <AGENT_BASE_URL>/homes/:id/voice?conversation_id=` (WAV), `POST <AGENT_BASE_URL>/homes/:id/messages`; `GET /agent/requests/:id`, `POST /agent/requests/:id/confirm|reject` |
| Realtime | WS `/api/mobile/ws` |

App **không bao giờ** gọi `/api/dashboard/**`, `/api/device/**` hay `/api/service/**`.

---

## 11. LUỒNG MQTT — VÌ SAO APP KHÔNG DÙNG MQTT

### 11.1. Câu hỏi

App có nên nối thẳng broker MQTT để nhận trạng thái nhanh hơn?

### 11.2. Quyết định: **không bao giờ** (bất biến 7)

| Lý do | Giải thích |
|---|---|
| Danh tính broker | Broker dùng mTLS, mỗi client một chứng chỉ (CN) + ACL; mỗi điện thoại phải giữ chứng chỉ/khoá riêng → khó cấp, khó thu hồi khi mất máy |
| Quyền theo nhà | RBAC 2 tầng (OWNER/CONTROLLER/VIEWER/GUEST + danh sách thiết bị GUEST, hạn GUEST) phải cưỡng chế ở **hai** nơi (backend và ACL broker) |
| Bề mặt tấn công | Mở broker ra Internet cho hàng nghìn điện thoại; hiện broker chỉ cần nhận gateway + backend |
| Lưu vết | Lệnh qua backend luôn ghi `device_commands`, `user_behavior_logs`, audit |

Thay vào đó: REST cho lệnh (backend chờ ack ≤ 5 s rồi trả kết quả) + WebSocket `/api/mobile/ws` cho sự kiện (backend lọc theo
nhà/thiết bị người dùng được phép). Cưỡng chế bằng luật **A6** của `tool/check_architecture.dart`.

### 11.3. Khi không có WebSocket

`realtime_source.dart` nối lại theo backoff 1, 2, 4, 8, 16, 30, 30… giây; trong lúc mất kết nối, `realtime_controller.dart`
**poll REST 15 s** (tổng quan nhà, thông báo); có lại kết nối thì dừng poll.

---

## 12. LUỒNG PROVISIONING WI-FI

**Chưa làm.** Hiện trạng thay thế:

1. Nạp firmware + NVS (`nvs_dev.csv`: Wi-Fi nhà, `device_id`, secret, chứng chỉ MQTT của gateway, LMK/secret node) bằng
   `idf.py` + `nvs_partition_gen` ([ESP_IDF_BUILD](../guides/ESP_IDF_BUILD.md), [LEN_SERVER](../guides/LEN_SERVER.md)).
2. Nhân viên đăng ký phần cứng cho tài khoản khách (Đăng ký Gateway trên console) → nhà có chủ.
3. Khách mở app thấy nhà; hoặc nhà KIT chưa claim → khách claim bằng mã/QR (§13).

Thiết kế đích (BLE/SoftAP provisioning, ghép Node qua ESP-NOW trong cửa sổ thời gian, không gửi mật khẩu Wi-Fi lên cloud):
[WiFi Provisioning](../firmware/SMART_HOME_WIFI_PROVISIONING.md) §8–§11, §16.

---

## 13. LUỒNG CLAIM NHÀ

```mermaid
sequenceDiagram
  actor K as Khách
  participant APP as App (homes/claim)
  participant BE as Backend /api/mobile/claim
  K->>APP: nhập mã hoặc quét QR (mobile_scanner)
  APP->>APP: chuẩn hoá mã (bỏ khoảng trắng/gạch, viết hoa)
  APP->>BE: POST /claim {code | qr_payload}
  BE->>BE: giới hạn sai → tìm theo hash → 1 transaction gán OWNER
  alt thành công
    BE-->>APP: 200 {home}
    APP->>APP: invalidate homesProvider → nhà mới thành nhà đang chọn → Shell
  else mã sai / đã dùng / hết hạn / quá số lần
    BE-->>APP: 404 / 409 / 410 / 429 {retry_after_seconds}
    APP->>K: câu tiếng Việt có hướng dẫn
  end
```

---

## 14. LUỒNG AI: GỢI Ý THÓI QUEN VÀ TRỢ LÝ

Nguyên tắc (bất biến 8): **AI không tự điều khiển khi lệnh chưa rõ**. App chỉ hiển thị và chuyển quyết định của người dùng;
backend + agent quyết định.

### 14.1. Gợi ý thói quen

```mermaid
sequenceDiagram
  participant JOB as Backend habitSuggestionJob (6 h)
  participant APP as App
  actor U as Người dùng
  JOB->>JOB: ≥ 5/7 ngày có thao tác ±15 phút cùng giờ → recommendation_history (pending)
  JOB-->>APP: thông báo SUGGESTION_NEW (WS)
  APP->>APP: SuggestionCard ở Trang chủ + tab Tự động hoá
  U->>APP: Tạo quy tắc / Bỏ qua
  APP->>JOB: POST /suggestions/:id/accept → backend tạo automation_rule (origin ai_suggested)
  APP->>JOB: POST /suggestions/:id/dismiss → user_feedback (rejected)
```

### 14.2. Trợ lý AI giữ-để-nói

```mermaid
sequenceDiagram
  actor U as Người dùng
  participant MIC as AssistantNavMic
  participant AG as Agent (qua nginx /api/agent)
  participant BE as Backend
  U->>MIC: giữ ≥ 300 ms (rung) → nói → thả
  MIC->>MIC: record PCM 16 kHz mono → WAV trong RAM (≤ 30 s, ≤ 1 MB); < 0,6 s thì bỏ
  MIC->>AG: POST /homes/:id/voice (Bearer)
  AG->>BE: /api/service/agent/... thay mặt người dùng
  BE-->>AG: executed / scheduled / pending / rejected
  AG-->>MIC: AgentReply
  MIC->>U: sheet: Đã thực hiện · Đã hẹn (Huỷ) · Cần xác nhận · chip hỏi lại
  U->>BE: POST /api/mobile/agent/requests/:id/confirm (request_hash + step_indexes)
```

- Agent trả 401 `SESSION_EXPIRED` → `ApiClient` refresh rồi gửi lại **đúng một lần**.
- Không lưu file âm thanh, không log nội dung; quyền micro chỉ xin khi bấm mic lần đầu (Android `RECORD_AUDIO`, iOS
  `NSMicrophoneUsageDescription`).
- Bearer chỉ gắn cho origin đã cấu hình (`trustedOrigins`) — không gửi token tới server lạ.

---

## 15. LUỒNG MẤT MẠNG

| Tình huống | Hành vi |
|---|---|
| WebSocket rớt | Nối lại backoff 1→30 s; poll REST 15 s trong lúc chờ |
| WS đóng mã 4401 (token hết hạn) | Refresh một lần rồi nối lại ngay |
| Lệnh điều khiển lỗi/hết giờ | Hoàn tác trạng thái lạc quan + thông báo tiếng Việt (`TIMEOUT`, `DEVICE_OFFLINE`…) |
| Thiết bị offline | Khoá nút, hiện "online lần cuối" |
| Mất mạng lúc mở app | Splash báo lỗi, nút Thử lại / Đăng xuất (không xoá phiên vì lỗi mạng) |
| Refresh bị từ chối | Xoá phiên → về Đăng nhập |
| **Chưa làm** | Hàng đợi lệnh offline, cache dữ liệu nhà khi mở app không mạng |

---

## 16. LUỒNG THÔNG BÁO

**Hiện tại:** backend ghi `notifications` + phát sự kiện `notification` → WS `/api/mobile/ws` (chỉ tới đúng `user_id`) →
`realtime_controller.dart` làm mới trung tâm thông báo và các danh sách liên quan (vd `SCHEDULE_*`, `AGENT_SCHEDULED` làm mới
hẹn giờ). Chỉ nhận khi app đang mở.

**Chưa làm — Push (FCM/APNs):**

```mermaid
sequenceDiagram
  participant BE as Backend notifications
  participant PUSH as FCM / APNs
  participant APP as App
  BE->>BE: notifyUser → notifications + notification_logs
  BE->>PUSH: gửi theo device token của user (bảng mới)
  PUSH-->>APP: thông báo hệ điều hành (kể cả khi app đóng)
  APP->>APP: chạm → deep link (§4.3) mở đúng màn
```

Cần: bảng token thiết bị đẩy theo user, đăng ký token khi đăng nhập/xoá khi đăng xuất, mức ưu tiên theo `severity`.

---

## 17. LUỒNG BẢO MẬT

| Lớp | Hiện thực | File |
|---|---|---|
| Lưu bí mật | Access + refresh token trong `flutter_secure_storage` (Keychain/Keystore); không log token/mật khẩu | `core/storage/session_storage.dart` |
| Phiên | Access 15 phút; refresh 30 ngày **xoay vòng**, lưu token mới ngay khi nhận; **single-flight** (`_refreshing` dùng chung một Future; `staleAccessToken` tránh refresh thừa) — vì backend thu hồi cả họ khi thấy token cũ bị dùng lại | `core/network/api_client.dart` |
| Gắn Bearer | Chỉ cho `/api/mobile` và origin trong `trustedOrigins` (agent); URL lạ → ném lỗi | `api_client.dart` |
| TLS | Không có chỗ bỏ kiểm chứng chỉ (bất biến 3); CA nội bộ qua `API_CA_PEM_BASE64` → thêm vào `SecurityContext.defaultContext` | `core/config/trusted_ca_io.dart` |
| WebSocket | Token trong **khung đầu tiên** `{"type":"auth"}`, không trong URL (URL hay bị proxy ghi log) | `core/realtime/realtime_source.dart`, `camera_live_ws_source.dart` |
| Ảnh camera | Tải bằng `getBytes` có Bearer (không `Image.network` không header) | `devices/data` |
| Quyền | UI ẩn/khoá theo role trong nhà; backend trả 403/404 là nguồn sự thật | `homes/application` |
| Không MQTT | Luật A6 | `tool/check_architecture.dart` |
| Lỗi | `userMessageFor` → câu tiếng Việt, không mã thô | `core/network/error_messages.dart` |
| **Chưa làm** | Bản release chỉ nhận `https://` (V-15 — mặc định dev là `http://10.0.2.2:5000`); pinning chỉ tin CA nội bộ; mở khoá sinh trắc; phát hiện root/jailbreak | |

---

## 18. LỘ TRÌNH

| Phiên bản | Nội dung | Trạng thái |
|---|---|---|
| **V0** | UI mockup tĩnh, mock auth | Đã thay thế |
| **V1 — Nền tảng thật** | Module → feature, Riverpod, Auth thật (JWT + refresh xoay vòng), Claim nhà | **Xong** (2026-11-01 → 11-15); `go_router`, sinh trắc, provisioning Wi-Fi **chưa** |
| **V2 — Điều khiển thật** | Phòng/thiết bị thật, điều khiển theo loại, realtime WebSocket, xử lý mất mạng | **Xong** (chưa thử với phần cứng qua app) |
| **V3 — Automation** | Luật, hẹn giờ một lần, thành viên/lời mời/GUEST | **Xong**; scene **chưa** |
| **V4 — Camera & thông báo** | Ảnh chụp, xem trực tiếp, thông báo trong app | **Xong**; push FCM + deep link **chưa** |
| **V5 — AI** | Thẻ gợi ý, Trợ lý giữ-để-nói | **Xong** (chưa chạy với OpenAI thật từ app) |
| **V6 — Hoàn thiện** | Dark mode, tablet, HTTPS bắt buộc ở release, pinning, đa ngôn ngữ | Chưa |

**Việc kế tiếp theo thứ tự** (từ `mobile/TIEP_TUC.md`; **trước hết** xem "Lệch với backend/web (2026-12-04)" bên dưới): (1) chạy trên máy ảo Android với Docker qua nginx HTTPS + phần cứng
thật; (2) kiểm camera trực tiếp, điều hoà/học mã IR, hẹn giờ "Sau 1 phút", Trợ lý với OpenAI thật; (3) build release ép
HTTPS; (4) FCM + deep link; (5) dark mode, thống nhất màu thương hiệu với web.

**Lệch với backend/web (2026-12-04).** Backend/web đổi sang 2 role trong nhà (OWNER/MEMBER) ngày 2026-12-04; mobile chưa theo (chưa sửa code `mobile/`; mô tả hiện trạng ở các mục trên vẫn là mô hình 4 role cũ OWNER/CONTROLLER/VIEWER/GUEST): `HomeRole.fromApi("MEMBER")` rơi về guest nên ẩn điều khiển, màn mời còn gửi role CONTROLLER/VIEWER/GUEST → 400, sửa thành viên gọi `PATCH /members/:id` đã bỏ → 404. Chế độ mock không ảnh hưởng. Cần làm trước khi chạy app với backend thật.

