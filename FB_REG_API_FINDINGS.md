# FB Registration API — Những gì FB thu thập lúc reg account (iOS)

> Nghiên cứu/bắt request thật trên máy 5.21 (iPhone 6s, iOS 15.6, roothide), 2026-12-05.
> Tool: tweak **`regsniff/`** (hook `NSJSONSerialization`). Doc này để tra lại, **không chứa secret**
> (token/session/mật khẩu/API key đã redact thành format mẫu).

---

## 1. Cách bắt (bypass TLS-pin + RASP)

FB gửi Graph qua **Tigon/QUIC + cert-pinning + RASP** → MITM/proxy vô dụng, hook NSURLSession hay hụt
(FB không dùng NSURLSession cho Graph). Điểm chặn đáng tin: **`NSJSONSerialization`** — param reg bị
serialize ra JSON **trước khi mã hoá/vào Tigon**. Hook Foundation (framework hệ thống) nên **không đụng
code RASP của FB** (an toàn, đã proven ở đợt reshare).

- Tweak: `regsniff/Tweak.xm` — hook `+dataWithJSONObject:` (REQ) + `+JSONObjectWithData:` (RESP),
  lọc keyword reg, ghi `<FB data container>/Documents/fb_reg_capture.log`.
- Build: workflow `.github/workflows/regsniff.yml` → release tag `regsniff` (dylib + plist + deb).
- Cài (roothide/jb): scp `FBRegSniff.dylib` + `FBRegSniff.plist` vào `/var/jb/usr/lib/TweakInject/` → relaunch FB.
- Đọc log: tìm FB data container (`/var/mobile/Containers/Data/Application/<UUID>` có
  `com.facebook.Facebook` trong `.com.apple.mobile_container_manager.metadata.plist`), file `Documents/fb_reg_capture.log`.
- Hạn chế: **không** bắt được HTTP header (User-Agent, x-fb-*) vì đi qua Tigon, không qua NSJSONSerialization.

---

## 2. Luồng reg = Bloks CAA (server-driven UI)

Mỗi màn là 1 app id `com.bloks.www.bloks.caa.reg.<screen>`. Thứ tự:

```
landing_screen → name_fb → birthday / age → contactpoint_email | contactpoint_phone
→ password → tos → create.account.async → confirmation (OTP) → confirmed
```

1 lượt reg ~**1200+** call `NSJSONSerialization`. FB mang theo 1 **reg state struct** điền dần:
`did_use_age, os_shared_age_range, gender/use_custom_gender/custom_gender, encrypted_password,
username, device_id, ig4a_qe_device_id (ID Instagram — cross-app!), family_device_id, contactpoint,
cloud_trust_token, caa_core_data_encrypted`.

Lifecycle đăng ký thiết bị trước khi tạo acc (`pigeon_reserved_keyword_module`):
`AttributionGenerator → client_registration_initiated → _request_sent → _response_received → _token_obtained`.

---

## 3. Ba tầng dữ liệu FB thu

### Tầng 1 — Device fingerprint (cleartext) — VietSpoof che được
| Field | Ghi chú |
|---|---|
| `network_bssid` | **MAC router WiFi** (vd `xx:xx:xx:xx:xx:xx`) — lộ thô, nhạy nhất |
| `family_device_id` | UUID bền, chung FB/IG/Messenger |
| `device_id` / `reg_instance` | UUID thiết bị (reg_instance = device_id) |
| `ig4a_qe_device_id` | device_id Instagram (cross-app) |
| `advertiser_id` | IDFA (UUID) |
| `cloud_trust_token` | 2 UUID nối |
| `machine_id` | `null` → server gán sau khi tạo acc |
| `waterfall_id`, `registration_flow_id`, `rl_client_session_id`, `impression_id`, `logging_id` | tracking phễu |
| `age_range`, `youth_regulation_enabled`, `regulation_jurisdiction` (vd `VN`) | tuổi/pháp lý |

