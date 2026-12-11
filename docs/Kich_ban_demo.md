# Kịch bản demo: tạo tài khoản khách → nhận nhà → dùng các chức năng

> Viết theo code nhánh `develop` ngày 2026-12-09. Dùng khi tập và khi bảo vệ.
> Tài liệu liên quan: [LEN_SERVER](guides/LEN_SERVER.md) (nối phần cứng, sự cố), [CHAY_LOCAL](guides/CHAY_LOCAL.md),
> [HOC_MA_IR_DIEU_HOA](guides/HOC_MA_IR_DIEU_HOA.md), [ATTACK_SIMULATION_GUIDE §0](../tests/security/ATTACK_SIMULATION_GUIDE.md),
> [Slide thuyết trình](Slide_thuyet_trinh.md).

## 0. Toàn cảnh

| Phần | Ai | Ở đâu | Việc | Thời gian |
|---|---|---|---|---|
| A | Khách A | Cổng khách `https://localhost` | Tự tạo tài khoản | 1' |
| B | Admin | Console `https://admin.localhost` | **Đăng ký Gateway** cho khách A (đây là bước "nhận nhà") | 2' |
| C | Khách A | Cổng khách | Thấy nhà mới, bật đèn lần đầu | 1' |
| D | Khách A | Web + màn Gateway/Node | Điều khiển đèn, quạt, điều hoà; điều khiển chiều ngược | 2' |
| E | Khách A | Hẹn giờ | Hẹn tắt đèn sau 1 phút | 1' |
| F | Khách A | Tự động hoá | Quy tắc "nóng thì bật quạt" | 1,5' |
| G | Khách A | Nút Trợ lý (mic) | Lệnh rõ chạy ngay, hẹn giờ bằng lời, lệnh lặp phải xác nhận | 2' |
| H | Khách A | Camera | Xem trực tiếp | 1' |
| I | Khách A + B | Thành viên | Mời B, B nhận lời, phân quyền; thử xem nhà người khác (404) | 2' |
| J | Admin | Console | Xem lại khách, nhà, log, AI Usage | 1' |
| K | (tuỳ chọn) | App Mobile | Cùng nhà, đồng bộ trạng thái | 1' |
| L | (tuỳ chọn) | Git Bash | Kịch bản tấn công | 2' |

**Bản rút gọn khoảng 5 phút:** A → B → C → D (đèn + điều hoà) → G (2 câu đầu) → H.

**Vì sao "nhận nhà" là bước Đăng ký Gateway.** Cổng khách vẫn có trang **Thêm Smart Home** (`/claim`, nhập Activation Code),
nhưng bản hiện tại không còn chỗ cấp mã cho phần cứng thật: trang Provisioning KIT đã gỡ khỏi console (2026-11-13), seed
không tạo mã. Nhà có chủ ngay khi Admin/Operator đăng ký gateway cho tài khoản khách. **Không demo `/claim`.** Hội đồng hỏi
thì trả lời: luồng mã kích hoạt (mã 12 ký tự, chỉ lưu bản băm, hết hạn, khoá khi nhập sai nhiều lần) đã có ở backend và
web. Chưa nối được với phần cứng thật vì chưa có khâu cấp phát tại xưởng (xem [PRODUCTION_HARDENING](firmware/PRODUCTION_HARDENING.md)).

**Nhân vật demo** (email `example.com`, không gửi thư thật; mỗi lần tập tăng số đuôi vì email đã dùng sẽ báo trùng):

| Vai | Họ tên | Email | Mật khẩu |
|---|---|---|---|
| Khách A (chủ nhà) | Phạm Minh Anh | `minhanh.demo1@example.com` | `Demo@2026` |
| Thành viên B | Lê Thu Hà | `thuha.demo1@example.com` | `Demo@2026` |
| Admin | — | `admin` | `admin123` (seed dev) |

## 1. Chuẩn bị

### 1.1. Hôm trước

- [ ] **Mạng cố định.** Mang theo router riêng có đúng SSID/mật khẩu đã nạp vào NVS của Gateway. Laptop nối router đó và
  phải nhận **đúng IP đã dùng khi cấp chứng chỉ** (`ipconfig`). Nếu IP đổi thì phải chạy lại `gen_mqtt_certs.sh` và nạp lại
  NVS Gateway ([LEN_SERVER](guides/LEN_SERVER.md) mục 2, 3, 5), không kịp làm tại phòng bảo vệ. Nên đặt DHCP
  reservation cho laptop trên router.
