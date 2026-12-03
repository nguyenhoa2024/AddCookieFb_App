# FB Farm Toolkit — kiến trúc (token provider jb+nojb + lớp gọi API FB)

> Mục tiêu: **1 deb (jb) + 1 tipa (nojb)** cùng xuất `cookie|token` **đồng bộ 1 port + 1 format JSON**, và **1 lớp lua** (`lua/fb_api_interact.lua`) gọi mọi API FB để farm. Thiết kế để **sau dễ FIX / tối ưu**: đổi 1 chỗ ăn cả 2 nền.

## 1. Tổng quan 3 mảnh

| Mảnh | Nền | File | Vai trò |
|------|-----|------|---------|
| **FBTokenExport** (deb) | jb (roothide) | `fbexport/Tweak.xm` | Inject vào `com.facebook.Facebook`, serve token qua HTTP localhost |
| **FBTokenReader** (tipa) | nojb (TrollStore) | `tipareader/main.m` | App standalone, đọc cookie+token từ file/keychain container FB, serve HTTP localhost (+ audio keepalive) |
| **fb_api_interact** (lua) | cả 2 | `lua/fb_api_interact.lua` | Lấy token từ HTTP localhost → gọi Graph REST API (comment/like/react/follow/share/post/delete...) |

**Luật quan trọng:** 1 máy chỉ là jb **hoặc** nojb → deb và tipa **không bao giờ cùng chạy 1 máy** → dùng **chung port 46980** an toàn, lua chỉ cần 1 URL.

## 2. Hợp đồng API (CONTRACT) — chỗ "đồng bộ, dễ fix"

- **Endpoint:** `http://127.0.0.1:46980/` (GET hoặc POST đều được; request body bị drain, bỏ qua).
- **Response:** `HTTP/1.1 200`, `Content-Type: application/json`, body:
  ```json
  {"cookie":"c_user=..;xs=..;fr=..;datr=..;sb=..","token":"EAAAAA...","all_cookie_token":"<cookie>|<token>"}
  ```
- Khi chưa đủ (chưa login / chưa đọc được): các field rỗng `""` (vẫn HTTP 200, JSON hợp lệ). Lua tự coi như "không có token".
- `all_cookie_token` = `cookie` + `"|"` + `token` (tiện cho client cũ chỉ cần payload `cookie|token`).
- **Token** = EAAAAA... (app id Facebook-iOS 6628568379), khớp đúng `c_user` đang login (chống token cũ).

> Đổi contract (thêm field, đổi port) → sửa **3 chỗ**: `fbexport/Tweak.xm` (`buildJSON`/`sendResponse`/`kPort`), `tipareader/main.m` (`serverLoop`/`sendResp`/`kPort`), `lua/fb_api_interact.lua` (`TOKEN_URLS`/`_tok_from_payload`).

## 3. Cơ chế từng nền

### jb — `fbexport/Tweak.xm` (deb FBTokenExport)
- `%ctor` → `serverLoop()` chạy thread nền, bind `127.0.0.1:46980`.
- Mỗi kết nối: `buildJSON()` → `collectCookies()` (NSHTTPCookieStorage, lọc domain facebook, thứ tự `c_user;xs;fr;datr;sb`) + `tokenForUID()` (quét keychain app, token EAA dài nhất, khớp uid) → JSON.
- Có token: set clipboard + toast trong app để nhận biết.
- Sống cùng tiến trình FB → **chỉ serve khi app FB đang chạy**. (Farm: mở FB rồi chạy — FB thường là app đang thao tác nên luôn sống.)

### nojb — `tipareader/main.m` (tipa FBTokenReader)
- App RIÊNG (không mod FB, không IPA FB). `didFinishLaunchingWithOptions` → `startKeepAlive()` + `serverLoop()`.
- Đọc container FB (`/var/mobile/Containers/Data/Application/<uuid>` khớp `MCMMetadataIdentifier=com.facebook.Facebook`):
  - Cookie: `Library/Cookies/Cookies.binarycookies` (parse binarycookies tay).
  - Token: keychain (`keychainToken`, cần entitlement `keychain-access-groups` giả `T84QZS65DQ.platformFamily` — TrollStore ký được) → fallback file (`com.facebook.Facebook.plist`, `FFLogger.sql`...). Token lấy **ngắn nhất** rồi cắt tới `ZDZD` cuối.
- **Audio keepalive** (`UIBackgroundModes=audio` + WAV im lặng loop vol 0) → app sống nền sau khi mở 1 lần → server 46980 vẫn phục vụ khi XXTouch foreground.
- **Prep farm nojb:** mở FBTokenReader 1 lần (keepalive tự giữ) → chạy farm.

### lua — `lua/fb_api_interact.lua`
- `_fetch_token()` lặp `TOKEN_URLS = {46980, 46981}` (46980 chuẩn; 46981 fallback tipa bản cũ) → `_tok_from_payload` parse cả **JSON** (`all_cookie_token`/`"token"`) lẫn **text** `cookie|token`. Fallback: `pasteboard.read()` (tipa cũng copy clipboard) → `_G.getFBToken` (đọc file) → `M.set_token()` thủ công.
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
- **tipa** (nojb): CI `.github/workflows/tipareader.yml` — push đụng `tipareader/**` → Theos + ldid ký entitlements → `FB_TokenReader.tipa` release ở tag `reader`. Version = `1.0.<run_number>` (TrollStore cần version cao hơn mới cài đè). Cài: tải `.tipa` → mở bằng TrollStore.
- **lua**: deploy fleet qua `view.clonesnew.com`; roothide 5.248 qua `/write_file` API (port 46952, path tương đối `lua/scripts/...`). Bản canonical ở git `nguyenhoa2024/FBGraphQLLog`; bản trong `lua/` đây là bản kèm toolkit (giữ đồng bộ với FBGraphQLLog).

## 6. Cách FIX / tối ưu nhanh
- **Đổi port chung:** sửa `kPort` ở cả `fbexport/Tweak.xm` + `tipareader/main.m`, và `TOKEN_URLS` ở lua. (Hiện 46980.)
- **Thêm field vào payload:** sửa `buildJSON` (tweak) + `serverLoop` JSON (tipa) + `_tok_from_payload` (lua) — giữ JSON cùng shape 2 nền.
- **Thêm API FB:** chỉ sửa `lua/fb_api_interact.lua` (không đụng native) — thêm hàm dùng `_call(method, path, params)`.
- **Token die nhanh:** không phải lỗi endpoint — session FB bị giết do hành vi lạ; giãn nhịp, khớp IP/UA, re-login.
- **nojb 46980 không trả:** tipa chưa mở lần nào (keepalive chưa kích hoạt) → `app.run("com.hoaqn.fbtokenreader")` rồi chờ ~6s.

## 7. Giới hạn đã biết
- nojb không cài được LaunchDaemon (SSV) → không auto-boot; chỉ audio keepalive (phải mở tay 1 lần sau reboot).
- Reaction giàu + group-post: chặn ở quyền acc, REST không lách được.
- View/watch reel: không có edge REST ghi view → phải mở player thật.