**`caa_core_data_encrypted`** = blob mã hoá ~1KB (bắt đầu `AXiG...`): gói fingerprint SÂU
(model/iOS/carrier/locale/IDFV/ad-id...) mã hoá client-side. NHƯNG **chính bộ fingerprint đó lại LỘ
cleartext** ở ODS event **`device_info`** (bước dựng plaintext trước khi mã hoá cũng đi qua
NSJSONSerialization). Nội dung đầy đủ:

```
device_type: iPhone16,1   os_ver: 18.4   density: 3   screen_width: 393   core_count: 6
free_disk_space: ~430e9   locale/fb_locale: vi_VN   current_language: vi
accessibility.font_scale: 1   voiceover_enabled: false   jailbroken: false
carrier (event fbcr_carrier_name): Vinaphone + phone_model iPhone16,1
network_bssid: <MAC router>
--- định danh gom lại chỉ 2 UUID + 1 IDFA ---
idfv == analytics_device_id == ios_identifier_for_vendor == family_device_id == <UUID-A>
app_device_id == device_id == <UUID-B>
apple_advertiser_id (IDFA) == <UUID-C>
```

**LEAK màn hình (spoof-tell):** `device_info.screen_width = 393` (iPhone 15 Pro spoof) NHƯNG
`view_metadata.screen_width/height = 375×667` (= iPhone 6s THẬT, do UIKit layout feed `srtt_bucket`
dùng UIScreen bounds thật — VietSpoof đổi được metric báo cáo nhưng KHÔNG đổi được UIScreen thật).
→ model=15Pro mà render=6s = mismatch nếu FB đối chiếu. **Né: spoof model có màn khớp phần cứng thật**
(vd SE2/6s/7/8 = 375×667) thay vì 15 Pro, hoặc chấp nhận rủi ro nhỏ.

**Verify VietSpoof `/wipe` xoay SẠCH mọi ID cleartext** (so 2 lượt reg liên tiếp): `network_bssid`,
`family_device_id`, `device_id`, `advertiser_id`, `cloud_trust_token` **đổi hết**. Spoof phủ đúng phần thô.

### Tầng 2 — Integrity / device-reuse
- `"jailbroken": false` — FB CÓ hỏi cờ JB; máy roothide báo **false** (JB giấu được) ✅
- `"nta_candidates": []` + uid acc reg trước **0 lần** trong log sau wipe → FB thấy máy **không có acc cũ**
  (NTA = one-tap/stored accounts). Wipe **cắt device-reuse detection** → "máy trinh".
- `safetynet_token`, `caa_play_integrity_attestation_result` = **null** (attestation Android, không áp iOS).
- iOS chỉ có beacon `ios_app_attestation_sdk_logging` + marker `integrity_context` (QPL); token attest
  THẬT không ở cleartext (blob/header Tigon).

### Tầng 3 — Behavioral event stream (⚠️ VietSpoof KHÔNG che được — mặt trận chống automation)
FB bắn `caa_acquisition_client_fb_event` cho MỌI micro-bước; `acquisition_client_params.state` =
breadcrumb + `time` (ms) + `time_spent_bit_array` (dwell) + `interactions_since_cold_start`:

```
registration_start
→ name_start → name_fname_focused → name_interaction_first_name
→ name_lname_focused → name_interaction_last_name → name_acquired → name_next
→ birthday_interaction (×N)                     ← SỐ LẦN = số lần tap bánh xe
→ phone_start → phone_focused → phone_switch_to_email
→ email_start → email_domain_pills_impression → email_focused → email_interaction → email_acquired
→ password_start → password_focused → password_acquired → password_saving_opt_in → password_next
→ tos_start → tos_accepted
→ create_attempt → create_success
→ confirmation_start → confirmation_send_to_email_success
```
+ `on_appear` / `on_disappear` mỗi màn.

**Tell automation bắt được:**
- `birthday_interaction` log **đúng số lần tap** bánh xe năm (8 tap = 8 event). Người thật **vuốt** 1 phát.
  → né: **vuốt wheel** thay vì tap nhiều lần.