- [ ] **Sao lưu DB (bắt buộc).** Bước B chuyển bộ thiết bị sang nhà mới và **xoá** số đo, lịch sử điều khiển của nhà cũ
  (PowerShell, ở gốc repo):

  ```powershell
  docker exec iot-postgres pg_dump -U postgres -Fc -d secure_smart_home_iot -f /tmp/truoc_demo.dump
  docker cp iot-postgres:/tmp/truoc_demo.dump E:\WorkSpace\db_backups\truoc_demo.dump
  ```

  Không dùng `pg_dump … > file` trong PowerShell 5.1 vì PowerShell ghi lại theo UTF-16 và làm hỏng file dump.
- [ ] **Học mã IR điều hoà** trên màn Node: tối thiểu ô TẮT và 24, 25, 26 °C ([HOC_MA_IR_DIEU_HOA](guides/HOC_MA_IR_DIEU_HOA.md) mục 3).
- [ ] **Trợ lý AI:** `agent/.env` có khoá OpenAI, laptop có Internet (qua router hoặc thêm USB 4G). Thử nói "bật đèn".
- [ ] **Tập trọn kịch bản ít nhất một lần**, dùng email `…demo1`. Hôm bảo vệ dùng `…demo2`. Ghi lại câu nào Trợ lý làm đúng.
- [ ] **Xem trực tiếp camera:** thử một lần trên web. Chạy được thì giữ phần H, không chạy thì bỏ.
- [ ] **Video dự phòng** 60–90 giây (bật đèn bằng giọng nói, hẹn giờ bằng lời, `attack_demo.sh`), phòng khi phần cứng
  hoặc mạng tại phòng bảo vệ gặp sự cố.

### 1.2. 30 phút trước

- [ ] `docker compose up -d`, sau đó `docker compose ps` (các service đều `running`/`healthy`). Trong
  `docker compose logs backend`, chờ thấy `[mqttData] connected`.
- [ ] Cấp nguồn Gateway, Node, Camera. Header màn Gateway phải có ô **Server xanh**. Log backend in mỗi 10 s
  `[mqttData] saved … from node-living-01`.
- [ ] Console Admin → **Gateways**: `gw-s3-demo-01` online.
- [ ] **Trước khi bật máy chiếu:** mở `firmware/esp32_s3_firmware_node/nvs_dev.csv`, chép giá trị `identity/device_secret`
  của Node vào clipboard rồi **đóng file**. Không mở file `nvs_dev.csv` nào khi đang chiếu.
- [ ] Mở sẵn hai trình duyệt, vì cookie khách gắn với host `localhost` nên B cần một phiên riêng:
  - **Chrome:** tab 1 `https://localhost/register` (khách A); tab 2 `https://admin.localhost` đã đăng nhập `admin`.
  - **Cửa sổ ẩn danh hoặc Edge:** `https://localhost/register` (thành viên B).
- [ ] Cho trang `https://localhost` quyền dùng micro.
- [ ] Đèn, quạt, điều hoà đều **tắt**. Đặt màn Gateway và Node ở chỗ hội đồng nhìn thấy, mở trang **LIVING ROOM** trên Gateway.

## 2. Kịch bản

Mỗi phần có bảng thao tác và một câu nói gợi ý. Đường dẫn ghi theo nginx (`https://…`); khi chạy `next dev` trực tiếp thì
thay bằng `http://localhost:3000` và `http://localhost:3000/admin`.

### A. Khách tạo tài khoản (1')

| # | Thao tác | Thấy gì |
|---|---|---|
| A1 | Chrome tab 1, `https://localhost/register`: nhập Họ và tên, Email, SĐT (có thể bỏ trống), Mật khẩu (≥ 8 ký tự), Nhập lại mật khẩu → **Đăng ký** | Vào thẳng cổng khách, màn "Bạn chưa có Smart Home nào" |
| A2 | (tuỳ chọn) Menu **Hồ sơ** | Mã người dùng dạng `ten#1234`, dùng để hỗ trợ khách hoặc đăng nhập trên Mobile |

> Nói: "Khách mua bộ kit và tự tạo tài khoản. Tài khoản lúc này chưa có nhà nên không thấy dữ liệu của ai."

