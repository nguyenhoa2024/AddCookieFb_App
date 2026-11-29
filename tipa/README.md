# FBToken cho nojb (.tipa / TrollStore)

Chạy 2 tweak cookie/token trên máy **không jailbreak** bằng cách nhét dylib vào
chính app Facebook rồi cài qua TrollStore. **Không convert .deb → .tipa** được:
.tipa là 1 app, không phải tweak rời.

> **CHƯA BUILD/TEST** — code viết trên PC Windows (không có Theos/azule). Phải
> build + inject trên máy mac/linux (hoặc máy JB để decrypt FB).

## Vì sao khả thi
- Cả `FBTokenLogin` lẫn `FBTokenExport` **chỉ `%ctor`, không `%hook`** → **không cần
  ElleKit/substrate**. Chỉ cần dylib được load vào tiến trình FB (thêm `LC_LOAD_DYLIB`).
- Makefile build sẵn `ARCHS = arm64 arm64e` → có slice **arm64** cho app FB (App Store = arm64).
- `Depends: ellekit` + file `.plist` filter của bản JB là cơ chế inject của ElleKit;
  **bỏ hết cho .tipa**.

## Khác biệt code so với bản JB
- `tipa/FBTokenLogin.xm`: nojb không ai ghi được `Documents/fb_login.txt` → đọc data từ
  **clipboard** (chuỗi bắt đầu `FBLOGIN:` hoặc có cả `EAA` + `c_user=`), đọc xong xoá clipboard.
  Vẫn thử file trước nên dùng chung được cho cả JB.
- `FBTokenExport`: **giữ nguyên** (`fbexport/Tweak.xm` của repo). Nó mở `127.0.0.1:46980`,
  nojb gọi bằng **Shortcut** (Get Contents of URL → `http://127.0.0.1:46980`), trả `cookie|token`
  và set luôn clipboard.

## Build dylib (máy mac/linux có Theos)
```sh
export THEOS=~/theos
# login (ban tipa, doc clipboard):
cd tipa && make clean && make           # -> .theos/obj/rootless/FBTokenLoginTipa.dylib
# export (dung nguyen nguon repo):
cd ../fbexport && make clean && make    # -> .theos/obj/rootless/FBTokenExport.dylib
```

## Inject vào IPA Facebook → .tipa
Cần **Facebook.ipa đã giải mã** (dump từ máy JB; FB cập nhật liên tục → mỗi version inject lại).
Dùng [azule](https://github.com/Al4ise/Azule) (tự thêm `LC_LOAD_DYLIB`, copy dylib vào bundle):
```sh
azule -i Facebook.ipa -o FB_TokenLogin.tipa  -f FBTokenLoginTipa.dylib
azule -i Facebook.ipa -o FB_TokenExport.tipa -f FBTokenExport.dylib
# (hoac gop ca 2 dylib vao 1 lan -f ... -f ...)
```

## Entitlements — CHỖ DỄ CHẾT NHẤT
`FBTokenLogin` ghi keychain group `T84QZS65DQ.platformFamily` (T84QZS65DQ = Team ID của
Facebook) + app-group `group.com.facebook.family`. App sau khi inject **phải giữ nguyên
entitlements gốc của FB** thì `SecItemAdd` mới chạy. TrollStore ký bằng ldid qua lỗi
CoreTrust → cho phép entitlement tùy ý, nên giữ được. Kiểm tra trước/sau khi inject:
```sh
# lay entitlements goc:
ldid -e Payload/Facebook.app/Facebook > fb_ent.plist
# bat buoc fb_ent.plist co: keychain-access-groups (T84QZS65DQ.*),
#   com.apple.security.application-groups (group.com.facebook.family)
# neu azule lam mat -> ap lai:
ldid -Sfb_ent.plist Payload/Facebook.app/Facebook
```
Thiếu keychain-access-groups/app-groups = token không vào, login fail.

## Dùng
- **Login**: copy `uid|pass|cookie|token` (hoặc `FBLOGIN:uid|...`) vào clipboard → mở app FB
  (bản .tipa) → `%ctor` đọc clipboard, ghi keychain+cookie, login ngay lần mở đó.
- **Export**: mở FB (.tipa) đã login → chạy Shortcut GET `http://127.0.0.1:46980` → nhận
  `cookie|token` (cũng nằm ở clipboard).

## Cảnh báo
- **RASP/chống tamper của FB**: .tipa buộc sửa Mach-O + ký lại → dễ bị phát hiện (đã thấy
  RASP kill khi inject frida). Bản JB "sạch" hơn (binary FB nguyên vẹn). Rủi ro acc bị
  checkpoint / app từ chối chạy là có thật → test số acc bỏ trước.
- **TrollStore** chỉ hỗ trợ iOS ≤ 16.x / 17.0 (tùy build). Không auto-update.
- FB cập nhật → phải inject lại IPA mới.
