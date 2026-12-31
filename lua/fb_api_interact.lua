-- fb_api_interact.lua
-- Tuong tac FB qua Graph API (app-like) bang token localhost 9090 (app FarmKit tipa/deb).
-- Da test LIVE tren 5.248: comment/reply/like/react(7)/share/post/delete deu chay.
-- Thiet ke: CACHE token, CHI refresh khi loi 190 (khong spam 9090 -> khong spam toast app).
-- HTTP builtin XXTouch: get(url,timeout,headers)->code,hdr,body ; post(url,timeout,headers,body)->code,hdr,body.

local M = {}

local HOST       = "https://b-graph.facebook.com"
local TOKEN_URLS = { "http://127.0.0.1:9090/" }  -- app FarmKit (FB_FarmKit.tipa nojb + FBFarmKit.deb jb, cung binary) serve JSON {cookie,token,all_cookie_token}. 46980 tweak / 46981 reader cu da bo (FarmKit thay)
local VS_URL     = "http://127.0.0.1:8080/"
local CNT_FILE   = "/var/mobile/Media/1ferver/lua/scripts/fb_api_count.txt"
local TIMEOUT    = 15
local FB_AV, FB_BV = "588.1.0.66.71", "1119078847"
local BROWSER_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

M.min_delay, M.max_delay = 2, 6   -- giay/hanh dong (0,0 = tat)
M.daily_cap = 0                   -- 0 = khong gioi han

local DEV = { hw = nil, os = nil, loc = nil }   -- set_device() de ep tay; nil = lay live tu VietSpoof
local _token, _ua, _vsp = nil, nil, nil

math.randomseed(os.time())

local function _read(p) local f=io.open(p,"rb"); if not f then return nil end local s=f:read("*a"); f:close(); return s end
local function _write(p,s) local f=io.open(p,"wb"); if f then f:write(s); f:close() end end

local function _hget(url, headers)
  local ok, code, _, body = pcall(http.get, url, TIMEOUT, headers)
  if not ok then return nil, tostring(code) end
  return code, body
end
local function _hpost(url, headers, body)
  local ok, code, _, rbody = pcall(http.post, url, TIMEOUT, headers, body or "")
  if not ok then return nil, tostring(code) end
  return code, rbody
end
local function _hdelete(url, headers)
  local ok, code, _, rbody = pcall(http.delete, url, TIMEOUT, headers)
  if not ok then return nil, tostring(code) end
  return code, rbody
end

-- Token lay tu app FarmKit serve 127.0.0.1:9090 (JSON {cookie,token,all_cookie_token}) — CHUNG cho ca
--   nojb (FB_FarmKit.tipa) lan jb (FBFarmKit.deb): cung binary, cung server. Keepalive audio -> song khi background,
--   nhung FarmKit phai da mo 1 lan. Fallback: clipboard (pasteboard.read) / M.set_token() / FARM M.TOKEN_SAN.
local function _tok_from_payload(s)                    -- JSON {token,...} HOAC text "cookie|token" -> token (bat dau EAA, ko dinh rac)
  if type(s) ~= "string" then return nil end
  s = s:gsub("%s+$", "")
  local tok
  if s:find("^%s*{") then                              -- JSON {cookie,token,all_cookie_token}: bat trong dau " (ko lo "})
    tok = s:match('"token"%s*:%s*"(EAA[^"]*)"') or s:match('"all_cookie_token"%s*:%s*"[^"]*|(EAA[^"]*)"')
  else                                                 -- text cookie|token: token o cuoi, sau dau | cuoi
    tok = s:match("([^|]*)$")
  end
  if tok and tok:find("^EAA") and #tok >= 30 then return tok end
  return nil
end
local function _fetch_token()
  for _, url in ipairs(TOKEN_URLS) do                  -- tipa/deb FarmKit 9090 (JSON)
    local code, body = _hget(url)
    if code == 200 and body then
      local t = _tok_from_payload(body); if t then return t end
    end
  end
  if type(pasteboard) == "table" and type(pasteboard.read) == "function" then  -- nojb fallback: clipboard tu FBTokenReader
    local ok, s = pcall(pasteboard.read)
    if ok then local t = _tok_from_payload(s); if t then return t end end
  end
  if type(_G.getFBToken) == "function" then           -- fallback: ham doc file tu che (vd token.txt)
    local ok, t = pcall(_G.getFBToken)
    if ok and type(t) == "string" and #t > 20 then return t end
  end
  return nil
