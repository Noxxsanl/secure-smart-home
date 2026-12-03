# Huong dan chay mo phong tan cong IoT

Tai lieu nay huong dan chay demo tu dau: khoi dong Docker, chay Backend/Frontend,
nap firmware ESP32, dang ky thiet bi, va chay script mo phong tan cong.

File nay duoc viet dua tren cac script hien co:

- `scripts/setup.sh`
- `scripts/setup.bat`
- `tests/security/attack_demo.sh`          – S0-S8: telemetry chu ky v2 + duong anh camera
- `tests/security/attack_demo_extended.sh` – S5-S10: thiet bi bi chiem/khong hop le + RBAC 2 tang qua API V2
- `tests/security/check_mqtt_tls.sh`, `tests/security/check_mqtt_acl.sh` – mTLS, ACL, thu hoi chung chi cua broker
- `tests/security/lib_v2.sh` (ky goi v2, `--selftest`), `tests/security/lib_demo.sh` (goi HTTP, cham PASS/FAIL)

> Luu y: Cac kich ban tan cong chi dung cho moi truong lab/local cua du an nay.
> Khong chay vao he thong khong thuoc quyen so huu cua ban.

---

## 0. Cap nhat 2026-11-28: kich ban theo API V2, cham PASS/FAIL theo ket qua that

> Cac muc 1-13 ben duoi la ban cu (firmware Arduino, config_gw.h, MQTT 1883, output mau cua kich ban truoc khi chuyen sang
> API V2 — vd S7 "gateway dang blocked", S10 "viewer") — ky vong hien hanh la cac bang o muc nay. Firmware hien tai la ESP-IDF
> (xem `docs/guides/LEN_SERVER.md`), broker chi con mTLS cong 8883. Cac script duoi day theo giao thuc v2
> ([API_DESIGN](../../docs/API_DESIGN.md) muc 3) va CHI goi API V2: `/api/device/*`, `/api/dashboard/*`, `/api/portal/*`
> (khong con dung route Prototype `/api/auth`, `/api/devices`, `/api/users`, `/api/audit-log` — xem V-01).

**Chung cho `attack_demo.sh` va `attack_demo_extended.sh`** (ham dung chung: `lib_v2.sh` ky goi, `lib_demo.sh` goi HTTP + cham diem):

- Moi buoc so ma HTTP + ma loi (`error` / `reason`) THUC TE voi ky vong → `[PASS]` / `[FAIL]` / `[WARN]` / `[SKIP]`;
  bang TONG KET in ket qua that (ban truoc in bang ky vong viet san, ket qua sai van "dat"). Ma thoat: `0` dat het,
  `1` co buoc khong dat, `2` khong chay duoc — backend khong toi duoc, hoac goi doi chung (hop le) bi tu choi: script
  giai thich nguyen nhan (sai secret, chua dang ky, node chua gan gateway, lech gio > 300 s, thiet bi dang khoa, 429…).
- Secret qua bien moi truong de khong nam trong lich su shell:
  `GW_ID=… GW_SECRET=… SN_ID=… SN_SECRET=… bash tests/security/attack_demo.sh http://localhost:5000`
  (van nhan tham so vi tri nhu cu).
- Luu bang chung: `… 2>&1 | tee tests/security/results/attack_demo_$(date +%F_%H%M).txt` — tu tat mau khi khong phai
  terminal (hoac `NO_COLOR=1`); dau ra co thoi diem + commit. Khong in secret, mat khau, cookie, token.
- Yeu cau: bash ≥ 4.4, curl, openssl (Git Bash/Linux) — khong can python3/jq.
- **Thu tu chay:** `attack_demo_extended.sh` TRUOC `attack_demo.sh`, hoac `docker compose restart backend` giua 2 script.
  S7/S8 cua core lam day xo gioi han loi `<IP>|<GW_ID>` (20 lan bi tu choi / 15 phut, bo dem trong RAM) nen trong 15 phut
  moi goi HTTP mang gateway_id do tu cung IP deu 429, ke ca goi hop le — script phat hien o buoc doi chung, in so giay con
  lai va dung. Qua nginx o dev (compose.yaml khong bat `TRUST_PROXY`) moi client chung IP cua nginx, nen sau S8 anh camera
  that cua gateway do cung bi 429 toi 15 phut → demo nen goi thang `http://localhost:5000`.

**`attack_demo.sh`** (S0-S8: goi v2 do script tu ky bang openssl vao `POST /api/device/data`; S8 vao `POST /api/device/camera/snapshot`):

```bash
bash tests/security/attack_demo.sh <BACKEND_URL> <GW_ID> <GW_SECRET> <SN_ID> <SN_SECRET> [CAM_ID]
# qua nginx HTTPS: BACKEND_URL=https://localhost (tu dung infra/mosquitto/certs/ca.crt lam --cacert; doi bang CURL_CA_FILE)
# CAM_ID (tuy chon): camera that thuoc GW_ID → S8a gui 1 anh hop le sau chuoi rac (anh gia 8 byte, LUU thanh 1 snapshot)
# ADMIN_USER/ADMIN_PASS (tuy chon, env): tu kiem gateway van active + fail_count khong tang sau S7/S8 (buoc S7-8)
```

