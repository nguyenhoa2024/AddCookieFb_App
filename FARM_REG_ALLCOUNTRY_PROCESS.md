# FARM_REG_ALLCOUNTRY — Quy trình farm reg FB all-country (roothide)

> Driver reg FB **không phụ thuộc chữ** (dùng MÀU nút xanh + toạ độ + hướng đọc RTL/LTR),
> chạy mọi locale FB trả theo IP. Dựa trên kết luận §10 của [`FB_REG_API_FINDINGS.md`](FB_REG_API_FINDINGS.md):
> block giao OTP là **rate-limit theo thời gian, tự reset qua đêm** — không phá bằng đổi IP/mail
> trong ngày, chỉ cần đợi cooldown rồi farm.
>
> File: `lua/FARM_REG_ALLCOUNTRY.lua` (device: `lua/scripts/`). Func gốc lấy từ `main_2.lua` (device).
> Môi trường chạy **DUY NHẤT là XXTouch Elite** (không AutoTouch). Bản đây kèm toolkit để tra quy trình;
> **file .lua chứa key (DV_APIK, DD_KEY) nên KHÔNG commit** — chỉ doc này.

---

## 1. Quy trình 1 vòng (per-geo)

```
ChangerProxy (:6900 rotate proxy phone)          -- lấy port ở SettingProxy_Clonesnew.txt
  -> BẬT VPN (Shadowrocket toggle 632,207 + verify exit IP == proxy exitIp)
  -> WIPE (VietSpoof :8080, VPN ON nên đọc IP proxy -> giao diện đổi ĐÚNG nước)
  -> drive reg (name -> birthday -> gender -> phone -> email -> password -> terms -> OTP)
  -> TỚI MÀN MAIL mới mua HOTMAIL (dongvanfb) -> nhập -> password -> terms -> OTP
  -> poll OTP (2 đường: api dongvanfb + MS Graph) -> settle + CONFIRM màn OTP -> nhập OTP
  -> OTP OK: lấy cookie|token qua FarmKit :9090 (API cấp quyền) -> ghi accs_OK.txt
     (KHÔNG push 9999, KHÔNG scrape bundle)
```

**Mỗi màn mới → upload 1 ảnh + event lên AI Device Debug (`:8000`)** để calibrate layout về sau
(`dd_event` + `dd_shot` + `dd_cap`). Màn KHÔNG nhận diện được → `capture_unknown` (xem §7).

## 2. Vòng lặp farm (nhiều geo)

- **Ở LÌ 1 GEO** tới khi xong: mỗi attempt `wipe` lại + reg trên **cùng proxy** (cùng nước).
- Chỉ **ChangerProxy sang geo khác** khi geo **trượt `MAX_FAIL` lần liên tiếp** (mặc định 3)
  **HOẶC** vừa reg OK (mỗi acc 1 IP mới).
- Reg OK → **ghi `accs_OK.txt` rồi FARM TIẾP** (vô hạn, nhiều acc nhiều geo).
- GEO không chọn tay: mỗi lần rotate proxy lando nước nào thì `tag = <countryCode><geo#>` (vd `SA1`,
  `IL2`, `TW1`). Nước nào FB đang giao OTP (trong cửa sổ cooldown mở) thì ăn.

## 3. Mail = HOTMAIL (dongvanfb), mua TẠI màn mail

- `buy_hotmail()` gọi `api.dongvanfb.net/user/buy` (account_type xoay 1/2/5/6) →
  `email|password|refresh_token|client_id`.
- **Chỉ mua khi đã TỚI màn email** (không mua trước) → reg trượt sớm (name/birthday/gender/phone
  no-next) **không đốt mail**.
- OTP: `poll_otp_hotmail` thử 2 đường mỗi vòng — (1) `tools.dongvanfb.net/api/get_code_oauth2`
  type=facebook; (2) refresh token MS → Graph `inbox/messages`, lọc `facebookmail`.