### B. Admin gắn bộ thiết bị cho khách, tức "nhận nhà" (2')

| # | Thao tác | Thấy gì |
|---|---|---|
| B1 | Chrome tab 2 (Admin) → menu **Đăng ký Gateway** | Form 3 mục |
| B2 | Mục **1. Tài khoản khách hàng**: gõ email khách A → chọn | Ô **Tên nhà** tự điền "Nhà của Phạm Minh Anh" |
| B3 | Mục **3**: bấm **Điền từ file NVS (.csv)** → chọn `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting/nvs_dev.csv` | Dòng chữ xanh "Đã điền gateway và … node/camera từ file"; Device ID của Gateway, Node `node-living-01`, Camera `camera-01` đã điền, ô Secret hiện dấu chấm |
| B4 | Ô **Secret** của dòng Node → Ctrl+V (secret Node trong clipboard) | Phòng mặc định: Node → Phòng khách, Camera → Camera |
| B5 | **Đăng ký** | Hộp "Chuyển thiết bị sang nhà này?" hiện ra vì bộ kit đang thuộc nhà cũ → **Chuyển và đăng ký** |
| B6 | Đọc trang kết quả | 6 thiết bị: Gateway, Camera, Cảm biến nhiệt/ẩm, Đèn, Quạt, Điều hòa phòng khách; ghi lại `cloud/home_id = <số>` |

> Nói: "File NVS được đọc ngay trên trình duyệt, không tải lên máy chủ. Secret chỉ đi một chiều vào máy chủ, được mã hoá
> AES-256-GCM trước khi lưu và không bao giờ hiển thị lại. Tạo nhà, gán chủ nhà, tạo phòng và thiết bị nằm trong một
> transaction."

- Phải dùng **Admin**: Operator không được chuyển thiết bị giữa hai nhà, vì thao tác này xoá dữ liệu của khách.
- Chủ nhà cũ nhận thông báo "Thiết bị đã được chuyển đi". Nhà cũ vẫn còn nhưng không còn thiết bị.

### C. Khách thấy nhà mới (1')

| # | Thao tác | Thấy gì |
|---|---|---|
| C1 | Chrome tab 1 → F5 | **Tổng quan** "Nhà của Phạm Minh Anh"; chuông có tin "Nhà mới đã sẵn sàng… Bạn là chủ nhà." |
| C2 | Chờ ≤ 10 s | Nhiệt độ/độ ẩm phòng khách hiện lên; Đèn, Quạt, Điều hòa online |
| C3 | **Bật rồi tắt Đèn một lần (bắt buộc)** | Đèn sáng rồi tắt; ≤ 30 s sau Camera chuyển online |

> Nói: "Dữ liệu tách theo nhà. Tài khoản chủ cũ không còn thấy thiết bị này, và thấy cũng không điều khiển được."

**Vì sao C3 bắt buộc.** NVS của Gateway vẫn lưu `home_id` của nhà cũ. Gateway gửi heartbeat và sự kiện camera lên topic
`home/<home_id>/…`, và backend bỏ gói nào có `home_id` khác nhà hiện tại của gateway. Số đo và lệnh không bị ảnh hưởng:
số đo đi topic `gateway/<gw>/data`, còn Gateway subscribe lệnh bằng `home/+/…`. Khi nhận **lệnh đầu tiên đã ký** từ Server,
Gateway học `home_id` mới (`learn_home` trong `gw_app.c`). Giá trị này chỉ nằm trong RAM: Gateway khởi động lại thì quay về
NVS, và lại cần một lệnh bất kỳ. Muốn sửa lâu dài, ghi `cloud/home_id` mới vào NVS ([LEN_SERVER](guides/LEN_SERVER.md) mục 5).

### D. Điều khiển thiết bị (2')

| # | Thao tác | Thấy gì |
|---|---|---|
| D1 | Tổng quan (hoặc **Phòng** → Phòng khách): gạt **Đèn** | Relay kêu tách, đèn sáng; công tắc Đèn trên màn Gateway đổi theo |
| D2 | Gạt **Quạt** bật rồi tắt | Quạt chạy rồi dừng |
| D3 | Chiều ngược lại: chạm công tắc **Quạt** trên màn Gateway (hoặc màn Node) | Vài giây sau, công tắc Quạt trên web đổi theo (qua telemetry của Node) |
| D4 | **Thiết bị** → **Điều hòa phòng khách**: nút nguồn, rồi `+` / `−` | Điều hoà kêu bíp, nhiệt độ đặt đổi; mục "Mã remote đã học" liệt kê các ô đã học |
| D5 | (tuỳ chọn) **Thiết bị** → Cảm biến nhiệt/ẩm | Biểu đồ nhiệt độ/độ ẩm; nhà vừa nhận nên mới có vài điểm |

