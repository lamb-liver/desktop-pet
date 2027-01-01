# 桌寵 1.0.1 · Windows

適用於 Windows 10 1703 以上或 Windows 11（x64）。[從原始碼重建](#從原始碼重建) · [恢復控制](#恢復控制)

## 開啟已建置的資料夾

由[發行頁](https://github.com/lamb-liver/desktop-pet/releases)取得同版 `DesktopPet-windows-1.0.1.zip` 與 `SHA256SUMS.txt`。若尚未公開，請以 Latest 及該版指南為準。可在 PowerShell 用 `Get-FileHash DesktopPet-windows-1.0.1.zip -Algorithm SHA256` 核對雜湊。

1. 對 ZIP 按右鍵選「全部解壓縮」。保留所有資料夾，雙擊 DesktopPet.exe。
2. 輕點頭或帽子看愛心，雙擊伸懶腰。按住拖到其他視窗上緣，等導引線出現再放手。
3. 在設定匯入同版角色 ZIP，或右鍵 →「角色」切換已安裝的角色。德蕾琪娜內建；菲歐妮與蕾米埃爾另行下載。
4. 暫時不想被打擾可選「立即收起」。找不到或點不到她？重開 DesktopPet.exe，選「顯示角色」或「恢復互動」。要完全退出請選「結束桌寵」。

Win32 x64 分層視窗、系統匣、認證管理員、WinHTTP。版本字串 `1.0.1`。資訊清單宣告 Per-Monitor V2 DPI。

與 macOS 共用 `macos/pack` 與 `macos/Extras`。`DesktopPet.exe` 必須與 `pack`、`Extras` 放在同一層。

交叉編譯產物以 `-static` 連結，執行期只依賴系統 DLL。產物未做 Authenticode 簽章。SmartScreen 可能顯示「Windows 已保護您的電腦」。核對來源與 SHA-256，若系統警告有害或檔案損毀，停止執行，不要停用安全保護。

純桌面陪伴、完全離線、收起時停止同步目前只在 macOS。

## 從原始碼重建

在 Linux 安裝 mingw-w64 後：

```sh
sudo apt install g++ g++-mingw-w64-x86-64-posix binutils-mingw-w64-x86-64
cd windows
sh build_win.sh
```

`build_win.sh` 會先跑主機端 `tests/host_tests`，再產出 `dist/DesktopPet.exe`，並把 `macos/pack`、`macos/Extras` 與本說明複製到 `dist/`。接著檢查 PE 匯入是否只有系統 DLL。

若要在 Linux 打包，請先安裝 Python 3 和 zip，在倉庫根目錄執行 `sh windows/package.sh "$(python3 .github/scripts/release_bundle.py check-version)"`。腳本從 `windows/dist/` 建立 ZIP。

把整個 `dist/` 複製到 Windows 使用。

## 開發版行為

- 安靜陪伴仍可點擊。手動或計時穿透會暫停自主動作並隱藏懸停列，可從系統匣選單恢復互動。
- 省電模式下撫摸的停留時間依實際經過時間計算。連點同一區域時，第三下觸發一次連點回應。
- 手動電量接受全形數字。只有伺服器確認回滿才會發出滿電通知，手動估算提醒仍可使用。
- 重新載入台詞失敗會保留目前台詞。角色包內的檔案使用相對路徑，右行起步與收步片段不能循環。缺少 `character.json` 的舊版角色包仍可使用，已提供的檔案須為有效 JSON，大小上限為 20,000 位元組。

## 操作

在「設定 → 陪伴設定…」可新增、暫停、恢復或刪除單筆提醒。手動電量、喝水與休息能同時倒數。每 45 分鐘喝水或每 60 分鐘休息的循環提醒在喚醒時各補一次，再從喚醒時間計算下次提醒。

- 系統匣圖示，或在角色上按右鍵開啟選單。
- 游標停在角色下半身約 0.8 秒，腳邊會顯示選單、穿透與收起。結束程式請用右鍵或系統匣選單。按下後拖出按鈕會取消。
- 點貝雷帽、臉、頭、衣袖、靴子或身體有不同反應；雙擊伸懶腰；拖到窗沿可坐下。同區 3 秒內連點三次起，才可能輕輕應一聲。
- 「設定 → 陪伴設定…」可分別勾選靠近游標、自己找窗沿與全螢幕避讓。按「儲存」才套用。其餘選項在系統匣選單。
- 提醒與手動電量也能從系統匣快速新增。提醒與角色包立即生效，按「取消」只會放棄未儲存的開關調整。
- 全域快捷鍵預設未指定。用「設定穿透快捷鍵…」「設定收起快捷鍵…」「清除快捷鍵」管理。在設定視窗按修飾鍵和 A–Z，按 Esc 可取消。註冊失敗時會提示，且選單不顯示該快捷鍵。
- 設定檔：`%APPDATA%\DereqinaPet\settings.json`。

HoYoLAB 連動入口在系統匣「提醒與電量」。需填 UID、伺服器（含歐服 `prod_gf_eu`）、`ltuid_v2` 與 `ltoken_v2`。核心陪伴、窗沿、提醒與手動電量估算不需帳號。

## 恢復控制

同一時間只會有一個行程（mutex `Local\Dereqina3D`）。再次執行 `DesktopPet.exe` 會通知既有行程，並跳出「桌寵 · 恢復控制」：

- 顯示角色會解除手動收起。
- 恢復互動會解除手動穿透。
- 關閉只關閉對話框。「結束桌寵」會退出程式。

「查看生效規則」與「結束桌寵」在系統匣選單。若仍在避讓或規則穿透，提示會寫出原因。

## 新增角色

下載同版 `phoenix-fantasy-1.0.1.zip`（菲歐妮）或 `remielle-shadow-pool-1.0.1.zip`（蕾米埃爾）。角色大小 108～216（標準 144）表示相對縮放設定；本體校準不受翅膀或透明留白影響。

在「設定 → 陪伴設定…」按「匯入角色包 ZIP…」，或把同版 ZIP 拖進設定視窗。驗證成功會直接切換。同 ID 更新需確認，舊包會保留在角色包目錄下的隱藏備份。也可沿用資料夾安裝。

開發版會逐項檢查角色包 ZIP 的 CRC。壓縮檔上限為 128 MiB，最多 8,192 筆，解壓後單檔最多 32 MiB，合計最多 256 MiB。

開發中版本在切換成功時清除上一個角色的落地縮放、拖曳和步態狀態。匯入失敗或取消更新會保留原角色。迎風與放手片段的設定見[角色包格式](../docs/character-pack.md#拖曳與放手開發中)。

「角色」選單的勾號表示正在使用的角色。選「德蕾琪娜（內建）」可永久切回預設角色。

角色包可含觸摸區與台詞，純影格包以動作為主。先完整解壓 ZIP，從「角色 → 載入角色包或影格包資料夾…」選含 manifest.json 的資料夾。從原位置載入，請保留資料夾。想讓角色常駐清單，請把整個資料夾放在「角色 → 打開角色包資料夾」開啟的位置，再打開選單。

載入失敗會保留目前角色。啟動時找不到上次的角色，可重新選擇資料夾，或暫用內建角色，下次開啟會再試原路徑。

## 隱私與本機資料

| 資料 | 存放 | 外傳 |
| --- | --- | --- |
| 游標位置 | 記憶體 | 否 |
| 前景視窗、幾何、行程映像路徑 | 記憶體，用於避讓與窗沿 | 否 |
| 視窗標題 | 記憶體，用於辨識部分遊戲 | 否 |
| 偏好、互動次數、提醒 | `%APPDATA%\DereqinaPet\settings.json` | 否 |
| 可選 HoYoLAB 憑證 | Windows 認證管理員，合併目標 `local.dereqina3d.hoyolab/credentials.v1`（舊版另有 `ltuid_v2`、`ltoken_v2`） | 僅在設定檔已標示連動且認證管理員有憑證時，請求 HoYoLAB 便箋 API |

沒有遙測、分析，也不會上傳截圖或視窗標題。

## 疑難排解

**看不到角色**  
看系統匣。再執行一次 `DesktopPet.exe`，選「顯示角色」。若正在遊戲或全螢幕避讓，先結束該視窗。

**無法點選**  
再執行一次，選「恢復互動」。也可從系統匣關閉穿透。

**外部影格包載入失敗**  
提示會保留目前角色。到「角色 → 德蕾琪娜（內建）」。

**找不到 pack**  
確認 `pack\manifest.json` 與 `Extras` 和執行檔在同一層。

## 解除連動與完整移除

先在系統匣「提醒與電量」選「解除 HoYoLAB 連動」，確認沒有錯誤提示。若認證管理員或設定檔仍有舊資料：

1. 從系統匣結束桌寵。
2. 開啟「認證管理員 → Windows 認證」，刪除桌寵專用的 `local.dereqina3d.hoyolab/credentials.v1`（v0.10.5 起）及舊版的 `local.dereqina3d.hoyolab/ltuid_v2`、`local.dereqina3d.hoyolab/ltoken_v2`。或在命令提示字元：

```bat
cmdkey /list | findstr dereqina
cmdkey /delete:local.dereqina3d.hoyolab/credentials.v1
cmdkey /delete:local.dereqina3d.hoyolab/ltuid_v2
cmdkey /delete:local.dereqina3d.hoyolab/ltoken_v2
```

3. 本版不會寫入開機啟動。若你曾自行把捷徑放到啟動資料夾，請一併刪除。
4. 刪除程式資料夾；如確定不再需要個人偏好、自訂台詞或外部角色包，先備份需要的資料，再執行：

```bat
rmdir /s /q "%APPDATA%\DereqinaPet"
```

## 授權

本專案為免費非官方同人作品。原作、模型、影格和第三方元件的權利歸各自權利人。有權授權的原創程式碼採 [MIT](../LICENSE)，美術、角色、模型、預渲染影格與其他素材明確排除。權利人不同意即下架相關內容。詳見[權利聲明及下架聯絡方式](../README.md#rights)與[授權排除及第三方聲明](../macos/NOTICE.txt)。
