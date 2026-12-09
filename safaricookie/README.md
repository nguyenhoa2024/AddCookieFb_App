# SafariCookie (com.hoaqn.safaricookie) — add cookie FB vao Safari GOC

Tweak JB (ElleKit) inject vao **MobileSafari**. Mo endpoint HTTP loopback
`127.0.0.1:46982`; XXTouch day chuoi cookie FB vao -> tweak ghi vao
`WKHTTPCookieStore` cua `[WKWebsiteDataStore defaultDataStore]` (chinh la cookie
jar Safari dung cho browsing thuong) + `NSHTTPCookieStorage` du phong. Sau do mo
`https://www.facebook.com/` tren Safari la login san.

## Vi sao duoc (HttpOnly khong chan)
Trinh duyet **gui** cookie bat ke co co HttpOnly. FB xet session theo **gia tri**
o server. Chi can tao dung `name=value` cho `.facebook.com`. HttpOnly chi cam JS
*doc*, khong cam gui -> khong lien quan.

## Dung (XXTouch)
```
GET http://127.0.0.1:46982/set?ck=<url-encoded "c_user=..;xs=..;fr=..;datr=..;sb=..">
```
Tra `OK <n>` (n = so cookie da set) hoac 503 (khong parse duoc). Xem client mau
`API_deb.lua`. Clipboard fallback luc mo Safari: chuoi `FBCK:c_user=..;xs=..`.

## Luong
1. `app.run("com.apple.mobilesafari")` (Safari foreground -> endpoint len).
2. Day cookie qua :46982.
3. Mo `https://www.facebook.com/` -> load lai co cookie -> login.

## CAN TEST LIVE
`WKHTTPCookieStore` cua default store **co** phan anh vao tab Safari that khong la
diem phai kiem tra tren may (giong cau hoi keychain ben FBTokenLogin). Neu khong
dinh -> plan B: ghi thang cookie store file + restart WebKit networkprocess (root).

Build/publish: CI `.github/workflows/build.yml` (theos-action) build chung voi
FBTokenLogin + FBTokenExport, ra `HoaQn.SafariCookie.deb` trong repo Sileo.