| # | Kich ban | Ky vong |
|---|---|---|
| S0 | Goi v2 hop le (doi chung — khong dat thi script dung va giai thich) | 200 |
| S1 | Gia mao: `gw_hmac` bia | 401 `GATEWAY_AUTH_FAIL` / `HMAC_MISMATCH` |
| S2 | Sua `data_raw`, giu nguyen 2 chu ky (chu ky Node phu noi dung) | 401 `SENSOR_AUTH_FAIL` / `HMAC_MISMATCH` |
| S3 | Replay nguyen goi S0 trong cua so 300 s (chong bang `sn_ctr` / `last_ctr`) | 401 `SENSOR_AUTH_FAIL` / `REPLAYED` |
| S4 | Replay qua han: timestamp -700 s, chu ky dung | 401 `GATEWAY_AUTH_FAIL` / `TIMESTAMP_EXPIRED` (audit `REPLAY_ATTACK`) |
| S5 | Node doi vai Gateway | 403 `INVALID_DEVICE_TYPE` (audit `PRIVILEGE_ESCALATION`) |
| S6 | Ha cap ve chu ky v1 `<id>:<ts>` | 401 `GATEWAY_AUTH_FAIL` / `PROTOCOL_V1_DISABLED` (200 = backend dang bat `DEVICE_HMAC_V1=true` → FAIL) |
| S7 | Brute force 20 goi chu ky ngau nhien qua HTTP | 401 `HMAC_MISMATCH` … roi 429 (xo sach: 15× 401 roi 5× 429 vi S1-S4, S6 da tinh 5 lan) |
| S8 | Khoa-DoS duong camera: 25 request rac (ts cu, chu ky bua) voi `gateway_id` THAT | 401 `TIMESTAMP_EXPIRED` … roi 429 (20× 401 roi 5× 429) |
| S8a | (co CAM_ID) anh hop le ngay sau 6 request rac | 201 (409 `CAMERA_NOT_ASSIGNED` neu camera chua gan nha), khong bao gio 403 `DEVICE_BLOCKED` |
| S7-8 | (co ADMIN_USER/ADMIN_PASS) trang thai gateway sau S7/S8 | `active`, `fail_count` khong tang (loi qua HTTP khong khoa thiet bi) |

**`attack_demo_extended.sh`** (S5-S10; S7, S9, S10 can tai khoan admin de tra id thiet bi/nha va doi trang thai gateway):

```bash
bash tests/security/attack_demo_extended.sh <BACKEND_URL> <GW_ID> <GW_SECRET> <SN_ID> <SN_SECRET> [ADMIN_USER] [ADMIN_PASS]
# mac dinh admin / admin123 (seed dev). Env tuy chon: OPERATOR_USER/OPERATOR_PASS (operator01 / operator123),
# ATTACKER_EMAIL/ATTACKER_PASS = khach "B" khong thuoc nha cua GW_ID (mac dinh attacker.demo@example.com — chua co thi
# script DANG KY qua /api/portal/auth/register va giu lai cho lan sau; tai khoan nay khong co nha nao)
```

| # | Kich ban | Ky vong |
|---|---|---|
| S5 | Gateway bi chiem (co secret gateway) bia so do Node — Gateway khong giu secret Node | 401 `SENSOR_AUTH_FAIL` / `HMAC_MISMATCH` |
| S6 | Goi ky san de dung sau: timestamp tuong lai +700 s | 401 `GATEWAY_AUTH_FAIL` / `TIMESTAMP_EXPIRED` |
| S7a/b/c | Admin khoa / vo hieu hoa gateway (`PATCH /api/dashboard/devices/:id/status`) roi gui goi hop le; mo lai | 403 `DEVICE_BLOCKED` / 403 `DEVICE_NOT_ACTIVE`; sau khi mo → 200. Gateway luon duoc tra ve `active`, ke ca khi Ctrl+C |
| S8 | Gateway chua dang ky | 401 `GATEWAY_AUTH_FAIL` / `NOT_FOUND` |
| S9a | Khach hang dang nhap Dashboard nhan vien | 403 `USE_MOBILE_APP` |
| S9b | Dan cookie phien khach `sh_user` vao cookie `sh_admin` | 401 `INVALID_TOKEN` (token kenh nay khong dung o kenh khac) |
| S9c | Operator doc nhat ky nhom `security` (doi chung: nhom `device` → 200) | 403 `FORBIDDEN` |
| S9d / S9e | Operator doc `/team`; Operator xoa nhat ky (id khong ton tai — kiem quyen co hong cung khong xoa gi) | 403 `FORBIDDEN` |
| S9f | Operator CHUA co grant doc telemetry thiet bi nha khach | 403 `ACCESS_GRANT_REQUIRED` (SKIP neu Operator dang co grant con han) |
| S9g | Route Prototype `GET /api/devices` | 404 khi da go; hien tai 401 → `[WARN]` (V-01, can go/khoa truoc khi bao ve) |
| S10a-f | Khach B doc tong quan / thanh vien / node / lich su so do / anh camera, gui lenh toi node cua nha A | 404 `NOT_FOUND` o moi duong (bat bien 6). Lenh gui toi NODE (khong phai relay) nen du co lo hong cung chi nhan 400, khong bat tai nao |

**Tu kiem chu ky v2 cua script** (khong can backend/DB): `bash tests/security/lib_v2.sh --selftest` - 10 vector: telemetry
Node (`v2|sn`), Gateway (`v2|gw`, co/khong co `gateway_ip`), ca goi JSON do `build_v2` dung, heartbeat (`v2|hb`), ack (`v2|ack` ×3)
va su kien camera (`v2|evt` ×2) — so voi vector co dinh ma `backend/src/modules/devices/domain/signature-v2.test.ts` cung
khang dinh (in PASS/FAIL tung dong, exit 1 neu lech). Chay khi doi chuoi ky de bash va backend khong lech nhau; ham
`build_heartbeat_v2`/`build_ack_v2`/`build_camera_event_v2` dung de publish bang `mosquitto_pub` thu heartbeat/ack/su kien camera v2.

