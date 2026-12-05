# App Mobile (Flutter) — giải thích code chi tiết

> `mobile/` — Flutter (Dart), Riverpod 3 (quản lý state + dependency injection), `http`, `flutter_secure_storage`,
> `web_socket_channel`, `mobile_scanner` (quét QR), `record` (ghi âm). README (bảng module, route, quy ước):
> [`mobile/README.md`](../../mobile/README.md).
>
> **Trạng thái**: 229 test chạy trên backend giả trong bộ nhớ; **chưa chạy trên điện thoại thật, backend thật, OpenAI thật
> hay phần cứng thật**.

Mục lục:
[1. App làm gì](#1-app-làm-gì) ·
[2. Thư mục](#2-cấu-trúc-thư-mục) ·
[3. Riverpod](#3-riverpod-trong-5-phút) ·
[4. Mạng](#4-mạng-api-client-token-và-xử-lý-lỗi) ·
[5. Remote/Mock](#5-repository-thật-và-giả) ·
[6. Luồng màn hình](#6-luồng-màn-hình-và-điều-hướng) ·
[7. Realtime](#7-realtime-qua-websocket) ·
[8. Điều khiển](#8-điều-khiển-thiết-bị) ·
[9. Camera](#9-camera-ảnh-chụp-và-xem-trực-tiếp) ·
[10. Trợ lý AI](#10-trợ-lý-ai-giữ-để-nói) ·
[11. Luật kiến trúc](#11-luật-kiến-trúc) ·
[12. Chạy, test, build](#12-chạy-test-build) ·
[13. Hỏi–đáp](#13-câu-hỏi-dễ-gặp)

---

## 1. App làm gì

App dành cho khách hàng (role `USER`), tương đương cổng web khách hàng:

- đăng nhập bằng email hoặc mã người dùng (`ten#1234`), đăng ký, màn Quên mật khẩu (chưa tự đặt lại được);
- chọn nhà, xem Trang chủ (điều khiển nhanh + mục Camera), trang Thiết bị (nhóm theo phòng, lọc), chi tiết phòng;
- điều khiển đèn/quạt, điều hoà 16–30 °C + học mã IR;
- hẹn giờ một lần, quy tắc tự động hoá, gợi ý thói quen;
- camera: ảnh chụp mới nhất, xem trực tiếp;
- Trợ lý AI (nút mic giữa thanh điều hướng);
- thông báo, thành viên + lời mời, kích hoạt nhà bằng mã hoặc QR, hồ sơ, đổi mật khẩu.

App gọi backend qua `/api/mobile/**` (Bearer), WebSocket `/api/mobile/ws` (realtime) và `/api/mobile/cameras/:id/live`
(camera), Trợ lý qua `/api/agent/**`. **Không có MQTT** — luật A6 của script kiểm kiến trúc cấm mọi package MQTT (bất biến 7).
Lý do: app nối thẳng broker thì mỗi điện thoại phải giữ chứng chỉ/quyền broker, và quyền theo nhà/vai trò sẽ phải cưỡng
chế ở hai nơi.

## 2. Cấu trúc thư mục

```
lib/
├── main.dart                     runApp(ProviderScope(child: SmartHomeApp()))
├── app/                          composition root — nơi DUY NHẤT biết trang của mọi module
│   ├── app.dart                  MaterialApp: theme, home = AppRoot, onGenerateRoute = router
│   ├── router.dart               ghép route có tên của các module
│   ├── app_root.dart             quyết định hiện gì: splash → đăng nhập → onboarding (chưa có nhà) → shell
│   ├── shell/                    app_shell_page (4 tab + nút mic giữa), bottom_nav_bar, shell_providers
│   └── realtime_controller.dart  nhận sự kiện WebSocket → đổ vào notifier các module; WS rớt → poll 15 s
├── core/                         không phụ thuộc module
│   ├── config/                   AppConfig (--dart-define), trusted_ca_io.dart (tin CA nội bộ)
│   ├── network/                  api_client.dart, api_exception.dart, error_messages.dart, network_providers.dart
│   ├── realtime/                 realtime_source.dart (WebSocket + backoff)
│   ├── storage/                  session_storage.dart (flutter_secure_storage)
│   ├── navigation/               app_routes.dart (tên route + tham số + AppNavigation)
│   ├── theme/, widgets/          giao diện chung (app_feedback…)
│   └── utils/                    home_time.dart (giờ theo múi giờ NHÀ), png_encoder.dart (ảnh camera giả)
├── mock/                         mock_backend.dart (backend giả trong RAM), mock_providers.dart, mock_realtime_source.dart
└── modules/                      7 module
    ├── auth/          features: splash, login, register, profile
    ├── homes/         features: onboarding, home_dashboard, room_detail, members, my_invitations, claim
    ├── devices/       features: device_list, device_detail  (+ camera, telemetry, điều khiển)
    ├── automation/    features: rules, schedules
    ├── notifications/ features: notification_center
    ├── ai/            features: assistant
    └── realtime/      (không có màn hình) nguồn WS + kiểu sự kiện
```

Một module:

```
modules/devices/
├── devices.dart              barrel — cửa ra DUY NHẤT cho module khác (export domain/, application/, ui/, mapper)
├── devices_module.dart       trang mà app/ nhúng + devicesRoute(settings) — chỉ app/ import
├── domain/                   entity (Device, CameraSnapshot…), interface DeviceRepository, logic thuần (ac_codes…)
├── data/                     device_mapper.dart (JSON ↔ entity), device_remote_repository.dart, device_mock_repository.dart,
│                             camera_live_ws_source.dart, camera_live_mock_source.dart
├── application/              device_providers.dart, device_control_providers.dart, camera_live_providers.dart
├── ui/                       widget dùng ở ≥ 2 nơi: DeviceTile, DeviceRow, CameraCard, DeviceListView
└── features/
    ├── device_list/          trang "Thiết bị"
    └── device_detail/        trang chi tiết (điều khiển theo loại, biểu đồ, hẹn giờ, camera)
```

Chia giống backend và web (cùng tên module) — hiểu `devices` ở backend là biết `devices` ở mobile làm gì.

## 3. Riverpod trong 5 phút

Riverpod là thư viện quản lý **state** và **phụ thuộc**. Ba khái niệm dùng trong dự án:

| Khái niệm | Ví dụ trong code | Ý nghĩa |
|---|---|---|
| `Provider` | `deviceRepositoryProvider` | "Cho tôi một đối tượng" — tạo một lần, ai cần thì `ref.watch` |
| `Notifier` / `AsyncNotifier` | `PendingCommandsNotifier`, `homesProvider` | Giữ state có thể đổi; màn hình `watch` để tự vẽ lại |
| `.family` / `.autoDispose` | provider theo `deviceId`, tự huỷ khi rời màn | State theo tham số; giải phóng khi không ai dùng |

Màn hình chỉ `ref.watch(...)` để đọc và `ref.read(...notifier).doSomething()` để hành động — không tự gọi HTTP. Test thay
bất kỳ provider nào bằng bản giả qua `ProviderScope(overrides: [...])`.

## 4. Mạng: API client, token và xử lý lỗi

`core/network/api_client.dart`:

- Gắn `Authorization: Bearer <access token>` vào mọi request (trừ `/auth/login|register|refresh|logout`).
- Gặp 401 với mã `NO_TOKEN` / `INVALID_TOKEN` / `TOKEN_EXPIRED` (agent trả `SESSION_EXPIRED`) → **refresh đúng một lần**
  rồi gửi lại request:

  ```dart
  Future<bool>? _refreshing;
  Future<bool> refreshSession({String? staleAccessToken}) async {
    ...
    final inFlight = _refreshing;
    if (inFlight != null) return inFlight;                 // đang có lần refresh khác → dùng chung kết quả
    final future = _doRefresh(tokens.refreshToken).whenComplete(() => _refreshing = null);
    _refreshing = future;
    return future;
  }
  ```

  **Single-flight** là bắt buộc: backend xoay vòng refresh token và coi việc dùng lại token cũ là dấu hiệu bị đánh cắp
  ([BACKEND.md §6.4](BACKEND.md#64-refresh-token-xoay-vòng-mobile)). Nếu 5 request cùng 401 mà mỗi cái tự refresh, 4 cái sau
  dùng token đã bị thay → backend thu hồi cả phiên. `staleAccessToken` giúp request đến muộn biết token đã được làm mới,
  không refresh thêm.
- Luôn lưu refresh token **mới** ngay khi nhận (token cũ đã bị thu hồi).
- Refresh bị từ chối → xoá phiên, gọi `onSessionExpired` → `AppRoot` về màn đăng nhập.
- **Chỉ gắn Bearer cho origin đã cấu hình**: lời gọi URL tuyệt đối (agent) phải thuộc `trustedOrigins`, không thì ném lỗi —
  không bao giờ gửi token tới server lạ.
- Token lưu trong `flutter_secure_storage` (Keychain trên iOS, Keystore trên Android); không log token/mật khẩu.
- Lỗi thành `ApiException(code)`; `userMessageFor(...)` (`error_messages.dart`) đổi thành câu tiếng Việt có hướng dẫn.

**Tin CA nội bộ** (`core/config/trusted_ca_io.dart`): khi nginx dùng chứng chỉ do CA nội bộ cấp, build app với
`--dart-define=API_CA_PEM_BASE64=<base64 của ca.crt>`; code thêm CA đó vào `SecurityContext.defaultContext` — vẫn kiểm
chứng chỉ đầy đủ, chỉ là tin thêm một CA. Không có chỗ nào bỏ kiểm chứng TLS (bất biến 3). Với chứng chỉ Let's Encrypt
thì không cần tham số này.

## 5. Repository thật và giả

```dart
final deviceRepositoryProvider = Provider<DeviceRepository>((ref) {
  final config = ref.watch(appConfigProvider);
  if (config.useMock) {
    return MockDeviceRepository(ref.watch(mockBackendProvider));
  }
  return RemoteDeviceRepository(ref.watch(apiClientProvider));
});
```

- `domain/device_repository.dart` là **interface**; `data/` có hai cài đặt.
- `--dart-define=USE_MOCK=true` → toàn app chạy trên `mock/mock_backend.dart`: dữ liệu giả của `user01@smarthome.local`
  giống nhà demo trên web ("Nhà của Nguyễn Hoàng Đạt": Gateway, phòng "Phòng khách" có cảm biến/đèn/quạt/điều hoà,
  phòng "Camera"), thành viên Lan/Hoa, lời mời GUEST, quy tắc, gợi ý, thông báo, hẹn giờ mẫu; camera giả có 5 ảnh và xem
  trực tiếp mô phỏng ~5 hình/giây (ảnh vẽ bằng Dart thuần rồi mã hoá PNG nên chạy được trong widget test).
- `*_mapper.dart` đổi JSON của backend ↔ entity; `test/contract_mapping_test.dart` kiểm mapper khớp hợp đồng API.
- Quy ước: feature mới **luôn kèm mock** để app chạy được khi không có backend.

## 6. Luồng màn hình và điều hướng

`app/app_root.dart`:

```dart
switch (auth.status) {
  case AuthStatus.checking:        return const SplashPage();          // đọc phiên đã lưu, thử refresh
  case AuthStatus.failed:          return SplashPage(message: ..., onRetry: ..., onSignOut: ...);
  case AuthStatus.unauthenticated: return const LoginPage();
  case AuthStatus.authenticated:   // chưa có nhà → Onboarding (kích hoạt nhà / lời mời); có nhà → AppShellPage
}
```

Phiên kết thúc thì đóng mọi màn đã mở (`popUntil(first)`), không để lại màn dữ liệu cũ.

**Shell** (`app/shell/`): 4 tab đáy — Trang chủ · Tự động (tab con "Hẹn giờ | Tự động hoá") · Thông báo · Hồ sơ — và **nút mic
Trợ lý** nằm giữa thanh (mép thanh nhô cong ôm nút).

**Điều hướng giữa module**: module không import trang của module khác. Màn mở từ nơi khác dùng **route có tên** khai ở
`core/navigation/app_routes.dart` (VD `AppRoutes.deviceDetail` với tham số `({int homeId, int deviceId})`); `app/router.dart`
chuyển tên route tới hàm `<m>Route(settings)` của module chủ. Route có tên: `register`, `claim`, `myInvitations`, `members`,
`roomDetail`, `deviceDetail`, `cameraLive`, `deviceList`.

## 7. Realtime qua WebSocket

`core/realtime/realtime_source.dart`:

1. Mở `wss://<host>/api/mobile/ws`, gửi khung đầu tiên `{"type":"auth","token":"<access token>"}` (token không nằm trong URL).
2. Nhận `auth_ok` → trạng thái `connected`; các khung sau là sự kiện (`device_state`, `telemetry`, `notification`,
   `camera_snapshot`, `home_changed`).
3. Đóng với mã **4401** (token hết hạn) → refresh một lần rồi nối lại ngay.
4. Rớt vì lý do khác → nối lại sau `backoffDelay(attempt)` = 1, 2, 4, 8, 16, 30, 30… giây.

`app/realtime_controller.dart` là **chỗ duy nhất** nhận sự kiện:

```dart
class RealtimeController extends Notifier<RealtimeStatus> {
  static const pollInterval = Duration(seconds: 15);
  @override
  RealtimeStatus build() {
    // chỉ chạy khi đã đăng nhập VÀ có ít nhất một nhà
    final source = ref.watch(realtimeSourceProvider);
    _messages = source.messages.listen(_onMessage);   // sự kiện → applyDeviceState/applyTelemetry/invalidate của module
    _statuses = source.statuses.listen(_onStatus);    // mất kết nối → poll REST 15 s; có lại → dừng poll
    ...
  }
}
```

Vì một sự kiện có thể cần cập nhật nhiều module (VD thông báo `SCHEDULE_DONE` làm mới cả danh sách thông báo lẫn danh
sách hẹn giờ), nó nằm ở composition root thay vì trong một module.

## 8. Điều khiển thiết bị

- **Lạc quan có hoàn tác**: chạm công tắc → `PendingCommandsNotifier.begin(id)` (ô hiện vòng quay, bỏ qua chạm tiếp) →
  gọi `POST /api/mobile/devices/:id/commands` → ack thì cập nhật, lỗi/hết giờ thì hoàn tác + thông báo lỗi tiếng Việt.
- **Theo loại đồ vật** lấy từ trường `appliance` của backend (không đoán theo tên): đèn/quạt bật-tắt; điều hoà −/+
  16–30 °C (`SetpointDraftsNotifier` giữ giá trị đang chỉnh, gửi **một** `set_temp` sau 600 ms yên lặng) + lưới 16 ô
  mã IR + chế độ Học mã (`learn_code`).
- Thiết bị offline → khoá nút, hiện "online lần cuối".
- Mục **Hẹn giờ** ở chi tiết thiết bị: sheet tạo lịch "Lúc HH:MM" hoặc "Sau N phút"; giờ hiển thị theo **múi giờ của nhà**
  (`core/utils/home_time.dart`), không theo điện thoại.

## 9. Camera: ảnh chụp và xem trực tiếp

- **Ảnh chụp**: `ApiClient.getBytes` tải ảnh có kèm Bearer (không dùng `Image.network` vì cần header); làm mới khi nhận
  sự kiện `camera_snapshot`.
- **Xem trực tiếp**: `data/camera_live_ws_source.dart` mở `/api/mobile/cameras/:id/live`, khung đầu tiên `auth` mang access
  token, nhận khung JPEG nhị phân và hiển thị. Hết hạn token → refresh rồi nối lại. `USE_MOCK` dùng
  `camera_live_mock_source.dart`.
- Trang chủ có mục **Camera**: mỗi camera một `CameraCard` (ảnh mới nhất 4:3, online/offline, nút "Xem trực tiếp" mở trang
  camera và tự phát).

## 10. Trợ lý AI giữ-để-nói

Module `ai`, feature `assistant`:

- **Nút mic giữa thanh điều hướng** (`AssistantNavMic`): chạm nhanh → mở sheet Trợ lý của nhà đang chọn; **giữ ≥ 300 ms** →
  rung nhẹ, hiện "Đang nghe… 0:04 / 0:30", **thả tay để gửi**; kéo ngón tay xa ≥ 80 dp rồi thả → huỷ; ghi < 0,6 s thì bỏ;
  tự gửi ở 30 s.
- Ghi âm bằng `record`: PCM 16 kHz mono → đóng gói **WAV trong RAM** (≤ 30 s, ≤ 1 MB), không ghi file, không log nội dung.
- Gửi `POST <AGENT_BASE_URL>/homes/:id/voice` (mặc định `<API_BASE_URL>/api/agent`) với Bearer, hoặc `…/messages` khi gõ chữ.
- Hiển thị theo `AgentReply`: đã thực hiện / đã hẹn (huỷ được) / cần xác nhận (chọn bước, xác nhận qua
  `/api/mobile/agent/requests/:id/confirm|reject`) / chip hỏi lại / bị bỏ qua.
- Gọi thẳng backend `:5000` (không qua nginx) thì không có `/api/agent` → app báo Trợ lý chưa sẵn sàng.

Quyền hệ điều hành: Android `RECORD_AUDIO`, `CAMERA`; iOS `NSMicrophoneUsageDescription`, `NSCameraUsageDescription`. App
chỉ xin quyền lần đầu bấm mic / mở quét QR.

## 11. Luật kiến trúc

`dart run tool/check_architecture.dart`:

| Mã | Luật |
|---|---|
| A1 | Tầng: `core/` → core · `mock/` → core, mock, barrel module · `modules/` → core, mock (chỉ từ `data/`, `application/`), module khác qua barrel · `app/` → core, app, barrel + `<m>_module.dart` |
| A2 | Module khác chỉ qua `modules/<m>/<m>.dart`; `<m>_module.dart` chỉ `app/` được import |
| A3 | Trong module: `domain/` → domain · `data/` → domain, data · `application/` → domain, data, application · `ui/` → domain, application, ui · `features/<f>` → domain, application, ui, chính nó. Barrel không công khai repository |
| A4 | Feature không import feature khác; màn mở từ nhiều nơi → route có tên |
| A5 | Trong `lib/` dùng import tương đối |
| A6 | Không package MQTT |

## 12. Chạy, test, build

```bash
cd mobile
flutter pub get
flutter analyze
dart run tool/check_architecture.dart
flutter test                                              # 229 test
flutter run --dart-define=USE_MOCK=true                   # không cần backend
flutter run --dart-define=API_BASE_URL=https://<IP> \
            --dart-define=API_CA_PEM_BASE64=<base64 ca.crt>      # backend thật qua nginx (CA nội bộ)
flutter build apk --release --dart-define=API_BASE_URL=https://user.<domain>   # bản cài, VPS + Let's Encrypt
```

Biến `--dart-define`: `USE_MOCK`, `API_BASE_URL` (origin, không kèm `/api`), `AGENT_BASE_URL` (mặc định suy từ
`API_BASE_URL`), `API_CA_PEM_BASE64`.

Nhóm test (`test/`): API client + refresh (`api_client_test.dart`, `api_client_agent_test.dart`), mapper khớp hợp đồng
(`contract_mapping_test.dart`), điều khiển (`device_control_test.dart`), realtime (`realtime_source_test.dart`,
`overview_notifier_test.dart`), camera (`camera_live_source_test.dart`, `camera_snapshot_test.dart`), Trợ lý
(`assistant_test.dart`, `assistant_widget_test.dart`), hẹn giờ (`schedule_logic_test.dart`, `schedule_screens_test.dart`),
giờ theo nhà (`home_time_test.dart`), mã claim, câu lỗi, mô tả quy tắc, widget toàn app.

**Chưa có**: chạy trên máy thật; push notification khi app đóng (FCM/APNs); tự đặt lại mật khẩu; `go_router` (đang dùng
`Navigator` + route có tên).

**Lệch với backend/web (2026-12-04).** Backend/web đổi sang 2 role trong nhà (OWNER/MEMBER) ngày 2026-12-04; mobile chưa theo (chưa sửa code `mobile/`; các mục trên vẫn mô tả mô hình 4 role cũ): `HomeRole.fromApi("MEMBER")` rơi về guest nên ẩn điều khiển, màn mời còn gửi role CONTROLLER/VIEWER/GUEST → 400, sửa thành viên gọi `PATCH /members/:id` đã bỏ → 404. Chế độ mock không ảnh hưởng.

## 13. Câu hỏi dễ gặp

| Câu hỏi | Trả lời |
|---|---|
| Sao app không nối MQTT cho nhanh? | Mỗi điện thoại phải giữ quyền broker, khó thu hồi; quyền theo nhà phải kiểm hai nơi. Qua backend thì một chỗ kiểm |
| Token lưu ở đâu? | `flutter_secure_storage` — Keychain/Keystore của hệ điều hành |
| Mất mạng thì sao? | WebSocket tự nối lại với backoff; trong lúc mất, poll REST 15 s; lệnh lỗi thì hoàn tác |
| Làm sao test khi chưa có backend? | `USE_MOCK=true` + 229 test chạy trên backend giả |
| Điện thoại bị đánh cắp refresh token? | Backend xoay vòng; bên nào dùng token cũ thì cả phiên bị thu hồi; đổi mật khẩu thu hồi mọi phiên |
