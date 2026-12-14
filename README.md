# ARK Wiki

Harbor 百科用的 Discourse **外掛（Plugin）**，可獨立於 `discourse-ark-maps` 及 `ark-wiki-theme` 使用。

外掛讀取公開分類的資料，提供百科首帖的作者統計、正文修訂摘要、貢獻者預設 Watching 及協作權限；審核批准時另寫入一個主題自訂欄位作為站務共同署名。外掛不處理文章渲染或版面，呈現交給主題元件。

```text
Documents/GitHub/
  harbor-local/          # 本機 Docker 測試站
  discourse-ark-wiki/    # 本外掛（統計、API、權限）
  discourse-ark-maps/    # 正文地圖 plugin（獨立，互不依賴）
```

## 功能

- **首帖貢獻者**：遷移來源的署名（`legacy`）與 Harbor 站內正文修訂次數（`harbor`）分開統計，不跨站合併身份。
- **審核共同署名**：新條目在 `/review` 由站務修改正文並批准時，審核者列入首帖 `harbor` 共同署名；純批准或只改標題、分類、標籤不計，也不建立 `PostRevision`。
- **採納紀錄**：站務在修訂原因寫 `採納 #12` 時，公開回覆的作者列入 `accepted`，並可獲徽章。
- **正文摘要**：文章與主題列表附上最後更新時間、最後編輯者。
- **個人摘要**：`/u/{username}/summary.json` 列出該用戶參與的百科條目。
- **目錄月結**：目錄首帖提供當月各用戶的條目數。
- **協作與權限**：百科首帖可用 wiki 模式共筆；非站務不能刪他人的百科主題或回覆。
- **貢獻者預設 Watching**：建立者、實際正文修改者、審核共同署名與獲採納的建議者首次貢獻後自動 Watching，接收新回覆與首帖正文修訂的原生通知；手動設定與靜音一律保留。
- **徽章**：外掛載入時建立「百科開拓者」、「百科共筆人」、「百科好建議」。

只計算可見的公開正文修訂與審核共同署名。隱藏（`hidden`）、未列出（`unlisted`）、系統與機器人帳號一律略過；在個人摘要與目錄月結中，關閉個人檔案（`hide_profile`）的用戶不會出現。自動 Watching 另略過匿名影子帳號與 staged 帳號（見下文）。

## 協作權限與審核規範

| 角色 | 閱讀與回覆 | 修改既有協作首帖 | 新增條目（建新主題） |
| --- | --- | --- | --- |
| 訪客 | 公開閱讀（需登入才可回覆） | 不可 | 不可 |
| TL0（剛註冊登入） | 可讀可回覆 | 不可（需 TL≥1） | 不可（`everyone: :create_post` 僅限回覆） |
| TL1 | 可讀可回覆 | 可（首帖須已是 Wiki） | 可，進 `/review` 審核後發布 |
| TL2 以上 | 可讀可回覆 | 可（首帖須已是 Wiki） | 可，直接發布 |
| Staff | 可讀可回覆、審核與管理 | 可（含保護／取消 Wiki） | 可，直接發布 |

Discourse 預設新用戶為 TL0，需達到閱讀條件才會自動升上 TL1。

**外掛強制規則**（由 Guardian 覆寫，無法以站點設定繞過）：

- 只有站務可以切換百科首帖的 Wiki 狀態，非站務一律禁止。
- 非站務只能編輯已是 Wiki 的首帖，且必須已登入並達 TL≥1；非 Wiki 的受保護首帖對非站務唯讀。
- 非站務不可刪除他人的百科主題或回覆。

**Discourse 原生分類／站點設定**（外掛不會自動套用，須在 Admin 另行配置）：

- 分類權限：`everyone: :create_post`、`trust_level_1: :full`、`staff: :full`。
- 開帖審核：`topic_posting_review_mode = :everyone_except`，豁免 `trust_level_2` 與 `staff`；TL1 新建主題會進 `/review`，編輯既有首帖不進此隊列。
- 新主題預設 Wiki：`all_topics_wiki = true`。

**圖片媒體審核**：受 Discourse 全站的 `skip_review_media_groups` 控制。若正式站收緊為僅站務豁免，非豁免用戶發新條目或回覆時附圖會自動進 `/review` 人工審核；但編輯既有首帖時新增或替換圖片會被原生驗證攔截（422，提示改發新回覆）。純文字編輯與保留既有已審圖片不受影響。共筆人可改在回覆附圖送審，由站務審核後嵌入首帖，並於編輯原因標記 `採納 #N`。