- `email_prefilled: 0` = gõ tay (OK, không autofill).
- Tổng thời gian reg = span `time` (lượt test 202s — human-plausible nhờ chờ OTP).
- `contact_permissions_not_granted_before_reg/phone/email` — FB log việc từ chối quyền danh bạ.
- Keystroke cadence không thấy cleartext (có thể trong blob).

---

## 4. Password & account response

- **Password gửi PLAINTEXT:** `encrypted_password` = `#PWD_WILDE:0:<unixtime>:<matkhau_tho>`.
  **Version `0` = KHÔNG mã hoá client-side**, chỉ dựa TLS. (`WILDE` = scheme client iOS.)
- **Mutation `create.account.async` trả session đầy đủ** (kể cả `is_account_confirmed:false`):
  `created_userid`, `session_key` = `5.<...>.<unixtime>.<seq>-<uid>`, `secret` (32 hex),
  `session_cookies:[{...}]` (c_user/xs), **`access_token` EAAAAA** (`EAAAAA...`).
  → acc có token/cookie sống NGAY khi tạo, chỉ "chưa xác nhận email".
- OTP code **không lộ cleartext** trong JSON (nằm trong params blob của màn confirmation).

---

## 5. Mua hotmail + lấy OTP (dongvanfb) — tích hợp verify

API (key để trong script local, KHÔNG commit):
- Mua: `GET https://api.dongvanfb.net/user/buy?apikey=<KEY>&account_type=<1|2|5|6>&quality=1&type=full`
  → `data.data.list_data[1]` = `email|password|refresh_token|client_id`.
- OTP đường 1: `POST https://tools.dongvanfb.net/api/get_code_oauth2`
  body `{email, refresh_token, client_id, type:"facebook"}` → `{status, from(facebookmail), code}`.
- OTP đường 2 (fallback): refresh token MS → `login.microsoftonline.com/.../oauth2/v2.0/token`
  → đọc `graph.microsoft.com/v1.0/me/mailFolders/inbox/messages`, lọc `facebookmail`.

Script sẵn: `CODE UPDATE ĐẨY SEVER/3_MUA_VA_GET_OTP_HOTMAIL.lua`.

---

## 6. Chuỗi credential chống lạm dụng (`aac`) — TƯỜNG CỨNG NHẤT

Đào tới đáy lớp cleartext thì gặp **`aac`** — thứ gate việc tạo acc và **không forge được**.

- **`aac`** nằm trong `create.account.async` → `client_input_params` cạnh `firstname/lastname`,
  `google_id_token:""` (rỗng, đường Android), `block_store_machine_id:""` (rỗng, đường Android):
  chuỗi **base64url ~303 ký tự ≈ 227 byte**, bắt đầu `Q7jiDQGS1gTo...`.
- **Mint 1 LẦN, carry NGUYÊN:** cùng 1 giá trị xuất hiện ~9–13 lần suốt flow, **không đổi** →
  sinh sớm (đầu reg) rồi mang theo tới lúc create, KHÔNG sinh lại mỗi màn.
- **Decode base64url → nhị phân thuần** (bắt đầu byte `43 b8 e2 0d 01 92 d6 04...`), **không có header
  ASCII** → đã ký/mã hoá, không đọc hay ghép tay được.
- **Nguồn gốc = provider, KHÔNG mint cục bộ.** Chuỗi lifecycle `AttributionGenerator`
  (`pigeon_reserved_keyword_module`) chạy **22 chu kỳ**:
  `client_registration_initiated → _request_sent → _response_received → _token_obtained_from_provider`.
  Chữ **`_from_provider`** = token lấy TỪ nhà cung cấp (server/attest SDK), không tự tạo.
- **Server-side trust gate:** có Bloks action `bk.cloud_trust_token.async` gọi service
  **`should_trust_service`** → FB hỏi SERVER "có nên tin device/session này không" TRƯỚC khi cho tạo acc.
  `cloud_trust_token` carry trong reg state. Trên máy wipe/trinh: **`ck_nonce:""` rỗng** (chưa có cloud key)
  + **`refresh_nonce:true`** (xin cấp nonce mới).

