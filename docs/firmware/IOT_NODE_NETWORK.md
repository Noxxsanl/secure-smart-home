# IOT_NODE_NETWORK.md — Mạng thiết bị: phần cứng, giao thức từng chặng, luồng dữ liệu

> **Phạm vi.** Bộ phần cứng demo và đường đi dữ liệu **Node / Camera → Gateway → Server → Web/App** như **đang hiện thực**
> (đọc lại firmware 3 board + backend ngày 2026-11-24). Phần chưa làm ghi "**Chưa làm**"; câu hỏi còn mở ở §10.
>
> **Trạng thái kiểm chứng.** Đã chạy trên board trước 2026-11-16: Node → Gateway (số đo 10 s), IR điều hoà, Camera → Gateway
> (ảnh + xem trực tiếp trên LCD), Gateway → Server. Bản chữ ký v2 + bộ đếm (2026-11-16): build đạt, **chưa nạp lại board**;
> xem từ xa (web 2026-11-13, mobile 2026-11-16): backend + firmware đã viết, **chưa thử đầu-cuối với phần cứng**.
>
> **Đọc kèm.** Kiến trúc firmware (tầng, task, NVS, phân vùng): [Firmware](EMBEDDED_ARCHITECTURE_ESP_IDF.md) · provisioning/ghép
> nối đích: [WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md) · hợp đồng đầy đủ: [API_DESIGN](../API_DESIGN.md) §3, §8–§11 ·
> giải thích code: [docs/code/FIRMWARE.md](../code/FIRMWARE.md) · nạp + nối server: [NAP_CAMERA_GATEWAY](../guides/NAP_CAMERA_GATEWAY.md),
> [LEN_SERVER](../guides/LEN_SERVER.md) · màn hình: [MAN_HINH_GATEWAY](../guides/MAN_HINH_GATEWAY.md), [MAN_HINH_NODE](../guides/MAN_HINH_NODE.md).

---

## MỤC LỤC