> Nói: "Lệnh đi từ web qua backend, MQTT có mTLS, tới Gateway, rồi qua ESP-NOW có mã hoá tới Node. Node trả ack theo
> đường ngược lại. Mỗi lần bật/tắt, kể cả bấm tại chỗ, đều ghi vào nhật ký hành vi để sau này gợi ý thói quen."

Không có điều hoà thật trong phòng thì nhìn LED hồng ngoại qua camera điện thoại: LED nháy tím khi phát mã.

### E. Hẹn giờ một lần (1')

| # | Thao tác | Thấy gì |
|---|---|---|
| E1 | Bật Đèn. Menu **Hẹn giờ** → **Thêm hẹn giờ** → chọn Đèn phòng khách → **Tắt** → **Sau** → 1 phút → **Tạo hẹn giờ** | Lịch nằm ở tab **Sắp chạy** |
| E2 | Làm tiếp phần F trong lúc chờ | — |
| E3 | Hết 1 phút (worker kiểm mỗi 5 s) | Đèn tắt; lịch chuyển sang tab **Đã chạy** |

> Nói: "Hẹn giờ chạy trên máy chủ, đi đúng đường lệnh như khi bấm tay, nên vẫn được ký và ghi lại."

### F. Tự động hoá theo ngưỡng (1,5')

| # | Thao tác | Thấy gì |
|---|---|---|
| F1 | Xem nhiệt độ phòng khách hiện tại, ví dụ 27,3 °C. Quạt đang **tắt** | — |
| F2 | Menu **Tự động hoá** → **Tạo quy tắc**: tên "Nóng thì bật quạt" → **Khi cảm biến vượt ngưỡng** → Phòng khách, Nhiệt độ (°C), **lớn hơn**, ngưỡng thấp hơn nhiệt độ hiện tại 1 độ (ví dụ 26) → **Bật** → Quạt phòng khách → **Tạo quy tắc** | Quy tắc xuất hiện trong danh sách |
| F3 | Chờ ≤ 10 s (lần đo kế tiếp) | Quạt bật; có thông báo; lịch sử của quy tắc ghi thành công |
| F4 | **Xoá** quy tắc ngay | Tránh quy tắc chạy lại trong phần G và L |

> Nói: "Quy tắc kích hoạt khi điều kiện chuyển từ sai sang đúng, kèm cooldown 60 giây, để thiết bị không bị bật tắt liên tục."

Mục **Gợi ý từ thói quen** trống vì nhà mới chưa có lịch sử. Hội đồng hỏi thì trả lời: gợi ý chỉ là đề xuất, khách
chấp nhận thì mới thành quy tắc chạy thật (bất biến 8).

### G. Trợ lý AI (2')

Bấm nút **Trợ lý** (mic) ở header. Bấm mic để nói, hoặc gõ chữ nếu phòng ồn.

| # | Câu nói | Kỳ vọng |
|---|---|---|
| G1 | "Bật quạt" | Lệnh rõ: chạy ngay và báo kết quả; quạt chạy |
| G2 | "8 giờ tối tắt quạt" | Lệnh rõ, có giờ: tự hẹn giờ 20:00 và báo ngay. Mở trang **Hẹn giờ** thấy lịch; bấm huỷ được tới lúc chạy |
| G3 | "Mỗi tối 8 giờ bật đèn" | Câu có ý lặp lại nên luôn ra thẻ **Cần xác nhận**, đếm ngược 5 phút → bấm **Từ chối** |
| G4 | (tuỳ chọn) "Đừng tắt quạt" | Câu phủ định: không làm gì |

> Nói: "LLM chỉ chuyển câu nói thành kế hoạch kèm đoạn trích từ câu gốc. Làm ngay, tự hẹn giờ hay chờ xác nhận là do
> bộ luật tất định ở backend quyết định, dựa trên chính câu người dùng nói. Lệnh mơ hồ hoặc việc AI tự suy ra luôn
> phải xác nhận."

