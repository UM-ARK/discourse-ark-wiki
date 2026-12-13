# ARK Wiki

Harbor 百科用的 Discourse **外掛（Plugin）**，可獨立於 `discourse-ark-maps` 及 `ark-wiki-theme` 使用。

外掛只讀取公開分類的資料，提供百科首帖的作者統計、正文修訂摘要及協作權限；不處理文章渲染或版面，呈現交給主題元件。

```text
Documents/GitHub/
  harbor-local/          # 本機 Docker 測試站
  discourse-ark-wiki/    # 本外掛（統計、API、權限）
  discourse-ark-maps/    # 正文地圖 plugin（獨立，互不依賴）
```

## 功能

- **首帖貢獻者**：遷移來源的署名（`legacy`）與 Harbor 站內正文修訂次數（`harbor`）分開統計，不跨站合併身份。
- **採納紀錄**：站務在修訂原因寫 `採納 #12` 時，公開回覆的作者列入 `accepted`，並可獲徽章。
- **正文摘要**：文章與主題列表附上最後更新時間、最後編輯者。
- **個人摘要**：`/u/{username}/summary.json` 列出該用戶參與的百科條目。
- **目錄月結**：目錄首帖提供當月各用戶的條目數。
- **協作與權限**：百科首帖可用 wiki 模式共筆；非站務不能刪他人的百科主題或回覆。
- **徽章**：外掛載入時建立「百科開拓者」、「百科共筆人」、「百科好建議」。

只計算可見的公開正文修訂。隱藏（`hidden`）、未列出（`unlisted`）、系統與機器人帳號一律略過；在個人摘要與目錄月結中，關閉個人檔案（`hide_profile`）的用戶不會出現。

## 站點設定

Admin → Settings → Plugins。預設值與 `harbor-local` 的種子資料完全一致，本機測試站無需改動。

| 設定 | 預設 | 說明 |
| --- | --- | --- |
| `ark_wiki_category_slug` | `ark-encyclopedia` | 百科條目所在的分類 slug。分類必須公開（非唯讀限制）才會被讀取。 |
| `ark_wiki_index_external_id` | `harbor-local-seed:encyclopedia-index` | 目錄主題的 `external_id`，用來掛 `ark_wiki_monthly`。 |
| `ark_wiki_excluded_external_id_prefixes` | `harbor-local-seed:` | 不計入條目統計的 `external_id` 前綴，可填多筆。清空即全部計入。 |
| `ark_wiki_monthly_time_zone` | `Asia/Macau` | 月結統計的時區；填錯時回退 `Asia/Macau`。 |

正式站只要分類 slug 與目錄 `external_id` 不同，改這兩個設定即可，不必改 Ruby 原始碼。目錄主題若改由 Documentation 外掛建立，`ark_wiki_index_external_id` 仍要指向該主題的 `external_id`（沒有 `external_id` 時此欄位不會輸出）。

## API 欄位

| 欄位 | 位置 | 內容 |
| --- | --- | --- |
| `ark_wiki_contributors` | 首帖 `post` | `legacy`、`creator`、`accepted`、`harbor`、`revision_id`、`source`、`page_id`、`aliases` |
| `ark_wiki_meta` | 首帖 `post`、`topic_list_item` | `updated_at`、`last_editor_username` |
| `ark_wiki_articles` | `user_summary` | `title`、`url`、`created` |
| `ark_wiki_monthly` | 目錄首帖 `post` | `username`、`articles` |

`legacy` 與 `harbor` 每列為 `name`、`count`、`anonymous`、`avatar_template`；只有 Harbor 帳號有 `username`。匿名列只給合計，不能據此推算人數。`source` 保留原站版本、歷史連結與授權。沒有外掛欄位時，前端應隱藏卡片，勿按名稱推測身份。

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

重建後到 Admin → Settings → Plugins 確認設定。**ARK Wiki 與 ARK Maps 是兩個獨立外掛**：只裝其中一個不會得到另一個的功能，`install-wiki.sh` 也不會安裝地圖。

## 本機 Harbor

`harbor-local` 的 `compose.yaml` 已把同級目錄 `../discourse-ark-wiki` 掛進插件目錄（可用 `ARK_WIKI_PLUGIN` 覆寫）。套用分類、目錄與權限：

```sh
bash install-wiki.sh
```

這支腳本只做本機初始設定，不要在正式容器執行。
