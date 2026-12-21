# LINE 機器人自動收 +1：設定步驟（約 20 分鐘，只要做一次）

機器人在群組裡**只聽不說**：不回訊息、不打擾客人，只把文字訊息存進後台收件匣。
**只收訊息不發訊息，LINE 官方帳號的免費方案就夠用。**

## A. 開 LINE 官方帳號（用店家的 LINE／信箱）
1. 到 LINE Official Account Manager（manager.line.biz）建立官方帳號，名稱例如「豪哥鮮遞」。
2. 帳號後台 →「設定」→「Messaging API」→「啟用 Messaging API」（會建立一個 Provider，名稱填店名）。
3. 帳號後台 →「設定」→「回應設定」：
   - **聊天：關閉**
   - **加入好友的歡迎訊息：關閉**
   - **自動回應訊息：關閉**
   - **Webhook：開啟**
   - **允許加入群組：開啟**（可能在「帳號設定」→「功能切換」）

## B. 部署 webhook（Supabase）
1. Supabase → SQL Editor → 貼上 `linebot.sql` → Run。
2. Edge Functions → Deploy a new function → Via Editor → 名稱填 `line-webhook` → 貼上 `supabase/functions/line-webhook/index.ts` → Deploy。
3. 這個 function 的 Settings → **Verify JWT 關掉** → Save（LINE 不會帶 Supabase 的登入憑證；安全靠程式裡的 LINE 簽章檢查）。
4. 記下網址：`https://ofnflpppiyrckpnwlles.supabase.co/functions/v1/line-webhook`（如果名稱變成別的，就換成那個名稱）。

## C. 把兩邊接起來（LINE Developers：developers.line.biz）
1. 進入剛剛的 Provider → 你的 channel。
2. 「Basic settings」→ 複製 **Channel secret**。
3. 「Messaging API」→ Channel access token（long-lived）→ Issue → 複製。
4. 回 Supabase → Edge Functions → Secrets，新增兩個：
   - `LINE_CHANNEL_SECRET` ＝ Channel secret
   - `LINE_CHANNEL_ACCESS_TOKEN` ＝ Channel access token
   **這兩個只貼在 Supabase，不要貼到聊天室、不要放進程式碼。**
5. LINE Developers →「Messaging API」→ Webhook URL 貼上 B-4 的網址 → Update → **Use webhook 打開** → 按 Verify，看到 Success 就成功了。

## D. 邀請進群組
1. 先在群組發公告（文字在下面）。
2. 群組 → 邀請 → 搜尋官方帳號名稱 → 邀請。7 個群組都要邀請。
3. 後台「LINE +1 匯入」→「機器人自動收到的訊息」：會看到機器人加入的群組，在右邊選好對應到我們的哪個群組。

## 每週使用
週二截單後，後台「LINE +1 匯入」→ 選群組 →「載入並解析這個群組的新訊息」→ 按「一鍵匯入綠色」→ 處理剩下的黃色、紅色 → 確認匯入。

## 注意
- 機器人只收得到**加入群組之後**的訊息，之前的訊息收不到。
- 只存文字訊息；照片、貼圖、語音不存。一對一聊天也不存。
- 匯入後原文立刻清空；沒匯入的訊息 21 天後自動刪除。