Luu y: chay voi secret that thi S0 ghi 1 so do gia (28.5 °C / 65 %) vao lich su node (luat tu dong hoa theo nhiet do co the
chay) va cac goi hop le day `last_ctr` cua node len ~ gio hien tai (ms); node that van gui tiep binh thuong vi bo dem cua no
cung bam theo gio. SN_ID phai la node da gan vao GW_ID (sau `npm run hw:register`).

**`check_mqtt_tls.sh`** (6 phep thu mTLS: bat tay dung CA + ten host + cert client, khong cert client -> khong CONNACK,
TLS 1.1 bi tu choi, client khong tin CA bi loai, MQTT plaintext vao cong TLS bi loai, cert client do CA KHAC ky voi CN
gia `iot-backend-commands` -> khong CONNACK):

```bash
bash tests/security/check_mqtt_tls.sh 192.168.1.100      # ky vong: 6 dat, 0 khong dat
```

**`check_mqtt_acl.sh <gateway_id>`** (kiem ACL tren broker dang chay trong Docker; can da cap cert gateway bang
`infra/pki/gen_mqtt_client.sh <gateway_id>`; chay `mosquitto_sub/pub` trong container tam):

```bash
bash tests/security/check_mqtt_acl.sh <gateway_id>       # hoac: make test-mqtt-acl GW=<gateway_id>
```

Kiem: khong co chung chi client -> bi tu choi; gateway publish `gateway/<id khac>/data` -> `Not authorized`; gateway nghe `#`,
`$SYS/#`, lenh gateway khac -> khong nhan gi (chi nhan lenh cua chinh no); gia client id cua backend -> client id bi ep ve CN
chung chi. Luu y: dung cert cua gateway that thi gateway do bi broker ngat vai giay roi tu noi lai.

**Thu hoi chung chi (phep thu R cua `check_mqtt_acl.sh`):** neu `mqtt_client.crt` nam trong `ca.crl`, script chi kiem broker
tu choi no. Thu bang danh tinh tam, khong dung gateway that:

```bash
PKI_GW_DIR=/tmp/acl-probe bash infra/pki/gen_mqtt_client.sh acl-probe-revoked
bash infra/pki/gen_mqtt_client.sh --revoke acl-probe-revoked && docker compose restart mqtt-broker
bash tests/security/check_mqtt_acl.sh acl-probe-revoked /tmp/acl-probe   # ky vong: R dat (quen restart broker -> R khong dat)
```

Ca hai script check can broker/backend dang chay (Docker). Backend can `npm test` (node:test) rieng cho phan chu ky/envelope: `cd backend && npm test`.

Hien trang kiem tra (2026-11-28): da chay ca 5 script tren mock (backend gia dung nguyen ham that cua backend: rate limit,
chu ky v2, parse envelope; broker gia TLS bang Node + PKI tam sinh bang `infra/pki`) va phep thu nguoc (co tinh lam hong
replay, v1, khoa-DoS, rate limit, tenant, grant, typ token, trang thai thiet bi, mTLS, CRL — script deu bao FAIL, thoat 1).
**Chua chay lai tren stack Docker + phan cung that** — lam truoc khi bao ve va luu output vao `tests/security/results/`.

---

## 1. Tong quan thu tu demo

```text
1. Khoi dong Docker Desktop
2. Chay scripts/setup.bat hoac scripts/setup.sh
3. Kiem tra Backend, Frontend, PostgreSQL, Mosquitto
4. Dang nhap Dashboard
5. Tao Gateway va Sensor, luu device_id + secret_key
6. Chuyen Gateway va Sensor sang active
7. Sua config firmware Gateway va Sensor
8. Nap firmware Gateway
9. Nap firmware Sensor
10. Xac nhan Sensor -> MQTT -> Gateway -> Backend co data
11a. Chay tests/security/attack_demo_extended.sh (S5-S10) - chay TRUOC, xem muc 0
11b. Chay tests/security/attack_demo.sh (S0-S8); muon chay lai trong 15 phut: docker compose restart backend
12. Xem Audit Log (Admin → Logs → Security Log); script tu tra gateway ve active, khong can reset tay
```

---

## 2. Yeu cau truoc khi chay

### 2.1 Phan mem

Can co:

- Docker Desktop
- Git Bash, WSL, hoac terminal co Bash de chay `attack_demo.sh`
- `curl`
- `openssl`
- (khong can `python3`/`jq` — script tu doc JSON bang grep/sed)
- PlatformIO IDE trong VS Code hoac PlatformIO CLI
- Driver USB cho ESP32 neu Windows chua nhan cong COM

Neu chi chay web/backend bang Docker, khong can cai Node.js tren may host.

### 2.2 Phan cung firmware

Toi thieu:

- 1 ESP32 Gateway
- 1 ESP32 Sensor
- 1 cam bien DHT22 cho Sensor
- Day USB, day jumper
- Dien tro pull-up 10k tu DATA cua DHT22 len 3.3V

### 2.3 Cong mac dinh