- **Timeout = WALL-CLOCK thật** (`os.time()+max_s`), không phụ thuộc độ trễ HTTP qua proxy chậm
  (trước đây budget logic `t+=5` làm "150s" phình thành vài phút qua proxy lag).

## 4. Func gốc dùng từ `main_2.lua`

| Func | Dùng cho |
|------|----------|
| `waitcolorText(x,y,c,..., cont, val, "label")` | chờ 1 trong N điểm màu; trả `x,y` \| **`0` khi hết giờ** |
| `colorgiong({x,y,c},...)` / `colorkhac(...)` | checkpoint màu (mọi điểm GIỐNG / mọi điểm KHÁC) |
| `findTextAndClick(texts, x1,y1,x2,y2)` | tap theo text (string/table nhiều biến thể) |
| `Check_findTextAndClick(texts, {region})` | chỉ xác nhận, không tap |
| `nhan(x,y)` (global) | tap người-thật (override `touch.tap`) |
| `sleep`, `atrim`, `DocFile` | hạ tầng |

Riêng **`blue_cy`** (quét pill xanh 2 cột lệch tâm 180 & 570 để khỏi bị chữ trắng cắt dải),
**`dd_*`** (debug), **`set_state`/`capture_unknown`/`det`** (§7), **`fk_*`** (§8) là của driver —
ngôn-ngữ-độc-lập, không có trong main_2.

**RTL/LTR:** `detect_rtl(field_y)` quét viền xanh ô focus — LTR viền trái x≈42, RTL viền phải x≈708.

## 5. Config (đầu file)

| Biến | Mặc định | Ý nghĩa |
|------|----------|---------|
| `MODE` | `"farm"` | `"farm"` vô hạn \| `"test"` dừng ở OTP (không poll/nhập) |
| `MAX_FAIL` | `3` | geo trượt liên tiếp mấy lần thì rotate sang geo khác |
| `DD_ID` | `49` | device id trên AI Device Debug (49 = máy 5.21 TEST) |
| `VERIFY_OTP` | `false` | `true` = chạy tới khi 1 attempt thử nhập OTP rồi DỪNG (verify) |

## 6. Deploy / chạy (XXTouch Elite HTTP API, port 46952)

- **Root HTTP file API = `/var/mobile/Media/1ferver/`** → path tương đối `lua/scripts/FARM_REG_ALLCOUNTRY.lua`.
- Ghi: `POST /write_file` JSON `{"filename":"lua/scripts/...","data":"<base64>"}`. Chạy: `POST /spawn` body raw lua.
- **GOTCHA Git Bash:** `dofile("/var/mobile/...")` inline bị MSYS đổi path → để lệnh trong **FILE** rồi `--data-binary @file`.
- Theo dõi: log `farm_allcountry.log`, status `..._status.txt`, state `farm_state.json`, acc `accs_OK.txt` +
  `accs_allcountry.txt`, UNKNOWN `unknown_log.txt` + `unk_*.jpg`; ảnh/event ở `:8000`.

## 7. Độ bền (hardening theo spec A–G)

**State Manager** (`farm_state.json`): 6 state `PENDING / RUNNING / SUCCESS / FAILED / UNKNOWN / RETRY`.
`set_state` ghi JSON mỗi bước; `recover_state` đọc lại lúc khởi động → log `RECOVER: last state=...`
(khôi phục sau gián đoạn). **Không đánh dấu SUCCESS khi chưa có bằng chứng**: OTP phải qua màn (ô roi
màn, không lỗi đỏ) + ưu tiên có cookie `c_user` từ FarmKit.

**Detection result** (`det`): mỗi màn nhận diện thành công ghi `{state, confidence, evidence=blue_pill@cy,
timestamp (logw), screenshot (eventId dd_cap)}`.

**UNKNOWN capture** (`capture_unknown`): màn KHÔNG nhận diện được → gom **OCR toàn màn + màu 9 điểm +
toạ độ + ảnh**, lưu **CỤC BỘ trước** (`unknown_log.txt` + `unk_*.jpg`, tồn tại cả khi offline) rồi gửi
server; `set_state("UNKNOWN")`. Mọi fail-path reg đi qua `capture_fail` (dedup, spec B.10).