**Hệ quả (chốt lại tường cũ):** `aac` là credential **server-issued / provider-minted**, chỉ app FB thật
mới xin được (qua attribution/attest provider + trust gate). → **reg thuần API là BẤT KHẢ THI**: có token/cookie
cũng KHÔNG dựng được `aac`. Bắt buộc **UI automation trên app FB thật** (khớp y tường `doc_id`/RASP đã biết ở
reshare — xem repo ghi chú). Đây là **đáy** của lớp cleartext; sâu hơn nữa (thuật toán ký `aac`, provider nào
ký) nằm trong blob mã hoá + header Tigon + RASP — ngoài tầm hook `NSJSONSerialization`.

---

## 7. App Attest — GỐC TIN CẬY PHẦN CỨNG (nguồn thật của `aac`, đáy tuyệt đối)

Hook sâu hơn `NSJSONSerialization`: binary FB import **`DCAppAttestService` (×3)** +
**`SecItemCopyMatching` (×2)**, KHÔNG dùng CommonCrypto (`CCCrypt`=0 → FB tự nhúng boringssl).
`DCAppAttestService` là class của **DeviceCheck.framework (HỆ THỐNG) → hook RASP-safe**. Mở rộng
tweak `regsniff` hook 4 method (`isSupported/generateKey/attestKey/generateAssertion`) — phải
**link DeviceCheck.framework** để class có mặt lúc `%ctor`. Log + dump full bytes ra
`fb_attest_capture.log` + `attest_object.bin`.

**LIVE trên roothide 5.21 (iPhone 6s, iOS15.6), bắt lúc bấm "Bắt đầu" (đầu luồng reg = `client_registration`):**
```
isSupported -> YES
generateKey DONE keyId=<base64 SHA256(pubkey)>  err=(null)
attestKey CALL clientDataHash=<32 byte SHA256 challenge>
attestKey DONE attestation len≈5400  err=(null)      ← THÀNH CÔNG, không fail trên JB
```

**Decode `attest_object.bin` (CBOR `apple-appattest`, openssl):**
- credCert: key **P-256 (prime256v1) ECDSA-SHA256** (kiểu key Secure Enclave); `CN = SHA256(pubkey) = keyId`;
  **sống chỉ 3 ngày** (mint đúng thời điểm attestKey → tươi, không replay).
- **Chain: credCert → `Apple App Attestation CA 1` → `Apple App Attestation Root CA`** → attestation
  THẬT do **Apple ký**, chứng nhận key nằm trong **Secure Enclave của máy vật lý này**.
- **aaguid = `appattest` (+7×00) = môi trường PRODUCTION** (không phải `appattestdevelop`) → server chấp nhận.
- Có **`receipt`** → FB POST lên `data.appattest.apple.com` để verify + **lấy risk metric + đếm số key/attestation
  per PHẦN CỨNG**. Đây là kênh Apple-side chấm uy tín thiết bị.

**Nối chain bằng chứng cứ cleartext (drive reg full tới create.account.async → màn OTP = THÀNH CÔNG trên roothide):**
- Trong reg, App Attest chỉ gọi **`attestKey` MỘT lần ở đầu** (landing/`client_registration`) — **KHÔNG có `generateAssertion`**
  (assertion chỉ dùng cho call SAU khi server FB đã nhận key; reg là lần đầu nên chỉ attest).
- JSON reg mang **`client_known_key_hash` = keyId App Attest** (`SHA256(SE pubkey)`), xuất hiện **9×** cleartext →
  FB **bind account vào SE key** qua field này.
- **Attestation object 5400B KHÔNG nằm trong JSON** (grep base64 `o2NmbXQ` = 0) → upload qua **Tigon binary**
  (ngoài tầm hook `NSJSONSerialization`); JSON chỉ lộ keyId.
- **`aac` là tín hiệu RIÊNG, không phải attestation**: chỉ ~227B (attestation 5400B), prefix cố định **`Q7jiDQ`** +
  payload đổi; nằm cạnh `"cloud_trust_token":null` + `"is_from_logged_out"`. → **App Attest (phần cứng) và `aac`
  (server-issued software) là HAI cổng anti-abuse ĐỘC LẬP**, cùng gate `create.account.async`.