| Service | Cong/URL |
|---|---|
| Nginx | `http://localhost` |
| Frontend | `http://localhost:3000` |
| Backend | `http://localhost:5000` |
| Backend health | `http://localhost:5000/api/health` |
| PostgreSQL tren host | `localhost:5433` |
| MQTT broker (GW→Backend) | `localhost:8883` (TLS) |

---

## 3. Cach 1 - Khoi dong bang Docker script

Day la cach khuyen dung de demo nhanh.

### 3.1 Windows

Mo PowerShell hoac CMD tai thu muc goc repo:

```powershell
cd E:\WorkSpace\managerDeviceIoT
scripts\setup.bat
```

`setup.bat` se:

- Kiem tra Docker co trong PATH.
- Kiem tra Docker daemon dang chay.
- Kiem tra `docker-compose` hoac `docker compose`.
- Tao `backend\.env` tu `backend\.env.example` neu chua co.
- Chay `docker compose up --build -d`.

### 3.2 Linux, macOS, WSL, Git Bash

```bash
cd /e/WorkSpace/managerDeviceIoT
bash scripts/setup.sh
```

`setup.sh` lam cac viec tuong tu `setup.bat`:

- Kiem tra Docker.
- Kiem tra Docker Compose.
- Tao `backend/.env` neu chua co.
- Chay `docker compose up --build -d`.

### 3.3 Luu y ve mat khau dang nhap

Hai script setup hien dang in:

```text
admin / 123456
```

Nhung schema hien tai seed tai khoan:

```text
admin / admin123
```

Khi demo, dung:

```text
Username: admin
Password: admin123
```

---

## 4. Kiem tra Docker services

Sau khi chay setup:

```powershell
docker compose ps
```

Can thay cac container chay:

- `iot-postgres`
- `iot-mosquitto`
- `iot-nginx`
- `iot-backend`
- `iot-frontend`

Kiem tra Backend:

```powershell
curl http://localhost:5000/api/health
```

Kiem tra log neu co loi:

```powershell
docker compose logs -f backend
docker compose logs -f frontend
docker compose logs -f postgres
docker compose logs -f mqtt-broker
```

Dung toan bo stack:

```powershell
docker compose down
```

Build lai sau khi sua code:

```powershell
docker compose up -d --build
```

---

## 5. Cach 2 - Chay Backend va Frontend rieng

Dung cach nay khi muon debug code Node/Next truc tiep tren may host. Van co the
dung Docker chi cho PostgreSQL va Mosquitto, hoac cai PostgreSQL/Mosquitto local rieng.

### 5.1 Chay PostgreSQL va MQTT Broker bang Docker

Neu muon chi dung Docker cho ha tang:

```powershell
docker compose up -d postgres mqtt-broker
```

Voi cach nay, tren host:

- PostgreSQL la `localhost:5433`
- MQTT broker (Gateway→Backend) la `localhost:8883` (chi MQTT over TLS, CA: `infra/mosquitto/certs/ca.crt`)

### 5.2 Cau hinh Backend local

Tao hoac sua `backend\.env`:

```env
PORT=5000

DB_HOST=localhost
DB_PORT=5433
DB_USER=secure_smart_home_app
DB_PASS=change_me
DB_NAME=secure_smart_home_iot

JWT_SECRET=local_dev_secret_key_change_in_production_32chars

MQTT_HOST=localhost
MQTT_PORT=8883

FRONTEND_URL=http://localhost:3000

ADMIN_USERNAME=admin
ADMIN_PASSWORD=admin123
```

> Neu PostgreSQL chay local ngoai Docker o cong `5432`, doi `DB_PORT=5432`.

Chay Backend:

```powershell
cd E:\WorkSpace\managerDeviceIoT\backend
npm install
npm run dev
```

Kiem tra:

```powershell
curl http://localhost:5000/api/health
```

### 5.3 Cau hinh Frontend local

Tao hoac sua `frontend\.env.local`:

```env
BACKEND_URL=http://localhost:5000
NEXT_PUBLIC_APP_NAME=IoT Device Manager
```

Chay Frontend:

```powershell
cd E:\WorkSpace\managerDeviceIoT\frontend
npm install
npm run dev
```

Mo:

```text
http://localhost:3000
```

---

## 6. Dang ky thiet bi demo

Mo Dashboard:

```text
http://localhost:3000
```

Dang nhap:

```text
admin / admin123
```

Tao 2 thiet bi:

| Thiet bi | Type | Ten goi y |
|---|---|---|
| Gateway | `gateway` | `Demo Gateway` |
| Sensor | `sensor` | `Demo Sensor` |

Sau khi tao, Dashboard tra ve:

- `device_id`
- `secret_key`

Sao chep ngay cac gia tri nay:

```text
GW_ID=ESP32-GW-...
GW_SECRET=...
SN_ID=ESP32-SN-...
SN_SECRET=...
```

Thiet bi moi co status `inactive`. Truoc khi chay demo, chuyen ca Gateway va
Sensor sang:

```text
active
```

---

## 7. Lay IP may chay Docker

ESP32 can truy cap duoc may dang chay Docker qua LAN.

Tren Windows:

```powershell
ipconfig
```

Tim `IPv4 Address` cua card WiFi, vi du:

```text
192.168.1.100
```

Dung IP nay cho:

- `MQTT_HOST`
- `BACKEND_URL`

May tinh va ESP32 phai cung mang WiFi/LAN.

---

## 8. Cau hinh va nap firmware Gateway

Mo file:

```text
firmware/gateway-node/include/config_gw.h
```

Sua cac gia tri:

```cpp
#define GW_DEVICE_ID   "ESP32-GW-..."
#define GW_SECRET_KEY  "..."

#define WIFI_SSID      "ten-wifi"
#define WIFI_PASS      "mat-khau-wifi"

// Broker 1 - Subscribe nhan du lieu tu Sensor
#define MQTT_BROKER1_HOST  "192.168.1.100"
#define MQTT_BROKER1_PORT  1883

// Broker MQTT - Publish du lieu len Backend
#define MQTT_BROKER2_HOST  "192.168.1.100"
#define MQTT_BROKER2_PORT  8883

#define BACKEND_URL    "http://192.168.1.100:3000/api/device/data"
```

Co the doi `BACKEND_URL` thanh backend truc tiep:

```cpp
#define BACKEND_URL    "http://192.168.1.100:5000/api/device/data"
```

Them Sensor vao whitelist cua Gateway:

```cpp
static const SensorCredential KNOWN_SENSORS[] = {
    { "ESP32-SN-...", "SN_SECRET_64_HEX" },
};
```

Nap firmware Gateway bang PlatformIO CLI:

```powershell
cd E:\WorkSpace\managerDeviceIoT\firmware\gateway-node
pio run --target upload
pio device monitor -b 115200
```

Hoac mo thu muc `firmware/gateway-node` bang VS Code PlatformIO va bam `Upload`.

Ket qua mong doi trong Serial Monitor:

```text
IoT Gateway Node - Starting
Gateway ID : ESP32-GW-...
Backend URL: http://192.168.1.100:3000/api/device/data
[MQTT-SUB] Broker 1: 192.168.1.100:1883
[MQTT-PUB] Broker MQTT: 192.168.1.100:8883 (TLS)
[MAIN] Ready - listening for sensor data...
```

---

## 9. Cau hinh va nap firmware Sensor

Mo file:

```text
firmware/sensor-node/include/config.h
```

Sua cac gia tri:

```cpp
#define DEVICE_ID   "ESP32-SN-..."
#define SECRET_KEY  "..."

#define WIFI_SSID   "ten-wifi"
#define WIFI_PASS   "mat-khau-wifi"

#define MQTT_HOST   "192.168.1.100"
#define MQTT_PORT   1883
```

Kiem tra chan DHT22:

```cpp
#define DHT_PIN     4
#define DHT_TYPE    DHT22
```

Nap firmware Sensor:

```powershell
cd E:\WorkSpace\managerDeviceIoT\firmware\sensor-node
pio run --target upload
pio device monitor -b 115200
```

Ket qua mong doi:

```text
IoT Sensor Node - Khoi dong
Device ID  : ESP32-SN-...
[MQTT] Published (... bytes): {"sensor_id":"ESP32-SN-...","sn_timestamp":...}
```

Gateway sau do se in:

```text
[FWD] Sensor HMAC OK
[FWD] Posting ... bytes to backend
[FWD] Backend OK (200)
```

---

## 10. Xac nhan data da ve Backend

Mo Dashboard:

```text
http://localhost:3000/dashboard
```

Kiem tra:

- Trang `Devices`: Sensor/Gateway co `last_seen` moi.
- Trang `Logs` hoac device detail: co du lieu sensor.
- Trang `Audit`: co event `DATA_RECV`.

Kiem tra truc tiep DB:

```powershell
docker exec -it iot-postgres psql -U secure_smart_home_app -d secure_smart_home_iot
```

```sql
SELECT d.device_id AS sensor, gw.device_id AS gateway, sd.payload, sd.received_at
FROM sensor_data sd
JOIN devices d ON sd.device_id = d.id
JOIN devices gw ON sd.gateway_id = gw.id
ORDER BY sd.received_at DESC
LIMIT 10;
```

---

## 11. Chay mo phong tan cong bang script – Huong dan step by step

> **Nguyen tac:** Script chay tren may HOST (Git Bash), khong phai ben trong container. Docker expose cong 5000 ra host nen script goi `localhost:5000` binh thuong.
>
> **Luong chay:** 2 script chay noi tiep nhau. **Khong reset thiet bi giua 2 script** — Scenario 7 trong script extended can Gateway dang bi block tu Scenario 3.

---

### 11. Quy trinh day du khi chay du an bang Docker

**Buoc 1 — Khoi dong Docker (PowerShell):**

```powershell
cd E:\WorkSpace\managerDeviceIoT-RBAC
docker compose up -d
docker compose ps
curl http://localhost:5000/api/health
```

Ket qua health phai la: `{"status":"ok","db":"connected","mqtt":"connected"}`

**Buoc 2 — Tao thiet bi tren Dashboard (trinh duyet):**

1. Mo `http://localhost:3000` → dang nhap `admin / admin123`
2. Vao **Devices** → **Them thiet bi** → Type = `gateway` → **Luu**
3. **SAO CHEP NGAY** `device_id` va `secret_key` (chi hien 1 lan)
4. Lap lai buoc 2-3 cho Type = `sensor`
5. Click tung thiet bi → doi Status ve `active` → Luu

**Buoc 3 — Mo Git Bash (khong phai PowerShell) va gan bien:**

```bash
export BACKEND="http://localhost:5000"
export GW_ID="ESP32-GW-..."      # device_id Gateway vua tao
export GW_SECRET="aabb...64"     # secret_key Gateway (64 ky tu hex)
export SN_ID="ESP32-SN-..."      # device_id Sensor
export SN_SECRET="1122...64"     # secret_key Sensor

# Xac nhan HMAC hoat dong — phai ra 64 ky tu hex
echo -n "${GW_ID}:$(date +%s)" | openssl dgst -sha256 -hmac "$GW_SECRET" -hex | sed 's/^.* //'
```

