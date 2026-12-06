# DEPLOY_VPS.md — Đưa hệ thống lên VPS

> Viết 2026-11-20 dựa trên `compose.prod.yaml`, `infra/nginx/nginx.conf`, `infra/pki/*` hiện tại. **Chưa deploy thử**
> lên VPS nào. Mục [4](#4-những-chỗ-phải-sửa-trong-repo-trước-khi-deploy) liệt kê các chỗ trong repo phải sửa trước
> (chưa sửa). Giá ở mục [9](#9-chi-phí-ước-tính) là ước lượng tham khảo — kiểm lại trên trang nhà cung cấp trước khi mua.

## 1. Tóm tắt: nên mua gì

| Hạng mục | Khuyến nghị | Tối thiểu chạy được |
|---|---|---|
| CPU / RAM | **2 vCPU, 4 GB RAM** | 2 vCPU, 2 GB RAM + 4 GB swap, build image từng cái một (chậm) |
| Ổ đĩa | 50–80 GB SSD/NVMe | 30 GB |
| Hệ điều hành | Ubuntu Server 24.04 LTS, kiến trúc **x86_64 (amd64)** | Debian 12 |
| Vị trí | Việt Nam hoặc Singapore (độ trễ thấp cho Gateway ở nhà và người dùng) | Bất kỳ |
| Mạng | IPv4 tĩnh, được mở cổng **80, 443, 8883** (hỏi nhà cung cấp nếu VPS Việt Nam có chặn cổng lạ) | — |
| Băng thông | ≥ 1 TB/tháng hoặc không giới hạn | — |
| Tên miền | **Nên mua** một tên miền (VD `smarthome-dat.com`) để có chứng chỉ Let's Encrypt | Dùng IP + CA nội bộ (phương án A, mục 3) |

Tránh VPS ARM (VD Oracle Free Tier Ampere) cho lần đầu: backend dùng `bcrypt` (module native) trên `node:20-alpine`,
chưa kiểm build được trên arm64.

## 2. Vì sao cần 4 GB RAM

Hệ thống chạy 6 container (`compose.prod.yaml`). Ước lượng khi chạy (chưa đo trên VPS):

| Container | Bộ nhớ ước lượng | Ghi chú |
|---|---|---|
| `postgres` | 100–250 MB | Dữ liệu demo nhỏ |
| `mqtt-broker` (Mosquitto) | 10–20 MB | |
| `nginx` | 10–20 MB | |
| `backend` (Node.js) | 120–250 MB | Có đệm khung camera trong RAM khi đang xem trực tiếp |
| `frontend` (Next.js standalone, 1 app 3 cổng) | 100–250 MB | |
| `agent` (Python FastAPI) | 100–200 MB | Gọi OpenAI qua mạng, không chạy model tại chỗ |
| Hệ điều hành + Docker | 300–500 MB | |
| **Tổng khi chạy** | **≈ 1,2 – 1,9 GB** | |

Lúc **build** image (`next build` cho app web, `npm ci`, `tsc`) mỗi image Next.js/Node có thể ăn 1–1,5 GB. Compose build song
song nên máy 2 GB dễ bị hết RAM (OOM). Với 4 GB + swap 2–4 GB và build tuần tự (mục 5.6) là thoải mái.

## 3. Kiến trúc trên VPS và hai phương án chứng chỉ

```
Internet
  │ 80   → nginx: chuyển hết sang https (301)
  │ 443  → nginx ─┬─ admin.<domain>     → frontend (chỉ /admin/*)    + /api → backend   [Let's Encrypt]
  │               ├─ operator.<domain>  → frontend (chỉ /operator/*) + /api → backend   [Let's Encrypt]
  │               ├─ <domain>           → frontend (cổng khách ở gốc) + /api → backend + /api/agent → agent   [Let's Encrypt]
  │               │                       (app Mobile cũng gọi host này)
  │               └─ iot.<domain>       → CHỈ /api/device/** → backend          [CA nội bộ]
  │ 8883 → mqtt-broker (mTLS, cert server do CA nội bộ cấp, SAN có iot.<domain>)
  │ 22   → SSH (chỉ khoá, không mật khẩu)
  ▼
Không mở ra ngoài: postgres, backend:5000, agent:8000, frontend:3000 (chỉ trong mạng Docker)

Gateway ở nhà ──(chủ động kết nối ra ngoài)──► iot.<domain>:8883 (MQTT) và iot.<domain>:443 (HTTPS)
→ không cần mở cổng hay NAT ở router nhà.
```

### Vì sao phải tách `iot.<domain>` dùng CA nội bộ

Gateway kiểm chứng server bằng **CA nội bộ nhúng lúc build** (`certs/mqtt_ca.crt`, `gw_tls.c`) cho cả MQTT lẫn HTTPS
(`cloud/api_url`). Nếu nginx trả chứng chỉ Let's Encrypt cho đường thiết bị, Gateway sẽ từ chối (không tin CA đó) —
muốn đổi phải sửa firmware để nạp thêm bộ CA công cộng. Cách gọn nhất: **nginx chọn chứng chỉ theo tên (SNI)** —
`iot.<domain>` dùng `web.crt` của CA nội bộ, các host người dùng dùng Let's Encrypt. Firmware giữ nguyên, chỉ đổi NVS.

### Phương án A — chỉ dùng IP, CA nội bộ cho mọi thứ (không mua tên miền)

- Ưu: không tốn tiền tên miền, gần với cách đang chạy LAN.
- Nhược: mọi trình duyệt/điện thoại phải **cài `ca.crt` làm CA tin cậy** (nếu không sẽ báo "Không an toàn"); app Mobile
  phải build kèm `API_CA_PEM_BASE64`; để giữ cô lập origin, 3 cổng web cần 3 tên host khác nhau (khách / `admin.` / `operator.`) — dùng dịch vụ DNS wildcard
  miễn phí kiểu `<IP-gạch-ngang>.sslip.io`, `admin.<IP-gạch-ngang>.sslip.io`, `operator.<IP-gạch-ngang>.sslip.io` và cấp cert CA nội bộ cho các tên đó; hội đồng mở web bằng máy khác sẽ thấy cảnh báo.
- Hợp khi chỉ demo bằng máy của chính mình.

### Phương án B — tên miền + Let's Encrypt cho người dùng, CA nội bộ cho thiết bị (**khuyến nghị**)

- Ưu: mở web trên mọi máy không cảnh báo; app Mobile không cần nhúng CA; dễ trình bày khi bảo vệ ("người dùng dùng PKI
  công cộng, thiết bị dùng PKI riêng + mTLS").
- Nhược: tốn tiền tên miền; phải sửa cấu hình nginx/compose (mục 4).

Phần còn lại của tài liệu đi theo **phương án B**. Thay `<domain>` bằng tên miền thật, `<VPS_IP>` bằng IP của VPS.

## 4. Những chỗ phải sửa trong repo trước khi deploy

Các file hiện tại được viết cho chạy LAN (`*.localhost`). **Chưa sửa trong repo** — làm theo đây hoặc nhờ tạo sẵn.

| # | File | Hiện tại | Cần |
|---|---|---|---|
| 1 | `infra/nginx/nginx.prod.conf` (file mới) | `nginx.conf` dùng 3 `server` tách host (`localhost user.localhost` / `admin.localhost` / `operator.localhost`) cho 1 upstream `frontend`, một chứng chỉ chung, ẩn HSTS | Host theo tên miền, chứng chỉ theo host (SNI), bật HSTS, host `iot.<domain>` chỉ cho `/api/device/` — mẫu ở dưới |
| 2 | `compose.prod.yaml` → service `nginx` | Mount `nginx.conf` | Mount `nginx.prod.conf` + `/etc/letsencrypt:/etc/letsencrypt:ro` |
| 3 | `compose.prod.yaml` → service `backend` | `FRONTEND_URL=https://localhost` (cứng) | `FRONTEND_URL=https://<domain>` — chỉ origin **cổng khách** (nơi gọi WebSocket xem camera, kiểm `Origin`; sai thì trả 403). Không thêm `admin.<domain>`/`operator.<domain>`: console gọi API cùng origin nên không cần CORS, và nginx ở hai host này ẩn header CORS + chặn `Origin` chéo (bước dưới) |
| 4 | Chứng chỉ CA nội bộ | SAN là IP LAN | Cấp lại `server.crt`/`web.crt` có thêm `<VPS_IP>` và `iot.<domain>` (mục 5.5) |
| 5 | NVS Gateway | `cloud/mqtt_uri`, `cloud/api_url` trỏ IP LAN | Trỏ `iot.<domain>` (mục 6) |

Mẫu `infra/nginx/nginx.prod.conf` (giữ nguyên các quy tắc bảo mật của `nginx.conf`: chặn `/api/service`, giới hạn
`/api/agent/`, thân request ≤ 512 KB cho thiết bị). Header proxy khai báo một lần ở mức `http` để mọi `location` kế thừa:

```nginx
map $http_upgrade $connection_upgrade { default upgrade; '' close; }
# Web khách (không Bearer) chỉ chuyển cookie sh_user cho agent; Mobile (Bearer) bỏ Cookie
map $http_cookie $agent_user_cookie { default ""; "~(?:^|;\s*)(?<c>sh_user=[^;]+)" $c; }
map $http_authorization $agent_cookie { "~*^Bearer\s" ""; default $agent_user_cookie; }
# Console: chỉ nhận Origin trống hoặc trùng chính host (khoá "<Origin>|<Host>"); Origin chéo → 403 ở /api/
map "$http_origin|$http_host" $console_cross_origin { default 1; "~^\|" 0; "~*^https://([^|]+)\|\1$" 0; }
limit_req_zone $binary_remote_addr zone=agent_per_ip:10m rate=30r/m;

upstream backend  { server backend:5000; }
upstream frontend { server frontend:3000; }   # MỘT app Next.js cho cả 3 cổng (khách /, /admin, /operator)

# Kế thừa vào mọi location KHÔNG tự khai báo proxy_set_header
proxy_http_version 1.1;
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection $connection_upgrade;
proxy_set_header Host $host;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_read_timeout 60s;
proxy_connect_timeout 10s;

ssl_protocols TLSv1.2 TLSv1.3;
ssl_session_cache shared:SSL:10m;
ssl_session_timeout 10m;

server { listen 80 default_server; server_name _; return 301 https://$host$request_uri; }

# Gọi bằng IP hoặc tên lạ (bot quét) → đóng kết nối
server {
    listen 443 ssl default_server;
    server_name _;
    ssl_certificate     /etc/nginx/certs/web.crt;
    ssl_certificate_key /etc/nginx/certs/web.key;
    return 444;
}

# Thiết bị (Gateway) — chứng chỉ CA nội bộ, Gateway kiểm bằng CA nhúng
server {
    listen 443 ssl;
    server_name iot.<domain>;
    ssl_certificate     /etc/nginx/certs/web.crt;
    ssl_certificate_key /etc/nginx/certs/web.key;
    location /api/device/ { client_max_body_size 512k; proxy_pass http://backend; }
    location / { return 404; }
}

# Cổng khách hàng + app Mobile + Trợ lý AI
server {
    listen 443 ssl;
    server_name <domain>;
    ssl_certificate     /etc/letsencrypt/live/smarthome/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/smarthome/privkey.pem;
    client_max_body_size 10M;
    proxy_hide_header Strict-Transport-Security;
    add_header Strict-Transport-Security "max-age=31536000" always;

    location ~* ^/api/service(/|$)   { return 404; }
    location ~* ^/api/dashboard(/|$) { return 404; }   # kênh Admin/Operator chỉ phục vụ ở host console
    location /api/device/            { return 404; }
    location /api/agent/ {
        client_max_body_size 2m;
        limit_req zone=agent_per_ip burst=10 nodelay;
        limit_req_status 429;
        resolver 127.0.0.11 valid=10s ipv6=off;
        set $agent_upstream http://agent:8000;
        rewrite ^/api/agent/(.*)$ /v1/$1 break;
        proxy_pass $agent_upstream;
        # location có proxy_set_header riêng thì mất các header kế thừa → khai báo lại đủ
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Cookie $agent_cookie;
    }
    location /api/ { proxy_pass http://backend; }
    # Console không phục vụ ở origin của khách: chuyển sang host riêng
    location ~ ^/admin(/|$)    { return 302 https://admin.<domain>$request_uri; }
    location ~ ^/operator(/|$) { return 302 https://operator.<domain>$request_uri; }
    location /     { proxy_pass http://frontend; }
}

# Admin — chỉ /admin/* (operator tương tự: server_name operator.<domain>, tiền tố /operator/, redirect ngược về admin.<domain>)
server {
    listen 443 ssl;
    server_name admin.<domain>;
    ssl_certificate     /etc/letsencrypt/live/smarthome/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/smarthome/privkey.pem;
    client_max_body_size 10M;
    proxy_hide_header Strict-Transport-Security;
    proxy_hide_header Access-Control-Allow-Origin;        # backend cho origin cổng khách vào CORS; console không cần
    proxy_hide_header Access-Control-Allow-Credentials;
    add_header Strict-Transport-Security "max-age=31536000" always;

    location ~* ^/api/service(/|$) { return 404; }
    location ~* ^/api/(portal|mobile|device)(/|$) { return 404; }   # console chỉ dùng /api/dashboard/**
    location /api/agent/           { return 404; }
    location /api/ {
        if ($console_cross_origin) { return 403; }   # Origin chéo (kể cả preflight) → chặn trước backend
        proxy_pass http://backend;
    }
    location ~ ^/operator(/|$) { return 302 https://operator.<domain>$request_uri; }
    location = /                        { return 302 https://$host/admin/; }
    location ~ ^/admin(/|$)             { proxy_pass http://frontend; }
    location ~ ^/(_next/|__nextjs)      { proxy_pass http://frontend; }   # bundle JS/CSS của Next
    location ~ ^/[^/]+\.[^/]+$          { proxy_pass http://frontend; }   # file tĩnh ở gốc (favicon, ảnh)
    location /     { return 302 https://<domain>$request_uri; }           # trang khách mở nhầm host → về host khách
    # Tuỳ chọn: chỉ cho IP của mình vào console quản trị
    # allow <IP nhà/trường>; deny all;
}
```

Nếu backend đã tự gửi HSTS (helmet), `proxy_hide_header` + `add_header` giữ đúng một header. Mobile và web khách
cùng gọi `<domain>`: Mobile gửi Bearer (nginx bỏ Cookie), web khách không có Bearer (chỉ chuyển cookie `sh_user`, agent kiểm
`X-Portal: user`), nên `/api/agent/` đúng cho cả hai; `admin.<domain>` và `operator.<domain>` trả 404 cho đường này. Cô lập
origin vẫn do tách host: cookie host-only nên phiên console không gửi kèm request từ origin cổng khách; hai host console còn ẩn header CORS của
backend và trả 403 cho `/api/` có `Origin` khác chính host (map `$console_cross_origin`), vì với `<domain>` và `admin.<domain>` cùng site
nên `SameSite=Strict` không chặn được `fetch` chéo từ cổng khách. Thêm một lớp theo đường dẫn: host khách không phục vụ `/api/dashboard` (404) và hai host console không phục vụ `/api/portal|mobile|device` (404), nên cookie console (kể cả khi lọt sang origin khác ở dev) không dùng được để gọi API qua host khách. Operator làm tương tự (copy các dòng `proxy_hide_header`, `if` và `location` chặn kênh).

## 5. Các bước triển khai

### 5.1 Chuẩn bị VPS (đăng nhập lần đầu bằng root)

```bash
adduser deploy && usermod -aG sudo deploy
mkdir -p /home/deploy/.ssh && cp ~/.ssh/authorized_keys /home/deploy/.ssh/ && chown -R deploy:deploy /home/deploy/.ssh
# /etc/ssh/sshd_config: PasswordAuthentication no, PermitRootLogin no → systemctl restart ssh
# (mở phiên SSH thứ hai bằng user deploy để chắc chắn vào được trước khi đóng phiên root)

apt update && apt -y upgrade && apt -y install ufw fail2ban unattended-upgrades git
ufw default deny incoming && ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 8883/tcp && ufw enable

# Swap 4 GB (cần cho lúc build)
fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab

timedatectl set-timezone Asia/Ho_Chi_Minh   # DB vẫn chạy UTC; chỉ để log hệ thống dễ đọc
```

Cài Docker Engine + Compose plugin theo hướng dẫn chính thức cho Ubuntu (docs.docker.com/engine/install/ubuntu), rồi
`usermod -aG docker deploy` (lưu ý: nhóm `docker` tương đương quyền root).

**Lưu ý ufw + Docker**: cổng mà Docker publish **đi vòng qua ufw**. `compose.prod.yaml` chỉ publish 80, 443, 8883 (đúng
những cổng muốn mở) — đừng bao giờ thêm `ports:` cho `postgres`, `backend`, `agent` ở production.

### 5.2 Tên miền

Tại nhà cung cấp tên miền, tạo 4 bản ghi **A** cùng trỏ `<VPS_IP>`: gốc `@` (cổng khách), `admin`, `operator`, `iot`. Kiểm:
`nslookup <domain>` ra đúng IP.

### 5.3 Đưa code lên

```bash
sudo mkdir -p /opt/smarthome && sudo chown deploy:deploy /opt/smarthome
git clone <url repo> /opt/smarthome && cd /opt/smarthome
git checkout develop        # hoặc nhánh/tag muốn demo
```

Repo riêng tư thì dùng deploy key (khoá SSH chỉ đọc gắn vào repo trên GitHub).

### 5.4 Tạo file bí mật (không commit, không chép qua chat)

```bash
cp .env.example .env
cp backend/.env.example backend/.env
cp agent/.env.example agent/.env
chmod 600 .env backend/.env agent/.env
openssl rand -base64 24        # sinh mật khẩu
openssl rand -hex 32           # sinh DEVICE_SECRET_KEY / JWT / token
```

| File | Biến | Giá trị |
|---|---|---|
| `.env` | `POSTGRES_PASSWORD`, `POSTGRES_APP_PASSWORD` | Hai mật khẩu mạnh khác nhau |
| | `DEVICE_SECRET_KEY` | `openssl rand -hex 32` — **giữ cùng khoá nếu chuyển DB từ máy dev lên**, mất khoá = đăng ký lại mọi thiết bị |
| `backend/.env` | `JWT_SECRET` | ≥ 32 ký tự ngẫu nhiên |
| | `SERVICE_API_TOKEN` | ≥ 32 ký tự; **trùng** `BACKEND_SERVICE_TOKEN` của agent |
| | `ADMIN_USERNAME`, `ADMIN_PASSWORD` | Mật khẩu ≥ 12 ký tự (dùng ở 5.7, xoá sau đó) |
| | `MOBILE_JWT_SECRET`, `ACTIVATION_QR_SECRET` | Tuỳ chọn, nên đặt riêng |
| `agent/.env` | `OPENAI_API_KEY`, `BACKEND_SERVICE_TOKEN` | Key OpenAI (đặt hạn mức chi tiêu trên trang OpenAI) + token như trên |
| | `AGENT_CORS_ORIGINS` | `https://<domain>` |

Không cần đặt `DB_*`, `MQTT_*`, `TRUST_PROXY`, `NODE_ENV` — `compose.prod.yaml` và Dockerfile đã đặt. Production mặc
định **không** seed tài khoản demo (`SEED_DEMO_DATA`) và tắt bộ mô phỏng (`DEVICE_SIMULATOR`). Đừng bật seed demo
trên VPS công khai: tài khoản demo có mật khẩu yếu (`admin123`, `user123`).

### 5.5 Chứng chỉ

**a) CA nội bộ — làm trên máy của bạn, không phải trên VPS.** Dùng lại CA đang có (Gateway đã nhúng CA này, nên không
phải build lại firmware). Trong Git Bash ở gốc repo:

```bash
# Giữ cả IP LAN để vẫn chạy dev ở nhà được
bash infra/pki/gen_mqtt_certs.sh <IP_LAN> <VPS_IP> iot.<domain>
bash infra/pki/gen_mqtt_client.sh <gateway_id>          # nếu gateway chưa có chứng chỉ client

# Đóng gói các file VPS cần — KHÔNG kèm ca.key, ca-db/, issued/
tar czf certs-vps.tgz -C infra/mosquitto/certs --exclude=ca.key --exclude=ca-db --exclude=issued .
scp certs-vps.tgz deploy@<VPS_IP>:/opt/smarthome/
```

Trên VPS: `cd /opt/smarthome && tar xzf certs-vps.tgz -C infra/mosquitto/certs && rm certs-vps.tgz && ls infra/mosquitto/certs`
(phải thấy `ca.crt ca.crl server.crt server.key web.crt web.key clients/`). Giữ `ca.key` trên máy của bạn + một bản
sao lưu ngoại tuyến; thu hồi gateway sau này làm trên máy bạn rồi chép `ca.crl` lên VPS và `restart mqtt-broker`.

**b) Let's Encrypt — làm trên VPS, trước khi chạy nginx lần đầu** (cổng 80 phải đang trống):

```bash
sudo apt -y install certbot
sudo certbot certonly --standalone --cert-name smarthome \
  -d admin.<domain> -d operator.<domain> -d <domain> \
  --pre-hook  "docker compose -f /opt/smarthome/compose.prod.yaml stop nginx" \
  --post-hook "docker compose -f /opt/smarthome/compose.prod.yaml start nginx"
sudo certbot renew --dry-run     # thử gia hạn
```

Hook được lưu lại nên mỗi lần tự gia hạn (~60 ngày) nginx chỉ dừng vài giây. Lần đầu nginx chưa chạy nên hook báo lỗi
nhẹ — bỏ qua được.

### 5.6 Build và chạy

Build **từng image một** để không hết RAM, rồi chạy cả hệ thống:

```bash
cd /opt/smarthome
for s in backend agent frontend; do
  docker compose -f compose.prod.yaml build "$s" || break
done
docker compose -f compose.prod.yaml up -d
docker compose -f compose.prod.yaml ps          # mọi service "running"/"healthy"
docker compose -f compose.prod.yaml logs -f backend   # thấy "Server is running on port 5000", [mqttData] connected
```

Lần đầu PostgreSQL tự chạy `infra/postgres/init/00_init.sh` (tạo role ứng dụng + schema). Backend tự chạy migration
mỗi lần khởi động.

### 5.7 Tạo tài khoản Admin

```bash
docker compose -f compose.prod.yaml exec backend node dist/scripts/seed.js
```

Sau đó xoá `ADMIN_PASSWORD` khỏi `backend/.env`. Đăng nhập `https://admin.<domain>`, tạo tài khoản Operator ở trang
Team. Khách hàng tự đăng ký ở `https://<domain>/register` hoặc trên app Mobile.

### 5.8 Đăng ký phần cứng

Đăng nhập Admin → **Đăng ký Gateway** → chọn khách → "Điền từ file NVS (.csv)" → gửi. Ghi lại `home_id` hiển thị để
ghi vào NVS gateway (mục 6). Không cần chép `nvs_dev.csv` lên VPS.

## 6. Chuyển Gateway sang VPS

Sửa `nvs_dev.csv` của Gateway (bản trên máy bạn, gitignored):

```
cloud,namespace,,
mqtt_uri,data,string,mqtts://iot.<domain>:8883
api_url,data,string,https://iot.<domain>
home_id,data,string,<home_id ở bước 5.8>
mqtt_cert,file,string,certs/mqtt_client.crt
mqtt_key,file,string,certs/mqtt_client.key
```

Sinh lại và nạp **chỉ phân vùng NVS** (`nvs_partition_gen` 0x6000 + `parttool write_partition`, đúng lệnh ở
[LEN_SERVER §5](LEN_SERVER.md#5-cấu-hình-lại-gateway-và-nạp-lại-node)). CA không đổi → không build lại firmware.
Sau khi nạp lại NVS phải đăng ký lại thiết bị (5.8) để đặt lại bộ đếm `last_ctr` (xem
[LEN_SERVER §4](LEN_SERVER.md#4-chạy-server-và-đăng-ký-thiết-bị-thật)), nếu không gói bị từ chối `REPLAYED`.

Gateway ở nhà chỉ cần Internet; router nhà không phải mở cổng.

## 7. App Mobile

```bash
cd mobile
flutter build apk --release --dart-define=API_BASE_URL=https://<domain>
# Không cần API_CA_PEM_BASE64 (Let's Encrypt đã được Android/iOS tin)
```

## 8. Kiểm tra sau khi lên

| Kiểm | Lệnh / cách | Mong đợi |
|---|---|---|
| HTTPS web | Mở `https://<domain>` trên điện thoại khác mạng | Không cảnh báo, đăng nhập được |
| HTTP → HTTPS | `curl -I http://<domain>` | `301` |
| API sống | `curl https://<domain>/api/health` | `200` |
| Kênh nội bộ bị chặn | `curl -i https://<domain>/api/service/agent/homes/1/context` | `404` |
| Không lộ DB | `nc -zv <VPS_IP> 5433` và `5432` từ máy ngoài | Từ chối kết nối |
| MQTT mTLS | `bash tests/security/check_mqtt_tls.sh iot.<domain>` (từ máy có cert) | Không cert → bị từ chối |
| ACL | `bash tests/security/check_mqtt_acl.sh <gateway_id>` | Không đọc/ghi được topic gateway khác |
| Gateway | Màn hình Gateway: Server "đã kết nối"; web thấy nhiệt độ cập nhật, bấm đèn có phản hồi | |
| Trợ lý | Nói "bật đèn phòng khách" trên web user | Thẻ "Đã thực hiện" |
| Tấn công demo | `bash tests/security/attack_demo.sh https://iot.<domain> …` (script chỉ gọi `/api/device/*`, đúng host thiết bị) | Mọi kịch bản bị chặn |

## 9. Chi phí ước tính

| Khoản | Ước lượng | Ghi chú |
|---|---|---|
| VPS 2 vCPU / 4 GB — nhà cung cấp Việt Nam | ≈ 200.000 – 450.000 đ/tháng | Viettel IDC, VNPT, FPT, BizFly Cloud, Vietnix, AZDIGI… — hỏi rõ có mở cổng 8883 |
| VPS 2 vCPU / 4 GB — quốc tế (Singapore) | ≈ 20 – 24 USD/tháng | DigitalOcean, Vultr, Linode, AWS Lightsail; thường có tín dụng dùng thử cho sinh viên/tài khoản mới |
| Tên miền `.com` | ≈ 250.000 – 400.000 đ/năm | Tên miền `.vn` đắt hơn |
| Chứng chỉ Let's Encrypt | 0 đ | Tự gia hạn |
| OpenAI (Trợ lý) | Vài USD/tháng khi demo | Theo dõi ở tab **AI Usage**; đặt giới hạn chi tiêu trên trang OpenAI |
| Sao lưu ngoài VPS | 0 đ (Google Drive/OneDrive cá nhân) | Hoặc gói snapshot của nhà cung cấp (~10–20 % giá VPS) |

Chỉ để demo bảo vệ: thuê theo tháng 1–3 tháng là đủ.

## 10. Vận hành

**Sao lưu** (tạo thư mục một lần: `mkdir -p /opt/smarthome/backups`; rồi `crontab -e` của user `deploy`, chạy 2 giờ
sáng, giữ 14 ngày):

```bash
0 2 * * * cd /opt/smarthome && docker compose -f compose.prod.yaml exec -T postgres \
  sh -c 'pg_dump -U "$POSTGRES_APP_USER" -Fc "$POSTGRES_DB"' > backups/db_$(date +\%F).dump \
  && find backups -name 'db_*.dump' -mtime +14 -delete
```

Ngoài DB, cần giữ (ở nơi khác VPS): `.env`, `backend/.env`, `agent/.env` (đặc biệt `DEVICE_SECRET_KEY`), thư mục
`infra/mosquitto/certs/` và `ca.key` (trên máy bạn). Ảnh camera nằm trong volume `snapshot_data` — tự xoá sau 7 ngày
nên không bắt buộc sao lưu. Khôi phục DB: `pg_restore -U … -d … --clean`.

**Cập nhật phiên bản**: sao lưu DB → `git pull` → build lại service đổi → `docker compose -f compose.prod.yaml up -d`.
Migration tự chạy khi backend khởi động.

**Theo dõi**: `docker compose -f compose.prod.yaml ps`, `logs --tail 200 <service>`; dịch vụ ping miễn phí (UptimeRobot…)
gọi `https://<domain>/api/health` mỗi 5 phút; `df -h` định kỳ.

**Sự cố thường gặp**

| Hiện tượng | Nguyên nhân hay gặp |
|---|---|
| Web vào được nhưng gọi API báo 403 Origin / CORS | `FRONTEND_URL` của backend chưa có đúng origin `https://…<domain>` |
| Gateway không nối MQTT | Cổng 8883 bị chặn (ufw / tường lửa của nhà cung cấp); SAN `server.crt` thiếu `iot.<domain>`; giờ Gateway sai (cert "chưa có hiệu lực") |
| Gateway gửi ảnh lỗi TLS | `iot.<domain>` đang trả chứng chỉ Let's Encrypt thay vì `web.crt` — kiểm khối `server` của nginx |
| `/api/agent/` trả 502 | Agent thiếu `OPENAI_API_KEY` (production không khởi động) — xem `logs agent` |
| Mọi người dùng bị rate limit cùng lúc | `TRUST_PROXY` bị gỡ khỏi `compose.prod.yaml` (mọi client chung IP nginx) |
| Số đo bị từ chối `REPLAYED` sau khi nạp lại NVS | Chưa đăng ký lại thiết bị để đặt lại `last_ctr` |
| Build bị kill (exit 137) | Hết RAM — build từng image, thêm swap |

## 11. Checklist bảo mật VPS

- [ ] SSH chỉ bằng khoá, tắt đăng nhập root và mật khẩu; fail2ban bật.
- [ ] ufw chỉ mở 22, 80, 443, 8883; không publish cổng `postgres`/`backend`/`agent`.
- [ ] `.env*` quyền 600, không nằm trong git, có bản sao lưu ngoài VPS.
- [ ] `ca.key` **không** ở trên VPS.
- [ ] Không seed tài khoản demo; mật khẩu Admin ≥ 12 ký tự; xoá `ADMIN_PASSWORD` sau khi seed.
- [ ] `DEVICE_HMAC_V1` để `false`.
- [ ] Đặt giới hạn chi tiêu trên tài khoản OpenAI.
- [ ] Bật `unattended-upgrades`; cập nhật image định kỳ (`docker compose pull` cho postgres/nginx/mosquitto).
- [ ] (Tuỳ chọn) giới hạn IP vào `admin.`/`operator.` bằng `allow/deny` trong nginx.

## 12. Trước ngày bảo vệ

- Sao lưu DB thủ công ngay trước buổi.
- Gateway online ≥ 1 ngày trước, kiểm biểu đồ có số liệu.
- Nạp sẵn tiền/hạn mức OpenAI; thử Trợ lý 1 lần.
- Chuẩn bị phương án dự phòng: chạy `make dev` trên laptop với cùng CA (Gateway đổi NVS về IP LAN) nếu mạng hội
  trường hoặc VPS gặp sự cố.