end

-- Moi lan CHAY lay token tu FarmKit 9090 (= acc dang login hien tai), cache trong 1 lan chay,
-- chi refresh khi loi 190. Khong luu file -> doi acc la tu dong khop acc moi.
function M.get_token(force)
  if (not force) and _token then return _token end
  local t = _fetch_token()
  if t then _token = t end
  return _token
end

-- Token da co san (vd tu acc line / buoc login) -> set vao, khoi GET lai 9090.
-- get_token/_call se dung token nay (chi refresh khi loi 190).
function M.set_token(t)
  if type(t) == "string" and #t > 20 then _token = t; return true end
  return false
end

-- marketing name -> hardware identifier cho UA (bo sung them tuy fleet)
local MODEL_MAP = {
  ["iPhone 17 Pro Max"]="iPhone18,2", ["iPhone 17 Pro"]="iPhone18,1", ["iPhone 17"]="iPhone18,3",
  ["iPhone Air"]="iPhone18,4", ["iPhone 17e"]="iPhone18,5",
  ["iPhone 16 Pro Max"]="iPhone17,2", ["iPhone 16 Pro"]="iPhone17,1", ["iPhone 16 Plus"]="iPhone17,4",
  ["iPhone 16"]="iPhone17,3", ["iPhone 16e"]="iPhone17,5",
  ["iPhone 15 Pro Max"]="iPhone16,2", ["iPhone 15 Pro"]="iPhone16,1", ["iPhone 15 Plus"]="iPhone15,5", ["iPhone 15"]="iPhone15,4",
  ["iPhone 14 Pro Max"]="iPhone15,3", ["iPhone 14 Pro"]="iPhone15,2", ["iPhone 14 Plus"]="iPhone14,8", ["iPhone 14"]="iPhone14,7",
  ["iPhone 13 Pro Max"]="iPhone14,3", ["iPhone 13 Pro"]="iPhone14,2", ["iPhone 13"]="iPhone14,5", ["iPhone 13 mini"]="iPhone14,4",
  ["iPhone 12 Pro Max"]="iPhone13,4", ["iPhone 12 Pro"]="iPhone13,3", ["iPhone 12"]="iPhone13,2", ["iPhone 12 mini"]="iPhone13,1",
  ["iPhone 11 Pro Max"]="iPhone12,5", ["iPhone 11 Pro"]="iPhone12,3", ["iPhone 11"]="iPhone12,1",
  ["iPhone XS Max"]="iPhone11,6", ["iPhone XS"]="iPhone11,2", ["iPhone XR"]="iPhone11,8",
}

function M.set_device(hw, osver, loc) DEV.hw=hw; DEV.os=osver; if loc then DEV.loc=loc end; _ua=nil; _vsp=nil end

local function _vs_params()
  local code, body = _hget(VS_URL)
  if code == 200 and body then
    return body:match('"ProductType":"([^"]+)"'), body:match('"OSVersion":"([^"]+)"'), body:match('"LocaleIdentifier":"([^"]+)"')
  end
end

-- Cache VietSpoof params trong 1 lan chay (ProductType->hw, OSVersion, Locale)
local function _vsget()
  if _vsp then return _vsp end
  local pt, o, l = _vs_params()
  _vsp = { hw = pt and MODEL_MAP[pt], os = o, loc = l }
  return _vsp
end
local function _locale() return DEV.loc or _vsget().loc or "vi_VN" end

-- UA lay LIVE theo device VietSpoof dang spoof (khop acc). Cache trong 1 lan chay.
local function _get_ua()
  if _ua then return _ua end
  local v = _vsget()
  _ua = string.format("[FBAN/FBIOS;FBAV/%s;FBBV/%s;FBDV/%s;FBMD/iPhone;FBSN/iOS;FBSV/%s;FBSS/3;FBID/phone;FBLC/%s;FBOP/5;FBRV/0]",
                      FB_AV, FB_BV, DEV.hw or v.hw or "iPhone15,3", DEV.os or v.os or "17.5.1", _locale())
  return _ua
