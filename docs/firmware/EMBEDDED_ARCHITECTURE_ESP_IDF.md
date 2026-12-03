
# EMBEDDED_ARCHITECTURE_ESP_IDF.md — Kiến trúc Firmware (ESP-IDF 5.4)

> **Phạm vi.** Firmware **đang có** cho 3 board — Gateway (Waveshare ESP32-S3-Touch-LCD-4.3B-BOX), Node phòng khách
> (ESP32-S3), Camera cửa (ESP32-CAM) — và thư viện chung `firmware/common` (đọc lại `components/*`, `Kconfig.projbuild`,
> `partitions_*.csv`, `sdkconfig.defaults`, `idf_component.yml` ngày 2026-11-24). Phần **chưa làm** ghi rõ tại chỗ, gom ở §21.
>
> **Trạng thái kiểm chứng.** Đã chạy trên board (trước 2026-11-16): Node → Gateway số đo 10 s, điều hoà IR, Camera → Gateway
> (ảnh + xem trực tiếp trên LCD), Gateway → Server. Bản **chữ ký v2 + bộ đếm** (2026-11-16) và đảo chân LCD (2026-11-20):
> `idf.py build` đạt cả 3 project, **chưa nạp lại lên board**. Không có job CI cho firmware.
>
> **Đọc kèm.** Phần cứng + giao thức từng chặng: [IoT Node Network](IOT_NODE_NETWORK.md) · provisioning/ghép nối đích:
> [WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md) · hardening production: [Production Hardening](PRODUCTION_HARDENING.md)
> · giải thích code từng đoạn: [docs/code/FIRMWARE.md](../code/FIRMWARE.md) · build/nạp: [ESP_IDF_BUILD](../guides/ESP_IDF_BUILD.md),
> [NAP_CAMERA_GATEWAY](../guides/NAP_CAMERA_GATEWAY.md), [LEN_SERVER](../guides/LEN_SERVER.md) · màn hình:
> [MAN_HINH_GATEWAY](../guides/MAN_HINH_GATEWAY.md), [MAN_HINH_NODE](../guides/MAN_HINH_NODE.md) · hợp đồng MQTT/HTTP:
> [API_DESIGN](../API_DESIGN.md) §8–§11.
>
> **Lịch sử.** Bản 2026-10 review firmware PlatformIO/Arduino (`gateway-node`, `sensor-node`: super-loop, Wi-Fi + secret
> hard-code, MQTT không TLS, Node nối thẳng Wi-Fi) và thiết kế chuyển sang ESP-IDF. Firmware Arduino đã gỡ; 3 project ESP-IDF
> hiện tại viết mới từ 2026-11. Bảng §1.10 đối chiếu 12 vấn đề cũ.

---

## MỤC LỤC

