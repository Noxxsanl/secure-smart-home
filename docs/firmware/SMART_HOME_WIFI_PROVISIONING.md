
# SMART_HOME_WIFI_PROVISIONING.md — Provisioning, ghép nối, khoá thiết bị

> **Phạm vi.** Cách đưa thiết bị từ "mới xuất xưởng" tới "đang chạy trong nhà khách": cấu hình Wi-Fi, danh tính, khoá, ghép
> Node/Camera với Gateway, đổi Wi-Fi, thay Gateway, reset. §0 mô tả **hiện trạng** (đọc lại firmware + backend ngày
> 2026-11-24); các mục sau là **thiết kế đích**, đã chỉnh cho khớp kiến trúc hiện tại (đặc biệt: Gateway **không giữ secret
> Node** — bất biến 5). Mục nào đã có trong code ghi "**Đã có**".
>
> **Mục tiêu sản phẩm:** khách chỉ nhập Wi-Fi **đúng một lần**; mọi thiết bị khác tự online. Quy mô hướng tới: hàng chục nghìn
> Gateway, multi-tenant.
>
> **Đọc kèm.** Phần cứng + giao thức từng chặng: [IoT Node Network](IOT_NODE_NETWORK.md) · kiến trúc firmware, NVS, phân vùng:
> [Firmware](EMBEDDED_ARCHITECTURE_ESP_IDF.md) · claim/activation, RBAC: [Kiến trúc sản phẩm](../SMART_HOME_PRODUCT_ARCHITECTURE.md)
> · bảng dữ liệu: [Database](../architecture/DATABASE_REFACTOR_SMARTHOME.md) · cấp phát tại xưởng, khoá trên chip:
> [Production Hardening](PRODUCTION_HARDENING.md) · nối phần cứng thật tới server: [LEN_SERVER](../guides/LEN_SERVER.md).

---

## MỤC LỤC

