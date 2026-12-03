# FB Farm Toolkit — kiến trúc (token provider jb+nojb + lớp gọi API FB)

> Mục tiêu: cung cấp `cookie|token` cho lua farm trên cả jb + nojb, và **1 lớp lua** (`lua/fb_api_interact.lua`) gọi mọi API FB.
>
> **Provider HỢP NHẤT khuyên dùng = FBFarmKit** (`farmkit/`, app build mới): serve **`127.0.0.1:9090` JSON** + gọi API FB native + UI test tay (xem §6b). Chạy trên cả nojb (.tipa) lẫn jb (.deb). **Port 9090 RIÊNG** → không đụng 46980 của deb cũ (có thể cùng máy).
>
> **2 provider cũ GIỮ NGUYÊN GỐC (không đụng):** deb `FBTokenExport` (jb, `fbexport/Tweak.xm`) serve **text `cookie|token` @46980**; tipa `FBTokenReader` (nojb, `tipareader/main.m`) serve **JSON @46981**. Lua `_tok_from_payload` nuốt được **cả text lẫn JSON** trên cả 2 port nên mọi provider đều dùng được.

## 1. Tổng quan 3 mảnh

| Mảnh | Nền | File | Vai trò |
|------|-----|------|---------|
| **FBFarmKit** (app mới) ⭐ | nojb (.tipa) + jb (.deb) | `farmkit/` | **KHUYÊN DÙNG.** App RIÊNG: token + gọi API FB native + **UI test tay** + serve **9090 JSON** + keepalive. Xem §6b |
| **FBTokenExport** (deb, cũ) | jb (roothide) | `fbexport/Tweak.xm` | Inject `com.facebook.Facebook`, serve **text `cookie|token` @46980** (nguyên gốc, không đụng) |
| **FBTokenReader** (tipa, cũ) | nojb (TrollStore) | `tipareader/main.m` | App standalone, serve **JSON @46981** + keepalive (nguyên gốc, không đụng) |
| **fb_api_interact** (lua) | cả 2 | `lua/fb_api_interact.lua` | Lấy token từ HTTP localhost → gọi Graph REST API (comment/like/react/follow/share/post/delete/join-group...) |

**Luật quan trọng:** FBFarmKit nằm **port RIÊNG 9090** → trên jb có thể chạy chung máy với deb cũ (46980) mà không đụng port. Lua thử lần lượt 9090 → 46980 → 46981 nên gặp provider nào cũng ăn.

## 2. Hợp đồng API (CONTRACT) — lua nuốt mọi provider

- **Lua thử lần lượt** `http://127.0.0.1:9090/` → `:46980/` → `:46981/` (GET; body drain, bỏ qua).
- **FBFarmKit / FBTokenReader** trả `HTTP 200` JSON:
  ```json
  {"cookie":"c_user=..;xs=..;fr=..;datr=..;sb=..","token":"EAAAAA...","all_cookie_token":"<cookie>|<token>"}
  ```
- **FBTokenExport (deb cũ)** trả text thuần `cookie|token` (HTTP 200) / `503` khi chưa đủ.
- `_tok_from_payload` **parse được cả 2**: text (phần sau `|`) và JSON (`all_cookie_token` / `"token":"EAA"`), token phải `^EAA` ≥30. Chưa login → field rỗng/503 → lua coi như không có token.
- **Token** = EAAAAA... (app id Facebook-iOS 6628568379), khớp đúng `c_user` đang login (chống token cũ).

> Đổi contract (thêm field, đổi port) → provider khuyên dùng là FBFarmKit: sửa `farmkit/main.m` (`buildJSON`/`serverLoop`/`kPort`) + `lua/fb_api_interact.lua` (`TOKEN_URLS`/`_tok_from_payload`). **Không sửa** `fbexport/Tweak.xm` và `tipareader/main.m` (để nguyên gốc).

## 3. Cơ chế từng nền

### FBFarmKit ⭐ — `farmkit/main.m` (provider khuyên dùng, cả 2 nền)
- `didFinishLaunchingWithOptions` → `startKeepAlive()` + `serverLoop()` bind `127.0.0.1:9090`, trả **JSON**.
- `getCookieToken()` đọc container FB (binarycookies + keychain/file) — xem §6b. Kèm gọi API FB native + UI test tay.

### jb (cũ, nguyên gốc) — `fbexport/Tweak.xm` (deb FBTokenExport)
- `%ctor` → `serverLoop()` bind `127.0.0.1:46980`, trả **text `cookie|token`** (503 khi chưa đủ).
- Mỗi kết nối: `buildPayload()` → `collectCookies()` (NSHTTPCookieStorage) + `tokenForUID()` (quét keychain app, khớp uid) + set clipboard + toast.
- Sống cùng tiến trình FB → **chỉ serve khi app FB đang chạy**.