- **Không dùng câu "nóng quá"**: kết quả trong Report (Bảng 3.4 và 3.10) chưa thống nhất ([Slide](Slide_thuyet_trinh.md), mục ghi chú).
- Huỷ lịch "8 giờ tối" sau khi demo xong nếu không muốn quạt tắt lúc 20:00.

### H. Camera (1')

Chỉ làm phần này nếu đã thử thành công ở mục 1.1.

| # | Thao tác | Thấy gì |
|---|---|---|
| H1 | **Phòng** → Camera → **Camera** → khối xem trực tiếp → bấm bắt đầu xem | Hình từ ESP32-CAM; màn Gateway hiện nhãn **"Đang được xem từ xa"** |
| H2 | Đóng khối xem | Nhãn trên Gateway tắt |

> Nói: "Lệnh mở luồng giữa camera và Gateway trong mạng cục bộ có ký HMAC, rồi Gateway đẩy lên máy chủ qua WSS. Mỗi người
> dùng mở tối đa 2 luồng, mỗi camera tối đa 4 người xem. Admin và Operator không xem được camera của khách."

Camera chưa lắp PIR và máy chủ chưa phát lệnh chụp, nên khối "Ảnh camera" và thông báo "Phát hiện chuyển động"
**không demo**. Lỗi khi xem, tra mã đóng ở [LEN_SERVER](guides/LEN_SERVER.md) mục 6.

### I. Thành viên và phân quyền (2')

| # | Thao tác | Thấy gì |
|---|---|---|
| I1 | Khách A → menu **Thành viên** → **Mời thành viên**: email B, tên B → gửi | Lời mời ở trạng thái chờ |
| I2 | Cửa sổ ẩn danh: B đăng ký bằng **đúng email đã mời** | Màn "Bạn chưa có Smart Home nào" hiện lời mời của nhà A |
| I3 | B bấm **Chấp nhận** | B thấy nhà A với vai trò Thành viên |
| I4 | B gạt Quạt | Điều khiển được: thành viên dùng nhà như chủ nhà |
| I5 | B mở **Thành viên** | Không có form mời (chỉ chủ nhà quản lý thành viên); có nút **Rời khỏi nhà** |
| I6 | (tuỳ chọn, 404) Ở tab A, mở chi tiết Đèn và chép URL `https://localhost/devices/<id>`. Ở cửa sổ ẩn danh, đăng xuất B, đăng nhập `user01@smarthome.local` / `user123` (chủ nhà cũ), dán URL | "Không tìm thấy dữ liệu, hoặc bạn không còn là thành viên của nhà này": backend trả 404, không để lộ thiết bị đó có tồn tại hay không |

> Nói: "Phân quyền hai tầng. Role hệ thống quyết định vào kênh nào; trong mỗi nhà có hai vai Chủ nhà và Thành viên.
> Nhà không thuộc quyền thì trả 404, sai vai trong nhà thì trả 403."

I6 chỉ đúng khi chủ nhà cũ trước bước B là `user01`. Kiểm lại lúc tập.

### J. Console Admin xem lại (1')

| # | Thao tác | Thấy gì |
|---|---|---|
| J1 | **Customers** | Khách A, B vừa tạo |
| J2 | **Smart Homes** → nhà mới | Chủ nhà là A, có 1 gateway |
| J3 | **Logs** → Provision Log, Device Log, Security Log | Sự kiện tạo nhà, đăng ký thiết bị, xoá thiết bị khỏi nhà cũ, các lệnh vừa gửi |
| J4 | **AI Usage** | Token, chi phí và độ trễ của các câu vừa nói ở phần G |

> Nói: "Console để vận hành: thấy khách, nhà, trạng thái thiết bị, nhật ký. Console không bật tắt đèn, quạt của khách
> và không xem camera của khách."

### K. (Tuỳ chọn) App Mobile

Chỉ làm nếu đã chạy thử trên điện thoại: app chưa từng chạy trên máy thật và chưa theo mô hình 2 vai trong nhà. App build
với `--dart-define=API_BASE_URL=https://<IP>` và `--dart-define=API_CA_PEM_BASE64=<base64 của ca.crt>`
([LEN_SERVER](guides/LEN_SERVER.md) mục 6, dòng 7). Đăng nhập bằng email của A → cùng nhà → gạt Đèn trên app thì web đổi theo.