**Buoc 4 — Chay script core (Git Bash):**

```bash
cd /e/WorkSpace/managerDeviceIoT-RBAC
chmod +x tests/security/attack_demo.sh
./tests/security/attack_demo.sh "$BACKEND" "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET"
```

**Buoc 5 — Chay script extended NGAY SAU (khong unlock Gateway):**

```bash
chmod +x tests/security/attack_demo_extended.sh
./tests/security/attack_demo_extended.sh "$BACKEND" "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "admin" "admin123"
```

**Buoc 6 — Xem ket qua:**

```
http://localhost:3000/audit
```

**Buoc 7 — Reset sau demo (PowerShell):**

```powershell
docker exec -it iot-postgres psql -U secure_smart_home_app -d secure_smart_home_iot -c "UPDATE devices SET status='active', fail_count=0 WHERE device_type='gateway';"
```

**Loi thuong gap:**

| Trieu chung | Nguyen nhan | Cach xu ly |
|---|---|---|
| `bash: openssl: command not found` | Dang dung PowerShell | Mo Git Bash tu Start Menu |
| `curl: (7) Failed to connect` | Backend chua san sang | `docker compose logs -f backend` cho thay `Listening on port 5000` |
| S0 tra ve `401` | Thiet bi van `inactive` | Dashboard → Devices → doi ca 2 sang `active` |
| S9/S10 `Login admin that bai` | Sai password | Dung `admin123` khong phai `123456` |
| Quen copy `secret_key` | Key chi hien 1 lan | Xoa thiet bi → tao lai → copy ngay |

---

---

### 11.0 Kiem tra truoc khi bat dau

**Buoc 1:** Xac nhan Docker va backend dang chay:
```powershell
docker compose ps
curl http://localhost:5000/api/health
```
Ket qua `health`: `{"status":"ok","db":"connected","mqtt":"connected"}`

**Buoc 2:** Xac nhan 2 thiet bi da tao va dang `active`:
- Vao `http://localhost:3000/devices`
- Phai thay 1 gateway + 1 sensor, ca 2 badge xanh `active`

**Buoc 3:** Mo Git Bash va gan bien:
```bash
export BACKEND="http://localhost:5000"
export GW_ID="ESP32-GW-..."      # device_id Gateway tu Dashboard
export GW_SECRET="aabb...64"     # secret_key Gateway (64 ky tu hex)
export SN_ID="ESP32-SN-..."      # device_id Sensor
export SN_SECRET="1122...64"     # secret_key Sensor

# Xac nhan HMAC hoat dong
TEST_TS=$(date +%s)
HMAC_CHECK=$(echo -n "${GW_ID}:${TEST_TS}" | openssl dgst -sha256 -hmac "$GW_SECRET" -hex | sed 's/^.* //')
echo "HMAC: $HMAC_CHECK (phai bang 64 ky tu)"
```

---

### 11.1 Chay script core: 5 kich ban quan trong nhat

```bash
cd /e/WorkSpace/managerDeviceIoT
chmod +x tests/security/attack_demo.sh
./tests/security/attack_demo.sh "$BACKEND" "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET"
```

**Ket qua mong doi tung scenario:**

| Scenario | Noi dung | HTTP | Audit Event | Terminal in |
|---|---|---|---|---|
| S0 | Baseline hop le | `200` | `DATA_RECV` | `✓ HTTP 200` |
| S1 | Gateway HMAC gia mao | `401` | `GATEWAY_AUTH_FAIL` HMAC_MISMATCH | `✗ HTTP 401` |
| S2 | Replay −700s (HMAC dung, ts cu) | `401` | `REPLAY_ATTACK` TIMESTAMP_EXPIRED | `✗ HTTP 401` |
| S3 | Brute Force 6 lan | `401`×6 | `GATEWAY_AUTH_FAIL`×N + `DEVICE_BLOCKED` | `Lan 1..6: HTTP 401` |
| S4 | Sensor gia lam Gateway (HMAC dung) | `403` | `PRIVILEGE_ESCALATION` | `✗ HTTP 403` |

**Chi tiet output S0 (Baseline):**
```
✓ HTTP 200
  Response: {"success":true,"sensor_id":"ESP32-SN-...","received_at":"..."}
  ✓ DATA_RECV ghi vao audit_log
```
Sau S0: vao `http://localhost:3000/audit` → thay event `DATA_RECV` mau xanh.

**Chi tiet output S1 (Spoofing):**
```
✗ HTTP 401
  Response: {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
```
Sau S1: audit co `GATEWAY_AUTH_FAIL`, Devices > fail_count Gateway tang len 1.

**Chi tiet output S2 (Replay):**
```
✗ HTTP 401
  Response: {"error":"GATEWAY_AUTH_FAIL","reason":"TIMESTAMP_EXPIRED"}
```
Sau S2: audit co `REPLAY_ATTACK`. HMAC trong payload nay DUNG ky thuat, chi bi tu choi vi ts > 300s.

**Chi tiet output S3 (Brute Force):**
```
  Lan 1: HTTP 401 | {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
  Lan 2: HTTP 401 | {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
  Lan 3: HTTP 401 | {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
  Lan 4: HTTP 401 | {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
  Lan 5: HTTP 401 | {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
  Lan 6: HTTP 401 | {"error":"GATEWAY_AUTH_FAIL","reason":"HMAC_MISMATCH"}
```
Sau S3: Dashboard Devices → Gateway hien badge do `Blocked`. Audit co `DEVICE_BLOCKED`.
⚠️ **KHONG reset Gateway** — S7 (script extended) can Gateway dang blocked.

