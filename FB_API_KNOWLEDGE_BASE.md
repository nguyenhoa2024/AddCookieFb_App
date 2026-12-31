# FB Request API — Knowledge Base (pointer)

> Tài liệu API **KHÔNG** nằm ở repo này. Nguồn DUY NHẤT làm chuẩn ở repo **FBGraphQLLog**:
> **`docs/FB_API/`** → bắt đầu từ `README.md` → `API_MASTER_INDEX.md` → `api_registry.json`.

- **Registry tham chiếu:** `api_registry.json` — 68 operation (OP-01..OP-68).
- **Commit tài liệu:** FBGraphQLLog `7605dd6` (docs: consolidate Facebook API knowledge base).
- **Repo KB:** github.com/nguyenhoa2024/FBGraphQLLog · path `docs/FB_API/`.

## Mapping wrapper (repo này) ↔ API ID
Chi tiết đầy đủ: FBGraphQLLog `docs/FB_API/reference/SOURCE_MAPPING.md`.

### `lua/fb_api_interact.lua` (= `FBGraphQLLog/fb_api_interact.lua`, byte-identical — sync khi sửa)
`M.me`→OP-01 · `M.get/alive`→OP-03 · `M.views`→OP-04 · `M.avatar_url/has_avatar`→OP-05 · `M.pages`→OP-06 ·
`M.cmt_*`→OP-08/23 · `M.react`→OP-10..17/38/47-50 · `M.unreact`→OP-18 · `M.like`→OP-19 · `M.comment`→OP-20/39 ·
`M.reply`→OP-21 · `M.edit_comment`→OP-22 · `M.del`→OP-23 · `M.post`→OP-24 · `M.share`→OP-26 ·
`M.upload_photo`→OP-27 · `M.photo`→OP-28 · `M.avatar`→OP-29 · `M.page_get/update/post/comment/del`→OP-30..34 ·
`M.page_roles`→OP-61 · `M.page_add_admin/remove_admin`→OP-63 · `M.follow/unfollow`→OP-36/37 ·
`M.resolve_group/page`→OP-40/41 · `M.join_group/leave_group`→OP-42/43 · `M.react_cmt`→OP-51 (#100).

### `farmkit/main.m` (FarmKit app, serve 9090)
Route `/`→token source · `/resolve`→OP-40/41 · `/pages`→OP-06 (me/accounts **bare, verified**) · `/avt`→OP-27+29 ·
`/checkavt`→OP-05 · `/follow`→OP-36 · `/likeall`,`/followall`→OP-19/36 ×N page.
**FarmKit 1.0.1:** Farm = **link khách** → đã BỎ chip "Care" (REST `#200` trên bài người khác). 8 chip còn lại chạy. `edit_comment`/CARE-on-own KHÔNG phải nhu cầu farm (chỉ tool thủ công/warm).

## Quy định
Trước khi làm task FB API: đọc KB ở FBGraphQLLog. Cập nhật API → cập nhật registry ở đó + `registry_tool.js check`.
KHÔNG commit token/cookie/password. KHÔNG tự ý sửa production.