### L. (Tuỳ chọn) Kịch bản tấn công

Chạy **sau cùng**: S0 ghi một số đo giả 28,5 °C, và S7/S8 làm đầy bộ đếm giới hạn lỗi trong 15 phút. Gọi thẳng
`http://localhost:5000`, không qua nginx. Nhập secret bằng `read -s` để không hiện lên màn chiếu (Git Bash, ở gốc repo):

```bash
read -rsp "GW secret: " GW_SECRET; echo; read -rsp "Node secret: " SN_SECRET; echo
GW_ID=gw-s3-demo-01 SN_ID=node-living-01 GW_SECRET="$GW_SECRET" SN_SECRET="$SN_SECRET" \
  bash tests/security/attack_demo.sh http://localhost:5000
bash tests/security/check_mqtt_acl.sh gw-s3-demo-01
```

Kỳ vọng: S0 trả 200; giả chữ ký, sửa nhiệt độ, phát lại, hạ cấp v1 trả 401; Node đóng vai Gateway trả 403; gửi dồn dập
trả 429. Bảng đầy đủ ở [ATTACK_SIMULATION_GUIDE](../tests/security/ATTACK_SIMULATION_GUIDE.md) mục 0.

## 3. Sự cố khi demo

| Hiện tượng | Cách xử lý nhanh |
|---|---|
| Đăng ký báo email đã dùng | Tăng số đuôi email (`demo3`…) |
| Đăng ký Gateway báo "Khách đã có nhà cùng tên — cần quyền truy cập" hoặc "Chỉ Admin chuyển được thiết bị" | Đang dùng Operator; chuyển sang tab Admin |
| Bật đèn báo thiết bị ngoại tuyến | Node chưa gửi số đo trong 90 s gần nhất: kiểm nguồn Node, tab Thiết bị trên màn Gateway, chờ 10 s rồi thử lại |
| Bật đèn báo thiết bị không phản hồi | Node không ack: đưa Node lại gần Gateway, thử lại |
| Camera "mất kết nối" sau khi nhận nhà, hoặc sau khi Gateway khởi động lại | Chưa có lệnh nào từ Server sau đó: bật/tắt đèn một lần, chờ 30 s (mục C) |
| Trợ lý báo chưa sẵn sàng / lỗi 502 | `docker compose logs agent`, kiểm Internet. Không sửa được thì bỏ phần G và chiếu video |
| Mic không thu | Trình duyệt chưa có quyền micro: gõ chữ thay |
| Trình duyệt cảnh báo chứng chỉ | Chưa tin CA: `certutil -addstore -user Root infra\mosquitto\certs\ca.crt`, mở lại trình duyệt |
| Quy tắc ở F không chạy | Quạt đã bật sẵn (quy tắc bỏ qua khi thiết bị đã đúng trạng thái), hoặc ngưỡng chưa thấp hơn nhiệt độ hiện tại: tắt quạt, sửa ngưỡng (sửa điều kiện sẽ đặt lại trạng thái) |
| Sau phần L, mọi gói bị 429 | `docker compose restart backend` (bộ đếm nằm trong RAM) |

Sự cố phần cứng và MQTT khác: [LEN_SERVER](guides/LEN_SERVER.md) mục 7.

## 4. Sau buổi demo

Chọn một trong hai cách:

- **Giữ nhà mới:** ghi `cloud/home_id = <số ở bước B6>` vào NVS Gateway và nạp lại phân vùng NVS
  ([LEN_SERVER](guides/LEN_SERVER.md) mục 5). Không cần chạy lại `hw:register`.
- **Quay về dữ liệu trước demo** (lệnh khôi phục chưa chạy thử trên máy này, hãy thử một lần lúc tập):

  ```powershell
  docker compose stop backend agent
  docker cp E:\WorkSpace\db_backups\truoc_demo.dump iot-postgres:/tmp/truoc_demo.dump
  docker exec iot-postgres pg_restore -U postgres -d secure_smart_home_iot --clean --if-exists /tmp/truoc_demo.dump
  docker compose start backend agent
  ```

  Sau đó khởi động lại Gateway để nó bỏ `home_id` đã học và dùng lại giá trị trong NVS.