**站務審核投稿與共同署名**（三類原則）：

1. 僅調整標題、分類或標籤（不改正文）：可於 `/review` 直接調整後批准，不另列審核員署名；純批准亦同。
2. 需改動正文（包括實質改寫、補充，以及排版或錯字修正）：最理想是先按原稿批准發布（v1 歸原投稿人），再由站務對首帖提交 v2 修訂，保留公開 diff，並自動於 `ark_wiki_contributors.harbor` 共同署名。若確實在 `/review` 直接修改正文，外掛會在批准時把該審核者記入同一份 `harbor` 署名；此情況 Discourse 不會產生 `PostRevision`，外掛亦不會為了署名而偽造版本或保存草稿。
3. 內容錯誤過多、與現有條目重複，或涉隱私／版權爭議：直接拒絕並附理由，引導對方修改重投，或於既有條目回覆補充。

### 審核共同署名與補錄

Discourse 的 `ReviewableQueuedPost` 批准時，會以原投稿人身分建立首帖 v1；站務在 `/review` 改過的正文只留在審核紀錄，不會變成 `PostRevision`。外掛據此補一份共同署名：

- 在原生 `reviewable_transitioned_to` 批准事件內，比較 `ReviewableHistory.edited` 的 `payload` 前後兩份 `raw`。升級時須檢查這兩處相依。完全還原原稿、缺少差異紀錄或純批准均不署名。
- 主題自訂欄位 `ark_wiki_review_editors` 只保存按最後修改次序排列的站務帳號 ID。同一人對首版計一次。後續公開正文修訂另計，亦優先用於最後編輯者。審核署名不會自動頒章或加入月榜。
- 舊條目可用 `DiscourseArkWiki::ReviewEdits.backfill!(topic_id)` 依原生歷史補錄。只處理已批准的百科首帖，沒有證據時不寫入。補錄時只計仍具有站務身分的帳號。

## 貢獻者預設 Watching

外掛把貢獻者設為該話題的原生 **Watching**（`topic_users.notification_level = 3`）。之後的新回覆與 Wiki 首帖正文修訂都走 Discourse 內建的 `:posted`、`:edited` 通知；電郵、桌面通知與未讀計數沿用各用戶自己的通知偏好。外掛不建立自訂通知、不改核心，也不另外維護一份訂閱清單；設定本身不另發通知，只影響之後的原生通知。

只有下列身分會被自動關注，全部是 Harbor 站內帳號，且判斷與現有貢獻規則共用同一段程式（`Recognition.credit`、`ReviewEdits.record_approval`）：

| 身分 | 觸發點 | 對應徽章／紀錄 |
| --- | --- | --- |
| 條目建立者 | 公開百科首帖建立 | 百科開拓者 |
| 實際正文修改者 | 首帖出現可見、正文有變的 `PostRevision`，作者不是建立者 | 百科共筆人 |
| 審核共同署名 | 新條目在 `/review` 由站務改正文並批准 | `ark_wiki_review_editors` |
| 獲採納建議者 | 站務修訂原因寫 `採納 #N` | 百科好建議 |

**保留用戶選擇**：

- 任何人手設定過的通知級別（一般、追蹤、靜音）都不覆蓋。辨識方式是 `topic_users.notifications_reason_id = user_changed`，即用戶在話題通知按鈕或偏好設定親手改過。
- 靜音一律不覆蓋，包括由分類或標籤自動帶入的靜音（`CategoryUser.muted_category_ids`、`TagUser` 的 muted）。
- 已經 Watching 的話題不重複寫入；同一人多次修訂也只會觸發一次設定。

關注與貢獻寫入在同一個交易內，原生通知的收件規則不變；若關注在首帖建立或採納的同一次改動中生效，該次改動本身也可能對新關注者留下一則原生通知。

**不受影響的情況**：

- 普通回覆：只按 Discourse 原生的回覆通知處理，外掛不因留言關注任何人。
- 非百科主題、非公開分類的條目（與貢獻統計共用同一個公開條目判斷）、私訊與已刪除話題。
- 系統帳號、機器人（含 `discobot`）、匿名影子帳號與 staged 帳號。

**升級相依**：`TopicUser.change`、`TopicUser.notification_reasons[:plugin_changed]`、`CategoryUser.muted_category_ids`、`TagUser` 的 muted 級別及 `User#anonymous_shadow?`。升級 Discourse 前要確認這些核心 API 仍存在、簽名與行為不變，並確認 `PostAlerter` 仍會通知 Watching 用戶 `:posted` 與 `:edited`。

