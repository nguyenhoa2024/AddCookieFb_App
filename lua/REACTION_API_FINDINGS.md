# Thả reaction qua Graph REST (token first-party EAAAAA) — test LIVE 2026-12-03 (5.248)

## Chốt: REST THẢ ĐÚNG TYPE — không cần GUI/doc_id cho 6 reaction cổ điển

`POST /{object}/reactions` body `type=<TYPE>` đổi `viewer_reaction` ĐÚNG type.
Đọc lại chắc chắn: `GET /{object}?fields=reactions.summary(true).limit(0)` → `summary.viewer_reaction`.

Test lật liên tiếp trên 1 photo người lạ (non-group):
`NONE → HAHA → LOVE → ANGRY → WOW → (CARE trượt, giữ WOW) → DELETE → NONE` ✅

## Ma trận năng lực

| Object | like/love/wow/haha/sad/angry | care/thankful/pride/fire/hundred |
|---|---|---|
| photo / user / page post (non-group) | ✅ set đúng type | ❌ `(#200) Permissions error` |
| group post (acc KHÔNG là thành viên) | ❌ `(#100) Unsupported post request` | ❌ |

- Enum hợp lệ (lộ qua lỗi type sai): `{NONE, LIKE, LOVE, WOW, HAHA, SAD, ANGRY, THANKFUL, PRIDE, CARE, FIRE, HUNDRED}`.
  Nhưng chỉ **6 cổ điển** set được; nhóm mới (CARE/THANKFUL/PRIDE/FIRE/HUNDRED) nằm trong enum mà set → `#200 Permissions error` → chỉ GUI.
- `/reactions` **Unsupported trên group** = quyền tài khoản (acc chưa join group), KHÔNG phải API lỗi. Acc là thành viên thì mới tương tác được (kể cả GUI).
- `/likes` khác edge: ăn plain LIKE kể cả group (dùng composite `gid_pid`) khi acc tương tác được; **bỏ qua `reaction_type`** (luôn ra LIKE) → KHÔNG dùng để thả reaction giàu.
- Phân biệt link-chết vs acc-không-tương-tác-được: GET bare id — còn sống (có `id`) = acc không tương tác được (die=false); GET fail = link die (die=true).

## Đường KHÔNG dùng được (đã loại)

- Legacy REST `/method/reactions.add`, `/method/stream.addreaction` → `code 2500 Unknown path components` (đã gỡ).
- GraphQL raw `q=` tới `/graphql`: token QUA auth, chạm query parser nhưng cần schema/`doc_id` nội bộ (proprietary) → không khả thi blind.
- `/reactions` nhận token nhưng edge chỉ mở cho 6 reaction cổ điển như trên.

## Áp dụng (helper + farm)

- `fb_api_interact.lua`: `M.REACT_REST = {LIKE,LOVE,WOW,HAHA,SAD,ANGRY}` (set được qua REST); `M.alive(id)` phân biệt die vs blocked.
- `FARM_TDTT_API.lua`: thả ĐÚNG type (bỏ fallback→like); care/group → báo die=false trung thực; delay 3-5s trước khi report (gửi duyệt).
- Farm cycle LIVE: commentfb 4/4 accept; reaction — like 2/2 OK, love/haha trên group acc chưa join → FAIL `[acc ko tuong tac duoc]` die=false, farm vẫn accept report.

## Check comment bị spam / ẩn / gỡ (LIVE 2026-12-03)

FB **KHÔNG có field `is_spam`**. Check gián tiếp bằng comment node (`is_hidden`, `can_remove`), NHƯNG chỉ đọc được ở **version v2.2..v7.x**:
- Không version → `(#12) hide_unhide_comments requires version v2.2 or higher`.
- v8.0+ → `(#12) Prefer GraphCommentNode instead is deprecated` (mọi field).
- `GET /v7.0/{comment_id}?fields=id,is_hidden,can_remove` → chạy ngon.

Trạng thái:
- `is_hidden:false` + đọc được → **ok** (sống, hiện bình thường).
- `is_hidden:true` → **hidden** (FB ẩn = coi spam/kém chất lượng).
- GET lỗi `error_subcode:33 "does not exist"` → **gone** (đã bị gỡ/auto-xóa, hoặc post bị xóa).
- Gỡ comment của mình: `DELETE /{comment_id}` (cần `can_remove:true`).

Helper: `fb.cmt_status(cid)` → ok|hidden|gone|err; `fb.cmt_spam(cid)` → (isSpam, status); `fb.cmt_remove(cid)` = DELETE; `fb.cmt_check(cids, remove_hidden)` quét 1 loạt, tự gỡ cái hidden.
LƯU Ý: comment đang nhận điểm farm thì ĐỪNG auto-gỡ (farm audit sẽ fail) — chỉ dùng để phát hiện acc đang bị spam-flag mà hãm nhịp/đổi acc.

### Enumerate field moderation comment (v7.0, token user) — do LIVE
- CÓ (token user): `is_hidden`, `is_private`, `can_remove`, `can_comment`, `can_like`, `permalink_url`(link `?comment_id=`).
- Admin-only `(#210) page access token required`: `can_hide`, `can_reply_privately`, `private_reply_conversation`.
- KHÔNG tồn tại `(#100) nonexisting field`: `status`, `is_pending`, `pending`, `approval_status`, `review_status`, `moderation_status`, `is_approved`.

**=> Comment "đợi duyệt" (pending approval) KHÔNG check được bằng token user** — FB không expose cờ nào; duyệt là tính năng admin page/group (cần page/group admin token). Comment pending vẫn trả id như thường.
**"Bị từ chối" (rejected) = bị gỡ** → `subcode 33 gone` (đã bắt được). Rejected tự mất, không cần gỡ; chỉ `hidden` mới còn id để DELETE.