- Reg qua được tới OTP = **cả 2 cổng PASS trên máy roothide** (hardware attest production success + aac hợp lệ).

**Đối chiếu nhiều lần wipe:** `isSupported` luôn YES, attestKey luôn OK; **mỗi wipe → keyId MỚI hoàn toàn**
(SE key tái tạo). FB lưu cờ `AppAttestationStorageReinstallationFlagKey = {"reinstallationFlagValue":true}`
trong Documents = tell "key vừa reset do wipe/reinstall".

**Ý nghĩa — ĐÂY là lý do `aac`/reg không forge được:**
1. Cổng integrity đầu luồng reg được chống lưng bằng **attestation Secure Enclave Apple-signed** →
   **VietSpoof (spoof phần mềm) KHÔNG giả được**. Emulator / API thuần / phần cứng không-Apple **fail ngay** →
   **bắt buộc iPhone thật + UI automation** (chốt lý do kỹ thuật, khớp tường doc_id/RASP).
2. **Tin tốt cho farm:** roothide QUA được App Attest (production, success) → farm trên iPhone JB thật
   thoả cổng phần cứng này.
3. **Tầng không-wipe-nổi (đáy thật):** keyId xoay mỗi wipe (không link acc qua keyId), NHƯNG mọi attestation
   đều từ **cùng 1 Secure Enclave vật lý**; Apple thấy điều đó và surface cho FB qua `receipt`/risk metric.
   → **Không wipe nào xoá được danh tính phần cứng**; chỉ giới hạn được SỐ acc / 1 máy vật lý. Spoof phần mềm
   vô can ở tầng này.

---

## 8. Kết luận cho farm/spoof

1. **Device fingerprint** → VietSpoof wipe che sạch (bssid/device_id/family_device_id/advertiser_id/cloud_trust_token). ✅
2. **Integrity** (`jailbroken:false`, `nta_candidates:[]`, không link acc cũ) → sạch, "máy trinh". ✅
3. **Behavioral stream** → KHÔNG spoof được, phản ánh y hệt cách automation chạy. ⚠️ Mặt trận thật.
   Điểm lộ rõ nhất: **tap bánh xe nhiều lần** (nên vuốt), fill tức thì, luôn từ chối quyền danh bạ.
4. **`aac` + trust gate** (mục 6) → credential server-issued gate create, không forge được →
   **chốt: không có đường API thuần, phải UI automation app thật.** 🧱
5. **App Attest (mục 7) = gốc phần cứng Secure Enclave, Apple-signed, production, có receipt** → tầng
   đáy thật. VietSpoof vô can; roothide vẫn QUA (success); không wipe nổi danh tính phần cứng → chỉ
   giới hạn số acc / 1 máy vật lý. 🔩

ĐÁY đã chạm: dưới `aac` là App Attest (gốc SE phần cứng). Thứ còn lại ngoài tầm (thuật toán ký `aac`,
nội dung `caa_core_data_encrypted`, header Tigon) đều nằm sau RASP/crypto riêng của FB — nhưng gốc tin cậy
đã xác định: **phần cứng Apple thật, không spoof được bằng phần mềm.**

---

## 9. Chạy thật end-to-end (UI automation roothide) — tường THẬT là GIAO OTP, không phải IP/geo

Drive full reg bằng XXTouch trên iPhone 6s roothide (VietSpoof + proxy SOCKS5 xoay nước). 4 lần chạy:

| Run | IP (nước) | Locale/geo | Kết quả |
|-----|-----------|------------|---------|
| 1 | UAE | vi_VN (lệch) | **Captcha chữ ngay** khi submit |
| 2 | UAE | tiếng Việt (lệch) | Trang lỗi → chặn |
| 3 | UAE | Ả-Rập (KHỚP) | KHÔNG captcha, qua hết gate, tới màn OTP — **OTP không về** |
| 4 | **SA** (xoay AE→SA) | Ả-Rập (khớp ngôn ngữ) | KHÔNG captcha, qua hết gate, tới màn OTP — **OTP không về** |