### nojb (cũ, nguyên gốc) — `tipareader/main.m` (tipa FBTokenReader)
- App RIÊNG. `didFinishLaunchingWithOptions` → `startKeepAlive()` + `serverLoop()` bind **`46981`**, trả **JSON**.
- Đọc container FB (`MCMMetadataIdentifier=com.facebook.Facebook`): cookie `Cookies.binarycookies` + token keychain (`keychain-access-groups` giả `T84QZS65DQ.platformFamily`) → fallback file; token ngắn nhất cắt tới `ZDZD`.
- **Audio keepalive** → sống nền sau khi mở 1 lần. **Prep:** mở app 1 lần → chạy farm.

### lua — `lua/fb_api_interact.lua`
- `_fetch_token()` lặp `TOKEN_URLS = {9090, 46980, 46981}` → `_tok_from_payload` parse cả **JSON** (`all_cookie_token`/`"token"`) lẫn **text** `cookie|token`. Fallback: `pasteboard.read()` → `_G.getFBToken` (đọc file) → `M.set_token()` thủ công.
- Cache token trong 1 lần chạy, **chỉ refresh khi lỗi 190** (OAuthException) — không spam endpoint (không spam toast).
- UA app thật lấy từ VietSpoof (`127.0.0.1:8080`) để khớp device đang giả.

## 4. Ma trận API FB (REST, host `b-graph.facebook.com`, header `Authorization: OAuth <token>`)

| Hành động | Endpoint | Ghi chú |
|-----------|----------|---------|
| Comment | `POST /{obj}/comments` body `message=` | trả `{id}` |
| Reply | `POST /{comment_id}/comments` | |
| Like | `POST /{obj}/likes` | ăn cả group (composite `gid_pid`), bỏ qua reaction_type |
| **React** | `POST /{obj}/reactions` body `type=LIKE\|LOVE\|WOW\|HAHA\|SAD\|ANGRY` | thả ĐÚNG type trên bài non-group. CARE/THANKFUL/PRIDE/FIRE/HUNDRED → `#200` (chỉ GUI). Group (acc không là thành viên) → `#100` = quyền acc |
| Verify react | `GET /{obj}?fields=reactions.summary(true).limit(0)` → `summary.viewer_reaction` | |
| Gỡ like/react | `DELETE /{obj}/likes` | DELETE /reactions = Unsupported |
| Follow | `POST /{uid}/subscribers` | verify `GET /me/subscribedto`; target phải bật follow |
| **Vào nhóm** | `POST /{group_id}/members` body `member=<uid acc>` → `true` | LIVE 2026-12-03. group mở=vào luôn; group cần duyệt=gửi yêu cầu (vẫn trả `true`, `/me/groups` chưa hiện tới khi admin duyệt). `uid`=`M.uid()` (lấy từ `/me`). **`M.join_group` TỰ RESOLVE input** (id số / link web / link phone `m.facebook` / `/share/g/` / vanity / `fb://group`) → id số qua `M.resolve_group`: link share/vanity GET body (UA browser) bắt `fb://group/?id=<số>` (web + phone trả cùng trang ~5KB, test LIVE cả 6 dạng). Sai param (uid=/rỗng) → `#194 Requires param: member`. Legacy `groups.join` → `#2500` không tồn tại |
| Rời nhóm | `DELETE /{group_id}/members/{uid}` | đối xứng join |
| Share link | `POST /me/feed` body `link=` | |
| Post status | `POST /me/feed` body `message=` | |
| Xoá | `DELETE /{id}` | |
| Check comment ẩn/gỡ | `GET /v7.0/{cid}?fields=id,is_hidden,can_remove` | chỉ version v2.2..v7.x; `is_hidden:true`=ẩn, subcode 33=đã gỡ. KHÔNG có is_pending (cần admin token) |
| Avatar | `POST /me/photos?published=false` (multipart `source`) → `POST /me/picture` body `photo=<id>` | |
| View reel | *(không có REST)* mở thẳng `app.open_url("https://www.facebook.com/reel/<id>")` | universal link vào native player |

Chi tiết + log test LIVE: [`lua/REACTION_API_FINDINGS.md`](lua/REACTION_API_FINDINGS.md).

**KHÔNG set được qua REST:** reaction giàu (CARE/...) và group-post khi acc không là thành viên (lỗi quyền, không phải API). → cần GUI / join group.

## 5. Build & deploy (CI tự động)