**Offline debug buffer** (spec D): `dd_event` POST fail → append `dd_buffer.jsonl`; `dd_flush` (gọi đầu
mỗi geo khi mạng đã lên) gửi lại, thành công thì xoá buffer.

## 8. Lấy cookie|token qua **FarmKit API** (`com.hoaqn.fbfarmkit`, spec H)

API **được cấp quyền**, thay cho push 9999 / tweak 46980 (46980 **chết** trên 5.21). Đọc client
[`API ALL/API_com.hoaqn.fbfarmkit.lua`] — **không đoán API**.

| Thuộc tính | Giá trị |
|---|---|
| Base | `http://127.0.0.1:9090` (loopback, **không key**) |
| Điều kiện | CHỈ serve khi app FarmKit **foreground** → `get_acc_cktoken` mở app + poll `/` tới khi cookie có `c_user` (device-ready) |
| `GET /` | `{cookie, token, all_cookie_token}` — cookie + token first-party EAAAAA của acc FB đang login |
| `GET /messenger` | `{uid, cookie, token, all_cookie_token}` |
| `GET /resolve?x=<link>` | `{input, id}` (resolve link → object id) |
| `GET /kcdump` | `{msgr_uid, msgr_token, dump}` (chẩn đoán) |

- Response **không có field `code`** → cứ HTTP 200 + JSON hợp lệ = OK (check status + `json.decode`).
- `get_acc_cktoken()` trả `uid,cookie,token,status`: `OK` (có token EAA) \| `NO_TOKEN` (có cookie, token
  rỗng) \| `EMPTY` (chưa login / timeout). **EMPTY = không coi là token-success** (spec H.8).
- **accs_OK.txt** = `uid|pass|cookie|token|mail|time  hot=...  geo=.. ip=..  st=..`.
- **H.6:** log chỉ `uid` + độ dài token, **KHÔNG log full cookie/token**.

## 9. Fix "bắt giao diện OTP" + nhập OTP

- Màn OTP (vd TW "輸入確認碼"): **ô nhập viền xanh** tâm y≈443 (viền top y397 / bottom y490), **nút Tiếp**
  xanh `0x0040DC` tâm **y≈588** → ô cách nút đúng **145px** (`fy = ocy - 145`). Bàn phím SỐ dưới y910.
- **Bẫy transient:** lúc màn chưa settle (keyboard chưa lên) nút detect ở y≈840; settle xong về 588.
  → sau khi thấy pill: **`ms(2000)` settle → `wait_act` re-đọc cy → `otp_field_state(cy)` xác nhận CÓ
  viền ô nhập (≠ `gone`)** mới chốt là màn OTP (phân biệt màn challenge/age). Không có ô → `capture_unknown`.
- `otp_enter(code, ocy)`: tap ô `(375, ocy-145)` giữ focus → gõ → tìm Next dưới ô → tap → verify qua
  `otp_field_state`: `red`=sai/rỗng (retry, xoá bằng backspace numpad 623,1281), `gone`=qua, `blue/
  submitting`=chờ. Retry 3 lần. **Click KHÔNG tính là success** — phải ô roi màn (`gone`) không lỗi đỏ.

## 10. Môi trường XXTouch (spec I — verify thật trên 5.21)

- `tsversion` **1.3.8-20260402100402**, Lua **5.3**, iPhone 6s iOS **15.8.8**, TrollStore.
- Có đủ: `screen.get_color/ocr_text/image/keep`, `string.base64_encode`, `http.get/post`, `json`,
  `touch.tap`, `sys.input_text`, `app.run/close/open_url`, `device.ifaddrs`, `file.exists`.
- **`app.is_installed` KHÔNG tồn tại** → không dùng. **Không AutoTouch** (API/syntax/lib).