### 既有貢獻補登（可選）

外掛載入時**不會**自動補登，也不會在重建容器時改動任何人的通知設定。需要時在容器內的 `/var/www/discourse` 手動執行：

```sh
# 全部公開百科條目
bundle exec rake ark_wiki:watch_backfill

# 只補單一話題
bundle exec rake ark_wiki:watch_backfill[36]
```

或在 rails console 呼叫 `DiscourseArkWiki::Watching.backfill!(topic_id: 36)`。回傳值為實際新寫入的筆數。正式站屬寫入操作，先用單一 `TOPIC_ID` 核對範圍再全站執行。

補登只使用 Harbor 站內可驗證的關聯：首帖作者、可見公開正文修訂作者、`ark_wiki_review_editors`、`採納 #N` 的回覆作者。**不讀取 `ark_wiki_legacy` 的遷移署名，也不按舊 Wiki 同名推斷帳號**；舊站同名者在取得 Harbor 帳號並實際參與正文前不會被關注。補登沿用同一套保留規則，因此不會改動任何人手設定或靜音。

## 站點設定

Admin → Settings → Plugins。預設值與 `harbor-local` 的種子資料完全一致，本機測試站無需改動。自動 Watching 沒有額外設定，隨外掛生效。

| 設定 | 預設 | 說明 |
| --- | --- | --- |
| `ark_wiki_category_slug` | `ark-encyclopedia` | 百科條目所在的分類 slug。分類必須公開（`read_restricted: false`，未設群組瀏覽限制）才會被讀取。 |
| `ark_wiki_index_external_id` | `harbor-local-seed:encyclopedia-index` | 目錄主題的 `external_id`，用來掛 `ark_wiki_monthly`。 |
| `ark_wiki_excluded_external_id_prefixes` | `harbor-local-seed:` | 不計入條目統計的 `external_id` 前綴，可填多筆。清空即全部計入。 |
| `ark_wiki_monthly_time_zone` | `Asia/Macau` | 月結統計的時區；填錯時回退 `Asia/Macau`。 |

正式站只要分類 slug 與目錄 `external_id` 不同，改這兩個設定即可，不必改 Ruby 原始碼。目錄主題若改由 Documentation 外掛建立，`ark_wiki_index_external_id` 仍要指向該主題的 `external_id`（沒有 `external_id` 時此欄位不會輸出）。

## API 欄位

| 欄位 | 位置 | 內容 |
| --- | --- | --- |
| `ark_wiki_contributors` | 首帖 `post` | `legacy`、`creator`、`accepted`、`harbor`、`revision_id`、`source`、`page_id`、`aliases` |
| `ark_wiki_meta` | 首帖 `post`、`topic_list_item` | `updated_at`、`last_editor_username`（優先取較新的正式 `PostRevision`，沒有才回退審核共同署名） |
| `ark_wiki_articles` | `user_summary` | `title`、`url`、`created` |
| `ark_wiki_monthly` | 目錄首帖 `post` | `username`、`articles` |

`legacy` 與 `harbor` 每列為 `name`、`count`、`anonymous`、`avatar_template`；只有 Harbor 帳號有 `username`。匿名列只給合計，不能據此推算人數。`harbor` 同時包含公開正文修訂與審核共同署名；兩者都是站內可見的正文貢獻，但後者沒有對應的 `PostRevision`。`source` 保留原站版本、歷史連結與授權。沒有外掛欄位時，前端應隱藏卡片，勿按名稱推測身份。

## 百科分區 API（管理員）

供條目工具列的分區選擇器使用，沿用官方 Documentation 外掛的側欄資料。只限管理員，且只接受 `ark_wiki_category_slug` 分類內的公開條目；目錄主題（`ark_wiki_index_external_id`）與其他分類一律回 `404`。

| 方法 | 路徑 | 用途 |
| --- | --- | --- |
| `GET` | `/ark-wiki/topics/:topic_id/section.json` | 讀取可選分區與目前分區 |
| `PUT` | `/ark-wiki/topics/:topic_id/section.json` | 移到既有分區或新分區 |

`PUT` 的 JSON 或表單只需提供其中一項：

```json
{ "section_id": 34 }
```

```json
{ "new_section_name": "計算機課程" }
```

PUT 另回傳公開側欄結構 `doc_category_index`，兩者皆回傳以下欄位；`current_section_id` 在條目未加入任何分區時為 `null`：

```json
{
  "sections": [
    { "id": 34, "name": "計算機課程", "auto_index": false },
    { "id": 46, "name": "待分類", "auto_index": true }
  ],
  "current_section_id": 34
}
```