end

local function _headers(tok)
  return {
    ["Authorization"]           = "OAuth " .. tok,
    ["User-Agent"]              = _get_ua(),
    ["Content-Type"]            = "application/x-www-form-urlencoded",
    ["X-FB-Connection-Type"]    = "WIFI",
    ["X-FB-HTTP-Engine"]        = "Liger",
    ["X-FB-Connection-Quality"] = "EXCELLENT",
  }
end

local function _enc(s) return (http.escape and http.escape(tostring(s))) or tostring(s) end
local function _form(params)
  local t = {}
  for k, v in pairs(params) do t[#t+1] = k .. "=" .. _enc(v) end
  return table.concat(t, "&")
end

local function _delay()
  if M.max_delay and M.max_delay > 0 then sys.msleep(math.random(M.min_delay, M.max_delay) * 1000) end
end
local function _check_cap()
  if M.daily_cap <= 0 then return true end
  local day = os.date("%Y%m%d")
  local d0, n0 = (_read(CNT_FILE) or ""):match("(%d+):(%d+)")
  n0 = tonumber(n0) or 0
  if d0 ~= day then n0 = 0 end
  if n0 >= M.daily_cap then return false end
  _write(CNT_FILE, day .. ":" .. (n0 + 1))
  return true
end

local function _parse(body)
  if not body then return nil end
  local b = body:gsub("%s+$", "")
  if b == "true"  then return { success = true } end
  if b == "false" then return { success = false } end
  local ok, j = pcall(json.decode, body)
  if ok and type(j) == "table" then return j end
  return { raw = body }
end

-- tien ich: ket qua coi la thanh cong?
function M.ok(r)
  return type(r) == "table" and (r.success == true or r.id ~= nil)
end
local function _is_190(j, body)
  if type(j) == "table" and type(j.error) == "table" and tonumber(j.error.code) == 190 then return true end
  return body ~= nil and body:find('"code":190') ~= nil
end

-- method POST/GET/DELETE; path "/{obj}/comments"; params khong gom access_token (dung header)
local function _call(method, path, params, _retried)
  local tok = M.get_token(false)
  if not tok then return nil, "no_token" end
  if not _check_cap() then return nil, "rate_limited" end
  _delay()
  local url, hdr = HOST .. path, _headers(tok)
  local body = params and _form(params) or ""
  local code, rbody
  if method == "POST" then code, rbody = _hpost(url, hdr, body)
  elseif method == "DELETE" then code, rbody = _hdelete(url, hdr)
  else
    if body ~= "" then url = url .. "?" .. body end
    code, rbody = _hget(url, hdr)
  end
  local j = _parse(rbody)
  if _is_190(j, rbody) and not _retried then
    M.get_token(true)
    return _call(method, path, params, true)
  end
  return j, code
end
M.call = _call

-- Goi API bang token CHI DINH (vd PAGE token), KHONG dung token user global, KHONG retry 190.
local function _call_tok(tok, method, path, params)
  if type(tok) ~= "string" or #tok < 20 then return { raw = "no_token" } end
  _delay()
  local url, hdr = HOST .. path, _headers(tok)
  local body = params and _form(params) or ""
  local code, rbody
  if method == "POST" then code, rbody = _hpost(url, hdr, body)
  else
    if body ~= "" then url = url .. "?" .. body end
    if method == "DELETE" then code, rbody = _hdelete(url, hdr) else code, rbody = _hget(url, hdr) end
  end
  return _parse(rbody), code
end

function M.comment(obj, msg) return _call("POST", "/"..obj.."/comments", { message = msg, format = "json", locale = _locale() }) end
function M.reply(cmt, msg)   return _call("POST", "/"..cmt.."/comments", { message = msg, format = "json", locale = _locale() }) end
-- SUA comment da co (LIVE 2026-12-31): POST /{cid} message= -> sua noi dung THAT (doc lai da doi). Khac reply (tao con).
function M.edit_comment(cmt, msg) return _call("POST", "/"..cmt, { message = msg, format = "json" }) end
function M.like(obj)         return _call("POST", "/"..obj.."/likes",     { format = "json" }) end
function M.react(obj, t)     return _call("POST", "/"..obj.."/reactions", { type = string.upper(t), format = "json" }) end
function M.unreact(obj)      return _call("DELETE","/"..obj.."/likes",    nil) end
function M.share(link, msg)  return _call("POST", "/me/feed",            { link = link, message = msg or "", format = "json" }) end
function M.post(msg)         return _call("POST", "/me/feed",            { message = msg, format = "json" }) end
function M.del(id)           return _call("DELETE","/"..id,               nil) end
function M.me()              return _call("GET",  "/me",                  { fields = "id,name" }) end

-- ===== DOC (read) =====
function M.get(id, fields)  return _call("GET", "/" .. id, fields and { fields = fields } or nil) end
function M.views(id)        return _call("GET", "/v19.0/" .. id, { fields = "id,permalink_url,length,views" }) end

-- ===== FOLLOW / BO FOLLOW (chi an khi target bat "Nguoi theo doi") =====
function M.follow(id)    return _call("POST",  "/" .. id .. "/subscribers", { format = "json" }) end
function M.unfollow(id)  return _call("DELETE","/" .. id .. "/subscribers", nil) end

-- ===== GROUP (vao / roi nhom) =====
-- uid cua CHINH acc (token owner); cache 1 lan chay (lay tu /me).
local _uid
function M.uid(force)
  if (not force) and _uid then return _uid end
  local r = M.me()
  if type(r) == "table" and r.id then _uid = r.id end
  return _uid
end
-- Resolve input bat ky -> GROUP ID so. Nhan: id so / link web / link phone (m.facebook) / /share/g/ / vanity / fb://group.
--   link phone va web tra CUNG trang (5KB) chua fb://group/?id=<so> -> lay thang (test LIVE 2026-12-03 ca 6 dang).
function M.resolve_group(x)
  if type(x) ~= "string" then return nil end
  x = x:gsub("%s+", "")
  if x == "" then return nil end
  if x:match("^%d+$") then return x end                       -- da la id so
  local id = x:match("group/?%?id=(%d+)") or x:match("groups/(%d+)")
  if id then return id end                                    -- id so co san trong URL
  local code, body = _hget(x, { ["User-Agent"] = BROWSER_UA })  -- share/vanity (web hay phone): GET body
  if code == 200 and type(body) == "string" then
    id = body:match("fb://group/%?id=(%d+)") or body:match("groups/(%d+)")
    if id then return id end
  end
  return nil
end
-- Resolve link PAGE -> PROFILE uid cong khai (NPE: id profile KHAC id admin /me/accounts; Graph KHONG tra id nay).
--   Nhan: id so / share link (/share/xxx) / vanity / profile.php / facebook.com/<id> / fb://profile.
--   share|vanity: GET logged-out -> fb://profile/<id> (al:ios) hoac og:url/canonical facebook.com/<id>. (LIVE 2026-12-04: /share -> 61597350982835)
function M.resolve_page(x)
  if type(x) ~= "string" then return nil end
  x = x:gsub("%s+", "")
  if x == "" then return nil end
  if x:match("^%d+$") then return x end
  local id = x:match("fb://profile/(%d+)") or x:match("profile%.php%?id=(%d+)") or x:match("facebook%.com/(%d+)")
  if id then return id end
  local code, body = _hget(x, { ["User-Agent"] = BROWSER_UA })
  if code == 200 and type(body) == "string" then
    return body:match("fb://profile/(%d+)")
      or body:match('og:url"%s*content="https?://[^"]-/(%d+)')
      or body:match('canonical"%s*href="https?://[^"]-/(%d+)')
  end
  return nil
end
-- Vao nhom: POST /{gid}/members member=<uid> -> true (LIVE 2026-12-03).
--   group MO -> vao luon; group CAN DUYET -> true = da gui yeu cau (pending admin), /me/groups chua hien.
--   gid: id so / link web / link phone / share link / vanity -> tu resolve ve id so (M.resolve_group).
function M.join_group(gid, uid)
  local g = M.resolve_group(gid)
  if not g then return { error = { message = "resolve_group_fail: " .. tostring(gid), type = "FBAPI" } } end
  uid = uid or M.uid()
  if not uid then return { error = { message = "no_uid", type = "FBAPI" } } end
  return _call("POST", "/" .. g .. "/members", { member = uid })
end
function M.leave_group(gid, uid)
  local g = M.resolve_group(gid)
  if not g then return { error = { message = "resolve_group_fail: " .. tostring(gid), type = "FBAPI" } } end
  uid = uid or M.uid()
  if not uid then return { error = { message = "no_uid", type = "FBAPI" } } end
  return _call("DELETE", "/" .. g .. "/members/" .. uid, nil)
end

-- ===== PAGE: quan ly + CHIA SE QUAN TRI VIEN cho uid khac (bypass GUI, qua Graph) =====
-- Danh sach page minh quan ly: {id,name,category,access_token}. CAN prefix /v19.0 (khong version -> (#12)).
function M.pages()
  local r = _call("GET", "/v19.0/me/accounts", { fields = "id,name,category,access_token", limit = "100" })
  return (type(r) == "table" and type(r.data) == "table") and r.data or nil
end
local function _page_tok(page_id)
  local ps = M.pages()
  if type(ps) == "table" then for _, p in ipairs(ps) do if tostring(p.id) == tostring(page_id) then return p.access_token, p end end end
  return nil
end
-- Xem role hien tai cua page (DOC, an toan). roles (page co dien) -> rong thi thu assigned_users (NPE).
function M.page_roles(page_id)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  local r = _call_tok(tok, "GET", "/v19.0/" .. page_id .. "/roles", { fields = "id,name,tasks" })
  if type(r) == "table" and type(r.data) == "table" and r.data[1] then return r end
  return _call_tok(tok, "GET", "/v19.0/" .. page_id .. "/assigned_users", { fields = "id,name,tasks" })
end
-- Them QUAN TRI VIEN cho uid khac: POST /{page}/roles user=<uid> role=MANAGER(admin).
--   CHI chay page CO DIEN. Page New Pages Experience ("Profile Plus", tasks PROFILE_PLUS_*) -> POST /roles tra
--   code 100 "Unsupported post request", /assigned_users tra (#10) => open Graph KHONG them admin NPE duoc
--   (du token FULL_CONTROL). Phai dung GraphQL mutation private (doc_id) -> capture frida tren may jb [[fb-story-interact-graphql-docid]].
--   role: MANAGER | CONTENT_CREATOR | MODERATOR | ADVERTISER | INSIGHTS_ANALYST. Nguoi nhan phai CHAP NHAN loi moi.
function M.page_add_admin(page_id, uid, role)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  return (_call_tok(tok, "POST", "/v19.0/" .. page_id .. "/roles", { user = tostring(uid), role = string.upper(role or "MANAGER") }))
end
-- Go role cua uid khoi page.
function M.page_remove_admin(page_id, uid)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  return (_call_tok(tok, "DELETE", "/v19.0/" .. page_id .. "/roles", { user = tostring(uid) }))
end

-- ===== PAGE QUAN LY (page token) — LIVE 2026-12-31 tren page minh quan tri =====
-- Doc/cap nhat/dang/comment/xoa bang PAGE token (tu _page_tok). Dung /v19.0 cho nested field.
M.call_tok = _call_tok                       -- expose page-token caller (vd goi edge tuy y bang page tok)
-- Doc info page: REQUEST_SUPPORTED (name/category/fan_count/about...). fields vi du "id,name,about,category,fan_count,link".
function M.page_get(page_id, fields)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  return (_call_tok(tok, "GET", "/v19.0/" .. page_id, fields and { fields = fields } or nil))
end
-- Cap nhat info page: REQUEST_SUPPORTED (vd {about=}, {phone=}, {website=}, {description=}). Verify doc lai.
function M.page_update(page_id, params)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  return (_call_tok(tok, "POST", "/" .. page_id, params or {}))
end
-- Dang bai len page (page token): REQUEST_SUPPORTED. extra vd {link=, published=}.
function M.page_post(page_id, msg, extra)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  local p = { message = msg, format = "json" }
  if type(extra) == "table" then for k, v in pairs(extra) do p[k] = v end end
  return (_call_tok(tok, "POST", "/" .. page_id .. "/feed", p))
end
-- Comment NHU PAGE len 1 object (page token): REQUEST_SUPPORTED.
function M.page_comment(page_id, obj, msg)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  return (_call_tok(tok, "POST", "/" .. obj .. "/comments", { message = msg, format = "json" }))
end
-- Xoa object (bai/comment) NHU PAGE (page token): REQUEST_SUPPORTED.
function M.page_del(page_id, obj)
  local tok = _page_tok(page_id); if not tok then return { raw = "no_page_token" } end
  return (_call_tok(tok, "DELETE", "/" .. obj, nil))
end
-- LUU Y (LIVE 2026-12-31): page_roles/assigned_users + unreact tren bai PAGE (DELETE /{ppid}/likes) tra
--   (#10) Permission Denied voi page token/user token thuong => PERMISSION_REQUIRED (can quyen/GUI).
--   Tao Page (POST /me/accounts) => (#100) "valid test users only" => UNSUPPORTED (Meta chan). Bia page: GUI.

-- ===== REACT COMMENT =====
-- LUU Y (LIVE 2026-12-31): reaction tren COMMENT qua REST POST /{cid}/reactions tra "(#100) does not
--   support this operation" => comment-reaction KHONG lam duoc qua REST (chi GraphQL). Giu ham de tuong
--   thich nhung se tra #100. Reaction CHI set duoc tren POST.
function M.react_cmt(cmt, t) return M.react(cmt, t) end

-- Reaction SET DUOC qua REST /reactions tren POST (viewer_reaction doi dung type):
--   6 co dien LIKE/LOVE/WOW/HAHA/SAD/ANGRY -> OK (LIVE 2026-12-03 + 2026-12-31).
--   CARE -> LIVE 2026-12-31 (uid 61597203621998, self-post): viewer_reaction=CARE, typecount=1 => SET DUOC
--     qua REST tren object self/page. (2026-12-03 tung tra #200 tren object khac/group -> tuy object.)
--   THANKFUL/PRIDE/FIRE/HUNDRED: van "(#200) Permissions error" (THANKFUL verified 2026-12-31) => CHI qua GUI.
-- GROUP post: edge /reactions bi chan ("Unsupported post request"); chi /likes (composite gid_pid) an (plain like).
M.REACT_REST = { LIKE=true, LOVE=true, WOW=true, HAHA=true, SAD=true, ANGRY=true, CARE=true }

-- object con song/ truy cap duoc khong? GET BARE id (group tra composite). true=song, false=chet.
function M.alive(id)
  local r = M.get(id, "id")
  return type(r) == "table" and r.id ~= nil
end

-- ===== CHECK COMMENT SPAM / BI AN / BI GO =====
-- FB KHONG co field is_spam. Doc comment node (is_hidden/can_remove) CHI chay version v2.2..v7.x;
-- v8.0+ -> "(#12) Prefer GraphCommentNode ... deprecated"; khong version -> "hide_unhide_comments requires v2.2+".
local CVER = "/v7.0"
-- Trang thai 1 comment: "ok" | "hidden"(bi an = FB coi spam/kem chat luong) | "gone"(da bi go/xoa, subcode 33) | "err"
function M.cmt_status(cid)
  local r = _call("GET", CVER .. "/" .. cid, { fields = "id,is_hidden,can_remove" })
  if type(r) == "table" then
    if r.id then return (r.is_hidden == true) and "hidden" or "ok", r end
    if type(r.error) == "table" then
      local sub = tonumber(r.error.error_subcode)
      if sub == 33 or tostring(r.error.message or ""):lower():find("does not exist", 1, true) then return "gone", r end
    end
  end
  return "err", r
end
-- Bi FB coi la spam? (an hoac da bi go). Tra: isSpam(bool), status(string)
function M.cmt_spam(cid) local s = M.cmt_status(cid); return (s == "hidden" or s == "gone"), s end
-- Go comment cua chinh minh (DELETE /{cid}). Chi go duoc neu can_remove / la comment cua minh.
function M.cmt_remove(cid) return M.del(cid) end
-- Check 1 loat cid. remove_bad=true -> CHI go comment "hidden" (bi an); "gone"(bi tu choi) da tu mat; "ok"(song) GIU NGUYEN.
-- Tra: out(map cid->trang thai), sum{ok,hidden,gone,removed,err}
function M.cmt_check(cids, remove_bad)
  local out, sum = {}, { ok = 0, hidden = 0, gone = 0, removed = 0, err = 0 }
  for _, cid in ipairs(cids) do
    local st = M.cmt_status(cid)
    if st == "ok" then sum.ok = sum.ok + 1
    elseif st == "gone" then sum.gone = sum.gone + 1          -- bi tu choi/go roi, khong can lam gi
    elseif st == "hidden" then
      sum.hidden = sum.hidden + 1
      if remove_bad then
        if M.ok(M.cmt_remove(cid)) then st = "hidden_removed"; sum.removed = sum.removed + 1 else st = "hidden_rm_fail" end
      end
    else sum.err = sum.err + 1 end
    out[cid] = st
  end
  return out, sum
end

-- ===== UPLOAD ANH =====
-- src: url cong khai (FB tu fetch) | bytes jpeg (multipart) | {url=}/{data=}. Tra {id=photo_id}.
local function _norm_src(src)
  if type(src) == "table" then return src end
  if type(src) == "string" then
    if src:match("^https?://") then return { url = src } else return { data = src } end
  end
  return nil
end
local function _upload_photo(src, published, caption)
  local s = _norm_src(src)
  if not s then return { raw = "no_image" } end
  local tok = M.get_token(false)
  if not tok then return { raw = "no_token" } end
  local params = { published = published and "true" or "false" }
  if caption and caption ~= "" then params.caption = caption end
  if s.url then
    params.url = s.url
    return (_call("POST", "/me/photos", params))
  end
  local q = {}
  for k, v in pairs(params) do q[#q + 1] = k .. "=" .. _enc(v) end
  local bd = "----FBAPI" .. tostring(os.time()) .. tostring(math.random(1000, 9999))
  local body = "--" .. bd .. "\r\n"
    .. 'Content-Disposition: form-data; name="source"; filename="a.jpg"\r\n'
    .. "Content-Type: image/jpeg\r\n\r\n" .. s.data .. "\r\n--" .. bd .. "--\r\n"
  local hdr = _headers(tok)
  hdr["Content-Type"] = "multipart/form-data; boundary=" .. bd
  _delay()
  local code, rbody = _hpost(HOST .. "/me/photos?" .. table.concat(q, "&"), hdr, body)
  return _parse(rbody), code
end
M.upload_photo = _upload_photo

-- URL avatar hien tai (default /me). b-graph thu picture ve URL string (is_silhouette KHONG lay duoc).
function M.avatar_url(id)
  local r = _call("GET", "/" .. (id or "me"), { fields = "picture" })
  if type(r) ~= "table" then return nil end
  local p = r.picture
  if type(p) == "string" then return p end
  if type(p) == "table" and type(p.data) == "table" then return p.data.url end
  return nil
end
-- Da co AVT that chua? Anh that nam album t39.30808-1 -> url chua "t39.30808".
-- KHONG doc duoc url -> tra true (coi nhu CO) de khoi ghi de nham [[fb-interact-rest-api-first-party-token]].
function M.has_avatar(id)
  local url = M.avatar_url(id)
  if type(url) ~= "string" then return true, nil end
  return url:find("t39%.30808") ~= nil, url
end

-- Set avatar + caption (upload unpublished -> /me/picture)
function M.avatar(src, caption)
  local r = _upload_photo(src, false)
  local pid = type(r) == "table" and r.id
  if not pid then return r end
  return _call("POST", "/me/picture", { photo = pid, caption = caption or "", format = "json" })
end

-- Dang anh len feed + caption (upload unpublished -> /me/feed attached_media). 1 anh.
function M.photo(src, caption)
  local r = _upload_photo(src, false)
  local pid = type(r) == "table" and r.id
  if not pid then return r end
  return _call("POST", "/me/feed",
    { message = caption or "", ["attached_media[0]"] = '{"media_fbid":"' .. pid .. '"}', format = "json" })
end

-- alias biem cam tieng Viet
M.EMO = { like="LIKE", tim="LOVE", yeu="LOVE", thuong="CARE", haha="HAHA", wow="WOW", buon="SAD", phanno="ANGRY" }

return M