**Chi tiet output S4 (Privilege Escalation):**
```
✗ HTTP 403
  Response: {"error":"INVALID_DEVICE_TYPE","detail":"gateway_id must be a gateway device"}
  ✓ HMAC Layer1+Layer2: PASS | RBAC: device_type='sensor' ≠ 'gateway' → 403
```
Sau S4: audit co `PRIVILEGE_ESCALATION`. HTTP 403 (co danh tinh, sai quyen) khac 401 (chua xac thuc).

---

### 11.2 Chay script nang cao: 6 kich ban bo sung

Chay ngay tiep theo, khong lam gi khac:

```bash
chmod +x tests/security/attack_demo_extended.sh
./tests/security/attack_demo_extended.sh \
  "$BACKEND" \
  "$GW_ID" "$GW_SECRET" \
  "$SN_ID" "$SN_SECRET" \
  "admin" "admin123"
```

**Ket qua mong doi tung scenario:**

| Scenario | Noi dung | HTTP | Audit Event | Dieu kien dac biet |
|---|---|---|---|---|
| S5 | Sensor HMAC gia mao (Layer 2) | `401` | `SENSOR_AUTH_FAIL` | gw_hmac dung, sn_hmac gia |
| S6 | Replay +700s (HMAC dung, ts tuong lai) | `401` | `REPLAY_ATTACK` | Chung minh ±300s ca 2 chieu |
| S7 | Blocked device HMAC dung | `403` | — | Can Gateway dang blocked tu S3 |
| S8 | Unregistered device (fake ID) | `401` | `GATEWAY_AUTH_FAIL` NOT_FOUND | — |
| S9 | Inactive device qua Admin API | `403` | — | Script tu dong patch + restore |
| S10 | Viewer goi admin REST API | `403` | — | Script tu tao + xoa viewer tam |

**Chi tiet output S5 (Sensor Layer 2):**
```
✗ HTTP 401
  Response: {"error":"SENSOR_AUTH_FAIL","reason":"HMAC_MISMATCH"}
  ✓ gw_hmac PASS → sn_hmac FAIL → 401 SENSOR_AUTH_FAIL
```
Sau S5: audit co `SENSOR_AUTH_FAIL`. Chung minh 2 lop HMAC doc lap.

**Chi tiet output S6 (Replay tuong lai):**
```
✗ HTTP 401
  Response: {"error":"GATEWAY_AUTH_FAIL","reason":"TIMESTAMP_EXPIRED"}
  ✓ HMAC dung nhung ts − now > 300s → REPLAY_ATTACK
```

**Chi tiet output S7 (Blocked device HMAC dung):**
```
✗ HTTP 403
  Response: {"error":"DEVICE_BLOCKED","detail":"Gateway is blocked"}
  ✓ HMAC PASS → status check: 'blocked' → 403 DEVICE_BLOCKED
```
Neu ra 200: Gateway da duoc unlock truoc do → S7 khong demo duoc. Chay lai tu S3.

**Chi tiet output S8 (Unregistered):**
```
✗ HTTP 401
  Response: {"error":"GATEWAY_AUTH_FAIL","reason":"NOT_FOUND"}
  ✓ Device lookup failed → 401 GATEWAY_AUTH_FAIL (NOT_FOUND)
```

**Chi tiet output S9 (Inactive — 4 buoc tu dong):**
```
  Buoc 1: Login admin...
  device.id = 3
  Buoc 2: Deactivate device ESP32-GW-...
  PATCH status → HTTP 200
  Buoc 3: Gui data tu device inactive (HMAC dung)...
✗ HTTP 403
  Response: {"error":"DEVICE_NOT_ACTIVE","detail":"Gateway is not active"}
  Buoc 4 (cleanup): Reactivate device ESP32-GW-...
  PATCH status='active' → HTTP 200
  ✓ Device da duoc khoi phuc ve trang thai active
```
Neu in `Login admin that bai`: kiem tra tham so `admin`/`admin123` hoac chay `curl -X POST $BACKEND/api/auth/login -H "Content-Type: application/json" -d '{"username":"admin","password":"admin123"}'`.

**Chi tiet output S10 (RBAC REST API — 3 test):**
```
  Tao viewer 'demo_viewer_...' → HTTP 201
  Test 2: GET /api/audit-log → HTTP 200 (viewer co quyen doc)
  Test 3: DELETE /api/audit-log/data-recv → HTTP 403 FORBIDDEN
  Test 4: GET /api/users → HTTP 403 FORBIDDEN (admin-only)
  DELETE user/5 → HTTP 200 (cleanup)
  ✓ Viewer tam da duoc xoa
```

---

### 11.3 Kiem tra ket qua tong the

Mo `http://localhost:3000/audit` — phai thay du 7 loai event:

```
DATA_RECV                 (S0)
GATEWAY_AUTH_FAIL HMAC_MISMATCH  (S1, S3)
REPLAY_ATTACK TIMESTAMP_EXPIRED  (S2, S6)
DEVICE_BLOCKED            (S3)
PRIVILEGE_ESCALATION      (S4)
SENSOR_AUTH_FAIL HMAC_MISMATCH   (S5)
GATEWAY_AUTH_FAIL NOT_FOUND      (S8)
```

