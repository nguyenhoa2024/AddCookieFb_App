# SafariCookie (com.hoaqn.safaricookie) — add cookie FB vao Safari GOC

Tweak JB (ElleKit) inject vao **MobileSafari**. Nhan chuoi cookie FB qua **clipboard**
roi ghi vao `WKHTTPCookieStore` cua `[WKWebsiteDataStore defaultDataStore]` (chinh la
cookie jar Safari dung cho browsing thuong) + `NSHTTPCookieStorage` du phong. Sau do mo
`facebook.com` tren Safari la **login san**.

## DA TEST LIVE (5.21 / iOS 15, 2026-12-09)
- Inject xong: ca 4 cookie `c_user/xs/fr/datr` nam trong Safari `Cookies.binarycookies`
  voi domain `.facebook.com`.
- Mo FB web trong Safari -> **feed dang nhap** (status composer, badge thong bao). ✅

## Co che = CLIPBOARD (khong HTTP socket)
Sandbox MobileSafari **chan listening socket** (test 5.248/iOS16: connect refused) nen
KHONG dung endpoint HTTP. Clipboard chong-sandbox, chay moi iOS.
**HttpOnly khong can:** trinh duyet gui cookie bat ke co co HttpOnly; FB xet theo gia tri
o server. Chi can tao dung `name=value` cho `.facebook.com`.

## Dung (XXTouch) — xem client `API_deb.lua`
```lua
pasteboard.write("FBCK:c_user=..;xs=..;fr=..;datr=..")  -- set clipboard TRUOC
app.close("com.apple.mobilesafari"); sys.msleep(1200)
app.run("com.apple.mobilesafari")                       -- %ctor +3s/+7s doc clipboard -> inject
-- Mo FB web: PHAI go thanh dia chi (open_url bi universal-link -> app FB):
--   app.open_url("https://example.com") ; tap thanh dia chi ; input_text("mbasic.facebook.com", true)
```

## Luu y
- Tweak doc clipboard o `%ctor` -> can **(re)launch Safari** sau khi set clipboard.
- `open_url`/`uiopen` toi facebook.com se mo **app Facebook** (universal-link), khong vao
  Safari web -> phai GO thanh dia chi trong Safari.
- Toa do thanh dia chi tuy may (6s/iOS15 750x1334: day y~1195).

Build/publish: workflow rieng `.github/workflows/safaricookie.yml` (theos-action) — chi
build deb nay, KHONG dung 3 deb cu; ra `HoaQn.SafariCookie.deb` trong repo Sileo.
