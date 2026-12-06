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