0. [Hiện trạng](#0-hiện-trạng)
1. [Phân tích phương án topology](#1-phân-tích-phương-án-topology)
2. [Đề xuất cuối và lý do](#2-đề-xuất-cuối-và-lý-do)
3. [So sánh giao thức Gateway ↔ Node](#3-so-sánh-giao-thức-gateway--node)
4. [Kiến trúc mạng tổng thể](#4-kiến-trúc-mạng-tổng-thể)
5. [Camera — Local AP Bridge](#5-camera--local-ap-bridge)
6. [Bảo mật — hệ thống khoá](#6-bảo-mật--hệ-thống-khoá)
7. [Cấu hình tại xưởng](#7-cấu-hình-tại-xưởng)
8. [Provisioning Wi-Fi cho Gateway](#8-provisioning-wi-fi-cho-gateway)
9. [Ghép Node](#9-ghép-node)
10. [Lắp đặt lần đầu — luồng người dùng](#10-lắp-đặt-lần-đầu--luồng-người-dùng)
11. [Đổi Wi-Fi](#11-đổi-wi-fi)
12. [Thay Gateway](#12-thay-gateway)
13. [Reset](#13-reset)
14. [Database](#14-database)
15. [API](#15-api)
16. [UX trên app](#16-ux-trên-app)
17. [Sequence tổng hợp](#17-sequence-tổng-hợp)
18. [Lỗi và phục hồi](#18-lỗi-và-phục-hồi)
19. [Nguyên tắc](#19-nguyên-tắc)
20. [Những điều cần tránh](#20-những-điều-cần-tránh)

---

## 0. HIỆN TRẠNG

### 0.1. Đã có

| Hạng mục | Hiện thực | Nơi |
|---|---|---|
| Topology "chỉ Gateway giữ Wi-Fi thật" | Node chỉ ESP-NOW; Camera chỉ vào Local AP của Gateway | firmware 3 board |
| Local AP cho camera | Gateway AP+STA; SSID/PSK ở NVS `local_ap`, thiếu thì tự sinh và lưu; WPA2; tối đa 2 kết nối | `gw_wifi.c` |
| ESP-NOW mã hoá | Peer `encrypt = true` với LMK riêng mỗi thiết bị; thiếu LMK → từ chối peer | `gw_espnow.c`, `node_link.c`, `cam_espnow.c` |
| Node tự tìm kênh | Thử kênh đã lưu → dò 1–13 bằng `PING`; lưu `pairing/channel` | `node_link.c` |
| Danh tính + secret mỗi thiết bị | NVS `identity/{device_uuid, device_secret}`; secret do người đăng ký nhập trên server, server lưu bản mã AES-256-GCM | firmware, `devices/domain/secret-box.ts` |
| Danh tính MQTT | Cert client X.509 mỗi gateway (CN = `gateway_id`), cấp bằng `infra/pki/gen_mqtt_client.sh`, nạp NVS `cloud/mqtt_cert|mqtt_key`; thu hồi bằng CRL | `infra/pki/`, `gw_config.c` |
| Đăng ký phần cứng cho khách | Trang **Đăng ký Gateway** (console) / `npm run hw:register`: nhà + OWNER + phòng + gateway + node + 4 tải + camera trong 1 transaction | `homes/features/register-gateway` |
| Claim nhà | Mã kích hoạt / QR (hash SHA-256, 1 lần, 180 ngày, giới hạn sai) | `homes/features/claim-home` |
| Đổi server | Sửa NVS `cloud/mqtt_uri`, `cloud/api_url` rồi nạp lại NVS (giữ CA) — không build lại firmware | [DEPLOY_VPS](../guides/DEPLOY_VPS.md) |

### 0.2. Cách cấp phát hiện nay (thủ công, cho demo)

```mermaid
flowchart LR
  A["Đăng ký trên console:<br/>device_id + secret (tự chọn)"] --> B["gen_mqtt_client.sh gateway_id<br/>(cert client)"]
  B --> C["Điền nvs_dev.csv:<br/>identity, wifi, local_ap, cloud, nodes / pairing"]
  C --> D["nvs_partition_gen + parttool<br/>→ nạp NVS từng board"]
  D --> E["Thiết bị online:<br/>mTLS + chữ ký v2"]
```

- LMK của một node phải giống nhau ở Gateway (`nodes/<i>_lmk`) và Node (`pairing/session_key`).
- Wi-Fi nhà chỉ nằm ở NVS Gateway (`wifi/ssid|password`); Camera giữ SSID/PSK của **Local AP** (`wifi/*` của camera).
- Nạp lại NVS → đăng ký lại trên server để đặt lại `last_ctr`.

### 0.3. Chưa làm

Provisioning Wi-Fi qua app (BLE/SoftAP), ghép Node tự động (`PAIR_*`, ECDH), cấp chứng chỉ/khoá tại xưởng, đổi Wi-Fi từ app,
thay Gateway, reset mạng từ app, `factory_reset` gateway, bảng `gateway_provision`/`device_pairing`/`provision_logs`, mã hoá
NVS. Mọi mục dưới đây (trừ chỗ ghi "Đã có") là thiết kế cho phần này.

---

## 1. PHÂN TÍCH PHƯƠNG ÁN TOPOLOGY

| Phương án | Mô tả | Ưu | Nhược | Kết luận |
|---|---|---|---|---|
| **A** — Mỗi node tự nối Wi-Fi | Mỗi thiết bị giữ SSID/mật khẩu | Firmware đơn giản; node độc lập | Khách nhập Wi-Fi N lần; N thiết bị giữ mật khẩu Wi-Fi; tốn điện; chiếm slot client của router | Loại (đây là firmware Arduino cũ, đã gỡ) |
| **B** — Chỉ Gateway nối Wi-Fi, node nói nội bộ | ESP-NOW/BLE tới Gateway | Nhập Wi-Fi 1 lần; tiết kiệm điện; ít bề mặt tấn công | Gateway là điểm lỗi duy nhất; không đủ băng thông cho camera | Tốt cho cảm biến/relay |
| **C** — Hybrid: B + mạng riêng cho thiết bị băng thông cao | Như B, camera dùng Wi-Fi qua Gateway | Giữ ưu điểm B, đáp ứng camera | Gateway phải làm "network provisioner"; cần kênh mã hoá trao cấu hình | **Chọn** |

---

## 2. ĐỀ XUẤT CUỐI VÀ LÝ DO

Chọn **phương án C**, biến thể **C2 — Local AP Bridge** (**Đã có**): Gateway bật AP nội bộ riêng (SSID/PSK do Gateway tự sinh),
camera chỉ vào AP này và chỉ nói với Gateway; Gateway chuyển ảnh/luồng lên server bằng kết nối của chính nó. Không bật NAT —
camera không ra Internet. Biến thể **C1** (Gateway chuyển mật khẩu Wi-Fi thật cho camera) chỉ giữ làm dự phòng cho camera không
vào được AP của Gateway.

| Góc nhìn | Đánh giá |
|---|---|
| Kinh doanh | Trải nghiệm lắp đặt tương đương hub thương mại (Aqara, Xiaomi): một hub giữ Wi-Fi, thiết bị con tự nối |
| UX | Nhập Wi-Fi đúng một lần (khi có provisioning qua app) |
| Bảo mật | Mật khẩu Wi-Fi thật không bao giờ rời Gateway; camera (dễ bị tháo trộm) ở mạng cách ly, bị chiếm cũng không vào được LAN nhà |
| Mở rộng | ESP-NOW không chiếm client của router; thêm node = thêm một lượt ghép |
| Bảo trì | Mọi quyết định mạng tập trung ở Gateway |

---

## 3. SO SÁNH GIAO THỨC GATEWAY ↔ NODE

| Giao thức | Băng thông | Điện | Phần cứng thêm | Camera | Cảm biến/relay | Ghi chú |
|---|---|---|---|---|---|---|
| **ESP-NOW** | Thấp (khung ≤ 250 byte) | Rất thấp | Không | ✗ | **✓ (đang dùng)** | Không cần AP, trễ ms, có CCMP theo cặp |
| BLE Mesh | Thấp | Thấp | Không | ✗ | ✓ | Stack phức tạp hơn |
| Wi-Fi Mesh | Cao | Cao | Không | ~ | ~ | Tốn điện |
| Zigbee / Thread | Thấp | Rất thấp | Có (ESP32-H2/C6) | ✗ | ✓ | Hướng Matter dài hạn |
| LoRa | Rất thấp | Rất thấp | Có | ✗ | ~ | Sai use-case trong nhà |
| UART / RS485 | Có dây | — | Dây | ✗ | ✗ | Không hợp lắp đặt sau |
| Wi-Fi qua Local AP | Cao | Cao | Không | **✓ (đang dùng cho camera)** | ~ | HTTP trên AP của Gateway |

### 3.1. Đề xuất cho hệ thống ESP32 hiện tại

- **Gateway ↔ node cảm biến/relay: ESP-NOW** (**Đã có**) — không cần phần cứng mới, đủ băng thông cho số đo/lệnh.
- **Gateway ↔ camera: Wi-Fi qua Local AP** (**Đã có**) + ESP-NOW cho sự kiện/lệnh/giờ.
- Dài hạn (ESP32-C6/H2): Zigbee/Thread cho node để hướng tới Matter — không bắt buộc.
- Nhà lớn: ESP-NOW là hình sao một bước; node xa thì thêm node lặp hoặc mesh cục bộ.

---

## 4. KIẾN TRÚC MẠNG TỔNG THỂ

```mermaid
flowchart TB
  subgraph HOME["Một Smart Home"]
    ROUTER["Router Wi-Fi của khách"]
    subgraph GW["Gateway ESP32-S3"]
      STA["Wi-Fi Station<br/>(uplink duy nhất)"]
      AP["Local AP<br/>(SSID/PSK tự sinh)"]
      EN["ESP-NOW"]
    end
    N1["Node phòng khách (có)"]
    N2["Node phòng ngủ, bếp… (mở rộng)"]
    CAM["ESP32-CAM cửa"]
    ROUTER <--> STA
    EN <-.->|"ESP-NOW, LMK"| N1
    EN <-.->|"ESP-NOW, LMK"| N2
    CAM <-->|"Wi-Fi WPA2"| AP
    CAM <-.->|"ESP-NOW"| EN
  end
  STA -->|"MQTT mTLS 8883 / HTTPS 443"| SRV["Server: broker + backend"]
```

Router của khách **chỉ có một client là Gateway**; không thiết bị nào khác biết SSID/mật khẩu thật.

---

## 5. CAMERA — LOCAL AP BRIDGE

### 5.1. Các phương án

| Phương án | Kết luận |
|---|---|
| Camera giữ Wi-Fi riêng | Loại (nhập Wi-Fi 2 lần, mật khẩu thật nằm ở thiết bị dễ bị trộm) |
| Video qua ESP-NOW/BLE | Loại (không đủ băng thông) |
| C1 — Gateway chuyển mật khẩu Wi-Fi thật cho camera | Dự phòng |
| **C2 — Camera vào Local AP của Gateway** | **Chọn — Đã có** |
| Camera tự stream lên cloud | Loại (vẫn cần Wi-Fi riêng) |

### 5.2. Hiện tại và đích

**Hiện tại:** SSID/PSK Local AP nạp tay vào NVS camera (`wifi/*`), MAC Gateway + LMK vào `pairing/*`. Camera vào AP (WPA2+), gửi
ảnh `POST /local/camera/snapshot` (ký `v2|cam-up`), phục vụ `GET /stream` (Gateway ký `v2|cam-stream`) — chi tiết
[IoT Node Network](IOT_NODE_NETWORK.md) §5.2, §5.4.

**Đích:** camera nhận thông tin Local AP **trong phiên ghép nối** (§9) thay vì nạp tay:

```mermaid
sequenceDiagram
  participant CAM as ESP32-CAM (chưa ghép)
  participant GW as Gateway (AP+STA)
  participant BE as Backend
  Note over GW: cửa sổ ghép 60 s do chủ nhà mở từ app
  CAM->>GW: PAIR_REQUEST {device_uid, ephemeral_pub, proof}
  GW->>BE: chuyển proof để backend kiểm (Gateway không có secret camera trước khi ghép)
  BE-->>GW: hợp lệ + thuộc home_id này
  GW->>CAM: ephemeral_pub của Gateway → hai bên tính khoá phiên ECDH
  GW->>CAM: AES-GCM(khoá phiên){local_ap_ssid, local_ap_psk, lmk}
  CAM->>GW: vào Local AP, gửi ảnh như hiện tại
```

---

## 6. BẢO MẬT — HỆ THỐNG KHOÁ

### 6.1. Khoá đang dùng

| Khoá / bí mật | Sinh ra | Lưu ở đâu | Dùng cho |
|---|---|---|---|
| **Secret thiết bị** (gateway, node, camera) | Người đăng ký nhập trên console / `hw:register` (≥ 32 ký tự khuyến nghị) | Thiết bị: NVS `identity/device_secret` (**chưa mã hoá**). Server: `devices.secret_key` bản mã AES-256-GCM `enc1:` (khoá `DEVICE_SECRET_KEY` ngoài DB, AAD gắn `device_id`) | HMAC v2: Node `v2|sn`; Gateway `v2|gw|hb|ack|evt`; Camera `v2|cam-up` (Gateway kiểm) |
| **Secret camera tại Gateway** | Bản sao nạp vào NVS Gateway `nodes/<i>_secret` | Gateway NVS | Kiểm ảnh `cam-up`, ký yêu cầu luồng `cam-stream`. **Không có bản sao secret Node ở Gateway** |
| **LMK** (16 byte) | Người cấp phát sinh ngẫu nhiên | Gateway `nodes/<i>_lmk` + Node/Camera `pairing/session_key` | CCMP của ESP-NOW theo cặp |
| **PMK** ESP-NOW | Mặc định ESP-IDF | Firmware | Mã hoá LMK khi trao đổi — **nên đặt riêng** (V-09) |
| **PSK Local AP** | Gateway tự sinh (hoặc NVS) | Gateway `local_ap/password`, Camera `wifi/password` | WPA2 mạng camera |
| **CA nội bộ** | `infra/pki/gen_mqtt_certs.sh` | Server; CA cert nhúng trong firmware Gateway (`certs/mqtt_ca.crt`) | Ký cert broker, nginx, backend, từng gateway |
| **Cert + khoá client MQTT** của gateway | `infra/pki/gen_mqtt_client.sh <gateway_id>` | Gateway NVS `cloud/mqtt_cert|mqtt_key` (**khoá riêng chưa được bảo vệ**) | mTLS: CN = `gateway_id` = username = client id → ACL |
| **Wi-Fi nhà** | Khách | Chỉ Gateway NVS `wifi/*` | Uplink |
| **Mã kích hoạt** | Nhân viên phát trên console | Server chỉ lưu SHA-256 (`activation_tokens.code_hash`); in tem/QR | Claim nhà (không phải khoá mạng) |
| **Bộ đếm** `ctr` | `sm_counter` mỗi thiết bị | NVS `sec/ctr_floor` | Chống phát lại (server `devices.last_ctr`) |

### 6.2. Khoá bổ sung theo thiết kế đích

| Khoá | Sinh ra | Lưu | Mục đích |
|---|---|---|---|
| **Factory identity** (khoá riêng + chứng chỉ thiết bị do CA nhà sản xuất ký) | Tại xưởng, mỗi thiết bị | Digital Signature peripheral / NVS mã hoá ([Production Hardening](PRODUCTION_HARDENING.md) §6) | Chứng minh thiết bị chính hãng khi ghép/provisioning; thay cho việc nhập secret tay |
| **Khoá phiên provisioning** | ECDH (X25519) mỗi phiên App ↔ Gateway hoặc Gateway ↔ Node | RAM, hết phiên là xoá | AES-GCM cho Wi-Fi credential, thông tin Local AP, LMK |
| **Proof-of-possession** | In trên tem Gateway | Không lưu ở client | Chống app lạ provisioning Gateway của người khác |
| **Khoá mã hoá NVS** | Sinh trên chip, bảo vệ bằng HMAC eFuse | eFuse | Mã hoá NVS ([Production Hardening](PRODUCTION_HARDENING.md) §4) |
| **Khoá ký firmware** | Offline tại nhà sản xuất | HSM/kho khoá | Secure Boot v2 + ký ảnh OTA |

### 6.3. Nguyên tắc bất biến

1. Không truyền bí mật dạng rõ qua sóng; trao đổi nhạy cảm chỉ qua kênh đã có khoá phiên (ECDH) hoặc TLS.
2. Mật khẩu Wi-Fi thật chỉ ở Gateway (và, nếu khách đồng ý, bản mã trên cloud — `wifi_profiles`); không bao giờ ở Node/Camera.
3. **Mỗi thiết bị một bí mật** — lộ một thiết bị không lộ cả fleet.
4. **Gateway không giữ secret Node** (bất biến 5): mọi bước cần kiểm danh tính Node bằng secret Node (ghép nối, số đo) do
   **backend** kiểm; Gateway chỉ chuyển tiếp.
5. Secret thiết bị chỉ hiện một lần lúc tạo (bất biến 1); không log (bất biến 2).

---

## 7. CẤU HÌNH TẠI XƯỞNG

**Hiện tại:** không có xưởng — người lắp đặt nạp NVS thủ công (§0.2).

**Đích:**

```mermaid
flowchart LR
  A["Nạp firmware ký + bật Secure Boot v2, Flash Encryption"] --> B["Sinh UUID thiết bị"]
  B --> C["Sinh khoá danh tính trên chip<br/>(DS peripheral) + CSR"]
  C --> D["CA nhà sản xuất ký chứng chỉ thiết bị"]
  D --> E["Ghi NVS mã hoá: cert, LMK mặc định (nếu có)"]
  E --> F["Tự kiểm phần cứng"]
  F --> G["Đăng ký metadata lên cloud<br/>(UUID, cert fingerprint — không secret)"]
  G --> H["Tạo nhà KIT unclaimed + mã kích hoạt + QR"]
  H --> I["In tem, đóng gói theo KIT, xuất kho"]
```

Chi tiết eFuse, hồ sơ build production, quản lý khoá nhà sản xuất: [Production Hardening](PRODUCTION_HARDENING.md) §4–§7.

---

## 8. PROVISIONING WI-FI CHO GATEWAY

**Hiện tại:** Wi-Fi nạp tay vào NVS `wifi/*`. Gateway không có chế độ provisioning; không có Wi-Fi hợp lệ thì chỉ chạy Local AP +
ESP-NOW (điều khiển tại chỗ vẫn được).

### 8.1. Các bước (đích)

1. Gateway khởi động, NVS chưa có `wifi/*` (hoặc người dùng giữ nút/chọn "Cài lại Wi-Fi" trên LCD) → vào **chế độ provisioning**
   có hạn 10 phút.
2. Bật **BLE GATT** (kênh chính — điện thoại không phải rời mạng hiện tại) và SoftAP `SmartHome-Setup-<6 ký tự cuối UUID>` (dự phòng).
3. App (khách đã đăng nhập, nhà đã claim hoặc đang claim) tìm Gateway theo UUID; người dùng quét **proof-of-possession** trên tem.
4. App ↔ Gateway: **ECDH X25519** → khoá phiên (có thể dùng sẵn `wifi_provisioning` của ESP-IDF với security scheme 2 / SRP6a).
5. Người dùng nhập SSID + mật khẩu (app gợi ý SSID 2.4 GHz đang dùng).
6. App gửi `AES-GCM(khoá phiên){ssid, password}` qua **kênh local** — không bao giờ qua cloud.
7. Gateway lưu NVS (mã hoá ở production), tắt BLE/SoftAP, nối router.
8. Gateway nối broker bằng mTLS (cert client đã có từ xưởng), publish `home/<h>/gateway/<gw>/provision/wifi_status` (đích, ký `v2`).
9. App poll `GET /api/mobile/provision/status` tới khi `connected`, chuyển sang ghép node (§9).

### 8.2. Sequence

```mermaid
sequenceDiagram
  actor U as Người dùng
  participant APP as App
  participant GW as Gateway (BLE/SoftAP)
  participant BE as Backend
  participant BR as Broker
  Note over GW: chưa có Wi-Fi → chế độ provisioning (10 phút)
  U->>APP: "Cài Wi-Fi cho Gateway", quét PoP trên tem
  APP->>BE: POST /api/mobile/provision/start (gateway thuộc nhà của tôi?)
  APP->>GW: BLE: ECDH X25519 + PoP → khoá phiên
  U->>APP: nhập SSID + mật khẩu
  APP->>GW: AES-GCM(ssid, password)
  GW->>GW: lưu NVS, tắt BLE/SoftAP, nối router
  alt thành công
    GW->>BR: mTLS (CN = gateway_id) + heartbeat v2
    GW->>BR: provision/wifi_status = connected
    BE-->>APP: status = connected (poll)
  else sai mật khẩu / timeout
    GW->>GW: thử N lần (backoff) rồi quay lại chế độ provisioning
    APP->>U: "Mật khẩu Wi-Fi không đúng" (mã WIFI_AUTH_FAILED)
  end
```

---

## 9. GHÉP NODE

**Hiện tại:** ghép **tĩnh** bằng NVS (MAC + LMK ở hai đầu, §0.2). Khung `PAIR_REQUEST/CHALLENGE/RESPONSE/RESULT` (0x30–0x33) đã
khai báo trong `firmware/common/espnow_proto/include/espnow_proto.h` nhưng chưa có code xử lý.

### 9.1. Thiết kế giao thức (ESP-NOW, đích)

Thay đổi so với bản 2026-10: **Gateway không kiểm chữ ký Node** (không có secret Node). Bằng chứng sở hữu của Node được
**backend** kiểm (bằng secret Node đã đăng ký, hoặc chứng chỉ thiết bị khi có cấp phát tại xưởng).

```mermaid
sequenceDiagram
  participant APP as App
  participant BE as Backend
  participant GW as Gateway
  participant N as Node (chưa ghép)
  APP->>BE: POST /api/mobile/pair-node {home_id}
  BE->>GW: MQTT …/gateway/<gw>/command {action:"pair_open", window:60, whitelist:[device_uid…], hmac}
  GW->>GW: mở cửa sổ 60 s, broadcast PAIR_REQUEST {gw_uid, gw_ephemeral_pub, nonce}
  N->>GW: PAIR_RESPONSE {device_uid, node_ephemeral_pub, proof = HMAC(secret node, "v2|pair|device_uid|gw_uid|nonce|pubkeys")}
  GW->>GW: device_uid có trong whitelist của nhà này?
  GW->>BE: provision/node_pair_request {device_uid, nonce, pubkeys, proof} (ký v2 bằng secret GW)
  BE->>BE: kiểm proof bằng secret node (bất biến 5), node thuộc đúng home + gateway
  BE-->>GW: …/command {action:"pair_accept", device_uid, hmac}
  Note over GW,N: hai bên tính khoá phiên ECDH(X25519)
  GW->>N: PAIR_RESULT AES-GCM(khoá phiên){lmk mới, kênh, (camera: local_ap)}
  N->>N: lưu NVS pairing/* (mã hoá ở production)
  N->>GW: CMD_ACK "ready" (qua peer mã hoá LMK mới)
  GW->>BE: provision/node_pair_result {device_uid, ok}
  BE->>BE: device_pairing = paired, devices.provision_status = provisioned
```

### 9.2. Đặc điểm quan trọng

- **Whitelist theo nhà**: Gateway chỉ nhận `device_uid` backend gửi cho nhà của nó (đã có ACL broker theo CN gateway + backend
  kiểm `home_id`) — không "câu" được thiết bị nhà khác.
- **Cửa sổ ghép có hạn** (60 s, gia hạn thủ công), mọi lượt thử ghi `provision_logs`.
- **Node tự quay lại chế độ chờ ghép** nếu mất liên lạc với Gateway đã ghép quá 24 h (cấu hình được) — điều kiện để thay Gateway
  mà không reset từng Node (§12). Cân nhắc: chỉ mở khi người dùng đồng thời bấm nút trên Node, để tránh kẻ gần nhà "dụ" Node.
- LMK sinh mới mỗi lần ghép (`session_key_version` tăng).

---

## 10. LẮP ĐẶT LẦN ĐẦU — LUỒNG NGƯỜI DÙNG

**Hiện tại (demo):** nhân viên đăng ký phần cứng cho tài khoản khách trên console → khách đăng nhập app/web là thấy nhà (không
cần claim); hoặc nhà KIT chưa claim → khách claim bằng mã/QR.

**Đích:**

```mermaid
flowchart TD
  A["Mua KIT"] --> B["Tải app, đăng ký, đăng nhập"]
  B --> C["Claim nhà (QR / mã kích hoạt)"]
  C --> D["Cài Wi-Fi cho Gateway (§8)<br/>— màn hình nhập Wi-Fi DUY NHẤT"]
  D --> E["Gateway online"]
  E --> F["Ghép tự động từng thiết bị trong KIT (§9)<br/>camera nhận Local AP trong phiên ghép"]
  F --> G["Đồng bộ cloud: devices active, phòng sẵn sàng"]
  G --> H["'Nhà của bạn đã sẵn sàng'"]
```

---

## 11. ĐỔI WI-FI

**Hiện tại:** nạp lại NVS `wifi/*` của Gateway. Node/Camera không bị ảnh hưởng (ESP-NOW và Local AP độc lập với router; Node tự dò
lại kênh nếu router đổi kênh).

**Đích:**

```mermaid
flowchart TD
  A["Khách đổi router / mật khẩu"] --> B["Gateway mất Internet → offline sau 90 s"]
  B --> C{"Điện thoại ở gần Gateway?"}
  C -- "có" --> D["App mở BLE, đưa Gateway vào chế độ provisioning"]
  C -- "không" --> E["Hướng dẫn chọn 'Cài lại Wi-Fi' trên LCD Gateway hoặc giữ nút"]
  D --> F["Nhập Wi-Fi mới (§8 bước 4–9)"]
  E --> F
  F --> G["Gateway online lại — Node/Camera KHÔNG phải cấu hình lại"]
```

---

## 12. THAY GATEWAY

> Nghiệp vụ/ownership: [Kiến trúc sản phẩm](../SMART_HOME_PRODUCT_ARCHITECTURE.md). Phần dưới là tầng mạng (đích, chưa làm).

```mermaid
sequenceDiagram
  actor O as Chủ nhà
  participant APP as App
  participant BE as Backend
  participant NEW as Gateway mới
  participant N as Node / Camera (giữ nguyên)
  O->>APP: Cài đặt → Thay Gateway
  APP->>BE: tạo mã thay thế (token_type GATEWAY_REPLACE)
  O->>NEW: cài Wi-Fi (§8), quét mã thay thế
  BE->>BE: 1 transaction: chuyển devices.gateway_device_id của node/camera sang gateway mới, khoá gateway cũ, thu hồi cert cũ (CRL)
  BE->>NEW: pair_open với whitelist các node/camera của nhà (KHÔNG gửi secret node)
  N->>NEW: (mất liên lạc gateway cũ > 24 h, hoặc người dùng bấm nút) trả lời PAIR_REQUEST
  NEW->>BE: chuyển proof → backend kiểm bằng secret node
  NEW->>N: LMK mới; camera nhận Local AP mới
  BE-->>APP: "Thay Gateway xong — không mất dữ liệu"
```

Không mất dữ liệu: bản ghi thiết bị chỉ **UPDATE** `gateway_device_id`; `sensor_data`, `user_behavior_logs` gắn với `device_id`
không đổi. Secret Node **không** cần chuyển cho Gateway mới (đúng bất biến 5) — chữ ký số đo vẫn do backend kiểm. Sau khi thay:
`last_ctr` của gateway mới bắt đầu từ NULL (dòng mới).

---

## 13. RESET

| Loại | Phạm vi | Cách làm (đích) | Ảnh hưởng cloud | Hiện trạng |
|---|---|---|---|---|
| Reset Node | Xoá `pairing/*` (MAC, LMK, kênh) của một Node | Giữ nút trên Node / lệnh qua Gateway | Không — bản ghi giữ, chờ ghép lại | Chưa có (xoá NVS thủ công) |
| Reset mạng Gateway | Xoá `wifi/*` + danh sách ghép | Giữ nút / LCD / app | Không unclaim nhà; ghép lại tự động (§12) | Chưa có |
| Reset Camera | Xoá Local AP + `pairing/*` | Nút / app | Không | Chưa có |
| `factory_reset` gateway từ console | Xoá toàn bộ NVS trừ danh tính xưởng | `POST /api/dashboard/gateways/:id/factory-reset` (API có) | Tuỳ chính sách | API + lệnh MQTT có; **firmware chưa xử lý** (log "not supported yet") |
| Reset toàn bộ nhà | Gỡ thành viên trừ OWNER, vô hiệu secret mọi thiết bị, buộc cấu hình lại | Chủ nhà chọn trong app + reset tầng mạng | **Có** (bảo hành, sang nhượng) | Chưa có |

Nguyên tắc: tách rõ **reset mạng** và **reset quyền sở hữu**.

---

## 14. DATABASE

### 14.1. Đang có (liên quan provisioning)

| Bảng / cột | Dùng cho |
|---|---|
| `devices.provision_status` (`pending`/`provisioned`), `wifi_ssid`, `rssi`, `firmware_version`, `last_ip` | Trạng thái cấp phát và mạng của thiết bị (một phần chưa được firmware cập nhật đều — [Database](../architecture/DATABASE_REFACTOR_SMARTHOME.md) §7.5) |
| `devices.secret_key` (bản mã `enc1:`), `last_ctr`, `status`, `fail_count` | Danh tính + chống phát lại + khoá |
| `activation_tokens` (`code_hash`, `token_type` = `INITIAL_CLAIM`, hạn, dùng/thu hồi) | Claim nhà |
| `activation_logs` (append-only, không FK) | 100% lần thử claim |
| `audit_log` category `provision` | Đăng ký gateway, phát mã… |

### 14.2. Bảng thiết kế đích (chưa tạo)

Kiểu dữ liệu theo quy ước [Database](../architecture/DATABASE_REFACTOR_SMARTHOME.md) §6 (VARCHAR + CHECK, TIMESTAMPTZ, JSONB, BYTEA).
Hiện chưa có bảng `gateways` riêng nên FK trỏ `devices(id)` của dòng gateway.

#### `gateway_provision`

| Cột | Kiểu | Ràng buộc | Mô tả |
|---|---|---|---|
| `id` | BIGINT identity | PK | |
| `gateway_device_id` | INT | FK `devices` | |
| `home_id` | INT | FK `smart_homes` | |
| `session_token_hash` | CHAR(64) | UNIQUE | Nối phiên local (BLE/SoftAP) với theo dõi trên cloud |
| `security_scheme` | VARCHAR | `ble_ecdh`/`softap_ecdh` | |
| `status` | VARCHAR | `awaiting_wifi`/`connecting`/`connected`/`failed`/`expired` | |
| `ssid_attempted` | VARCHAR(64) | NULL | Chỉ SSID — **không** mật khẩu |
| `retry_count` | SMALLINT | | |
| `started_at`, `completed_at` | TIMESTAMPTZ | | |

#### `device_pairing`

| Cột | Kiểu | Ràng buộc | Mô tả |
|---|---|---|---|
| `id` | BIGINT identity | PK | |
| `gateway_device_id`, `device_id` | INT | FK `devices`; UNIQUE cặp | |
| `pairing_status` | VARCHAR | `unpaired`/`pairing`/`paired`/`failed`/`revoked` | |
| `peer_mac` | CHAR(17) | NULL | MAC ESP-NOW |
| `session_key_version` | INT | mặc định 1 | Tăng mỗi lần ghép lại |
| `last_heartbeat_at`, `paired_at` | TIMESTAMPTZ | | |

#### `wifi_profiles` (tuỳ chọn, cần đồng ý của khách)

`home_id`, `gateway_device_id`, `ssid`, `password_encrypted` (BYTEA, AES-256-GCM, khoá KMS), `consent_given`, `is_active`, `updated_at`.

#### `provision_logs`

`gateway_device_id`, `device_id`, `event_type` (`WIFI_PROV_START|SUCCESS|FAILED`, `NODE_PAIR_START|SUCCESS|FAILED`,
`CAMERA_AP_BRIDGE_SUCCESS|FAILED`), `detail` JSONB, `created_at`. (Có thể thay bằng `audit_log` category `provision` cho tới khi
tách bảng log.)

#### `wifi_change_logs`

`home_id`, `gateway_device_id`, `old_ssid_hash`, `new_ssid_hash`, `changed_by_user_id`, `result`, `created_at`.

`device_secret` / `gateway_secret` (bảng secret quyền SELECT riêng): xem [Database](../architecture/DATABASE_REFACTOR_SMARTHOME.md)
§7.4–7.5 — hiện thay bằng mã hoá cột + một repository duy nhất được SELECT.

---

## 15. API

### 15.1. API cục bộ (không cần Internet)

**Đã có:**

| Ai phục vụ | Method | Đường | Mô tả |
|---|---|---|---|
| Gateway (chỉ trên IP Local AP) | POST | `/local/camera/snapshot` | Camera gửi ảnh (ký `v2|cam-up`, `X-Counter`) |
| Camera | GET | `/stream?fs=&q=` | Gateway kéo MJPEG (ký `v2|cam-stream`) |

**Đích** (BLE GATT hoặc SoftAP `192.168.4.1`, chỉ khi ở chế độ provisioning):

| Method | Đường | Mô tả |
|---|---|---|
| GET | `/local/gateway/info` | `{gateway_uuid, fw_version, ecdh_pubkey}` |
| POST | `/local/gateway/handshake` | Trao đổi khoá ECDH + PoP |
| POST | `/local/gateway/wifi` | `{ssid, password}` mã hoá bằng khoá phiên |
| GET | `/local/gateway/wifi/status` | `connecting` / `connected` / `failed` |

### 15.2. API cloud cho app (`/api/mobile/**` và `/api/portal/**`)

**Đã có:** `POST /claim` (mã hoặc `qr_payload`) — giới hạn sai, transaction, `activation_logs`.

**Đích** (không endpoint nào nhận mật khẩu Wi-Fi):

| Method | Đường | Mô tả |
|---|---|---|
| POST | `/provision/start` | Mở phiên provisioning (gateway thuộc nhà của người gọi, role OWNER) |
| GET | `/provision/status` | Trạng thái `gateway_provision` (Gateway tự báo qua MQTT `provision/wifi_status`) |
| POST | `/pair-node` | Backend gửi `pair_open` + whitelist xuống Gateway |
| GET | `/pair-node/status` | Thiết bị đã ghép trong phiên |
| POST | `/change-wifi` | Đưa Gateway về chế độ provisioning (khi còn online) |
| GET | `/gateway/status` | online/offline, `fw_version`, SSID che một phần |
| POST | `/reset-gateway`, `/reset-node/:deviceId`, `/reset-home` | §13 |

### 15.3. MQTT (đích)

| Topic | Hướng | Payload |
|---|---|---|
| `home/<h>/gateway/<gw>/command` `action: pair_open | pair_accept | pair_reject | wifi_reset` | S → GW | Ký như lệnh gateway hiện có |
| `home/<h>/gateway/<gw>/provision/wifi_status` | GW → S | `{v:2, status, ssid_hash, ts, ctr, hmac}` |
| `home/<h>/gateway/<gw>/provision/node_pair_request` · `node_pair_result` | GW → S | `{v:2, device_uid, …, ts, ctr, hmac}` |

Cần thêm vào ACL broker (`pattern write home/+/gateway/%u/provision/+`) và chốt chuỗi ký `v2|prov|…` ở [API_DESIGN](../API_DESIGN.md) §3.

---

## 16. UX TRÊN APP

**Hiện tại:** app/web có Claim (mã + quét QR), danh sách nhà, onboarding khi chưa có nhà; không có màn cài Wi-Fi/ghép thiết bị.

**Đích:**

| Màn | Nội dung |
|---|---|
| 1. Đăng ký / đăng nhập | Email hoặc mã người dùng (đã có) |
| 2. Claim nhà | Quét QR / nhập mã (đã có) |
| 3. Cài Wi-Fi | Tự điền SSID 2.4 GHz, nhập mật khẩu, vòng chờ "Đang kết nối Gateway…" |
| 4. Kết nối Gateway | Tiến trình `awaiting_wifi → connecting → connected`; timeout → gợi ý kiểm tra mật khẩu |
| 5. Ghép thiết bị | Danh sách thiết bị trong KIT (camera, phòng khách…), mỗi dòng "Đang tìm…" → "Đã kết nối" (WebSocket `/api/mobile/ws`) |
| 6. Hoàn tất | Vào Trang chủ |

Từ màn 3 tới 6 **không** có màn nhập thông tin mạng nào khác.

---

## 17. SEQUENCE TỔNG HỢP

Toàn bộ luồng lắp đặt theo thiết kế đích (trừ bước đăng ký/claim, đã có):

```mermaid
sequenceDiagram
  actor U as Người dùng
  participant APP as App
  participant GW as Gateway
  participant N as Node / Camera
  participant BE as Backend
  participant BR as Broker
  U->>APP: đăng ký, đăng nhập, claim nhà (đã có)
  APP->>GW: BLE: ECDH + PoP + Wi-Fi mã hoá
  GW->>BR: mTLS + heartbeat v2 + provision/wifi_status
  BE-->>APP: connected
  APP->>BE: POST /pair-node
  BE->>BR: pair_open + whitelist
  BR->>GW: lệnh
  GW->>N: PAIR_REQUEST
  N->>GW: PAIR_RESPONSE (proof bằng secret node)
  GW->>BE: node_pair_request (chuyển proof)
  BE->>BE: kiểm proof bằng secret node
  BE->>GW: pair_accept
  GW->>N: LMK mới (+ Local AP cho camera) qua khoá phiên ECDH
  GW->>BE: node_pair_result
  BE-->>APP: tất cả đã ghép → "Nhà của bạn đã sẵn sàng"
```

---

## 18. LỖI VÀ PHỤC HỒI

| Tình huống | Xử lý (đích) | Hiện trạng |
|---|---|---|
| Sai mật khẩu Wi-Fi | Thử N lần (backoff) → quay lại provisioning, app báo `WIFI_AUTH_FAILED` | Không có provisioning; Gateway giữ thử nối lại |
| Phiên provisioning > 10 phút | `expired`, làm lại từ đầu | — |
| Node không trả lời ghép trong 60 s | Thử lại 3 lần, báo `NODE_PAIR_TIMEOUT` | — |
| Gateway mất Internet | Node vẫn gửi tới Gateway; Gateway đệm có giới hạn (thẻ TF) rồi gửi bù | **Chưa đệm** — bỏ gói, có log; điều khiển tại chỗ vẫn chạy |
| Camera không vào được Local AP | Camera tự thử lại 1 → 30 s; quá N lần nháy LED báo lỗi | Có tự thử lại 1 → 30 s |
| Node kẹt với Gateway hỏng vĩnh viễn | Tự về chế độ chờ ghép sau 24 h + nút reset vật lý | — |
| PAIR_REQUEST giả | Whitelist theo nhà + cửa sổ có hạn + backend kiểm proof + log | — |
| Router đổi kênh | Node dò lại kênh 1–13 sau 3 lần mất phản hồi | **Đã có** |
| Đồng hồ sai (SNTP bị giả) | Đối chiếu header `Date` của server qua TLS | Chưa có (V-14) |

---

## 19. NGUYÊN TẮC

1. Ưu tiên BLE hơn SoftAP cho cài Wi-Fi (người dùng không phải đổi mạng thủ công).
2. Mọi chế độ provisioning/ghép đều có **thời hạn** và **ghi log**.
3. Tách rõ reset mạng / reset quyền sở hữu.
4. Không lưu mật khẩu Wi-Fi ở dạng suy ngược được nếu không có đồng ý (`wifi_profiles.consent_given`).
5. Camera luôn ở mạng cách ly (Local AP).
6. Thêm phòng mới = thêm một lượt ghép, không đổi giao thức.
7. Gateway không giữ bí mật của thiết bị khác ngoài thứ nó bắt buộc phải kiểm (LMK, secret camera); danh tính Node do backend kiểm.
8. Mỗi thiết bị một bí mật; thu hồi được (khoá thiết bị, CRL, xoay secret `npm run hw:rotate`).

---

## 20. NHỮNG ĐIỀU CẦN TRÁNH

1. Bắt khách nhập Wi-Fi cho từng thiết bị.
2. Lưu mật khẩu Wi-Fi dạng rõ ở thiết bị production hoặc database (hiện NVS demo **chưa mã hoá** — chỉ chấp nhận cho demo).
3. Dùng chung một secret cho cả dòng sản phẩm.
4. Để Node/Camera tự ghép với bất kỳ Gateway nào đang phát — luôn whitelist theo nhà + kiểm ở backend.
5. Để Gateway là điểm lỗi không có phương án dự phòng (cần đệm khi mất mạng, cần đường thay Gateway).
6. Mở cửa sổ ghép/provisioning vô thời hạn.
7. Gộp "reset mạng" với "reset quyền sở hữu".
8. Bỏ qua việc khách đổi router thường xuyên.
9. Hard-code danh sách phòng/thiết bị.
10. Bỏ qua log điều tra cho giai đoạn onboarding.
11. Chạy MQTT không TLS — **đã xử lý 2026-11-16**: broker chỉ TLS 8883, mTLS bắt buộc, ACL theo CN, CRL; backend kiểm thêm
    `home_id` trên topic = nhà của gateway.
12. Gửi secret Node xuống Gateway (kể cả khi thay Gateway) — phá mô hình "không tin bên nào một mình" (bất biến 5).