1. [Tóm tắt](#1-tóm-tắt)
2. [Topology tổng thể](#2-topology-tổng-thể)
3. [Gateway — ESP32-S3-Touch-LCD-4.3B-BOX](#3-gateway--esp32-s3-touch-lcd-43b-box)
4. [Node](#4-node)
5. [Giao thức từng chặng](#5-giao-thức-từng-chặng)
6. [Luồng dữ liệu chính](#6-luồng-dữ-liệu-chính)
7. [Đồng bộ thời gian và chạy khi mất Internet](#7-đồng-bộ-thời-gian-và-chạy-khi-mất-internet)
8. [Tổ chức firmware](#8-tổ-chức-firmware)
9. [Hiện trạng và lộ trình](#9-hiện-trạng-và-lộ-trình)
10. [Câu hỏi còn mở](#10-câu-hỏi-còn-mở)
11. [Nguồn tham khảo](#11-nguồn-tham-khảo)

---

## 1. TÓM TẮT

| Thiết bị | Phần cứng | Kết nối lên trên | Vai trò |
|---|---|---|---|
| **Gateway** | Waveshare ESP32-S3-Touch-LCD-4.3B-BOX (ESP32-S3 N16R8: 16 MB flash, 8 MB PSRAM; LCD 4.3" 800×480 cảm ứng; RTC) | Wi-Fi Station → router nhà → Server: MQTT mTLS 8883, HTTPS/WSS 443 | Thiết bị **duy nhất** giữ Wi-Fi thật. Gom số đo, kiểm MAC/giờ/bộ đếm, ký lớp 2, chuyển lệnh xuống node, nhận ảnh/luồng camera, hiển thị + điều khiển tại chỗ |
| **Camera cửa** | ESP32-CAM AI-Thinker (OV2640, 4 MB flash, 4 MB PSRAM) + PIR GPIO13 | ESP-NOW (sự kiện, lệnh chụp, giờ) + Wi-Fi vào **Local AP của Gateway** (ảnh, luồng MJPEG) | Chụp khi có chuyển động hoặc theo lệnh; phát luồng khi Gateway yêu cầu |
| **Node phòng khách** | PCB tự thiết kế, ESP32-S3-WROOM-1 N16R8 + SHT31 + TFT 3.5" cảm ứng + 2 chân ra module relay rời (đèn/quạt) + IR điều hoà | ESP-NOW tới Gateway | Đo nhiệt/ẩm; điều khiển đèn, quạt, điều hoà (IR, học mã); màn hình tại chỗ |

Ba quyết định chính:

1. **Node và Camera không bao giờ nói chuyện trực tiếp với Server**, không biết Wi-Fi nhà — "chỉ Gateway giữ Wi-Fi thật"
   ([WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md) §2).
2. **Không tin bên nào một mình**: Node ký số đo bằng secret của Node; Gateway **không giữ secret Node**, chỉ kiểm được MAC,
   giờ, bộ đếm rồi ký lớp 2; backend kiểm cả hai chữ ký + bộ đếm (bất biến 5).
3. **Ảnh và luồng camera đi Camera → Gateway trên Local AP**, không NAT camera ra Internet; Gateway là nơi duy nhất mở kết nối
   TLS ra ngoài. Xem từ xa: Gateway chuyển tiếp nguyên khung JPEG lên Backend qua WebSocket TLS.

---

## 2. TOPOLOGY TỔNG THỂ

```mermaid
flowchart LR
  subgraph HOME["Trong nhà"]
    LR["Node phòng khách<br/>(ESP32-S3)"]
    CAM["ESP32-CAM<br/>camera cửa"]
    subgraph GW["Gateway ESP32-S3 + LCD"]
      ESPNOW["ESP-NOW"]
      LAP["Local AP (WPA2)"]
      STA["Wi-Fi Station"]
    end
    ROUTER["Router Wi-Fi<br/>của khách"]
  end
  subgraph SERVER["Server (Docker)"]
    BR["Mosquitto :8883<br/>mTLS + ACL"]
    NG["nginx :443"]
    BE["Backend"]
  end
  CLI["Web / App"]
  LR <-->|"ESP-NOW, LMK"| ESPNOW
  CAM <-->|"ESP-NOW, LMK"| ESPNOW
  CAM -->|"ảnh + MJPEG"| LAP
  STA <-->|"WPA2"| ROUTER
  ROUTER -->|"MQTT mTLS"| BR
  ROUTER -->|"HTTPS / WSS"| NG
  BR --> BE
  NG --> BE
  BE -->|"REST + WebSocket"| CLI
```

| Chặng | Kênh | Bảo vệ |
|---|---|---|
| Node ↔ Gateway | ESP-NOW | CCMP bằng LMK riêng mỗi node (nạp NVS, thiếu LMK → Gateway từ chối peer); lọc MAC; chống trùng `seq`; số đo ký `v2|sn` + `ctr` bằng secret Node |
| Camera ↔ Gateway (lệnh, sự kiện, giờ) | ESP-NOW | Như trên |
| Camera → Gateway (ảnh) | HTTP trên Local AP | WPA2 của Local AP + chữ ký `v2|cam-up` + `X-Counter`; chỉ nhận trên interface AP |
| Gateway ← Camera (luồng) | HTTP MJPEG trên Local AP, Gateway kéo về | WPA2 + Gateway ký `v2|cam-stream` + `ctr`; camera chỉ phục vụ 1 luồng |
| Gateway → Server (số đo, heartbeat, ack, sự kiện) | MQTT TLS 8883 | **mTLS** (cert client CN = `gateway_id`, broker ACL theo CN, CRL) + HMAC v2 mọi gói |
| Gateway → Server (ảnh, số đo dự phòng) | HTTPS 443 | TLS kiểm CA nhúng + tên host; chữ ký trong header (ảnh có sha256) |
| Gateway → Server (luồng từ xa) | WebSocket TLS 443 | TLS + header HMAC gateway; chỉ mở khi có người xem |
| Server → Gateway (lệnh) | MQTT | HMAC secret gateway + `ts` ±300 s + `command_id` dùng một lần |
| Server → Client | REST, WebSocket | Cookie phiên (web), Bearer (mobile); RBAC 2 tầng |

Mobile **không** kết nối MQTT (bất biến 7); sự kiện realtime đi WebSocket `/api/mobile/ws`.

---

## 3. GATEWAY — ESP32-S3-TOUCH-LCD-4.3B-BOX

### 3.1. Thông số liên quan tới thiết kế

| Hạng mục | Thông số | Dùng trong đồ án |
|---|---|---|
| SoC | ESP32-S3-WROOM-1-N16R8, Xtensa LX7 2 nhân 240 MHz | Nhân 0: ESP-NOW, app, nhận luồng; nhân 1: LVGL, giải nén JPEG, HTTPS uplink |
| Bộ nhớ | 512 KB SRAM, **16 MB flash**, **8 MB PSRAM** octal | 2 slot OTA 6 MB; PSRAM chứa framebuffer LCD, 4 bộ đệm JPEG 200 KB, mbedTLS |
| Không dây | Wi-Fi 2.4 GHz b/g/n, BLE 5 | STA lên router + SoftAP cho camera + ESP-NOW cho node (cùng một radio, cùng kênh) |
| Màn hình | 4.3" IPS 800×480, RGB song song | Bảng điều khiển tại chỗ (§3.3) |
| Cảm ứng | GT911 điện dung, I2C | Thao tác trên màn hình |
| RTC | PCF85063 + pin CR927 | Có giờ ngay khi khởi động, trước cả khi có mạng (§7) |
| Thẻ nhớ | Khe TF | **Chưa dùng** |
| Vào/ra cách ly | 2 DI, 2 DO (5–36 V) | Chưa dùng (dự phòng còi, tiếp điểm cửa có dây) |
| Bus mở rộng | CAN, RS485, I2C | Chưa dùng |
| Nguồn | DC 7–36 V hoặc USB-C 5 V; cổng pin Li-ion 3,7 V | |

### 3.2. Ràng buộc phần cứng cần nhớ khi viết firmware

- **Gần như hết GPIO trống** (LCD RGB, cảm ứng, TF, CAN, RS485, USB). Gateway **không** đọc cảm biến trực tiếp — cảm biến ở node.
- **I2C dùng chung** cho cảm ứng, RTC, header → một driver bus (`gw_i2c`, driver `driver/i2c.h` cũ theo code Waveshare) có mutex.
- **Framebuffer RGB ở PSRAM**: khi ghi flash (OTA, NVS) cache tắt tạm thời → dùng bounce buffer (`EXAMPLE_LCD_RGB_BOUNCE_BUFFER_HEIGHT`),
  `CONFIG_SPIRAM_FETCH_INSTRUCTIONS`, `CONFIG_SPIRAM_RODATA`, chống xé hình bật.
- **Một radio cho STA + SoftAP + ESP-NOW** → cả ba chạy **cùng kênh của router**; Node phải tự dò kênh (§5.1).
- **Chỉ Wi-Fi 2.4 GHz** ([PRD](../PRD_SMART_HOME.md) §9.1).
- Chân LCD đã đảo lại theo bản mạch (commit 2026-11-20, "đảo chân lcd") — build đạt, chưa nạp lại.

### 3.3. Màn hình tại chỗ

Giao diện LVGL 8.4, tiếng Việt (bất biến 10), font Montserrat + font tiếng Việt. Màn hình là **kênh điều khiển cục bộ**, không thay app.

| Trang | Nội dung (đang có) |
|---|---|
| **Camera** | Khung trực tiếp 448×336 (giải nén `esp_new_jpeg`), số khung/giây, nhãn "Đang được xem từ xa" khi có phiên relay; tự chuyển sang trang này khi có chuyển động. Rời trang → dừng luồng LCD (luồng vẫn chạy nếu có người xem từ xa) |
| **Phòng khách** | Nhiệt độ, độ ẩm; công tắc quạt, điều hoà, đèn — gửi lệnh tại chỗ qua ESP-NOW (`command_id` tiền tố `gw-`) |
| **Thiết bị** | Bảng node/camera: liên kết 3 mức, RSSI, lần cuối thấy |

Quy tắc:

- Thao tác tại chỗ đi thẳng ESP-NOW tới Node (không qua server). Server biết nhờ số đo kế tiếp mang trạng thái tải mới →
  `user_behavior_logs` `source = local` (không có audit log riêng cho thao tác tại chỗ).
- Màn hình **không** hiển thị secret, mật khẩu Wi-Fi, token (bất biến 1, 2).
- **Chưa làm:** trang Ghép nối (cửa sổ 60 s), trang Cài đặt (trạng thái mạng, phiên bản firmware, khôi phục cài đặt gốc 2 bước), mã PIN.

Chi tiết từng ô, quy tắc liên kết 3 mức, ý nghĩa RSSI: [MAN_HINH_GATEWAY](../guides/MAN_HINH_GATEWAY.md).

### 3.4. Phân vùng flash (16 MB) — `partitions_gateway.csv`

| Phân vùng | Kích thước | Ghi chú |
|---|---|---|
| `nvs` | 24 KB | identity, Wi-Fi, Local AP, cloud (URI, `home_id`, cert/key MQTT), danh sách node/camera, `seen`, `sec` — **chưa mã hoá** |
| `otadata` | 8 KB | |
| `phy_init` | 4 KB | |
| `ota_0`, `ota_1` | 6 MB × 2 | 2 slot, rollback bootloader bật |
| `storage` | 3712 KB (spiffs) | Dành cho font/ảnh/log — chưa dùng |
| `log` | 256 KB (type 0x40) | Log vòng — chưa dùng |

Khung chung OTA/NVS: [Firmware](EMBEDDED_ARCHITECTURE_ESP_IDF.md) §14–16.

---

## 4. NODE

### 4.1. Nguyên tắc chung cho mọi node

- Giao tiếp với Gateway bằng **ESP-NOW**; không giữ Wi-Fi thật (Camera chỉ biết Local AP), không biết địa chỉ Server.
- Mỗi thiết bị có `device_id` + secret riêng ở NVS (`identity/device_uuid`, `identity/device_secret`), do người đăng ký nhập trên
  server (bất biến 1: secret không bao giờ hiện lại).
- Node ký số đo `HMAC-SHA256(secret node, "v2|sn|<device_id>|<ts>|<ctr>|<sha256_hex(data)>")`, hex thường (bất biến 5). Camera ký
  chặng Camera ↔ Gateway bằng `v2|cam-up|…`/`v2|cam-stream|…`. Bộ đếm `ctr` từ `sm_counter` (dùng chung 3 board).
- Không có NTP — giờ lấy từ Gateway (§7).
- Heartbeat 30 s (`uptime`, `rssi`, `fw_version`).

### 4.2. Camera cửa — ESP32-CAM

| Hạng mục | Giá trị | Ghi chú |
|---|---|---|
| SoC | ESP32 2 nhân 240 MHz | `esp32` target |
| Bộ nhớ | 4 MB flash, 4 MB PSRAM | 3 frame buffer PSRAM, `CAMERA_GRAB_LATEST` |
| Cảm biến ảnh | OV2640, JPEG phần cứng | Ảnh chụp SVGA 800×600 q=12 (~20–60 KB); luồng theo yêu cầu của Gateway (`fs=vga` mặc định, `qvga` tuỳ chọn) |
| Đèn flash | LED trắng GPIO4 (LEDC PWM 20 %) | Dùng làm đèn báo đang chạy; tạm dừng khi phát luồng |
| PIR | HC-SR501 trên **GPIO13** | Bỏ 30 s đầu (ổn định), nghỉ 10 s giữa 2 sự kiện |
| Nạp code | Không có USB-UART | Đế ESP32-CAM-MB hoặc USB-TTL, GPIO0 xuống GND khi nạp |
| Nguồn | 5 V ≥ 2 A riêng + tụ lọc | Dòng đỉnh Wi-Fi + flash gây brownout nếu nguồn yếu |

Hai kênh song song trên cùng radio:

| Kênh | Nội dung | Lý do |
|---|---|---|
| **ESP-NOW** | PING/TIME_SYNC, HEARTBEAT, `EVENT motion`, `CMD snapshot`, `CMD_ACK` | Cùng cơ chế với node khác |
| **Wi-Fi Station → Local AP** | `POST /local/camera/snapshot` (ảnh), phục vụ `GET /stream` (MJPEG) | Khung ESP-NOW ≤ 250 byte, không chở được ảnh |

Camera **chỉ** vào Local AP của Gateway (NVS `wifi/*` là thông tin Local AP), không bao giờ biết Wi-Fi nhà.

### 4.3. Node phòng khách

PCB nhóm tự thiết kế, ESP32-S3-WROOM-1 N16R8 (16 MB, PSRAM octal 8 MB), nạp và xem log qua USB native. Chân theo sơ đồ nguyên lý 2026-12-06, lấy từ Kconfig
"Node S3: …" (`components/board/Kconfig.projbuild`); bảng đấu dây: [README của Node](../../firmware/esp32_s3_firmware_node/README.md).

| Nhóm | Thiết bị | Chân ESP32-S3 | Firmware |
|---|---|---|---|
| Cảm biến | SHT31 nhiệt/ẩm (I2C, tự dò 0x44/0x45, CRC) | SDA 15, SCL 16 (kéo lên nội) | `board_sensors`, task `climate`; gửi `temperature`, `humidity` |
| Màn hình | TFT 3.5" ILI9488 SPI 320×480 + cảm ứng XPT2046, LVGL 8.4 | SCK 12, MOSI 11, T_DO 13, LCD CS 10, RST 14, DC 9, BL 17, T_CS 8, T_IRQ 18 | `board_display` + `node_ui` |
| Điều hoà | LED IR 940 nm (RMT TX) + VS1838B (RMT RX) | TX 47, RX 21 | `node_ac`: học mã remote 10 s, phát lại sóng mang 38 kHz ([Học mã IR](../guides/HOC_MA_IR_DIEU_HOA.md)) |
| Đèn, quạt | 2 net `RELAY1`, `RELAY2` ra header, nối IN1/IN2 của module relay rời 2 kênh 12 VDC, jumper H/L đặt High (mức cao = đóng); tiếp điểm tải nằm trên module, không nằm trên PCB (đấu dây: [README của Node](../../firmware/esp32_s3_firmware_node/README.md)) | Đèn 1, Quạt 2 | `node_switches`: chống đổi < 500 ms, khôi phục sau mất điện |
| LED trạng thái | WS2812 1 bóng (RMT) — **PCB hiện tại không có chân, mặc định tắt** (`NODE_LED_ENABLE=n`) | — (gắn thêm: chân trống, mặc định 48) | `node_status_led` (chỉ chạy khi bật): xanh dương khởi động · đỏ nháy chưa ghép · vàng nháy đang tìm Gateway · xanh lá đã liên kết |
| Âm thanh | Loa qua ampli I2S MAX98357A + mic INMP441 (chưa gắn) | Loa SD 39, DIN 40, LRC 41, BCLK 42 (GAIN để trống); mic SCK 4, WS 5, SD 6 | `node_audio` — loa **bật** (âm báo bật/tắt/lỗi + âm khởi động, `NODE_SPK_ENABLE=y`), mic tắt (`NODE_MIC_ENABLE=n`) |

Nguồn điện lưới (module relay dùng 12 V, GND chung với PCB), không deep-sleep. Số đo gửi mỗi 10 s gồm cả trạng thái tải: `temperature`,
`humidity`, `lamp`, `fan`, `ac` (bật/tắt), `ac_temp` (°C), `ac_codes` (bitmask mã IR đã học). Lệnh `action` và
trường số đo của từng thiết bị: [API_DESIGN](../API_DESIGN.md) §11.

---

## 5. GIAO THỨC TỪNG CHẶNG

### 5.1. Node ↔ Gateway: ESP-NOW

**Kênh Wi-Fi.** ESP-NOW chạy trên kênh mà Gateway đang nối router; Node không biết trước:

1. Khởi động: thử kênh đã lưu (NVS `pairing/channel`), gửi `PING` tới MAC Gateway (NVS `pairing/gateway_mac`).
2. Không có phản hồi → dò lần lượt kênh 1–13; thấy thì lưu kênh mới.
3. Mất phản hồi liên tiếp `NODE_LINK_MAX_FAILS` (3) lần → dò lại. Router đổi kênh được xử lý tự động.

**Mã hoá.** Mỗi node/camera là một peer mã hoá với LMK riêng (16 byte, 32 hex) — **nạp tĩnh** ở cả hai đầu: Gateway
`nodes/<i>_lmk`, Node `pairing/session_key`. Thiếu LMK → Gateway từ chối thêm peer (trừ cờ DEV `*_ESPNOW_ALLOW_UNENCRYPTED`).
`CONFIG_ESP_WIFI_ESPNOW_MAX_ENCRYPT_NUM = 8` → tối đa 8 thiết bị/Gateway (`GW_REGISTRY_MAX`). PMK dùng mặc định (V-09).
**Chưa làm:** cấp LMK bằng phiên ghép nối ECDH ([WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md) §6, §9).

**Khung tin** (`firmware/common/espnow_proto`), ≤ 250 byte:

| Trường | Kiểu | Ý nghĩa |
|---|---|---|
| `ver` | uint8 | Phiên bản khung = 1 |
| `type` | uint8 | Loại (bảng dưới) |
| `seq` | uint16 | Bên nhận bỏ gói trùng trong cửa sổ 8 gói; Gateway bắt đầu `seq` ngẫu nhiên sau mỗi lần khởi động |
| `body` | JSON thu gọn | ≤ 246 byte |

| `type` | Hướng | Body |
|---|---|---|
| `PING` 0x01 | Node/Camera → GW | `{}` — xin giờ |
| `TIME_SYNC` 0x02 | GW → Node/Camera | `{ts}` |
| `HEARTBEAT` 0x03 | Node/Camera → GW | `{uptime, rssi, fw_version}` |
| `TELEMETRY` 0x10 | — | Chữ ký v1 cũ — **Gateway bỏ** |
| `EVENT` 0x11 | Camera → GW | `{event:"motion", ts}` |
| `TELEMETRY_V2` 0x12 | Node → GW | `{"sn_timestamp":T,"sn_ctr":C,"sn_hmac":"<64 hex>","data":{…}}` |
| `CMD` 0x20 | GW → Node/Camera | `{command_id, action, ts?, params?}` |
| `CMD_ACK` 0x21 | Node/Camera → GW | `{command_id, status, power?}` |
| `PAIR_*` 0x30–0x33 | — | Ghép nối tự động — **chưa làm** |

Trong `TELEMETRY_V2`, `"data"` **phải là khoá cuối và không có khoảng trắng**: Gateway cắt nguyên văn đoạn đó làm `data_raw`
gửi server (không parse rồi dựng lại — dựng lại có thể đổi byte làm hỏng chữ ký Node). Không có `sensor_id` trong khung: Gateway
biết node qua MAC đã ghép. Gói đầy đủ của Node phòng khách (7 khoá trạng thái + 2 số đo) ≈ 230 byte với `device_id` 14 ký tự.

Gateway kiểm `TELEMETRY_V2` (`gw_espnow.c` `handle_telemetry_v2`): đúng là node · `sn_timestamp`/`sn_ctr` số nguyên hợp lệ,
`sn_hmac` 64 hex · `"data"` là khoá cuối và là object dùng hết đoạn tới `}` cuối · Gateway đã có giờ · `|now − ts| ≤ 300 s` ·
`sn_ctr` > `last_ctr` của node (RAM). Gateway **không kiểm chữ ký Node** (không có secret).

### 5.2. Camera → Gateway: HTTP trên Local AP

```
POST http://<ip-gateway-trên-Local-AP>/local/camera/snapshot
X-Device-Id: <camera device_id>
X-Timestamp: <unix_ts>
X-Counter: <ctr>
X-Signature: HMAC-SHA256(secret_camera, "v2|cam-up|<device_id>|<unix_ts>|<ctr>|<trigger>|<command_id hoặc rỗng>")
X-Trigger: motion | request
X-Command-Id: <command_id nếu chụp theo lệnh>
Content-Type: image/jpeg

<JPEG ≤ 200 KB>
```

- Gateway (`gw_local_http.c`) chỉ nhận trên **IP Local AP**, kiểm theo thứ tự: camera đã ghép → Gateway có giờ → `ts` ±300 s →
  chữ ký (thời gian hằng) → `ctr` > `last_ctr` của camera (RAM; sau khởi động sàn `(now − 300) × 1000`) → kích thước ≤ 200 KB →
  thân bắt đầu `FF D8`. **Kiểm xong header mới đọc thân**; `last_ctr` chỉ cập nhật sau khi nhận đủ thân hợp lệ. Mọi lỗi xác thực
  trả cùng `401 AUTH_FAIL` (không nói lý do).
- Chặng này không TLS: nội dung ảnh dựa vào WPA2 của Local AP; chữ ký phủ camera, trigger, `command_id`, `ctr` (gói bắt được không
  phát lại, không đổi thành lệnh khác) nhưng **chưa băm nội dung ảnh** (V-10). Ảnh Gateway → Server thì có sha256 trong chữ ký.
- Không còn chữ ký cũ `<device_id>:<unix_ts>` → Camera và Gateway phải nạp cùng lúc.

### 5.3. Gateway → Server

| Dữ liệu | Kênh | Topic / endpoint | Chữ ký | Backend |
|---|---|---|---|---|
| Số đo | MQTT QoS 1 | `gateway/<gw>/data` — envelope `{"v":2, gateway_id, gw_timestamp, gateway_ip, gw_hmac, sensor_payload:{sensor_id, sn_timestamp, sn_ctr, sn_hmac, data_raw}}` | `v2|gw|<gw>|<ts>|<ip>|<sensor_id>|<ctr>|<sn_hmac>` (phủ chữ ký Node) | `telemetry/features/ingest-mqtt` |
| Số đo dự phòng | HTTPS | `POST /api/device/data` (cùng envelope) khi MQTT rớt | như trên | `telemetry/features/ingest-http` |
| Heartbeat | MQTT QoS 0, 30 s | `home/<h>/gateway/<gw>/heartbeat` `{"v":2, ts, ctr, hmac, body_raw}`; `body_raw` = `{uptime, ip, fw_version, nodes:[{device_id, online, fw_version?}]}` | `v2|hb|<gw>|<ts>|<ctr>|<sha256_hex(body_raw)>` | `devices/features/gateway-heartbeat` |
| Ack lệnh | MQTT QoS 1 | `home/<h>/gateway/<gw>/device/<dev>/command/ack` `{"v":2, command_id, status, power?, ts, hmac}` | `v2|ack|<gw>|<dev>|<command_id>|<status>|<power>|<ts>` | `control/features/command-ack` |
| Sự kiện camera | MQTT QoS 1 | `home/<h>/gateway/<gw>/device/<cam>/camera/event` `{"v":2, type:"motion", ts, snapshot_id?, hmac}` | `v2|evt|<gw>|<cam>|<type>|<ts>|<snapshot_id>` | `camera/features/camera-event` |
| Ảnh camera | HTTPS | `POST /api/device/camera/snapshot`, header `X-Gateway-Id/X-Device-Id/X-Timestamp/X-Trigger/X-Command-Id/X-Signature`, thân JPEG; trả `snapshot_id` | `<gw>:<ts>:<cam>:<trigger>:<command_id>:<sha256 ảnh>` | `camera/features/ingest-snapshot` |
| Khung trực tiếp | WSS | `/api/device/camera/live`, header HMAC `<gw>:<ts>:<cam>:<session_id>`, mỗi tin nhị phân = 1 khung JPEG | | `camera/features/live-relay` |

Ảnh đi HTTPS (không MQTT) vì payload nhị phân 20–200 KB: base64 qua MQTT tăng ~33 % và chiếm bộ nhớ broker; HTTP có sẵn giới
hạn kích thước, mã lỗi, retry. Gateway kiểm chứng chỉ server bằng CA nhúng (không có tuỳ chọn bỏ kiểm, bất biến 3).
`home_id` trên topic lấy từ NVS `cloud/home_id` (hoặc học từ lệnh hợp lệ đầu tiên).

### 5.4. Luồng trực tiếp Camera → Gateway (xem trên màn hình)

Camera chạy HTTP server phát **MJPEG** (`multipart/x-mixed-replace`); **Gateway là bên kéo**: chỉ khi (LCD đang ở trang Camera)
**hoặc** (có phiên xem từ xa) mới mở kết nối — không ai xem thì camera không phát.

```
GET http://<ip-camera-trên-Local-AP>/stream?fs=vga&q=12
X-Device-Id: <camera device_id>
X-Timestamp: <unix_ts>
X-Counter: <ctr>
X-Signature: HMAC-SHA256(secret_camera, "v2|cam-stream|<device_id>|<unix_ts>|<ctr>|<fs>|<q>")
```

- Gateway giữ secret camera (để kiểm `cam-up`) nên ký yêu cầu luồng bằng chính secret đó. `fs`/`q` là giá trị đã chuẩn hoá
  (`CONFIG_GW_CAMERA_LIVE_FRAMESIZE` VGA mặc định / QVGA; `CONFIG_GW_CAMERA_LIVE_QUALITY` 12). Camera kiểm: id của chính nó →
  ±300 s → chữ ký → `ctr` tăng ngặt; sai → 401.
- Camera chỉ cho **1 luồng** cùng lúc (luồng thứ hai → 409), ≤ 20 khung/s (`CAM_STREAM_MAX_FPS`). LCD và relay từ xa dùng chung
  luồng Gateway đã kéo.

Đường ống trên Gateway:

```
camera ─MJPEG→ gw_live (nhân 0): ghi vào 1 trong 4 bộ đệm JPEG PSRAM (4 × 200 KB), trao con trỏ có đếm tham chiếu
                 ├─ LCD ở trang Camera → gw_decode (nhân 1): khung mới nhất → esp_new_jpeg → RGB565 448×336 → LVGL
                 └─ có người xem từ xa → gw_relay (nhân 0): ≤ 15 khung/s → WSS /api/device/camera/live
```

- Mỗi nơi tiêu thụ chỉ giữ **khung mới nhất**, khung cũ chưa kịp xử lý bị thay (log `dropped … (replaced)`) → không trễ dần.
- ESP32-S3 không có giải mã JPEG phần cứng → `espressif/esp_new_jpeg` giải nén **và** thu nhỏ 640×480 → 448×336 (tỉ lệ 0,7)
  trong một lần; `TJpgDec` (ROM) giữ làm dự phòng (`GW_UI_JPEG_TJPGD`).
- Relay chép khung sang bộ đệm riêng (WebSocket của ESP-IDF mask dữ liệu tại chỗ khi gửi).

| Thông số | Giá trị |
|---|---|
| Độ phân giải | VGA 640×480 (QVGA tuỳ chọn) |
| JPEG | q = 12 (khung ~15–40 KB) |
| Khung/giây | Đo gốc 2026-11-08 (TJpgDec, 1 task): ≈ 3,3 fps. Sau khi tách 3 task + `esp_new_jpeg` (2026-11-13): luồng mượt hơn trên board — **chưa ghi số đo chính thức** |
| Băng thông Local AP | ~1,2–2,4 Mbps ở 10 fps (không tốn Internet) |

### 5.5. Xem từ xa trên Web user và Mobile

Gateway **chuyển tiếp nguyên khung JPEG** (không giải nén, không nén lại); Backend phát lại cho người xem, chỉ trong RAM.
WebRTC/RTSP không phù hợp (ESP32 không đủ tài nguyên mã hoá H.264; Backend không nối ngược vào mạng nhà được).

```mermaid
sequenceDiagram
  participant V as Web / Mobile
  participant S as Backend
  participant G as Gateway S3
  participant C as ESP32-CAM
  V->>S: WS /api/portal|mobile/cameras/:id/live (cookie + Origin / khung auth Bearer)
  S->>S: kiểm role trong nhà (OWNER/MEMBER), tạo session_id
  S->>G: MQTT …/device/<cam>/command {command_id = session_id, action: "live_start"}
  G->>C: GET /stream (v2|cam-stream) nếu chưa kéo
  G->>S: WSS /api/device/camera/live (HMAC gateway + session_id)
  loop mỗi khung (≤ 15 fps)
    C-->>G: JPEG
    G-->>S: JPEG
    S-->>V: JPEG
  end
  V->>S: người xem cuối rời → chờ 10 s
  S->>G: live_stop → Gateway đóng WSS; ngừng kéo nếu LCD cũng không xem
```

| Hạng mục | Hiện trạng |
|---|---|
| Endpoint Gateway → Backend | WSS `/api/device/camera/live`, header HMAC `<gateway_id>:<ts>:<device_id>:<session_id>` — **có** |
| Endpoint Web user | WS `/api/portal/cameras/:deviceId/live`, cookie `sh_user` + kiểm `Origin` (chống CSWSH) — **có** |
| Endpoint Mobile | WS `/api/mobile/cameras/:deviceId/live`, khung `auth` đầu tiên mang access token — **có** (2026-11-16) |
| Phiên | Backend làm chủ (RAM): người xem đầu → `live_start` (Gateway không ack); người xem cuối rời → 10 s → `live_stop`. Chưa có uplink sau 10 s → gửi lại `live_start`; 20 s → `camera_unavailable` (đóng 4408). Người xem chậm (> 256 KB đệm) → bỏ khung |
| Ai được xem | OWNER, MEMBER. Không Admin/Operator (quyền riêng tư; không có endpoint live cho console). Camera mô phỏng → 4501 |
| Trên LCD | Nhãn "Đang được xem từ xa"; một luồng camera cho cả LCD và relay; chỉ giải nén khi LCD đang xem |
| Không lưu | Không ghi luồng xuống đĩa (ghi hình ngoài phạm vi V2) |

### 5.6. Server → Client

Backend ghi `sensor_data`, phát sự kiện nội bộ; console đọc qua `/api/dashboard/**`, web khách `/api/portal/**` (poll 2 s), app
`/api/mobile/**` + WebSocket `/api/mobile/ws`. Ảnh camera trả qua `GET /snapshots/:id/image` có kiểm quyền theo nhà (không thuộc
nhà → 404, bất biến 6).

---

## 6. LUỒNG DỮ LIỆU CHÍNH

### 6.1. Số đo phòng khách (mỗi 10 s)

```mermaid
sequenceDiagram
  participant N as Node phòng khách
  participant G as Gateway S3
  participant B as Broker (mTLS)
  participant S as Backend
  participant M as App / Web
  N->>N: đọc SHT31 + trạng thái tải → data (không khoảng trắng)
  N->>N: ctr = sm_counter_next; ký v2|sn (secret Node)
  N->>G: ESP-NOW TELEMETRY_V2 (CCMP/LMK)
  G->>G: MAC đã ghép, seq mới, "data" khoá cuối, ts ±300 s, ctr tăng
  G->>G: ký v2|gw phủ sn_hmac; cập nhật trang Phòng khách
  G->>B: gateway/<gw>/data (QoS 1)
  B->>S: ingest-mqtt: kiểm topic = gateway_id, 2 chữ ký, quan hệ GW–node, last_ctr
  S->>S: sensor_data; tải đổi → user_behavior_logs (local)
  S-->>M: WS telemetry / device_state (app); poll (web)
```

MQTT rớt → hàng đợi `gw_uplink` → `POST /api/device/data` (cùng envelope, cùng hàm kiểm ở backend).

### 6.2. Chuyển động → chụp ảnh

```mermaid
sequenceDiagram
  participant C as ESP32-CAM
  participant G as Gateway S3
  participant S as Backend
  participant M as App / Web
  C->>C: PIR kích hoạt
  C->>G: ESP-NOW EVENT {motion}
  C->>C: chụp JPEG SVGA
  C->>G: POST /local/camera/snapshot (v2|cam-up, X-Counter)
  G->>G: ghép ảnh với sự kiện (chờ ≤ 5 s); LCD chuyển trang Camera
  G->>S: HTTPS POST /api/device/camera/snapshot (chữ ký phủ sha256 ảnh)
  S-->>G: snapshot_id
  G->>S: MQTT …/camera/event {motion, snapshot_id} (v2|evt)
  S-->>M: thông báo CAMERA_MOTION (chống lặp 60 s/camera) + sự kiện camera_snapshot
```

Mất Internet: ảnh/sự kiện **không** được đệm (bỏ, có log) — đệm vào thẻ TF là việc chưa làm (§7).

### 6.3. Lệnh điều khiển từ app/web

```mermaid
sequenceDiagram
  participant M as App / Web
  participant S as Backend
  participant G as Gateway S3
  participant N as Node phòng khách
  M->>S: POST /devices/:id/commands (requireDeviceAccess control_device)
  S->>G: MQTT …/device/<dev>/command {command_id, action, ts, hmac}
  G->>G: token hợp lệ, ts ±300 s, HMAC (thời gian hằng), command_id chưa có trong 16 lệnh gần nhất
  G->>N: ESP-NOW CMD {command_id, action, ts}
  N->>N: ts ±30 s, command_id mới → relay / IR
  N->>G: CMD_ACK {command_id, status, power}
  G->>S: MQTT …/command/ack (v2|ack)
  S-->>M: 200 + trạng thái mới
```

- Backend chờ ack 5 s (học mã IR 15 s); Gateway chờ Node 3 s (`GW_NODE_ACK_TIMEOUT_MS`; học IR 14 s), quá thì ack `error`.
- Gateway gửi lại cùng `command_id` → Node trả **đúng ack cũ** từ bộ đệm 8 ack (idempotent, không đổi trạng thái hai lần).
- `action` thiết bị con: `<node>-lamp|fan` `turn_on/off`; `<node>-ac` thêm
  `set_temp_16..30`, `learn_off`, `learn_t<NN>`. Camera: `snapshot` (ảnh đi như §6.2 kèm `X-Command-Id`, ack sau khi ảnh tới Gateway).

---

## 7. ĐỒNG BỘ THỜI GIAN VÀ CHẠY KHI MẤT INTERNET

Mọi chữ ký có `ts` ±300 s (Node ↔ Gateway lệnh ±30 s) nên mọi thiết bị phải có giờ đúng.

| Thiết bị | Nguồn thời gian |
|---|---|
| Gateway | RTC PCF85063 lúc khởi động → SNTP (`GW_SNTP_SERVER`, mặc định `pool.ntp.org`) khi có Internet → ghi lại RTC |
| Node, Camera | Không NTP. Gateway gửi `TIME_SYNC {ts}` khi nhận `PING`, sau mỗi `CMD_ACK` và sau heartbeat; chưa có giờ → Node `PING` mỗi 5 s, không gửi số đo |

Khi mất Internet (đang có):

- Gateway vẫn nhận số đo node, cập nhật LCD, cho điều khiển tại chỗ trên LCD và trên màn hình Node.
- Số đo/ảnh không gửi được thì **bỏ** (có log). Heartbeat dừng → backend đánh dấu offline sau 90 s.
- Node dùng điện lưới; pin Li-ion của BOX (nếu lắp) giữ Gateway khi cúp điện ngắn.

**Chưa làm:** đệm số đo/ảnh vào thẻ TF rồi gửi bù (vướng cửa sổ 300 s ở backend — Q3); kiểm chéo giờ SNTP với header `Date` của
server qua TLS (V-14).

---

## 8. TỔ CHỨC FIRMWARE

| Project | Thư mục | Target | Thành phần chính |
|---|---|---|---|
| Gateway | `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting` (dựng trên ví dụ LVGL của Waveshare) | `esp32s3` | Wi-Fi AP+STA, ESP-NOW, esp-mqtt mTLS, HTTP server Local AP (nhận ảnh), HTTP client kéo MJPEG, `esp_new_jpeg`, HTTPS + WSS client, LVGL 8.4 + LCD RGB/GT911/RTC |
| Camera | `firmware/esp32_cam` | `esp32` | `esp32-camera`, ESP-NOW, Wi-Fi STA (Local AP), HTTP client (gửi ảnh), HTTP server `/stream`, PIR, LED |
| Node phòng khách | `firmware/esp32_s3_firmware_node` | `esp32s3` | ESP-NOW, SHT31, ILI9488 + XPT2046 + LVGL 8.4, IR (RMT), relay (qua module rời), WS2812 (RMT, tắt), I2S (loa bật, mic tắt) |
| Dùng chung | `firmware/common/{security_manager, espnow_proto}` | — | Chữ ký v2, `sm_counter`, khung ESP-NOW — kéo vào bằng `EXTRA_COMPONENT_DIRS` |

- **Framework:** ESP-IDF 5.4 cho cả ba, build bằng `idf.py` ([ESP_IDF_BUILD](../guides/ESP_IDF_BUILD.md)); không còn PlatformIO.
  Chưa có job CI cho firmware.
- **Bí mật/cấu hình:** ở **NVS**, nạp từ `nvs_dev.csv` (gitignored, mẫu `nvs_dev.csv.example`) bằng `nvs_partition_gen` +
  `parttool.py`; không còn `include/config_*.h` (bất biến 3 vẫn cấm đọc/commit các file đó nếu còn sót ở máy dev).
  CA MQTT nhúng lúc build (`certs/mqtt_ca.crt`).
- **Phân tầng + task:** [Firmware](EMBEDDED_ARCHITECTURE_ESP_IDF.md) §7–§8.

---

## 9. HIỆN TRẠNG VÀ LỘ TRÌNH

| Bước | Việc | Trạng thái |
|---|---|---|
| 1 | Gateway S3: Wi-Fi, MQTT TLS, giữ payload `gateway/+/data` | **Xong**, đã chạy trên board |
| 2 | ESP-NOW + khung `espnow_proto`; bỏ Broker 1 | **Xong** (2026-11-13 gỡ Broker 1) |
| 3 | Lệnh + ack trên Gateway và Node | **Xong**, đã chạy (IR điều hoà); relay build đạt |
| 4 | Giao diện LVGL Gateway (3 trang) | **Xong** |
| 5 | Camera: ESP-NOW + Local AP + ảnh tới Gateway; backend endpoint ảnh | **Xong**, đã chạy trên board (2026-11-08) |
| 5b | Luồng MJPEG Camera → LCD Gateway | **Xong**, đã chạy; tối ưu 3 task + `esp_new_jpeg` (2026-11-13) |
| 5c | Xem từ xa web + mobile | **Đã viết** (web 2026-11-13, mobile 2026-11-16), chưa thử đầu-cuối |
| 6 | Node phòng khách trên PCB thật (tải thật) | **Xong phần code**; màn hình, SHT31, ESP-NOW, IR đã chạy; relay build đạt; PCB mới (2 header sang module relay rời) đã chạy (2026-12-03, theo xác nhận của nhóm), đóng/cắt tải qua module chưa có kết quả thử được ghi lại. Chân đổi theo sơ đồ nguyên lý 2026-12-06 (relay 1/2, màn hình 8–14 + 17/18, SCL 16, IR 21/47, loa 39–42; bỏ WS2812): build đạt, **chưa nạp lên board** |
| 6b | Bảo mật thiết bị: mTLS + ACL, chữ ký v2 + bộ đếm (2026-11-16) | **Build đạt**, chưa nạp lại board |
| 7 | Ghép nối ECDH, provisioning BLE/SoftAP, OTA thật, đệm TF | **Chưa làm** — [WiFi Provisioning](SMART_HOME_WIFI_PROVISIONING.md), [Firmware](EMBEDDED_ARCHITECTURE_ESP_IDF.md) §12–14 |
| 8 | Hardening production (Secure Boot, Flash Encryption, NVS Encryption) | **Chưa làm** — [Production Hardening](PRODUCTION_HARDENING.md) |

Topic số đo vẫn là `gateway/<gw>/data`; đổi sang `home/<h>/gateway/<gw>/device/<dev>/telemetry` theo
[Backend](../architecture/BACKEND_REFACTOR_SMARTHOME.md) §10.4 khi làm bước 7 (backend subscribe cả hai trong giai đoạn chuyển).

---

## 10. CÂU HỎI CÒN MỞ

| # | Câu hỏi | Trạng thái / đề xuất |
|---|---|---|
| Q1 | Phần cứng Node phòng khách | **Đã chốt** (2026-11-13, §4.3) |
| Q2 | Module camera, PIR | **Đã chốt**: AI-Thinker + HC-SR501 trên GPIO13 |
| Q3 | Dữ liệu đệm khi mất Internet bị backend từ chối vì quá 300 s | **Mở**. Đề xuất: trường `buffered: true` + cửa sổ riêng ở backend, chống trùng bằng `ctr` (đã có bộ đếm tăng ngặt nên phát lại vẫn bị chặn) — thống nhất với [Bảo mật](../SECURITY_ARCHITECTURE.md) trước khi làm |
| Q4 | Dùng DI/DO của Gateway (còi, tiếp điểm cửa có dây)? | Chưa dùng ở V2 |
| Q5 | Thao tác trên màn hình Gateway cần mã PIN? | Không ở V2; thao tác tại chỗ được ghi gián tiếp qua số đo (`source = local`) |
| Q6 | Xem từ xa ở V2? | **Đã làm** web + mobile; còn thử đầu-cuối |
| Q7 | Ai được xem live camera | **Đã chốt**: OWNER, MEMBER (đổi 2026-12-04: trước là OWNER, CONTROLLER, VIEWER) |
| Q8 | fps thực tế VGA trên S3 | Đo gốc 3,3 fps; sau tối ưu chưa ghi số đo → đo lại khi nạp bản v2 |
| Q9 | Chặn phát lại lệnh GW → Node khi Node khởi động lại (cửa sổ 8 `seq`) | **Mở** (V-09): thêm bộ đếm đơn điệu NVS vào khung `CMD` hoặc ký lệnh bằng khoá Node |
| Q10 | Hash nội dung ảnh trong `v2|cam-up` | **Mở** (V-10): camera tính sha256 lúc chụp, thêm vào chuỗi ký |

---

## 11. NGUỒN THAM KHẢO

- Waveshare — ESP32-S3-Touch-LCD-4.3B (thông số, sơ đồ chân, ví dụ ESP-IDF/Arduino): <https://docs.waveshare.com/ESP32-S3-Touch-LCD-4.3B>
- PROE — ESP32-S3-Touch-LCD-4.3B-BOX (bản có vỏ, phụ kiện, nguồn): <https://www.proe.vn/esp32-s3-touch-lcd-4-3b-box>
- Espressif — ESP-NOW, RGB LCD (`esp_lcd`), `esp32-camera`, `esp_new_jpeg`, esp-mqtt: tài liệu ESP-IDF chính thức.