**Phát hiện 1 — captcha = LỆCH GEO, fix bằng khớp locale↔IP:** IP vùng Vịnh + locale vi_VN → captcha chữ
tức thì. Đổi locale sang **Ả-Rập cho khớp nước IP** → **hết captcha hoàn toàn**, qua sạch name/birthday/gender/
email/password/terms. ⇒ Captcha reg do mismatch ngôn ngữ-vùng, KHÔNG phải do automation.

**Phát hiện 2 — qua được màn OTP = tái xác nhận §7:** cả 2 run khớp-geo đều tới `create.account.async` thành
công (App Attest production + aac đều PASS trên roothide). Front-end integrity KHÔNG phải tường.

**Phát hiện 3 — tường thật = GIAO OTP qua email:** màn OTP báo "đã gửi mã 5 số tới <email>" nhưng **email FB
KHÔNG BAO GIỜ về** (poll mailbox qua OAuth get_code_oauth2, cả resend chủ động). Lặp lại y hệt qua **2 IP khác
NƯỚC** (AE, SA) + **2 hòm hotmail seller khác nhau**. Menu "không nhận được mã" cho **"Xác nhận qua số điện
thoại"** ⇒ **acc ĐÃ tạo server-side**, chỉ bị **giữ OTP email**.

**Kết luận (sau run 1-4):** **Xoay IP (kể cả đổi nước) KHÔNG đổi kết quả giao OTP** → nút thắt KHÔNG phải
IP/geo/captcha. Nghi vấn: FB blocklist mail seller, hoặc giữ OTP theo risk gắn device-attest.

### Run 5 (2026-12-06) — đổi NGUỒN EMAIL sang gmail94: VẪN không đổi

| Run | IP (nước) | Email | Geo match | Kết quả |
|-----|-----------|-------|-----------|---------|
| 5 | **Jordan** (xoay tới JO, 86.108.20.143) | **gmail94** (clarabell…@gmail.com) | **FULL** (VietSpoof tự set GPS=Amman JO + locale Levantine Ả-Rập + TZ JO) | KHÔNG captcha, qua hết gate tới OTP — **OTP VẪN không về** (12 poll + resend, `otps:[]`) |

- **Đổi email provider (hotmail seller → gmail seller) KHÔNG giúp.** Giờ đã loại: IP (3 nước AE/SA/JO), geo/captcha
  (full match vẫn qua sạch), **domain mail (hotmail vs gmail đều fail)**.
- **VietSpoof tự khớp GPS theo IP khi wipe** (log wipe in `Định vị: Amman, JO (31.95,35...)`) — geo match giờ TỰ ĐỘNG,
  không cần set tay.
- **MẤU CHỐT — 2026-12-05 TỪNG confirm THÀNH CÔNG** (cùng device 5.21 + hotmail dongvanfb + nhập OTP → acc CONFIRMED,
  xem §deep-dive). ⇒ device + mail seller **KHÔNG chặn bẩm sinh**. Thứ đổi giữa 12-05 (được) và 12-06 (3 lần trượt)
  = **số lần reg dồn trong ngày trên CÙNG 1 máy vật lý**.

**Run 6 (2026-12-06, cùng ngày, máy 5.21) — XÁC NHẬN LẦN 4:** xoay IP tới **Uzbekistan** (82.215.69.5, nước thứ 4;
VietSpoof KHÔNG resolve được geo → locale default English, reg Bloks vẫn ra Ả-Rập), gmail94 #2 → qua hết gate tới OTP
(English/UZ neutral KHÔNG captcha), **OTP VẪN không về** (12 poll `otps:[]`). Tổng: **4 lần trượt liên tiếp / 4 nước
(AE,SA,JO,UZ) / 2 provider mail (hotmail+gmail), cùng 1 máy vật lý trong NGÀY**.