- **deb** (jb): CI `.github/workflows/build.yml` — push đụng `fbexport/**` → Theos build `HoaQn.FBTokenExport.deb` + cập nhật repo Sileo (`Packages`/`Packages.gz`/`Release`) trên `main`. Version = `1.1.<số commit đụng fbexport>`. Cài qua nguồn Sileo `https://raw.githubusercontent.com/nguyenhoa2024/AddCookieFb_App/main/`.
- **tipa** (nojb, cũ): CI `.github/workflows/tipareader.yml` — push đụng `tipareader/**` → Theos + ldid ký entitlements → `FB_TokenReader.tipa` release ở tag `reader`. Version = `1.0.<run_number>` (TrollStore cần version cao hơn mới cài đè). Cài: tải `.tipa` → mở bằng TrollStore.
- **FBFarmKit** ⭐ (cả 2 nền): CI `.github/workflows/farmkit.yml` — push đụng `farmkit/**` → `FB_FarmKit.tipa` (nojb) + `FBFarmKit.deb` (jb best-effort) release ở tag `farmkit`. Version `1.0.<run_number>`.
- **lua**: deploy fleet qua `view.clonesnew.com`; roothide 5.248 qua `/write_file` API (port 46952, path tương đối `lua/scripts/...`). Bản canonical ở git `nguyenhoa2024/FBGraphQLLog`; bản trong `lua/` đây là bản kèm toolkit (giữ đồng bộ với FBGraphQLLog).

## 6. Cách FIX / tối ưu nhanh
> Mọi thay đổi provider làm ở **FBFarmKit** (`farmkit/main.m`). **KHÔNG sửa** `fbexport/Tweak.xm` + `tipareader/main.m` (giữ nguyên gốc theo yêu cầu).
- **Đổi port / field payload:** sửa `buildJSON`/`serverLoop`/`kPort` trong `farmkit/main.m` + `TOKEN_URLS`/`_tok_from_payload` trong lua.
- **Thêm API FB (lua):** chỉ sửa `lua/fb_api_interact.lua` — thêm hàm dùng `_call(method, path, params)`.
- **Thêm nút API (UI FBFarmKit):** thêm 1 `-(void)doX{ [self run:...]; }` + 1 nút trong `viewDidLoad` của `farmkit/main.m`.
- **Token die nhanh:** không phải lỗi endpoint — session FB bị giết do hành vi lạ; giãn nhịp, khớp IP/UA, re-login.
- **9090 không trả:** FBFarmKit chưa mở lần nào (keepalive chưa kích hoạt) → `app.run("com.hoaqn.fbfarmkit")` rồi chờ ~6s.

## 6b. FBFarmKit — app RIÊNG build mới (token + API FB native + UI test tay)

Thư mục `farmkit/` = app standalone **tách biệt**, KHÔNG đụng FBTokenExport (deb cũ) / FBTokenReader (tipa cũ). Gom 3 thứ trong 1:
1. **Trích cookie|token** thẳng từ container FB (copy logic đã test của FBTokenReader: `readCookies` binarycookies + `keychainToken` + `fileToken`).
2. **Gọi API FB native** (`fbCall(method,path,params)`) — host `b-graph.facebook.com`, header `Authorization: OAuth <token>` + UA app FB (HWMachine+iOS từ `uname`/UIDevice). Dùng `NSURLSession` + semaphore (đồng bộ trên background thread).
3. **UI test tay** (`VC`, đã làm đẹp): header + **status card** (token/cookie/port), nút **📋 Copy cookie|token** (clipboard) + **🔄 Lam moi**; ô Object ID/UID + ô Text/Link; hàng reaction `LIKE/LOVE/HAHA/WOW/SAD/ANGRY`; nút `Comment/Like/Unlike/Follow/Share/GET me/Join nhom`; nút **📖 API mẫu** (action sheet ~11 ví dụ, chọn là tự điền sẵn ô + in mô tả) + `GET custom`; `UITextView` (selectable, in request + `[HTTP code]` + response) + toast. Bấm nút → gọi API nền → hiện kết quả.
4. Vẫn **serve `127.0.0.1:9090`** (JSON) + **audio keepalive** → token provider cho lua farm (port RIÊNG 9090, không đụng 46980 của deb cũ).

- Bundle id `com.hoaqn.fbfarmkit`, display name **FB FarmKit**. Entitlements = `farmkit/FBFarmKit.entitlements` (keychain-access-groups giả `T84QZS65DQ.platformFamily`).
- **CI** `.github/workflows/farmkit.yml` (push `farmkit/**`): Theos build → ldid ký → **`FB_FarmKit.tipa`** (nojb, bắt buộc) + **`FBFarmKit.deb`** (jb, best-effort, cài `/var/jb/Applications`) → release tag **`farmkit`**. Version `1.0.<run_number>`.
- **Thêm API test nút mới:** chỉ thêm 1 `- (void)doX{ [self run:...]; }` + 1 nút trong `viewDidLoad` của `farmkit/main.m`. Thêm field payload: sửa `fbCall`/`urlenc`.
- **Giới hạn:** reaction giàu + group-post vẫn chặn ở quyền acc (như lua). UA chưa lấy từ VietSpoof (hardcode FBAV 588) — muốn khớp tuyệt đối thì bổ sung GET `127.0.0.1:8080`.

## 7. Giới hạn đã biết
- nojb không cài được LaunchDaemon (SSV) → không auto-boot; chỉ audio keepalive (phải mở tay 1 lần sau reboot).
- Reaction giàu + group-post: chặn ở quyền acc, REST không lách được.
- View/watch reel: không có edge REST ghi view → phải mở player thật.