Kiem tra DB:
```powershell
docker exec -it iot-postgres psql -U secure_smart_home_app -d secure_smart_home_iot -c "SELECT event_type, COUNT(*) FROM audit_log GROUP BY event_type ORDER BY COUNT(*) DESC;"
```

---

## 12. Xem ket qua mo phong

### 12.1 Xem Audit tren Dashboard

Mo:

```text
http://localhost:3000/audit
```

Can thay cac event sau khi chay du 11 scenario (2 script):

- `DATA_RECV` (S0 — core)
- `GATEWAY_AUTH_FAIL` + reason `HMAC_MISMATCH` (S1 core, S3 extended)
- `REPLAY_ATTACK` + reason `TIMESTAMP_EXPIRED` (S2 core, S6 extended)
- `DEVICE_BLOCKED` (S3 core — sau 5 lan brute force)
- `PRIVILEGE_ESCALATION` (S4 core)
- `SENSOR_AUTH_FAIL` + reason `HMAC_MISMATCH` (S5 extended)
- `GATEWAY_AUTH_FAIL` + reason `NOT_FOUND` (S8 extended)

### 12.2 Xem log Backend

```powershell
docker compose logs -f backend
```

### 12.3 Xem DB

```powershell
docker exec -it iot-postgres psql -U secure_smart_home_app -d secure_smart_home_iot
```

```sql
SELECT event_type, device_id, ip_address, details, created_at
FROM audit_log
ORDER BY created_at DESC
LIMIT 30;

SELECT device_id, device_type, status, fail_count, last_seen
FROM devices
ORDER BY created_at DESC;
```

---

## 13. Reset sau khi demo

Cap nhat 2026-11-28: khong kich ban nao con lam Gateway bi `blocked` qua HTTP (loi chu ky qua HTTP chi bi gioi han theo IP, khong tang `fail_count`). `attack_demo_extended.sh` S7 tu khoa / vo hieu hoa gateway qua Dashboard API roi tu tra ve `active` (ca khi Ctrl+C). Chi can reset tay neu script bi dung giua chung ma khong in dong "Đã trả … về 'active'", hoac khi gateway bi khoa vi 5 lan sai chu ky qua MQTT. Tai khoan khach thu nghiem `attacker.demo@example.com` duoc giu lai de dung cho lan sau. Muon chay lai ngay (xo gioi han loi `<IP>|<GW_ID>` con day): `docker compose restart backend`.

### 13.1 Reset bang Dashboard

Vao `Devices`, chon thiet bi bi block, doi status ve:

```text
active
```

### 13.2 Reset bang SQL

```powershell
docker exec -it iot-postgres psql -U secure_smart_home_app -d secure_smart_home_iot
```

```sql
UPDATE devices
SET status = 'active', fail_count = 0
WHERE device_id IN ('ESP32-GW-...', 'ESP32-SN-...');
```

---

## 14. Loi thuong gap

### Docker daemon chua chay

Loi tu `setup.bat` hoac `setup.sh`:

```text
Docker daemon chua chay
```

Cach xu ly:

- Mo Docker Desktop.
- Doi den khi Docker bao `Running`.
- Chay lai script setup.

### Dang nhap sai mat khau

Neu setup script in `admin / 123456`, bo qua dong nay. Dung:

```text
admin / admin123
```

### Backend khong ket noi DB

Kiem tra container PostgreSQL:

```powershell
docker compose ps postgres
docker compose logs postgres
```

Neu chay Backend local voi PostgreSQL Docker, nho dung:

```env
DB_PORT=5433
```

### ESP32 khong gui duoc MQTT

Kiem tra:

- ESP32 va may Docker cung mang WiFi.
- Host MQTT cua gateway (NVS `cloud/mqtt_uri`) la IP LAN cua may, khong phai `localhost`.
- Cong `8883` (Broker MQTT, TLS) khong bi firewall chan.
- Container `iot-mosquitto` dang chay.

### Gateway forward fail

Kiem tra:

- `BACKEND_URL` dung IP LAN va dung endpoint `/api/device/data`.
- Neu dung `:3000`, frontend container phai chay.
- Neu dung `:5000`, backend container phai expose duoc cong 5000.
- Gateway co dung `GW_DEVICE_ID` va `GW_SECRET_KEY`.
- Sensor co trong `KNOWN_SENSORS`.

### Request hop le van bi `DEVICE_NOT_ACTIVE`

Thiet bi moi dang ky mac dinh la `inactive`. Vao Dashboard doi ca Gateway va
Sensor sang `active`.

---

## 15. Lenh nhanh cho buoi demo

```powershell
cd E:\WorkSpace\managerDeviceIoT
scripts\setup.bat
docker compose ps
curl http://localhost:5000/api/health
```

Mo Dashboard:

```text
http://localhost:3000
admin / admin123
```

Chay attack script tu Git Bash:

```bash
cd /e/WorkSpace/managerDeviceIoT

export GW_ID="ESP32-GW-..."
export GW_SECRET="..."
export SN_ID="ESP32-SN-..."
export SN_SECRET="..."

# 5 kich ban quan trong nhat (curl + openssl)
./tests/security/attack_demo.sh "http://localhost:5000" "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET"

# Reset Gateway bi block, sau do chay tiep:
# 6 kich ban nang cao (them python3)
./tests/security/attack_demo_extended.sh "http://localhost:5000" "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "admin" "admin123"
```

Xem audit:

```text
http://localhost:3000/audit
```
