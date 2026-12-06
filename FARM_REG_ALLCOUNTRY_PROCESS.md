# FARM_REG_ALLCOUNTRY — Quy trình farm reg FB all-country (roothide)

> Driver reg FB **không phụ thuộc chữ** (dùng MÀU nút xanh + toạ độ + hướng đọc RTL/LTR),
> chạy mọi locale FB trả theo IP. Dựa trên kết luận §10 của [`FB_REG_API_FINDINGS.md`](FB_REG_API_FINDINGS.md):
> block giao OTP là **rate-limit theo thời gian, tự reset qua đêm** — không phá bằng đổi IP/mail
> trong ngày, chỉ cần đợi cooldown rồi farm.
>
> File: `lua/FARM_REG_ALLCOUNTRY.lua`. Func gốc lấy từ `main_2.lua` (device). Canonical lua khác ở
> repo `FBGraphQLLog`; bản đây kèm toolkit để tra quy trình.

---

## 1. Quy trình 1 vòng (per-geo)

```
ChangerProxy (:6900 rotate proxy phone)          -- lấy port ở SettingProxy_Clonesnew.txt
  -> BẬT VPN (Shadowrocket toggle 632,207 + verify exit IP == proxy exitIp)
  -> WIPE (VietSpoof :8080, VPN ON nên đọc IP proxy -> giao diện đổi ĐÚNG nước)
  -> drive reg (name -> birthday -> gender -> phone -> email -> password -> terms -> OTP)
  -> TỚI MÀN MAIL mới mua HOTMAIL (dongvanfb) -> nhập -> password -> terms -> OTP
  -> poll OTP (2 đường: api dongvanfb + MS Graph) -> nhập OTP
  -> OTP OK: dofile Xuat_cookie_token_clip (push local 9999) + ghi acc
```

**Mỗi màn mới → upload 1 ảnh + event lên AI Device Debug (`:8000`)** để calibrate layout về sau
(`dd_event` + `dd_shot`). Đây là cách bắt mọi biến thể UI của từng geo.

## 2. Vòng lặp farm (nhiều geo)

- **Ở LÌ 1 GEO** tới khi xong: mỗi attempt `wipe` lại + reg trên **cùng proxy** (cùng nước).
- Chỉ **ChangerProxy sang geo khác** khi geo **trượt `MAX_FAIL` lần liên tiếp** (mặc định 3)
  **HOẶC** vừa reg OK (mỗi acc 1 IP mới).
- Reg OK → **push 9999 rồi FARM TIẾP** (vô hạn, nhiều acc nhiều geo).
- Lý do "ở lì geo rồi mới rotate": bắt hết biến thể UI của 1 geo (gửi debug) trước khi đổi, đỡ tốn
  rotate + đỡ đốt mail cho lỗi layout sớm.

## 3. Mail = HOTMAIL (dongvanfb), mua TẠI màn mail

- `buy_hotmail()` gọi `api.dongvanfb.net/user/buy` (account_type xoay 1/2/5/6) →
  `email|password|refresh_token|client_id`.
- **Chỉ mua khi đã TỚI màn email** (không mua trước) → reg trượt sớm (name/birthday/gender/phone
  no-next) **không đốt mail**.
- OTP: `poll_otp_hotmail` thử 2 đường mỗi vòng — (1) `tools.dongvanfb.net/api/get_code_oauth2`
  type=facebook; (2) refresh token MS → Graph `inbox/messages`, lọc `facebookmail`.

## 4. Func gốc dùng từ `main_2.lua`

| Func | Dùng cho |
|------|----------|
| `waitcolorText(x,y,c,..., cont, val, "label")` | chờ 1 trong N điểm màu; trả `x,y` | **`0` khi hết giờ** (so `~= 0`) |
| `colorgiong({x,y,c},...)` / `colorkhac(...)` | checkpoint màu (mọi điểm GIỐNG / mọi điểm KHÁC) |
| `findTextAndClick(texts, x1,y1,x2,y2)` / `(texts,{region},opts)` | tap theo text (string/table nhiều biến thể) |
| `Check_findTextAndClick(texts, {region})` | chỉ xác nhận, không tap |
| `nhan(x,y)` (global) | tap người-thật (override `touch.tap`) |
| `sleep`, `atrim`, `DocFile`, `GhiFile` | hạ tầng |

Riêng **`blue_cy`** (quét pill xanh 2 cột lệch tâm 180 & 570 để khỏi bị chữ trắng cắt dải) và
**`dd_*`** (debug upload) là của driver — ngôn-ngữ-độc-lập, không có trong main_2.

**RTL/LTR:** `detect_rtl(field_y)` quét viền xanh ô focus — LTR viền trái x≈42, RTL viền phải x≈708.

## 5. Config (đầu file)

| Biến | Mặc định | Ý nghĩa |
|------|----------|---------|
| `MODE` | `"farm"` | `"farm"` vô hạn \| `"test"` dừng ở OTP (không poll/push) |
| `MAX_FAIL` | `3` | geo trượt liên tiếp mấy lần thì rotate sang geo khác |
| `DD_ID` | `49` | device id trên AI Device Debug (49 = máy 5.21 TEST) |

## 6. Deploy / chạy (XXTouch Elite HTTP API, port 46952)

- **Root của HTTP file API = `/var/mobile/Media/1ferver/`** → ghi file reg phải dùng path tương đối
  `lua/scripts/FARM_REG_ALLCOUNTRY.lua`.
- Ghi: `POST /write_file` JSON `{"filename":"lua/scripts/FARM_REG_ALLCOUNTRY.lua","data":"<base64>"}`.
- Chạy: `POST /spawn` body raw lua `dofile("/var/mobile/Media/1ferver/lua/scripts/FARM_REG_ALLCOUNTRY.lua")`.
- **GOTCHA Git Bash:** gửi `dofile("/var/mobile/...")` **inline** bị MSYS đổi path thành
  `C:/Program Files/Git/var/...` → "cannot open". Phải để lệnh trong **FILE** rồi `--data-binary @file`.
- Theo dõi: log `lua/scripts/farm_allcountry.log`, status `..._status.txt`, acc `accs_allcountry.txt`;
  ảnh/event ở `:8000` (`GET /api/device-debug/events?deviceId=49`).

## 7. Test LIVE 2026-12-06 (máy 5.21, roothide iPhone 6s)

- Vòng đầu rotate tới **IN (India) 223.130.28.179**, VPN verify OK, wipe → spoof `iPhone SE 2 • iOS 18.2.1`.
- Qua **sạch mọi màn**: intro → name (LTR) → birthday → gender → phone → email → **mua hotmail
  `makhi2015121996@...`** → password → terms → **OTP** (màn "Enter the confirmation code" hiện đúng
  email) → dừng (MODE=test). 11/11 màn upload debug + ảnh.
- **Calibrate cần soi:** `terms` và `otp` cùng log `cy=928` do bắt lúc màn đang trượt (nút Next thật
  ở y≈586). Farm mode khâu nhập OTP tự rescan `wait_act(8)` nên vẫn tap đúng — nhưng nên siết nhận
  diện OTP (chờ ổn định / loại pill vùng terms). `detect_rtl` trên India trả `L0/R0` (tín hiệu yếu,
  default LTR đúng) → nên bổ sung fallback khi 0/0.
