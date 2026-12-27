# 發行、版控與回退

[版本紀錄](../CHANGELOG.md) · [正式發行檔](https://github.com/lamb-liver/desktop-pet/releases) · [桌面驗收](acceptance.md)

## 發行前

1. 確認工作區、基準提交與待合併差異。保留未同步提交與其他工作區，不改寫既有標籤和歷史。規劃版號不代表已發行。
2. 記錄應用程式版號、提交 SHA、CI 執行紀錄、三平台產物和 SHA-256。角色包內部版號與應用程式版號分開記錄。記下資料遷移與回退限制。
3. 核對授權、乾淨安裝、保留偏好升級與實機操作。推送、打標籤及公開發行分別按授權執行。保留各版完整產物。

三平台同版。標籤說明放在 `.github/releases/vX.Y.Z.md`，選用角色包的隨附說明在 `.github/releases/phoenix-fantasy.txt`。標籤 CI 只建立草稿，公開前須再驗證三平台壓縮檔、選用角色包與校驗碼，並記錄實機驗收的提交。保留[0.10.5 驗收表](https://github.com/lamb-liver/desktop-pet/blob/v0.10.5/docs/releases/v0.10.5-acceptance.md)與[發行說明](../.github/releases/v0.10.5.md)。

每次更新同步維護 README。首頁的下載、指南、截圖、選單及台詞事件一律依最新正式版核對。開發版用法先更新對應平台文件。發行包含 0.10.6 的版本時，補上 `face` 點臉事件。

## 0.11.0 提醒相容性

舊版單筆提醒會遷入清單。每次變更都會將最近一筆未暫停提醒的類型與時間寫回舊鍵，若全部暫停或已清空就移除兩鍵。降版只會看到這一筆，舊版無法維持重複規則。再升級時只比對這筆，保留其餘清單。若已在舊版取消、觸發或取代，就以舊版最新狀態為準。

## 回到指定版本

先結束桌寵。從該版發行頁選對平台並核對雜湊，整組換回應用程式與素材。不要在原資料夾混放不同版的影格、遮罩、字型或 Extras。同 ID 外部包先整包備份到掃描目錄外。保留自訂台詞、偏好、登入項目和帳號狀態。

| 平台 | 保留項目與操作說明 |
|---|---|
| [macOS](../macos/README.md) | Bundle ID `local.dereqina.pet3d.companion`、應用程式支援目錄 `Dereqina3D`、鑰匙圈服務 `local.dereqina3d.hoyolab` |
| [Windows](../windows/README.md) | `%APPDATA%\DereqinaPet\settings.json`、認證管理員及該版的完整程式目錄 |
| [Linux](../linux/README.md) | `~/.config/dereqina-pet/settings.json`（依 XDG 設定調整）及 Secret Service |

無發行檔需要自行建置時，按目標標籤內的各平台指南操作。早期 0.7.6 的提交為 `c03b043`，更早的原始碼為 `2a601de`。重開後確認角色、台詞、提醒、登入項目和連動狀態。已解除的帳號必須保持解除，不從備份回填憑證。

## 相容性

- 從 0.10.5 回退可用 [0.10.2 完整發行檔](https://github.com/lamb-liver/desktop-pet/releases/tag/v0.10.2)。較舊版本可能無法讀取新的複合憑證，詳見[該版連動注意事項](https://github.com/lamb-liver/desktop-pet/blob/v0.10.5/docs/release.md)。需要時在應用程式內重新驗證。
- 0.9.8 回到 0.9.7 時 Windows 使用純英文路徑。0.9.7 與 0.9.5 回退要同時更換主包和 Extras。
- 0.9.6 以前只顯示內建角色，保留 `pet.activePackId`。較舊台詞解析器可能忽略 `return`、`struggle`、`hold`、`beret` 或退回預設。保留 `dialogue.txt`、`pet.dialogue.builtin` 與 `pet.lastMorningGreetDay`。
- 0.8.0 新增 `pack/character.json`，0.7.7 會忽略。0.7.6 的 Linux／Windows 舊表單可能回填已儲存的 Cookie，避免顯示或分享憑證。
