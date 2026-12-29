# 自動化測試

每次推上 GitHub 會自動跑（也可以在 Actions 分頁手動按 Run workflow）三層檢查，結果在 repo 的 **Actions** 分頁。

| 層 | 檔案 | 檢查什麼 | 會不會動到正式資料 |
|---|---|---|---|
| 1 資料庫規則 | `db.test.mjs` | 在記憶體裡開一個臨時資料庫，跑所有 .sql，再測下單規則：金額由伺服器算、手機格式、數量上下限、宅配門檻（個人 3,000／團體 5,000）、截單、重複送出、同手機 24 小時 3 筆、訪客讀不到客人資料、管理員功能擋訪客、LINE 收件匣清理 | 不會（臨時資料庫，跑完就消失） |
| 2 網頁操作 | `test_e2e.py` | 用看不見的 Chrome 真的點網頁：三頁沒有程式錯誤、加減購物車與金額、重新整理購物車還在、表單錯誤提示、宅配門檻、只買常備菜要提醒、送出後出現收據、連點兩下只送一筆、手機版不會左右滑、連結和圖片都存在 | 不會（預覽模式，所有外部連線都被擋掉） |
| 3 正式站巡檢 | `live.test.mjs` | 正式網站打得開、年菜和常備菜資料完整（漿漿組、5 款醬料）、訪客讀不到客人資料、管理員功能擋訪客、LINE 機器人網址活著、config.js 沒放秘密金鑰 | 不會（只讀，不下單） |

標成 `todo` 的測試是「已知問題、還沒修」，不會讓整體變紅，但會在報告裡列出來。

本機執行：
```
cd tests
npm install && node --test db.test.mjs
pip install pytest playwright && python -m playwright install chromium && python -m pytest test_e2e.py
node --test live.test.mjs
```