## 11. Test LIVE 2026-12-06 (máy 5.21, roothide iPhone 6s)

- **UI driver sạch mọi geo** đã gặp: IN, SA, AE, IL, TR, KZ, TW — qua đủ name→birthday→gender→phone→
  email→password→terms→OTP (năm sinh `birthday_year_x` OCR đúng cột: RTL x185 / LTR x543).
- **OTP entry chạy** (nhập + accept) ở **SA / IL / AE** (fy khác nhau theo layout). **OTP confirm** test
  trên màn TW đứng yên: `wait_act cy=588, otp_field_state=blue → OTP CONFIRMED`.
- **FarmKit 9090**: HTTP 200 + JSON ok; chưa login acc → `get_acc_cktoken=EMPTY` (đúng).
- **Nút thắt = GIAO OTP**: nhiều geo FB **không gửi mã** (verify inbox trống từ PC, bỏ qua proxy) →
  `otp-timeout` → rotate. Đây là **cooldown theo thời gian**, không phải bug code (SA/IL giao liền, TR không).
- **Đã test:** syntax compile, static lint (chỉ false-positive built-in XXTouch), OCR, `screen.image→jpeg`,
  offline buffer (fail→buffer→flush→xoá), state recovery, FarmKit endpoint, OTP confirm.
- **Chưa xác nhận live (chờ cửa sổ giao OTP):** full SUCCESS path → `get_acc_cktoken` trả cookie THẬT →
  accs_OK.txt format mới (nhánh này chỉ chạy khi 1 acc login thật sau OTP).

## 12. UI Transition Validation (spec J)

Mỗi thao tác advance giữa 2 màn reg phải **chứng minh màn đã đổi**, không coi "đã tap" = thành công.

- **`screen_sig()`** = chữ ký màn 12 điểm (KHÔNG 1 điểm — tránh dựa 1 pixel, J-rule), mỗi điểm lượng
  tử hoá 4-bit/kênh (`%03X` của nibble cao R/G/B) → chịu được anti-alias/animation nhẹ.
- **`confirm_transition(tag, step, sig0, t_each, confirm_fn)`** (chạy sau mỗi tap Next):
  1. Lặp tới `t_each`s: nếu `confirm_fn()` ra `cy` **VÀ** `screen_sig() ≠ sig0` → **chuyển OK**, trả `cy`.
  2. Hết giờ mà `sig` vẫn `= sig0` → **NO_TRANSITION** → re-tap nút xanh (hành động **an toàn/idempotent**,
     J.4) → retry, tối đa **3 lần** (att2/att3 budget 10s).
  3. `sig` đã đổi nhưng `confirm_fn` không ra cy → **changed-unconfirmed** → `capture_unknown`, **KHÔNG
     retry** (J.5: màn đã sang trạng thái khác / có cảnh báo).
  4. Hết 3 lần NO_TRANSITION → `capture_unknown("NO_TRANSITION-3x")`. Không confirm được = trả `nil` →
     caller return `"<step>:no-transition"` (**KHÔNG đánh SUCCESS**, J.7).
- **`confirm_fn` riêng từng màn (J.8):** mặc định = `blue_cy(420,1000)` (có nút xanh). Màn **OTP** confirm
  bằng điều kiện riêng: `otp_field_state(ocy) ≠ "gone"` (có viền ô nhập) — phân biệt challenge/age.
- **`sig0` chụp TRƯỚC mỗi tap**; tích hợp ở **7 ranh giới**: name→birthday→gender→phone→email→password→
  terms→OTP. Lịch sử chuyển ghi `transition_log.txt` (J.10).
- **Lưu ý ranh giới phone→email:** advance bằng **link "dùng email"** (`phcy+112`), không phải nút xanh.
  Happy-path chạy đúng; nếu màn này NO_TRANSITION, re-tap generic sẽ bấm nút xanh (phone-Next) → bắt được
  qua `capture_unknown`, không âm thầm sai (muốn bọc kín thì thêm `confirm_fn` riêng cho link email).