行為與限制：

- 只讀寫這篇條目自己的側欄連結，保留自訂標題、`href`、其他條目連結與隱藏連結；不經 `IndexSaver` 重建整個側欄。
- 條目原本在自動分組（`auto_index`）時，移到具名分區會一併清除 `auto_indexed`，避免自動分組殘留重複連結。移回自動分組會恢復自動收錄標記。已有多筆連結的條目須用目錄編輯器分別整理，避免遺失自訂捷徑。
- `new_section_name` 先去除首尾空白，再以不分大小寫比對根分區；同名分區直接重用，不會重複建立。新分區加在根層最尾。
- 沿用官方上限：每個目錄 50 個分區、每個分區 200 條連結；超限回 `422`，不留下半套變更。
- 需要 `documentation_enabled`、該分類的 Documentation 類型仍有效，且目錄處於視覺編輯（`index_topic_id = -1`）模式；否則回 `422`。
- 整段移動在同一個分類資料列鎖與交易內完成，並對死鎖自動重試一次；成功後呼叫官方 `Documentation::Action::PublishSidebarChanges` 清除快取及廣播分類，前端可即時更新側欄與麵包屑。
- **升級相依**：`Documentation::Index#links_targeting`、`SidebarSection#place_topic!`、`Index#append_root_section!`、`PublishSidebarChanges`、`MAX_SECTIONS`／`MAX_LINKS_PER_SECTION`。升級 Discourse 前需確認簽名與行為仍相容。

## 正式站安裝

