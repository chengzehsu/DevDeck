# DevDeck

**每天重複在查的事，不用再花 token 問 AI。做成工具，抬頭就看得到。**

常駐在 Mac 選單列的儀表板，給用 Claude Code 開發的人。

[**下載 DevDeck**](../../releases/latest)　免費開源・Apple 晶片・macOS 15 以上

<img src="docs/hero.jpg" width="720" alt="DevDeck：Claude 額度與 token、記憶體閒置清理、Port 佔用、網速追蹤">

## 這些事是不是很煩

開了幾個專案、跑著 Claude Code，然後：

- 某個 local port 又被卡住，不知道是誰佔的
- 電腦開始變慢，打開活動監視器一行一行找是誰吃掉記憶體
- 想關掉幾個閒置的東西，卻分不出哪個放最久、佔最多
- 想知道 Claude 額度剩多少、今天燒了多少 token，還得另外查
- 網路突然變慢，不曉得是哪個程式在背景傳資料

## DevDeck 把它們收進同一個面板

| 你想知道 | 打開就看到 |
|---|---|
| 額度還夠不夠 | 5 小時與本週用量、重設時間、照目前速度何時用完 |
| token 花到哪了 | 近 7 天 Opus、Sonnet、Haiku 的輸出量 |
| 電腦為什麼變慢 | CPU 各核心、記憶體組成與壓力、最吃記憶體的 App |
| 什麼東西可以關 | 閒置超過 1 小時又佔記憶體的 App、開發伺服器與工作階段 |
| port 被誰佔走 | 佔用 Port 的程序與開著的 Claude 工作階段 |
| 誰在吃頻寬 | 各程式目前的上傳與下載速度 |

不用再在活動監視器、終端機和瀏覽器之間切來切去，看一眼就回去寫程式。

## 一鍵清理，但不會亂關

關閉閒置的開發伺服器、卸載 Ollama 模型、結束吃記憶體的 App，常常能拿回好幾 GB。

- 動手前一定先列出清單，你確認了才執行
- 只送出正常結束要求，不會強制結束，要存檔的 App 有機會問你
- Claude 工作階段不會自動幫你勾
- 閒置時間要 DevDeck 開著一陣子才算得出來，剛打開時閒置提示會比較少

## 系統需求

- Apple 晶片（M1 以後），**不支援 Intel Mac**
- macOS 15 以上
- 介面目前只有繁體中文

## 安裝

1. 到 [Releases](../../releases) 下載最新的 `.dmg`
2. 打開後把 DevDeck 拖進「應用程式」
   （想核對下載是否完整，執行 `shasum -a 256 DevDeck-*.dmg`，和 Release 說明裡的數值比較）
3. 打開 DevDeck。**第一次會被 macOS 擋下**，因為這個 App 沒有經過 Apple 公證：
   到「系統設定 → 隱私權與安全性」，往下找到 DevDeck，按「仍要打開」

DevDeck 沒有視窗、不會出現在 Dock，打開後請看螢幕最上方的選單列。

### 顯示 Claude 額度（選用）

額度資料要靠 Claude Code 的狀態列提供，在終端機執行一次：

```bash
bash /Applications/DevDeck.app/Contents/Resources/devdeck-quota.sh install
```

它會修改 `~/.claude/settings.json` 的 `statusLine`（先備份），你原本的狀態列照舊顯示。
只讀 Claude Code 傳給狀態列的用量數字，不讀金鑰或 token，不連網路。移除時把 `install` 換成 `uninstall`。

額度要訂閱方案才有，而且送出訊息後才會更新，可能和 `/usage` 差一點。

## 更新

有新版時，面板最上面會出現「新版」按鈕，點了會打開下載頁；下載後拖進「應用程式」覆蓋舊版。
App 不會自己下載或安裝。查版本只向 GitHub 讀公開的 Release 資訊，不帶任何你電腦上的資料
（GitHub 和一般連線一樣會看到你的 IP）。

## 它會讀什麼

全部在你的電腦上處理，不上傳任何資料。唯一的對外連線是每天向 GitHub 查一次有沒有新版（見下方）。

- 系統程序、記憶體、網路與 Port（`lsof`、`nettop`、`pmset`、`launchctl`）
- `~/.claude/sessions/*.json`（工作階段清單）
- `~/.claude/projects/` 的對話紀錄：統計各模型的 token 數量；沒有命名的工作階段，另外從紀錄最後一段取自動產生的標題。
  對話內容不會被儲存或傳出去
- 本機的 Ollama API 與 `docker` 指令（有裝才用）

## 自己建置

只需要 Command Line Tools，不需要 Xcode。

```bash
./test.sh          # 測試
./build.sh         # 建置並安裝到 /Applications
./package-dmg.sh   # 產生 dist/DevDeck-<版本>.dmg
```

## 聲明

個人專案，和 Anthropic 沒有關係，也沒有經過 Anthropic 認可。Claude 是 Anthropic 的商標。

授權：[MIT](LICENSE)