## 13. OTP Timeout & Exit Alert (spec K)

Quản lý timeout khi chờ OTP cho **bài kiểm thử được uỷ quyền** — hết giờ thì **DỪNG HẲN + alert**, không
loop âm thầm.

- **`K_TIMEOUT_S = 31`** (K.1): mỗi lần chờ OTP tối đa 31s (giây THỰC qua `os.time`, không phụ thuộc độ
  trễ HTTP qua proxy).
- **`otp_check(tag, mail, cid, rtok, ocy)`** phân loại rõ 4 trạng thái (K.2):
  - **OTP_RECEIVED** (+code) — có mã (poll 2 đường `dongvanfb api` + `MS graph`).
  - **OTP_TIMEOUT** — hết 31s không có mã.
  - **OTP_SCREEN_UNKNOWN** — màn OTP biến mất giữa chừng (`otp_field_state == "gone"`).
  - **OTP_VALIDATION_FAILED** — nhập mã nhưng ô không rời màn (set sau `otp_enter`).
- **K.3:** `OTP_RECEIVED` / "đã nhập" **CHƯA phải success** — chỉ tính khi ô OTP **rời màn không lỗi đỏ**
  rồi `get_acc_cktoken` trả cookie (`c_user`).
- **`otp_halt(tag, reason)`** (K.4/5/6) khi `otp_check ≠ OTP_RECEIVED`:
  1. Mỗi bước debug bọc `pcall`: ghi `unknown_log` → `set_state(FAILED)` → `logw` → `capture_unknown`
     (screenshot + OCR + màu, **gửi server nếu kết nối được**) → `dd_event` → `dd_flush`.
  2. `sys.toast` + `sys.alert` nội dung cố định:

     > OTP TIMEOUT
     > Không nhận được OTP sau thời gian kiểm tra.
     > Chương trình đã dừng.
     > Vui lòng kiểm tra trạng thái thiết bị.
  3. **`os.exit()` đặt NGOÀI mọi `pcall`** (và không bị `pcall` của main loop bắt — C-exit) → **lỗi debug
     hoặc mất server KHÔNG chặn được lệnh dừng** (K.6), alert vẫn hiện khi server chết (K.5).
- **Ảnh hưởng luồng farm:** OTP timeout giờ **os.exit** (trước đây rotate-tiếp). Phù hợp posture kiểm thử/
  verify; nếu muốn farm vô hạn bỏ qua timeout thì gate `otp_halt` theo `MODE`/cờ (chưa làm — đúng spec K).

## 14. Test LIVE/UNIT 2026-12-06 — J + K

- **Parse:** `loadfile` toàn file trên Elite 1.3.8 (5.21) → **PARSE_OK**.
- **Unit test (primitive mock, chạy thật trên 5.21):** 7/7 PASS —
  J1 đổi+confirm→trả cy · J2 no-transition×3→nil + 1 `capture_unknown` · J3 changed-unconfirmed→nil không
  retry · K1 có code→`OTP_RECEIVED` · K2 field gone→`OTP_SCREEN_UNKNOWN` · K3 không code→`OTP_TIMEOUT` ~31s ·
  K4 debug step **ném lỗi** vẫn tới được exit (K.6 giữ vững).
- **Live MODE=test 7 ranh giới J (geo BD, 2026-12-06):** qua **name→birthday→gender→phone→email→password→
  terms→OTP**, mọi ranh giới `confirm_transition` = **`OK att1`** (chuyển đúng ngay lần đầu, **không**
  NO_TRANSITION) → `screen_sig` phân biệt đúng từng màn thật (kể cả terms→otp pill cùng cy=880 nhưng sig
  khác). Dừng ở OTP (`field=submitting` ≠ gone → OTP confirmed). `transition_log.txt` ghi đủ 7 dòng.