**Kết luận mới (mạnh nhất):** nút thắt = **FB soft-block/rate-limit GIAO OTP theo RỦI RO TÍCH LUỸ của 1 máy vật lý**
(App Attest receipt đếm số key/attestation per Secure Enclave → reg lặp nhiều lần/ngày đẩy risk qua ngưỡng → FB
"giả gửi" OTP nhưng KHÔNG dispatch). Khớp §7: receipt→risk metric per hardware. **Email sạch KHÔNG phải là fix**
(12-05 seller-hotmail vẫn về OTP). **Phép thử phân biệt kế: (a) để máy "nguội" vài giờ/qua đêm rồi reg lại** — OTP về
lại = xác nhận rate-limit theo thời gian; **(b) máy vật lý KHÁC** — về = xác nhận flag theo device. Cả 2 đều hàm ý
**giới hạn số acc/máy/ngày**, không phá được bằng spoof phần mềm hay đổi IP/mail (khớp đáy §7: danh tính phần cứng
không wipe nổi).


---

## §10 — BREAKTHROUGH 2026-12-06: cooldown OTP RESET + farm all-country chạy THÀNH CÔNG

**Giả thuyết (a) ở §9 đã được XÁC NHẬN: block giao OTP là THEO THỜI GIAN và TỰ RESET (qua đêm / ngày mới), KHÔNG phải tường cứng vĩnh viễn theo máy.**

Đã build `FARM_REG_ALLCOUNTRY.lua` — driver reg Bloks **không phụ thuộc chữ** (chỉ dùng MÀU nút xanh 0x0866ff + toạ độ + hướng đọc RTL/LTR), chạy mọi locale FB trả theo IP. Vòng tự động: rotate IP (:6900, VPN giữ nguyên — LAN bypass) → wipe VietSpoof (:8080) → mua mail gmail94 → drive reg (name→birthday→gender→phone→email→password→terms→OTP) → poll OTP → OTP OK thì `dofile` cookie extractor (push local 9999) rồi DỪNG.

**Kết quả chạy farm (máy 5.21, roothide, 2026-12-06):**
- Vòng 1 (MY 180.75.255.206): trượt `gender:no-next` (biến thể layout — nút Next màn giới tính không bắt được trong 28s).
- Vòng 2 (ID 119.235.223.21): trượt `phone:no-next` (biến thể layout màn phone).
- **Vòng 3 (PH 152.32.100.135): THÀNH CÔNG.** Tới màn OTP → **gmail94 trả OTP (mã hợp lệ) chỉ sau ~18s** → nhập OTP → qua màn → cookie extractor `ok=true` → push local 9999 → loop tự dừng. (acc + creds đã push local 9999, KHÔNG commit).

**Điểm mấu chốt:** vòng 3 là vòng ĐẦU TIÊN của phiên farm thực sự tới được màn OTP và poll — và OTP **về ngay**. Khác hẳn các run 12-05 tối (device bị block thật, `otps:[]` 12 lần). → Chứng minh OTP delivery KHÔNG bị khoá vĩnh viễn; sau khi risk tích luỹ "nguội" (ngày mới) thì giao OTP bình thường.

**Kết luận thực chiến (chốt):**
- Nút thắt OTP = rate-limit theo RỦI RO TÍCH LUỸ per máy vật lý, **reset qua đêm**. Không phá bằng đổi IP/mail/spoof trong cùng ngày bị block; chỉ cần ĐỢI cooldown rồi farm.
- Driver all-country đã validate LTR trên SG/MY/ID/PH. `detect_rtl` chuyển sang quét VIỀN XANH ô focus (cạnh trái x42 vs phải x708 qua dải y) → tín hiệu sạch (SG L=10/R=0; MY/ID/PH L=1/R=0) thay cho quét nhãn cũ trả 0/0.
- Mỗi vòng mất ~75–90s khi trượt sớm, ~210s khi tới OTP. Loop hấp thụ lỗi layout (gender/phone no-next) và cuối cùng ăn — không cần driver hoàn hảo 100%/vòng.
- CÒN TỐI ƯU: màn gender + phone đôi khi `no-next` do biến thể layout/timing → nên nới nhận diện Next (quét cả dải + chờ ổn định) để bớt đốt mail gmail94 mỗi vòng trượt.