在 `app.yml` 的 `hooks` 加入外掛，再重建容器：

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/UM-ARK/discourse-ark-wiki.git
```

```sh
./launcher rebuild app
```

重建後到 Admin → Settings → Plugins 確認外掛設定，並於 Admin 手動配置百科分類權限、開帖審核豁免群組與 `all_topics_wiki`（`harbor-local` 的 `install-wiki.sh`／`collaboration.rb` 僅限本機，不會自動套用至正式站）。**ARK Wiki 與 ARK Maps 是兩個獨立外掛**：只裝其中一個不會得到另一個的功能，`install-wiki.sh` 也不會安裝地圖。

## 本機 Harbor

`harbor-local` 的 `compose.yaml` 已把同級目錄 `../discourse-ark-wiki` 掛進插件目錄（可用 `ARK_WIKI_PLUGIN` 覆寫）。套用分類、目錄與權限：

```sh
bash install-wiki.sh
```

這支腳本只做本機初始設定，不要在正式容器執行。

## 匿名修訂與 App 接入

每次編輯獨立選擇署名方式。只支援已登入且有權編輯的公開百科 Wiki 首帖正文。新建條目、回覆、標題、標籤及分區繼續用原有流程。毋須啟用全站匿名模式。

1. App 沿用 Harbor 的 `User-Api-Key` 和 `User-Api-Client-Id`，寫入需要 `write` 權限。網頁沿用登入工作階段及 CSRF 保護。客戶端不持有代理帳號的憑證。
2. 只有首帖的 `ark_wiki_can_edit_anonymously` 明確為 `true` 才顯示入口。開啟時重新讀取 `GET /posts/{post_id}.json` 的 `raw`、`version` 及 `updated_at`。把時間原樣傳回 `base_updated_at`，避免覆蓋未增加版本號的短時間內連續編輯。使用首帖 ID，並非話題 ID。
3. 沿用原有編輯器，每次開啟預設不勾選「匿名編輯」。在可匿名的首帖從開始編輯起便不要廣播編輯狀態。勾選後停用草稿同步，保留可視化編輯和 Markdown 工具。勾選前已送出的私人草稿或上傳仍可能保留在站內。匿名儲存只提交正文，不可先送出署名的話題更新。
   - 圖片使用 `POST /ark-wiki/posts/{post_id}/anonymous-images.json`，`multipart/form-data` 每次一個 `file`（JPG、PNG 或靜態 WebP）。不要先呼叫普通上傳。伺服器重新編碼、移除中繼資料及原檔名，由代理帳號上傳。若核心查重命中其他帳號的檔案，拒絕使用。圖片本身的文字或人像仍可能暴露身份。
   - 回應為 `{"short_url":"upload://…png","width":90,"height":60}`。將 `![圖片|90x60](upload://…png)` 插入正文。新圖只供原操作者在同一首帖使用，須於 24 小時內送出修訂。上傳失敗不可自動改用署名上傳。
4. 呼叫 `POST /ark-wiki/posts/{post_id}/anonymous-revisions.json`，傳送 JSON 頂層欄位。只提交完整 Markdown 正文與讀取時的版本資訊，不能指定編輯者。

```json
{"raw":"原有正文及本次新增的文字。","version":4,"base_updated_at":"2026-12-13T12:00:00.000Z"}
```

即時發佈回傳 `{"success":true,"version":5}`。清除本機暫存，重新載入首帖及歷史。加入新圖而操作者不屬於 `skip_review_media_groups` 時，整份修訂回傳 HTTP 202 `{"success":true,"pending_review":true}`，提示待審，不能當作已發佈。站務在 `/review` 批准時會重新檢查權限及原版本；如有衝突不會覆蓋條目。遇到 409 要保留用戶輸入，重新取得最新正文讓用戶合併。權限不足、內容不獲接受或超出限額時顯示錯誤。網絡中斷時先重新讀取版本，切勿自動改用普通編輯或重送。

### 署名與私隱

- `ark_wiki_contributors.harbor` 內的匿名修訂合併為一行，`anonymous: true`、`name: "匿名編輯者"`、`username: null`、`avatar_template: null`，`count` 是修訂次數。舊站的 `legacy` 仍獨立統計。
- `ark_wiki_meta.last_editor_anonymous` 為真時，顯示「匿名編輯者」，不連結個人頁。原生版本歷史和通知可見的是共用代理帳號 `ark_wiki_anonymous`。公開時間、正文、連結及文風仍有可能令他人猜到身份。
- 匿名修訂不為原帳號增加公開百科署名、個人摘要、月榜、百科徽章或自動關注。以前的署名、回覆及手動關注保持不變。
- 站方保留原帳號與修訂的關聯以處理濫用。資料庫及備份須限權存取。正式開放前應訂明查閱權限、記錄查閱行為、保存期限及私隱告知。

### 安裝與維護

- 須同步更新 ARK Wiki 主題元件，供 `/review` 顯示 `ReviewableArkWikiImage` 的圖片和正文。審核記錄的私有 payload 含操作者 ID，序列化只允許正文。升級時檢查 `UploadCreator`、`ReviewableActionBuilder`、`PostValidator#media_review_edit_validator`；只有經批准或原本獲豁免的該份含圖正文略過重複媒體審核，其他原生驗證維持不變。

- 部署外掛時須先執行資料庫遷移。首次成功修訂會建立非站務、TL0 的共用代理帳號，使用隨機密碼及不可投遞的電郵。請保留 `ark_wiki_anonymous`，不要替它改名、升權或開放登入。遇到同名普通帳號時外掛會拒絕使用。若網站限制電郵網域，須先在測試環境確認代理帳號能建立。
- 私有表 `ark_wiki_anonymous_revisions` 以 `post_revision_id` 對應原生修訂，`operator_user_id` 記錄實際操作者。沒有對外查詢 API。刪除條目不會自動清除這份稽核紀錄。
- 每日限額按操作者的 `EditRateLimiter` 計算，另有 `ark_wiki_anonymous_revisions_per_minute`，預設每分鐘 5 次。正文仍受代理帳號的原生內容驗證限制，可能比一般署名編輯更嚴格。
- 升級時須留意 `PostRevisor#revise!` 的交易區塊時機、`post_revision`、`force_new_version`、`guardian`、`expected_raw`、`bypass_rate_limiter`、`Upload.extract_upload_ids` 及一般用戶的 `public_version`。在 harbor-local 以 `docker compose exec -T -u discourse forum bundle exec rails runner --skip-executor - < scripts/tests/wiki_anonymous.rb` 執行本機測試。

## 匿名功能上線前

- 新建代理帳號預設隱藏個人頁與在線狀態，關閉一般私信。既有代理需由管理員另行設定。公開修訂歷史仍可顯示共用代理名稱，請勿將代理交給真人使用。
- 匿名圖片上傳另受 `ark_wiki_anonymous_images_per_minute` 限制，每人每分鐘預設 5 次，無效圖片也可能計數。保留核心上傳限額及孤立檔案清理。核對 `skip_review_media_groups`，僅授予可信群組免審權。
- 稽核表、待審圖片的 payload 及備份含操作者識別資料。部署前須告知用戶可追溯範圍，限定獲授權的稽核人員查閱並記錄原因與時間，訂明保存期限、刪文及帳號刪除後的處理方式。外掛不會自動執行清除政策。

## 授權

本倉庫的原創程式碼採用 [MIT](LICENSE)。第三方素材、商標、資料及內容沿用各自的授權條款。