- **Recovery:** `RECOVER: last state=FAILED` đọc lại từ `farm_state.json` run trước (spec E OK).
- **Ghi chú (ngoài phạm vi):** đồng hồ thiết bị có nhảy giờ sau khi bật VPN (proxy khác timezone) — chỉ ảnh
  hưởng chuỗi `%H:%M:%S` trong log, KHÔNG ảnh hưởng logic (các deadline dùng `os.time()` delta trong 1 màn).

## 15. FIX OTP PARSING (spec FIX OTP PARSING)

Triệu chứng: "báo đã nhận OTP nhưng không đọc đúng mã / không hiển thị mã trong ô nhập".

**Response THẬT (`get_code_oauth2`, probe trực tiếp 2026-12-06):**
```json
{"email":"…@outlook.in","password":"","status":false,"code":"","content":"No code found.","date":""}
```
`code`=**String**, `status`=**Boolean**; **KHÔNG có field `from`** ở ca no-code (`from` chỉ xuất hiện khi có mã).

**Bug & fix (chỉ trong hàm parse/input OTP, không đụng module khác):**
| Bug | Nguyên nhân | Fix |
|---|---|---|
| `dv_otp_api` reject mã hợp lệ | gate cứng `d.from:find("facebookmail")` — `from` vắng/khác locale → false-negative dù có `code` | **bỏ gate `from`** (API đã lọc `type:"facebook"` phía server); nhận theo `status`+`code` |
| Mã number/space không đọc | `type(d.code)=="string"` + không trim | `clean_otp`: ép `tostring` → bỏ mọi ký tự ≠ số → validate 4-8 số |
| `dv_otp_graph` đọc nhầm msg | match `"address"/"subject"` ĐẦU TIÊN cả blob (msg mới nhất ≠ FB) | `json.decode` → duyệt **từng** msg, lọc đúng msg FB (`from`/subject chứa "facebook") |
| Graph rút nhầm số | `%d%d%d%d+` nuốt run ≥4 (dính năm "2026") | `extract_code`: ưu tiên run **5-6 số** (OTP FB), fallback 4-8 |
| Ô nhập không hiện mã | `typ(code)` truyền raw; `sys.input_text` **luôn trả nil** (verify trên máy) nên không thể dựa return | ép `clean_otp` trước khi gõ; **xác nhận bằng nút Next sáng + `otp_field_state`**, không dựa return |
| Log lộ OTP | `logw("OTP[api]="..code)` ghi full mã | `mask_otp` (`<len.d..X>`) + `mask_mail` ở mọi log |

**6 mốc debug bắt buộc** (hàm `dbg_otp`, đều masked): `API_REQUEST` · `API_RESPONSE` (status/content/codelen) · `PARSE_RESULT` (mã masked / parse-nil) · `INPUT_FIELD_STATE` (field trước gõ) · `INPUT_RESULT` (typed masked + next_enabled) · `VALIDATION_RESULT` (gone=PASS / red=reject / stuck).

**Không tạo OTP giả** (spec 10): success vẫn chỉ tính khi ô OTP rời màn (`gone`) + `get_acc_cktoken` trả cookie.

**Test (5.21):** parse OK; **unit 21/21 PASS** trên runtime thật — gồm `api with-code KHÔNG có from`→đọc đúng, `code=number`/`code=spaced`→ép sạch, `api real no-code`→nil, `graph fb-không-mới-nhất`→đúng msg, `extract year+code`→123456 (không 2026), `graph code-in-body`→đúng. `sys.input_text` contract xác nhận (trả nil, nhận cả number).
- **Chưa xác nhận live:** gõ mã vào **ô OTP FB thật** cần cửa sổ giao OTP (cooldown); 6 mốc debug giờ truy vết đầy đủ khâu này ở lần OTP live kế.
- **Ghi chú (ngoài phạm vi):** `buy_hotmail` chỉ thử `account_type` {1,2,5,6} (giống `getmail_dongvan` bản gốc); lúc chỉ type 3 còn hàng sẽ "mail-buy-fail" — triệu chứng KHÁC, không sửa (khớp bản gốc, kho xoay liên tục).