1. [Hiện trạng firmware](#1-hiện-trạng-firmware)
2. [Từ PlatformIO sang ESP-IDF](#2-từ-platformio-sang-esp-idf)
3. [ESP-IDF dùng vào việc gì](#3-esp-idf-dùng-vào-việc-gì)
4. [Kiến trúc firmware](#4-kiến-trúc-firmware)
5. [Cấu trúc project](#5-cấu-trúc-project)
6. [Sơ đồ component](#6-sơ-đồ-component)
7. [Kiến trúc tầng](#7-kiến-trúc-tầng)
8. [Task](#8-task)
9. [Luồng sự kiện](#9-luồng-sự-kiện)
10. [Gateway](#10-gateway)
11. [Node và Camera](#11-node-và-camera)
12. [Provisioning](#12-provisioning)
13. [Ghép nối](#13-ghép-nối)
14. [OTA](#14-ota)
15. [Phân vùng flash](#15-phân-vùng-flash)
16. [NVS](#16-nvs)
17. [Log](#17-log)
18. [Dữ liệu cho AI](#18-dữ-liệu-cho-ai)
19. [Bảo mật](#19-bảo-mật)
20. [Chẩn đoán](#20-chẩn-đoán)
21. [Lộ trình](#21-lộ-trình)
22. [Quy tắc viết firmware](#22-quy-tắc-viết-firmware)

---

## 1. HIỆN TRẠNG FIRMWARE

### 1.1. Ba project + thư viện chung

| Project | Thư mục | Target | Phần cứng | Vai trò |
|---|---|---|---|---|
| **Gateway** | `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting/` (tên theo ví dụ Waveshare; `01_…07_` là ví dụ của hãng) | `esp32s3` | ESP32-S3 N16R8 (flash 16 MB, PSRAM 8 MB octal), LCD RGB 800×480 + cảm ứng GT911, RTC PCF85063 | Thiết bị **duy nhất ra Internet**: gom số đo, chuyển lệnh, nhận ảnh camera, hiển thị 3 trang |
| **Node phòng khách** | `firmware/esp32_s3_firmware_node/` | `esp32s3` | ESP32-S3 (16 MB, PSRAM octal), SHT31, TFT 3.5" ILI9488 + XPT2046, relay HF46F (đèn/quạt), 28BYJ-48 + ULN2003 (rèm), IR TX 940 nm + VS1838B (điều hoà), WS2812, loa MAX98357A (bật), mic INMP441 (chưa gắn, tắt) | Đo, điều khiển tải, màn hình cảm ứng; chỉ nói ESP-NOW với Gateway |
| **Camera cửa** | `firmware/esp32_cam/` | `esp32` | ESP32-CAM AI-Thinker (OV2640, PSRAM 4 MB, flash 4 MB), PIR GPIO13, flash LED GPIO4 | Phát hiện chuyển động, chụp ảnh, phát MJPEG cho Gateway |
| **Thư viện chung** | `firmware/common/{security_manager, espnow_proto}` | — | — | Chữ ký HMAC v2, bộ đếm chống phát lại, khung ESP-NOW; mỗi project kéo vào bằng `EXTRA_COMPONENT_DIRS` |

### 1.2. Thư viện / phụ thuộc

| Phụ thuộc | Project | Nguồn | Ghi chú |
|---|---|---|---|
| ESP-IDF **5.4** (Node đã thử 5.4.4) | cả 3 | toolchain | Không dùng PlatformIO/Arduino |
| LVGL **8.4.0** | Gateway, Node | Component Manager (`lvgl/lvgl` `>8.3.9,<9` / `~8.4.0`), có bản vendored `components/lvgl__lvgl` | Font Montserrat + font tiếng Việt |
| `esp_lcd_touch` 1.1.2, `esp_lcd_touch_gt911` 1.1.1 | Gateway | vendored từ esp-bsp | Code Waveshare giữ nguyên |
| `espressif/esp_new_jpeg` ^1.0.2 | Gateway (ui) | Component Manager | Giải nén JPEG tối ưu S3 + thu nhỏ một lần |
| `espressif/esp32-camera` ^2.0.0 | Camera | Component Manager | OV2640 |
| `mqtt` (esp-mqtt), `esp_http_client`, `esp_http_server`, `tcp_transport` (WebSocket TLS), `mbedtls`, `json` (cJSON), `nvs_flash`, `esp_wifi` (gồm ESP-NOW), `esp_timer`, `app_update` | theo project | ESP-IDF | Không có thư viện Arduino nào |

### 1.3. Mô hình thực thi

FreeRTOS **nhiều task có tên, ghim nhân** (§8). Callback từ tầng services chỉ **đẩy sự kiện vào hàng đợi**; một task ứng dụng
xử lý tuần tự (Gateway `gw_app`), việc chậm (HTTPS) sang task riêng (`gw_uplink`). Không còn super-loop.

### 1.4. Driver

| Board | Driver (tầng `drivers/`) |
|---|---|
| Gateway | LCD RGB + LVGL port + GT911 (Waveshare), I2C (driver cũ `driver/i2c.h` theo code hãng), RTC PCF85063 (`gw_rtc`) |
| Node | `drv_sht3x` (+ `drv_aht20`, `drv_bh1750` viết sẵn), `drv_ili9488` + `drv_display` (LVGL), `drv_xpt2046`, `drv_relay`, `drv_stepper` (nửa bước, `esp_timer`), `drv_ir_rx` (RMT + DMA), `drv_ir_tx` (sóng mang 38 kHz), `drv_ir_nec`, `drv_ws2812` (RMT), `drv_mic`, `drv_speaker` (I2S), `drv_bus` |
| Camera | `cam_camera` (OV2640 SVGA, JPEG q=12, 3 frame buffer PSRAM, `GRAB_LATEST`), `cam_pir`, `cam_led` (LEDC PWM) |

### 1.5. Giao tiếp

| Chặng | Hiện thực |
|---|---|
| Node ↔ Gateway | **ESP-NOW** mã hoá CCMP bằng LMK riêng mỗi node (peer `encrypt = true`), khung `espnow_proto` ≤ 250 byte |
| Camera ↔ Gateway | ESP-NOW (sự kiện, lệnh, đồng bộ giờ) + Wi-Fi **Local AP WPA2** do Gateway phát (ảnh `POST /local/camera/snapshot`, luồng `GET /stream`) |
| Gateway → Server | MQTT **mTLS** 8883 (`esp-mqtt`, CA nhúng, cert client CN = `gateway_id` từ NVS); HTTPS 443 (ảnh, số đo dự phòng); WSS 443 (khung camera trực tiếp) |
| Wi-Fi Gateway | AP+STA: STA vào router nhà, AP riêng cho camera (mật khẩu tự sinh nếu NVS chưa có) |
| Giờ | Gateway: RTC → SNTP → ghi lại RTC; Node/Camera: `TIME_SYNC` từ Gateway qua ESP-NOW |
| BLE | Không dùng (chưa có provisioning BLE) |

### 1.6. MQTT

Một client `esp-mqtt` (keepalive 30 s), publish bằng `esp_mqtt_client_enqueue` (outbox giữ tới khi broker xác nhận QoS 1):
số đo `gateway/<gw>/data` QoS 1, heartbeat `home/<h>/gateway/<gw>/heartbeat` QoS 0 (30 s), ack và sự kiện camera QoS 1.
Subscribe QoS 1 ba topic lệnh `home/+/gateway/<gw>/{device/+/command, command, ota/command}`. Chưa đặt LWT (backend dựa
heartbeat + cửa sổ 90 s).

### 1.7. Bộ nhớ

- Gateway: PSRAM octal 80 MHz cho LVGL, 4 bộ đệm JPEG × 200 KB (luồng camera), mbedTLS cấp phát ngoài (`CONFIG_MBEDTLS_EXTERNAL_MEM_ALLOC`).
- JSON: cJSON; bộ đệm cố định có kiểm tràn cho mọi chuỗi ký/khung ESP-NOW (`snprintf` + kiểm độ dài, `append()` an toàn).
- Bí mật xoá khỏi RAM sau khi dùng (`mbedtls_platform_zeroize`).
- `CONFIG_COMPILER_STACK_CHECK_MODE_NORM` bật cho cả Gateway và Node.

### 1.8. Hiệu năng / mở rộng

- Gateway quản lý tối đa `GW_REGISTRY_MAX = 8` thiết bị ghép (≤ `CONFIG_ESP_WIFI_ESPNOW_MAX_ENCRYPT_NUM` = 8 peer mã hoá).
- Luồng camera: thông lượng = max(nhận, giải nén) thay vì tổng, nhờ tách task nhận / giải nén / chuyển tiếp và chỉ giữ khung mới nhất.
- Thêm tải/cảm biến: driver mới + chân ở `board/` (Node) + `Kconfig` → không sửa tầng trên.

### 1.9. Chất lượng mã

| Điểm mạnh | Còn hạn chế |
|---|---|
| Phân tầng được **trình biên dịch** cưỡng chế qua `REQUIRES`/`PRIV_REQUIRES` | Chưa có unit test firmware (chỉ kiểm chéo vector chữ ký với backend/`lib_v2.sh`) |
| Chữ ký, bộ đếm, khung ESP-NOW ở **một** thư viện dùng chung cho 3 board | Chưa có job CI `idf.py build` |
| Secret mỗi project chỉ ở một file (`gw_config.c`, `gw_registry.c`, `node_config.c`, `cam_config.c`) | ESP32-CAM: tầng `services` dùng trực tiếp `camera_fb_t` của driver (ngoại lệ phân tầng có chủ đích) |
| Comment đầu file giải thích lý do, thứ tự kiểm | Code LCD/LVGL port của Waveshare giữ nguyên (tên `EXAMPLE_*`) |

### 1.10. Đối chiếu 12 vấn đề của firmware Arduino cũ

| # | Vấn đề cũ | Trạng thái | Hiện trạng |
|---|---|---|---|
| 1 | Wi-Fi hard-code compile vào binary | **Đã xử lý** | Wi-Fi ở NVS (`wifi/ssid`, `wifi/password`), nạp từ `nvs_dev.csv`; `CONFIG_ESP_WIFI_NVS_ENABLED=n` (driver không tự lưu) |
| 2 | Secret dạng rõ trong file cấu hình | **Một phần** | Secret ở NVS, không còn trong mã nguồn/binary; NVS **chưa mã hoá** (§19, Production Hardening) |
| 3 | Không có provisioning | **Chưa** | Nạp NVS tay; thiết kế BLE/SoftAP ở WiFi Provisioning |
| 4 | Không có ESP-NOW, Node nối thẳng Wi-Fi | **Đã xử lý** | Node chỉ ESP-NOW; chỉ Gateway có Wi-Fi nhà |
| 5 | Không có OTA | **Một phần** | 2 slot OTA + rollback bootloader bật, app tự xác nhận hợp lệ; lệnh OTA kiểm HMAC rồi **chỉ log** (§14) |
| 6 | Super-loop | **Đã xử lý** | Task + hàng đợi (§8–9) |
| 7 | 3 project chép nhau | **Đã xử lý** | 3 project khác phần cứng thật sự + `common/` dùng chung; một node phòng khách tham số hoá bằng Kconfig/NVS |
| 8 | Không TLS | **Đã xử lý** | MQTT mTLS, HTTPS/WSS kiểm CA + tên host; `mqtt://`/`http://` bị từ chối (trừ cờ DEV) |
| 9 | Không NVS | **Đã xử lý** | §16 |
| 10 | Không watchdog/chẩn đoán | **Một phần** | Task watchdog mặc định ESP-IDF, log có cấu trúc, màn hình trạng thái, heartbeat; chưa ghi nguyên nhân reset lên server |
| 11 | Không relay/actuator/camera | **Đã xử lý** | Relay đèn/quạt, động cơ bước rèm, IR điều hoà, camera |
| 12 | Không test được | **Một phần** | Hàm ký/bộ đếm thuần, vector khớp backend; chưa có test runner trên host |

---

## 2. TỪ PLATFORMIO SANG ESP-IDF

**Đã chuyển xong.** Firmware Arduino (`firmware/gateway-node`, `sensor-node`, `sensor-node-2`) đã gỡ khỏi repo; không còn
`platformio.ini`. Lý do giữ nguyên như phân tích 2026-10: PlatformIO + Arduino đủ cho demo đo lường, nhưng chạm trần khi cần
OTA có rollback, NVS, Kconfig theo dòng sản phẩm, đa nhiệm thật, ESP-NOW mã hoá, Secure Boot/Flash Encryption.

Build bằng `idf.py` (ESP-IDF 5.4 PowerShell trên Windows), không dùng PlatformIO — [ESP_IDF_BUILD](../guides/ESP_IDF_BUILD.md).

---

## 3. ESP-IDF DÙNG VÀO VIỆC GÌ

| Nhu cầu | Tính năng ESP-IDF | Đang dùng ở |
|---|---|---|
| Build tái lập, quản lý thư viện | CMake + Component Manager (`idf_component.yml`, phiên bản ghim) | LVGL, esp_new_jpeg, esp32-camera, GT911 |
| Cấu hình theo board/tính năng | Kconfig (`menuconfig`: "Gateway S3: …", "Node S3: …", "ESP32-CAM: …") + `sdkconfig.defaults` (commit, không secret) | Chân GPIO, chu kỳ, cờ DEV (§5.3) |
| Cấu hình runtime tách khỏi binary | NVS namespace | identity, Wi-Fi, cloud, ghép nối, mã IR, trạng thái tải, sàn bộ đếm (§16) |
| Cập nhật an toàn | 2 slot `ota_0/ota_1` + `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE` + `esp_ota_mark_app_valid_cancel_rollback()` | Cả 3 board (tải ảnh chưa làm) |
| Đa nhiệm | FreeRTOS task ghim nhân, queue, mutex | §8 |
| Hẹn giờ chính xác | `esp_timer` | Động cơ bước rèm, chu kỳ gửi |
| Ngoại vi | RMT (IR, WS2812), LEDC (đèn flash, đèn nền), I2S (âm thanh), SPI/`esp_lcd` (TFT), RGB LCD | Node, Gateway, Camera |
| Bảo mật kết nối | mbedTLS, esp-tls (mTLS, CA nhúng), ESP-NOW CCMP | §19 |
| Bảo mật thiết bị (đích) | Secure Boot v2, Flash Encryption, NVS Encryption, DS peripheral | **Chưa bật** — [Production Hardening](PRODUCTION_HARDENING.md) |

---

## 4. KIẾN TRÚC FIRMWARE

```mermaid
flowchart LR
  subgraph NHA["Trong nhà"]
    N["Node phòng khách<br/>(ESP32-S3)"]
    C["Camera cửa<br/>(ESP32-CAM)"]
    G["Gateway<br/>(ESP32-S3 + LCD)"]
  end
  S["Server<br/>(broker + backend)"]
  N -- "ESP-NOW, LMK" --> G
  C -- "ESP-NOW + Local AP WPA2" --> G
  G -- "MQTT mTLS 8883<br/>HTTPS/WSS 443" --> S
```

Nguyên tắc:

1. **Chỉ Gateway ra Internet.** Node và Camera không biết Wi-Fi nhà, không biết địa chỉ server; bị trộm Node không lấy được
   mật khẩu Wi-Fi.
2. **Không tin bên nào một mình.** Node ký số đo bằng secret của Node; Gateway kiểm thứ nó kiểm được (MAC, giờ, bộ đếm) và
   ký lớp 2; backend kiểm cả hai. Gateway **không giữ secret Node** nên Gateway bị chiếm cũng không giả được số đo.
3. **Một thư viện ký cho cả hệ thống** (`common/security_manager`), khớp từng byte với backend (bất biến 5).
4. **Phân tầng bằng CMake**: include sai tầng là lỗi biên dịch.
5. **Không chặn**: callback → hàng đợi → task; việc mạng chậm ở task riêng; luồng camera luôn giữ khung mới nhất.
6. **Bí mật ở một chỗ**, không log, xoá khỏi RAM sau khi dùng.

---

## 5. CẤU TRÚC PROJECT

### 5.1. Gateway (`08_lvgl_Porting/`)

```
08_lvgl_Porting/
├── CMakeLists.txt                 EXTRA_COMPONENT_DIRS → ../../../common (security_manager, espnow_proto)
├── sdkconfig.defaults             S3 240 MHz, flash 16 MB QIO 80 MHz, PSRAM octal 80 MHz, FreeRTOS 1000 Hz, rollback,
│                                  ESP-NOW 8 peer mã hoá, mbedTLS dùng PSRAM, console USB-Serial-JTAG
├── partitions_gateway.csv
├── nvs_dev.csv(.example)          NVS dev (gitignored; mẫu có trong repo)
├── certs/mqtt_ca.crt              CA nhúng (EMBED_TXTFILES) — chép từ infra/mosquitto/certs/ca.crt
├── main/main.c                    app_main() → gw_app_start()
└── components/
    ├── application/  gw_app.c                      bộ não: hàng đợi sự kiện, nối services ↔ ui
    ├── services/     gw_config, gw_registry, gw_wifi, gw_time, gw_espnow, gw_envelope, gw_tls, gw_mqtt, gw_api,
    │                 gw_local_http, gw_camera_live, gw_camera_relay
    ├── ui/           gw_ui.c (3 trang), gw_live_view.c, gw_jpeg_esp.c (+ gw_jpeg_tjpgd.c dự phòng)
    ├── drivers/      lcd/{waveshare_rgb_lcd_port, lvgl_port} (Waveshare), gw_i2c, gw_rtc, gw_display
    └── espressif__esp_lcd_touch*, espressif__esp_new_jpeg, lvgl__lvgl   (thư viện vendored)
```

### 5.2. Node (`esp32_s3_firmware_node/`)

```
esp32_s3_firmware_node/
├── sdkconfig.defaults, partitions_node.csv, nvs_dev.csv(.example)
├── main/app_main.c                → node_app_start()
└── components/
    ├── application/  node_app.c (khởi động, task climate/report, định tuyến lệnh), node_switches.c, node_curtain.c,
    │                 node_ac.c, node_status_led.c, node_audio.c
    ├── services/     node_config (NVS identity/pairing), node_link (ESP-NOW), node_telemetry (dựng + ký số đo),
    │                 node_time, node_ir_store (mã IR), node_state_store (trạng thái tải)
    ├── ui/           node_ui.c (LVGL: ô nhiệt/ẩm, ô tải, bảng điều hoà, bảng rèm + hiệu chuẩn, dòng "Lệnh từ xa")
    ├── board/        board_*.c — chỗ DUY NHẤT có số chân GPIO (Kconfig "Node S3: …")
    └── drivers/      sensors/, lcd/, touch/, relay/, stepper/, ir/, led/, audio/, bus/
```

### 5.3. Camera (`esp32_cam/`)

```
esp32_cam/
├── sdkconfig.defaults (esp32, 4 MB, PSRAM), partitions_node.csv, nvs_dev.csv(.example)
├── main/main.c                    → cam_app_start()
└── components/
    ├── application/  cam_app.c    chuyển động → EVENT + chụp; lệnh snapshot → chụp → ack
    ├── services/     cam_config, cam_wifi (STA vào Local AP), cam_espnow, cam_snapshot (POST ảnh), cam_stream (GET /stream), cam_time
    └── drivers/      cam_camera, cam_pir, cam_led
```

### 5.4. Cấu hình build (Kconfig chính)

| Menu | Tuỳ chọn (mặc định) |
|---|---|
| Gateway S3: services | `GW_MQTT_URI_DEFAULT` (`mqtts://192.168.1.100:8883`), `GW_API_URL_DEFAULT` (`https://192.168.1.100`), `GW_SNTP_SERVER` (`pool.ntp.org`), `GW_LOCAL_AP_CHANNEL` (1), `GW_LOCAL_AP_MAX_CONN` (2), `GW_HEARTBEAT_INTERVAL_S` (30), `GW_NODE_ACK_TIMEOUT_MS` (3000), `GW_NODE_OFFLINE_S` (90), `GW_MOTION_SNAPSHOT_WAIT_S` (5), `GW_CAMERA_LIVE_QUALITY` (12), `GW_CAMERA_RELAY_MAX_FPS` (15), `GW_CAMERA_LIVE_ON_MOTION_S` (30), **`GW_ESPNOW_ALLOW_UNENCRYPTED` (n)**, **`GW_DEV_ALLOW_PLAINTEXT` (n)** |
| Gateway S3: ui | `GW_UI_JPEG_TJPGD` (n — dùng esp_new_jpeg) |
| Node S3: ứng dụng | `NODE_APP_TELEMETRY_INTERVAL_S` (10), `NODE_APP_RESTORE_SWITCHES` (y), `NODE_AUDIO_BEEP_ON_ACTION` (y), `NODE_AUDIO_BOOT_CHIME` (y), `NODE_AUDIO_MIC_SELFTEST` (n) |
| Node S3: services | `NODE_HEARTBEAT_INTERVAL_S` (30), `NODE_PING_INTERVAL_S` (5), `NODE_LINK_MAX_FAILS` (3), `NODE_CMD_REQUIRE_TS` (n), `NODE_CMD_TS_WINDOW_S` (30), **`NODE_ESPNOW_ALLOW_UNENCRYPTED` (n)** |
| Node S3: phần cứng | Chân màn hình/cảm ứng, I2C, IR, relay (`NODE_RELAY_MIN_SWITCH_MS` 500), rèm (`NODE_CURTAIN_TRAVEL_STEPS` 20480, `NODE_CURTAIN_STEP_US` 1000), LED, âm thanh (`NODE_SPK_ENABLE` y, `NODE_MIC_ENABLE` n) |
| ESP32-CAM: services | `CAM_HEARTBEAT_INTERVAL_S` (30), `CAM_STREAM_MAX_FPS` (20), `CAM_GATEWAY_HTTP_PORT` (80), `CAM_UPLOAD_TIMEOUT_MS` (2500), **`CAM_ESPNOW_ALLOW_UNENCRYPTED` (n)**, `CAM_DEV_SNTP_SERVER` ("") |
| ESP32-CAM: drivers | `CAM_SNAPSHOT_JPEG_QUALITY` (12), `CAM_PIR_GPIO` (13), `CAM_PIR_COOLDOWN_S` (10), `CAM_PIR_WARMUP_S` (30), `CAM_LED_*` |

Các cờ in đậm là cờ **DEV** — production phải tắt ([Production Hardening](PRODUCTION_HARDENING.md) §4.1).

---

## 6. SƠ ĐỒ COMPONENT

```mermaid
flowchart TB
  subgraph GW["Gateway"]
    gm["main"] --> ga["application"]
    ga --> gs["services"]
    ga --> gu["ui"]
    ga --> gd["drivers"]
    gu --> gd
  end
  subgraph ND["Node"]
    nm["main"] --> na["application"]
    na --> ns["services"]
    na --> nu["ui"]
    na --> nb["board"]
    nb --> nd["drivers"]
    nu --> nd
  end
  subgraph CM["Camera"]
    cmm["main"] --> ca["application"]
    ca --> cs["services"]
    ca --> cd["drivers"]
    cs --> cd
  end
  SM["common/security_manager"]
  EP["common/espnow_proto"]
  gs --> SM
  gs --> EP
  ns --> SM
  ns --> EP
  cs --> SM
  cs --> EP
```

`REQUIRES` / `PRIV_REQUIRES` thực tế:

| Component | Phụ thuộc |
|---|---|
| GW `application` | PRIV: `drivers services ui nvs_flash esp_netif esp_event esp_timer app_update` |
| GW `services` | `esp_netif security_manager`; PRIV: `espnow_proto json mbedtls nvs_flash bootloader_support esp_wifi esp_event esp_timer esp_http_server esp_http_client mqtt esp_app_format lwip tcp_transport` + nhúng CA |
| GW `drivers` | `lvgl__lvgl`; PRIV: `driver esp_driver_gpio esp_lcd esp_timer esp_lcd_touch(_gt911)` |
| Node `application` | PRIV: `board services ui nvs_flash esp_timer` |
| Node `board` | PRIV: `drivers` |
| Node `services` | `json`; PRIV: `security_manager espnow_proto mbedtls nvs_flash esp_wifi esp_netif esp_event esp_timer esp_app_format` |
| Node `drivers` | `esp_driver_i2c esp_driver_spi esp_driver_i2s esp_lcd lvgl__lvgl`; PRIV: `esp_driver_gpio esp_driver_rmt esp_driver_ledc esp_timer` |
| Cam `services` | PRIV: `drivers security_manager espnow_proto nvs_flash esp_wifi esp_netif esp_event esp_timer esp_http_client esp_http_server esp_app_format json` |
| `security_manager` | PRIV: `mbedtls nvs_flash` |

---

## 7. KIẾN TRÚC TẦNG

```
main/ ──► application/ ──► services/ ──► common/security_manager, common/espnow_proto, esp-mqtt, esp_http_*
                  ├──────► ui/ ────────► drivers (chỉ phần khoá LVGL)
                  └──────► board/ (Node) hoặc drivers/ ──► ESP-IDF driver (i2c, spi, rmt, i2s, ledc, esp_lcd), LVGL
```

| Tầng | Chứa | Không được |
|---|---|---|
| `main/` | `app_main()` gọi `gw_app_start()` / `node_app_start()` / `cam_app_start()` | Có logic |
| `application/` | Luồng nghiệp vụ: nhận sự kiện (callback → hàng đợi), quyết định, gọi driver/board, đẩy dữ liệu lên UI | — |
| `services/` | Mạng, giao thức, NVS, đồng hồ, ký/kiểm, ghép nối | Biết `ui/` (và `drivers/` — trừ ESP32-CAM dùng `camera_fb_t`) |
| `ui/` | Vẽ LVGL; dữ liệu do `application` đẩy vào qua `*_ui_set_*` (có mutex LVGL) | Biết `services/` |
| `board/` (Node) | Gắn driver với PCB: số chân GPIO từ Kconfig, chiều relay, hướng stepper | — |
| `drivers/` | Driver theo **thiết bị** (SHT31, ILI9488, relay, stepper, IR…), chân truyền qua `*_config_t` | Biết tầng trên |

Tầng dưới báo lên bằng **callback** (vd `cam_pir_start(on_motion)`, `gw_espnow` → `on_telemetry`), không gọi ngược. Phân
tầng được trình biên dịch cưỡng chế: ESP-IDF chỉ thêm đường include của component đã khai trong `REQUIRES`/`PRIV_REQUIRES`.

---

## 8. TASK

### 8.1. Gateway

| Task | Nhân | Ưu tiên | Việc |
|---|:-:|:-:|---|
| `lvgl` | 1 | 2 | Vẽ giao diện (port Waveshare, chống xé hình bật) |
| `gw_espnow` | 0 | 5 | Nhận/gửi ESP-NOW, kiểm khung |
| `gw_app` | 0 | 4 | Hàng đợi sự kiện: số đo, ack, lệnh, ảnh, chuyển trang, lệnh tại chỗ — **không được chặn lâu** |
| `gw_uplink` | 1 | 1 | HTTPS lên server (ảnh, số đo dự phòng) — bắt tay TLS chặn vài giây nên tách riêng |
| `gw_live` | 0 | 3 | Chỉ đọc luồng MJPEG từ camera vào 4 bộ đệm PSRAM |
| `gw_decode` | 1 | 1 | Giải nén JPEG khung mới nhất cho LCD (nhường LVGL) |
| `gw_relay` | 0 | 2 | WebSocket TLS đẩy khung lên server khi có người xem từ xa (≤ 15 khung/s) |
| (esp-mqtt, Wi-Fi, httpd) | — | — | Task nội bộ của ESP-IDF |

### 8.2. Node

| Task | Việc |
|---|---|
| `node_link` (ưu tiên 5) | ESP-NOW: dò kênh, PING/TIME_SYNC, nhận CMD, gửi ack/heartbeat |
| `climate` | Đọc SHT31 (I2C, tự dò 0x44/0x45, kiểm CRC), cập nhật ô nhiệt/ẩm |
| `report` | Mỗi `NODE_APP_TELEMETRY_INTERVAL_S` (10 s) gửi `TELEMETRY_V2` (số đo + trạng thái tải), cập nhật LED |
| `switches` | Relay đèn/quạt, chống đổi nhanh hơn 500 ms, lưu trạng thái |
| `curtain` | Động cơ bước rèm (bước chạy bằng `esp_timer`), vị trí + hiệu chuẩn lưu NVS |
| `ac_ir` | Phát/học mã IR điều hoà |
| `status_led` | WS2812 theo trạng thái liên kết |
| `audio` | Âm báo loa (bật/tắt/lỗi, âm khởi động); selftest mic khi bật mic |
| `lvgl` | Vẽ màn hình TFT |

### 8.3. Camera

| Task | Nhân | Ưu tiên | Việc |
|---|:-:|:-:|---|
| `espnow` | 0 | 5 | PING, HEARTBEAT 30 s, EVENT motion, nhận CMD/TIME_SYNC |
| `pir` | 0 | 4 | Ngắt PIR, bỏ 30 s khởi động, nghỉ 10 s giữa hai sự kiện |
| `snapshot` | 1 | 5 | Chụp + `POST /local/camera/snapshot` |
| `stream` | 1 | 5 | Phục vụ `GET /stream` (1 luồng, ≤ 20 khung/s) |
| `led` | — | — | Nháy đèn flash báo đang chạy, tạm dừng khi phát luồng |

---

## 9. LUỒNG SỰ KIỆN

### 9.1. Mô hình: callback → hàng đợi → một task xử lý

```mermaid
flowchart LR
  E1["gw_espnow: on_telemetry, on_event, on_cmd_ack"] --> Q[("hàng đợi gw_app")]
  E2["gw_mqtt: on_device_cmd, on_gateway_cmd, on_ota_cmd"] --> Q
  E3["gw_local_http: on_snapshot"] --> Q
  E4["gw_ui: on_page, on_ui_control"] --> Q
  E5["gw_camera_live / relay: trạng thái"] --> Q
  Q --> A["task gw_app<br/>(xử lý tuần tự)"]
  A --> U["gw_ui_set_* (mutex LVGL)"]
  A --> UP[("hàng đợi gw_uplink")] --> H["task gw_uplink: HTTPS"]
  A --> M["gw_mqtt_publish_* (enqueue)"]
  A --> EN["gw_espnow_send (CMD, TIME_SYNC)"]
```

Callback chạy trong task của service (ESP-NOW, esp-mqtt, httpd) nên **chỉ chép dữ liệu và `post()`**; mọi trạng thái chung
(registry, chờ ack, trang UI) chỉ do task `gw_app` sửa → không tranh chấp dữ liệu giữa task. Không dùng `esp_event` cho luồng
nghiệp vụ (chỉ cho Wi-Fi/IP của ESP-IDF).

### 9.2. Sự kiện nội bộ của Gateway (`gw_app.c`)

| Sự kiện | Nguồn | Xử lý |
|---|---|---|
| `EV_TELEMETRY` | `gw_espnow` (khung `TELEMETRY_V2` đã qua kiểm) | Ký lớp 2 `v2|gw` → MQTT `gateway/<gw>/data` (MQTT rớt → hàng đợi uplink HTTPS); cập nhật trang Phòng khách |
| `EV_NODE_EVENT` | `gw_espnow` (`EVENT`) | Chuyển động camera → chờ ảnh ≤ 5 s → sự kiện `v2|evt`; chuyển LCD sang trang Camera |
| `EV_CMD_ACK` | `gw_espnow` (`CMD_ACK`) | Khớp lệnh đang chờ (đúng thiết bị) → ký `v2|ack` → MQTT `…/command/ack`; cập nhật UI |
| `EV_SNAPSHOT` | `gw_local_http` | Ghép với sự kiện chuyển động → uplink `POST /api/device/camera/snapshot` → nhận `snapshot_id` |
| `EV_DEVICE_CMD` | `gw_mqtt` (đã kiểm HMAC + ts + `command_id`) | `find_cmd_target` → ESP-NOW `CMD` → chờ ack 3 s (học IR 14 s); `live_start/stop` → bật/tắt relay camera |
| `EV_GATEWAY_CMD` | `gw_mqtt` | `restart` → `esp_restart()`; `factory_reset` → log "chưa hỗ trợ" |
| `EV_PAGE` | `gw_ui` | Đổi trang (Camera / Phòng khách / Thiết bị); trang Camera bật luồng LCD |
| `EV_LOCAL_CMD` | `gw_ui` (công tắc, nút mức rèm) | Lệnh tại chỗ `command_id` tiền tố `gw-` → ESP-NOW `CMD` |
| `EV_LIVE_STATE` | `gw_camera_live` | Cập nhật trạng thái luồng trên LCD |
| `EV_RELAY_ENDED` | `gw_camera_relay` | Phiên xem từ xa kết thúc (server đóng, từ chối, hết lần nối lại) |

Lệnh OTA (`on_ota_cmd`) được kiểm chữ ký rồi **chỉ ghi log** (§14).

---

## 10. GATEWAY

```mermaid
flowchart TB
  subgraph SV["services"]
    CFG["gw_config<br/>(NVS, secret GW, sign/verify)"]
    REG["gw_registry<br/>(node/camera, LMK, last seen)"]
    WIFI["gw_wifi (AP+STA)"]
    TIME["gw_time (RTC → SNTP)"]
    ESN["gw_espnow"]
    ENV["gw_envelope (v2|gw, hb, ack, evt)"]
    TLS["gw_tls (CA nhúng)"]
    MQ["gw_mqtt (mTLS)"]
    API["gw_api (HTTPS)"]
    LH["gw_local_http (chỉ trên Local AP)"]
    LIVE["gw_camera_live (MJPEG)"]
    RELAY["gw_camera_relay (WSS)"]
  end
  APP["gw_app"] --> SV
  APP --> UI["gw_ui (3 trang)"]
```

| Service | Trách nhiệm chính |
|---|---|
| `gw_config` | Đọc NVS `identity`, `wifi`, `local_ap`, `cloud/{mqtt_uri, api_url, home_id, mqtt_cert, mqtt_key}`; giữ secret gateway **trong file này**; cung cấp `gw_config_sign()/verify()` — tầng khác không đọc được secret |
| `gw_registry` | Bảng tối đa 8 thiết bị: `kind` (node/camera), `id`, MAC, LMK, secret camera (để kiểm `cam-up`/ký `cam-stream`), `fw_version`, lần cuối thấy (NVS `seen`) |
| `gw_wifi` | AP+STA: STA vào router (kênh theo router), AP WPA2 cho camera (`local_ap`, tối đa 2 kết nối) |
| `gw_time` | RTC PCF85063 lúc khởi động → SNTP (`pool.ntp.org`) → ghi lại RTC; chưa có giờ → không nhận số đo, không kiểm được `ts` |
| `gw_espnow` | Peer mã hoá theo LMK (thiếu LMK → từ chối, trừ cờ DEV), lọc MAC, chống trùng `seq` (8 gói), kiểm `TELEMETRY_V2` (`"data"` là khoá cuối, `ts` ±300 s, `sn_ctr` tăng), gửi `TIME_SYNC`/`CMD`; `seq` gửi đi bắt đầu ngẫu nhiên sau mỗi lần khởi động |
| `gw_envelope` | Dựng JSON lên server, ký `v2|gw` (phủ `sn_hmac`), `v2|hb` (phủ sha256 `body_raw`), `v2|ack`, `v2|evt`; dùng `sm_counter` |
| `gw_tls` | CA nhúng (`certs/mqtt_ca.crt`); từ chối `mqtt://`/`http://` trừ `CONFIG_GW_DEV_ALLOW_PLAINTEXT`; **không có tuỳ chọn bỏ kiểm chứng chỉ** |
| `gw_mqtt` | mTLS (cert/key client từ NVS), subscribe 3 topic lệnh, kiểm lệnh (token hợp lệ, `ts` ±300 s, HMAC thời gian hằng, `command_id` chưa có trong 16 lệnh gần nhất); học `home_id` từ lệnh hợp lệ đầu tiên nếu NVS chưa có |
| `gw_api` | `POST /api/device/camera/snapshot` (chữ ký phủ sha256 ảnh), `POST /api/device/data` (dự phòng) |
| `gw_local_http` | HTTP server **chỉ trên IP Local AP**: nhận ảnh camera (kiểm header trước khi đọc thân, ≤ 200 KB, `FF D8`, `v2|cam-up` + `ctr`) |
| `gw_camera_live` | Kéo `GET /stream` (ký `v2|cam-stream`), 4 bộ đệm × 200 KB PSRAM, đếm tham chiếu, giữ khung mới nhất |
| `gw_camera_relay` | WSS `/api/device/camera/live` (header HMAC `<gw>:<ts>:<cam>:<session_id>`), chép khung sang bộ đệm riêng (WebSocket mask tại chỗ), ≤ 15 khung/s |

### 10.1. Mô hình thiết bị do Gateway quản lý (`gw_registry`)

| Trường | Nguồn | Dùng cho |
|---|---|---|
| `kind` | NVS `nodes/<i>_kind` (`node` / `camera`) | Kiểu khung được nhận (`TELEMETRY_V2` chỉ từ node) |
| `id` | `nodes/<i>_id` | UID trên server; định tuyến lệnh (`<node_id>-lamp|fan|curtain|ac` → node cha) |
| `mac` | `nodes/<i>_mac` | Lọc khung ESP-NOW, peer |
| `lmk` | `nodes/<i>_lmk` (32 hex) | Khoá CCMP của peer |
| `secret` | `nodes/<i>_secret` | **Chỉ camera** (kiểm ảnh, ký yêu cầu luồng). Secret Node **không** có ở Gateway |
| `last_seen`, `online`, `rssi`, `fw_version` | runtime + NVS `seen` | Trang Thiết bị trên LCD, `nodes[]` trong heartbeat |
| `last_ctr` | RAM | Lọc phát lại sớm (backend mới là nơi chặn chính) |

### 10.2. Màn hình Gateway (LVGL, 800×480)

3 trang: **Camera** (khung trực tiếp 448×336, FPS, tự chuyển khi có chuyển động), **Phòng khách** (nhiệt/ẩm, công tắc đèn/quạt,
nút mức rèm, điều hoà; điều khiển tại chỗ qua ESP-NOW), **Thiết bị** (bảng node/camera: trạng thái liên kết 3 mức, RSSI, lần
cuối thấy). Chi tiết: [MAN_HINH_GATEWAY](../guides/MAN_HINH_GATEWAY.md).

---

## 11. NODE VÀ CAMERA

### 11.1. Node phòng khách

| Chức năng | Hiện thực |
|---|---|
| Khởi động | LED trạng thái → NVS (identity, ghép nối, mã IR, trạng thái tải) → màn hình + cảm ứng → ESP-NOW → tải → task `climate`, `report` |
| Tìm Gateway | Thử kênh đã lưu (NVS `pairing/channel`), không thấy thì dò kênh 1–13 bằng PING; lưu kênh mới |
| Giờ | `PING` mỗi 5 s tới khi có `TIME_SYNC`; chưa có giờ → không gửi số đo (không ký được `ts`) |
| Số đo | Khoá: `temperature`, `humidity`, `lamp`, `fan`, `curtain`, `ac`, `ac_temp`, `ac_codes`; JSON không khoảng trắng, bỏ khoá lạ/NaN; ký `v2|sn` với `sm_counter` |
| Lệnh | `CMD` có `ts` thì kiểm ±30 s (bắt buộc `ts`: cờ `NODE_CMD_REQUIRE_TS`, mặc định tắt); bỏ `command_id` trùng; **8 ack gần nhất được đệm** → Gateway gửi lại cùng `command_id` thì nhận lại đúng ack cũ (idempotent) |
| Đèn, quạt | `node_switches.c`: relay GPIO41/42, chống đổi < 500 ms, khôi phục sau mất điện |
| Rèm | `node_curtain.c`: `turn_on/off`, `set_pos_<0..100>`; nửa bước 4096 bước/vòng, hành trình 20480 bước (hiệu chuẩn 2 bước trên màn hình), 32 bước đầu chạy chậm, ngắt dòng cuộn dây khi dừng; vị trí lưu NVS |
| Điều hoà | `node_ac.c`: `turn_on/off`, `set_temp_16..30`, `learn_off`, `learn_t<NN>` (học từ remote 10 s, lưu NVS `ir_codes`); IR một chiều → trạng thái = "lệnh đã phát" |
| Màn hình | Ô nhiệt/ẩm, ô tải, bảng điều hoà, bảng rèm (thanh 0–100 %, chạy khi thả tay), dòng "Lệnh từ xa: …" — [MAN_HINH_NODE](../guides/MAN_HINH_NODE.md) |
| Thao tác tại chỗ | Đổi tải → số đo kế tiếp mang trạng thái mới → backend ghi `user_behavior_logs` (`source = local`) |

### 11.2. Camera

| Chức năng | Hiện thực |
|---|---|
| Mạng | STA vào **Local AP** của Gateway (WPA2+), tự nối lại 1 → 30 s; không biết Wi-Fi nhà |
| ESP-NOW | PING, HEARTBEAT 30 s, `EVENT motion`, nhận `CMD snapshot`, gửi `CMD_ACK` sau khi ảnh tới Gateway. Lệnh `live_start/stop` dừng ở Gateway (Gateway tự kéo `/stream`), không xuống camera |
| Chụp | OV2640 SVGA, JPEG q=12, `POST /local/camera/snapshot` (ký `v2|cam-up|<cam>|<ts>|<ctr>|<trigger>|<command_id>`, header `X-Counter`, ≤ 200 KB, timeout 2,5 s) |
| Luồng | `GET /stream` MJPEG: kiểm `v2|cam-stream|<cam>|<ts>|<ctr>|<fs>|<q>` + `ctr` tăng ngặt; 1 luồng (luồng thứ hai → 409), ≤ 20 khung/s |
| PIR | Bỏ 30 s đầu, nghỉ 10 s giữa hai sự kiện |

---

## 12. PROVISIONING

**Hiện tại (thủ công):**

```mermaid
sequenceDiagram
  actor DEV as Người lắp đặt
  participant BE as Backend (console / hw:register)
  participant PC as Máy nạp
  participant BRD as Board
  DEV->>BE: Đăng ký Gateway cho khách (device_id + secret tự chọn cho GW, node, camera)
  BE-->>DEV: home_id
  DEV->>PC: bash infra/pki/gen_mqtt_client.sh <gateway_id> (cert client CN = gateway_id)
  DEV->>PC: điền nvs_dev.csv (identity, wifi, local_ap, cloud/*, nodes/*), LMK giống nhau ở GW và Node
  PC->>BRD: nvs_partition_gen.py → parttool.py write_partition (NVS) · idf.py flash (app)
  BRD->>BE: kết nối mTLS, heartbeat, số đo
```

Thay server (vd lên VPS) chỉ cần sửa `cloud/mqtt_uri`, `cloud/api_url` và nạp lại NVS — không build lại firmware, **miễn là
giữ nguyên CA** ([DEPLOY_VPS](../guides/DEPLOY_VPS.md)). Nạp lại NVS thì đăng ký lại trên server để đặt lại `last_ctr`.

**Đích — chưa làm:** provisioning Wi-Fi qua app (BLE GATT hoặc SoftAP `192.168.4.1`, Proof-of-Possession in trên tem), cấp
chứng chỉ client tại xưởng hoặc qua CSR — [WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md) §7–§8,
[Production Hardening](PRODUCTION_HARDENING.md) §6.

---

## 13. GHÉP NỐI

**Hiện tại:** ghép **tĩnh** — Gateway biết MAC + LMK của từng node/camera từ NVS `nodes/*`; Node/Camera biết MAC Gateway + LMK
từ NVS `pairing/*`. Peer ESP-NOW thêm với `encrypt = true`; peer lạ không giải mã được khung. PMK dùng mặc định (V-09).

**Đích — chưa làm:** khung `PAIR_REQUEST/CHALLENGE/RESPONSE/RESULT` (0x30–0x33, đã khai trong `espnow_proto.h`) — người dùng
bấm "Thêm thiết bị" trên app → Gateway mở cửa sổ 60 s → Node gửi yêu cầu kèm chứng minh sở hữu → trao đổi ECDH sinh LMK riêng
→ Gateway báo `provision/node_pair_result` lên server. Thiết kế: [WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md) §9.

---

## 14. OTA

**Đã có sẵn nền:**

- Bảng phân vùng 2 slot `ota_0`/`ota_1` + `otadata` trên cả 3 board (§15).
- `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y`; Gateway gọi `esp_ota_mark_app_valid_cancel_rollback()` khi khởi động xong.
- Gateway nhận `home/<h>/gateway/<gw>/ota/command` `{job_id, version, target_type, checksum_sha256, ts, hmac}`, kiểm phiên bản
  hợp lệ (`[0-9A-Za-z._-]`, 1–32 ký tự), `job_id` chưa gặp, HMAC `"<job_id>:<version>:<ts>"` + ts ±300 s — rồi **chỉ ghi log**
  `OTA job … received and verified — OTA not implemented yet`.

**Chưa làm (thứ tự đề xuất):**

```mermaid
sequenceDiagram
  participant BE as Backend
  participant GW as Gateway
  participant N as Node
  BE->>GW: ota/command (chữ ký phủ toàn manifest: v2|ota|gw|job|version|target|sha256|size|ts)
  GW->>BE: GET ảnh qua HTTPS (CA nhúng) → esp_https_ota vào slot còn lại
  GW->>GW: kiểm sha256 + kích thước + chữ ký mã (ECDSA / Secure Boot v2) + version > hiện tại
  GW->>BE: ota/progress (QoS 0) … ota/result (QoS 1, ký)
  GW->>GW: khởi động lại vào ảnh mới → tự xác nhận hợp lệ, không thì bootloader rollback
  Note over GW,N: Node: Gateway tải ảnh rồi chuyển theo khối qua ESP-NOW (hoặc Node vào Local AP tải HTTP) — thiết kế sau
```

Xem thêm [Backend](../architecture/BACKEND_REFACTOR_SMARTHOME.md) §11 (phía server) và audit V-06.

---

## 15. PHÂN VÙNG FLASH

Không có phân vùng `factory`; luôn **2 slot OTA** để rollback được; bỏ trống cột Offset để `idf.py` tự xếp.

### 15.1. Gateway — `partitions_gateway.csv` (16 MB)

| Tên | Type / SubType | Kích thước | Dùng cho |
|---|---|---|---|
| `nvs` | data / nvs | 24K | identity, Wi-Fi, Local AP, cloud (URI, `home_id`, cert/key MQTT), danh sách node/camera, `seen`, `sec` |
| `otadata` | data / ota | 8K | Slot đang chạy + trạng thái rollback |
| `phy_init` | data / phy | 4K | |
| `ota_0`, `ota_1` | app | 6M × 2 | Firmware (LVGL + font + JPEG) |
| `storage` | data / spiffs | 3712K | Dành cho font/ảnh/log vòng — **chưa dùng** |
| `log` | 0x40 / 0x00 | 256K | Log vòng tự định nghĩa — **chưa dùng** |

### 15.2. Node — `partitions_node.csv` (16 MB)

| Tên | Kích thước | Dùng cho |
|---|---|---|
| `nvs` | 64K | identity, pairing (+ kênh), mã IR đã học (~1,2 KB/mã), trạng thái tải, vị trí rèm, `sec` |
| `otadata`, `phy_init` | 8K, 4K | |
| `ota_0`, `ota_1` | 3M × 2 | |
| `log` | 64K (0x40) | Chưa dùng |
| (trống) | ~9,8 MB | Dành cho mô hình nhận dạng giọng nói, âm báo, font |

### 15.3. Camera — `partitions_node.csv` (4 MB)

| Tên | Kích thước |
|---|---|
| `nvs` | 16K |
| `otadata`, `phy_init` | 8K, 4K |
| `ota_0`, `ota_1` | 1920K × 2 |
| `log` | 64K (0x40, chưa dùng) |

Khi bật Flash Encryption cần thêm `nvs_keys` (4K) và cờ `encrypted` cho `nvs` — [Production Hardening](PRODUCTION_HARDENING.md) §4.2.

---

## 16. NVS

Bí mật và cấu hình từng thiết bị nằm ở NVS, nạp từ `nvs_dev.csv` (**gitignored**, mẫu `nvs_dev.csv.example` trong repo). NVS
**chưa mã hoá** (§19).

### 16.1. Gateway

| Namespace | Khoá | Ghi chú |
|---|---|---|
| `identity` | `device_uuid`, `device_secret` | `gateway_id` + secret HMAC (đăng ký trên server) |
| `wifi` | `ssid`, `password` | Router nhà (mạng mở: không có `password`) |
| `local_ap` | `ssid`, `password` | AP cho camera; thiếu thì tự sinh và lưu |
| `cloud` | `mqtt_uri`, `api_url`, `home_id`, `mqtt_cert`, `mqtt_key` | URI phải `mqtts://`/`https://`; cert/key PEM client MQTT (CN = `gateway_id`); thiếu URI → mặc định Kconfig |
| `nodes` | `count`, `<i>_kind`, `<i>_id`, `<i>_mac`, `<i>_lmk`, `<i>_secret` | Thiết bị đã ghép; `_secret` chỉ cho camera |
| `seen` | `h<i>`, `s<i>` | Lần cuối thấy từng thiết bị (giữ qua khởi động lại) |
| `sec` | `ctr_floor` | Sàn bộ đếm chống phát lại (`sm_counter`) |

### 16.2. Node

| Namespace | Khoá |
|---|---|
| `identity` | `device_uuid`, `device_secret` |
| `pairing` | `gateway_mac`, `session_key` (LMK 32 hex — giống `nodes/<i>_lmk` ở Gateway), `channel` (kênh ESP-NOW đã dò) |
| `ir_codes` | Mã IR điều hoà đã học (TẮT + 16–30 °C) |
| `loads` | Trạng thái đèn/quạt (khôi phục sau mất điện), vị trí rèm `cur_pos`, hành trình hiệu chuẩn `cur_travel` |
| `sec` | `ctr_floor` |

### 16.3. Camera

| Namespace | Khoá |
|---|---|
| `identity` | `device_uuid`, `device_secret` |
| `wifi` | `ssid`, `password` (của **Local AP**, không phải router nhà) |
| `pairing` | `gateway_mac`, `session_key` |
| `sec` | `ctr_floor` |

### 16.4. Bộ đếm chống phát lại (`common/security_manager/sm_counter.c`)

```
ctr = max(ctr trước + 1, giờ unix × 1000)
```

- Tăng ngặt qua mọi lần gọi, kể cả qua khởi động lại; bám giờ (ms) nên sau nạp lại NVS vẫn lớn hơn mọi giá trị cũ.
- Sàn lưu NVS `sec/ctr_floor` được đặt **trước 10 phút** → ghi flash ~6 lần/giờ; đồng hồ lùi cũng không làm `ctr` lùi.
- Sàn vượt giờ + 25 h → coi là hỏng, bỏ (backend chỉ nhận `ctr` ≤ giờ + 24 h). Giới hạn 2^53 − 1 (JavaScript, cJSON).
- Mutex; **một** bộ đếm/thiết bị dùng cho mọi chuỗi ký (`v2|sn`, `v2|hb`, `v2|cam-up`, `v2|cam-stream`).

---

## 17. LOG

| Quy tắc | Hiện thực |
|---|---|
| `ESP_LOGx` theo `TAG` của file | `gw_app`, `gw_espnow`, `gw_mqtt`, `node_link`, `node_telemetry`, `cam_snapshot`… |
| **Không log bí mật** | Không in secret, LMK, mật khẩu Wi-Fi, khoá riêng, chữ ký đầy đủ, token (bất biến 2); UID từ ngoài chỉ log khi khớp mẫu chặt (chống log injection) |
| Log có ích khi chẩn đoán | Gateway: `TELEMETRY node-living-01 accepted (ts …, ctr …)`, lý do bỏ khung (`timestamp outside ±300 s`, `sn_ctr not increasing`), `gw_camera_live: rx … fps`, `gw_live_view: shown … fps, decode avg … ms`; Node: `[1] recv … [3] ack OK … ms after receive` |
| Console | Gateway, Node: USB-Serial-JTAG; Camera: UART0 |
| Mức log | Mặc định INFO khi dev |

**Chưa làm:** ghi log vòng vào phân vùng `log`, gửi lỗi nghiêm trọng/nguyên nhân reset lên server, giảm mức log ở production
(chỉ WARN/ERROR + tắt console — Production Hardening §4.1).

---

## 18. DỮ LIỆU CHO AI

Firmware là **nơi phát sinh** dữ liệu hành vi; lưu trữ và học ở server ([Backend](../architecture/BACKEND_REFACTOR_SMARTHOME.md) §18).

| Tín hiệu | Firmware làm gì | Server dùng |
|---|---|---|
| Thao tác **tại chỗ** (chạm màn hình Node / Gateway) | Trạng thái tải mới nằm trong số đo kế tiếp (`lamp`, `fan`, `curtain`, `ac`, `ac_temp`) | `appliance_changed` → `user_behavior_logs` (`source = local`) — gợi ý thói quen tính cả thao tác không qua app |
| Lệnh từ xa | Ack mang `power` | `user_behavior_logs` theo nguồn lệnh |
| Khí hậu phòng | Nhiệt/ẩm mỗi 10 s | Ngữ cảnh mỗi dòng hành vi + `telemetry_history` |
| Chuyển động ở cửa | `EVENT motion` + ảnh | Thông báo; chưa dùng cho hiện diện |

Đích: thêm cảm biến ánh sáng (`drv_bh1750` đã có driver), hiện diện, đồng hồ năng lượng — chỉ cần thêm khoá vào số đo; server
lưu JSONB nên không cần đổi khung.

---

## 19. BẢO MẬT

### 19.1. Theo chặng

| Chặng | Biện pháp | File |
|---|---|---|
| Node ↔ Gateway | ESP-NOW CCMP, LMK riêng mỗi node (thiếu LMK → từ chối peer); lọc MAC; chống trùng `seq` (cửa sổ 8) | `gw_espnow.c`, `node_link.c` |
| Số đo Node | HMAC `v2|sn` phủ sha256 nội dung + `ctr`; Gateway không có secret Node; Gateway chuyển nguyên đoạn `"data"` (không parse rồi dựng lại) | `node_telemetry.c`, `security_manager.c` |
| Lệnh Gateway → Node | `ts` ±30 s (khi có), `command_id` một lần, ack đệm idempotent, ack phải đến từ đúng thiết bị đang chờ | `node_link.c`, `gw_app.c` |
| Camera ↔ Gateway | Local AP WPA2; `v2|cam-up`/`v2|cam-stream` + `ctr`; chỉ nhận trên interface AP; kiểm header trước khi đọc thân; ≤ 200 KB; mọi lỗi trả cùng 401 | `gw_local_http.c`, `gw_camera_live.c`, `cam_*.c` |
| Gateway ↔ Server MQTT | mTLS: CA nhúng + kiểm tên host broker; cert client CN = `gateway_id` (ACL theo CN); mọi gói ký HMAC v2 + `ctr` | `gw_tls.c`, `gw_mqtt.c`, `gw_envelope.c` |
| Gateway ↔ Server HTTPS/WSS | Kiểm CA + tên host; chữ ký trong header; ảnh có sha256 trong chữ ký | `gw_api.c`, `gw_camera_relay.c` |
| Lệnh Server → Gateway | HMAC + `ts` ±300 s + 16 `command_id` gần nhất | `gw_mqtt.c` |
| Cấu hình | `mqtt://`/`http://` bị từ chối (trừ cờ DEV); **không có tuỳ chọn bỏ kiểm chứng chỉ** (bất biến 3) | `gw_tls.c` |
| Giờ | Không có giờ → không nhận số đo, không ký | `gw_time.c`, `node_time.c`, `cam_time.c` |
| Bí mật trong RAM | Mỗi project một file giữ secret, chỉ lộ hàm ký/kiểm; `mbedtls_platform_zeroize` sau khi dùng | `gw_config.c`, `gw_registry.c`, `node_config.c`, `cam_config.c` |

Chuỗi ký `v2|…` phải khớp từng byte backend `signature-v2.ts` ↔ `security_manager.c` ↔ `tests/security/lib_v2.sh` (bất biến 5).

### 19.2. Lỗ hổng còn mở phía thiết bị (audit 2026-11-22)

| Mã | Mức | Vấn đề | Hướng sửa |
|---|---|---|---|
| V-02 | High (khi cầm được board) | Không Secure Boot, Flash Encryption, NVS Encryption; console mở → `esptool read_flash` lấy secret GW, khoá MQTT, LMK, Wi-Fi | [Production Hardening](PRODUCTION_HARDENING.md); thử trên board dự phòng |
| V-09 | Medium (chưa xác minh) | PMK ESP-NOW mặc định; chống lặp lệnh GW → Node chỉ dựa cửa sổ 8 `seq` (quên khi reset) | Bộ đếm đơn điệu NVS trong khung lệnh hoặc ký lệnh bằng khoá Node; PMK riêng |
| V-10 | Low | Ảnh trên Local AP không có hash trong `cam-up` | Thêm `sha256(jpeg)` vào chuỗi `cam-up`; WPA3-SAE nếu chip hỗ trợ |
| V-11 | Low | Cấp lại cert `--force` không thu hồi cert cũ | `--force` tự `--revoke` + SIGHUP broker |
| V-14 | Low | SNTP không xác thực → lệch giờ → bị từ chối (DoS) | Đối chiếu giờ với header `Date` của server qua TLS |

---

## 20. CHẨN ĐOÁN

| Công cụ | Nơi | Cho biết |
|---|---|---|
| Trang **Thiết bị** trên LCD Gateway | `gw_ui.c` | Node/camera: liên kết 3 mức, RSSI, lần cuối thấy |
| Màn hình Node | `node_ui.c` | Nhiệt/ẩm, trạng thái tải, "Lệnh từ xa: …", trạng thái liên kết |
| LED WS2812 Node | `node_status_led.c` | Xanh dương liền = khởi động · đỏ nháy chậm = chưa ghép (thiếu `pairing`) · vàng nháy = đang tìm Gateway · xanh lá liền = đã liên kết |
| Đèn flash Camera | `cam_led.c` | Nháy = đang chạy; tắt khi phát luồng |
| Heartbeat 30 s lên server | `gw_envelope.c` | `uptime`, `ip`, `fw_version` gateway + `nodes[{device_id, online, fw_version}]`; server dò nhân bản gateway |
| Log monitor (`idf.py monitor`) | mọi project | §17 |
| Console Admin | Gateway detail, Log Center | online/offline, IP, lý do bị từ chối (audit) |

**Chưa làm:** nguyên nhân reset (`esp_reset_reason`) + heap tối thiểu + RSSI theo thời gian gửi lên server; trang chẩn đoán
riêng trên LCD; core dump vào flash.

---

## 21. LỘ TRÌNH

| Phase | Nội dung | Trạng thái |
|---|---|---|
| **Phase 0** — Nền ESP-IDF | 3 project CMake + component, phân tầng, Kconfig, bảng phân vùng 2 slot OTA + rollback | **Xong** |
| **Phase 1** — NVS & identity | Wi-Fi, identity, cloud, ghép nối ở NVS; bỏ hard-code | **Xong** (nạp tay) |
| **Phase 2** — ESP-NOW + bảo mật chặng | Node/Camera qua ESP-NOW mã hoá LMK; Local AP cho camera | **Xong** |
| **Phase 3** — Kết nối server an toàn | MQTT mTLS, HTTPS/WSS, CA nhúng, chữ ký v2 + bộ đếm (2026-11-16) | **Xong** (bản v2 build đạt, chưa nạp lại board) |
| **Phase 4** — Tải thật + camera | Relay, rèm, IR điều hoà, camera ảnh + luồng LCD + xem từ xa | **Xong** |
| **Phase 5** — Provisioning + ghép nối | BLE/SoftAP, `PAIR_*` ECDH, `factory_reset` | Chưa làm |
| **Phase 6** — Hardening + OTA | Secure Boot v2, Flash Encryption, NVS Encryption, DS peripheral; OTA HTTPS có ký mã + anti-rollback | Chưa làm (kế hoạch: [Production Hardening](PRODUCTION_HARDENING.md), §14) |
| **Phase 7** — Vận hành | CI `idf.py build` 3 project, log vòng + báo lỗi lên server, đệm số đo khi mất mạng (hiện bỏ gói, có log) | Chưa làm |

---

## 22. QUY TẮC VIẾT FIRMWARE

1. Chân GPIO chỉ ở `board/` (Node) hoặc Kconfig; driver nhận chân qua `*_config_t`.
2. Thêm phụ thuộc bằng `REQUIRES`/`PRIV_REQUIRES` đúng tầng; không include vòng.
3. Callback không chặn: chép dữ liệu → `post()` vào hàng đợi; việc mạng chậm sang task riêng.
4. Mọi chuỗi ký dùng `common/security_manager`; đổi chuỗi ký = sửa đồng thời backend + firmware + `lib_v2.sh` (bất biến 5).
5. Không parse rồi dựng lại dữ liệu đã ký; chuyển nguyên byte.
6. Kiểm tràn ở mọi lần ghép chuỗi; khung ESP-NOW ≤ 250 byte; JSON không khoảng trắng khi được băm.
7. Không log bí mật; xoá bộ đệm chứa bí mật; không thêm tuỳ chọn tắt kiểm chứng TLS (bất biến 3).
8. Cờ DEV (`*_ALLOW_UNENCRYPTED`, `GW_DEV_ALLOW_PLAINTEXT`) mặc định `n`, có cảnh báo log khi bật.
9. Ghi NVS tiết kiệm (bộ đếm đặt sàn trước 10 phút; trạng thái tải chỉ ghi khi đổi).
10. Không đọc/in/commit `config_*.h`, `nvs_dev.csv` (bất biến 3); `sdkconfig.defaults` commit được (không bí mật).
11. Build trong thư mục build riêng khi chỉ kiểm biên dịch ([ESP_IDF_BUILD](../guides/ESP_IDF_BUILD.md)); không để `sdkconfig` bị đổi CRLF.

