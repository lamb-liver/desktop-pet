# 發行、版控與回退

[版本紀錄](../CHANGELOG.md) · [正式發行檔](https://github.com/lamb-liver/desktop-pet/releases) · [桌面驗收](acceptance.md)

## 發行前

1. 確認工作區、基準提交與待合併差異。保留未同步提交與其他工作區，不改寫既有標籤和歷史。規劃版號不代表已發行。
2. 記錄應用程式版號、提交 SHA、CI 執行紀錄、三平台產物和 SHA-256。角色包內部版號與應用程式版號分開記錄。記下資料遷移與回退限制。
3. 核對授權、乾淨安裝、保留偏好升級與實機操作。推送、打標籤及公開發行分別按授權執行。保留各版完整產物。

三平台程式與所有配套角色 ZIP 使用同一應用程式發行版號；角色 ID、角色包內部版本與應用程式發行版號各自記錄。標籤說明放在 `.github/releases/vX.Y.Z.md`，每個配布角色的隨附說明為 `.github/releases/<角色 ID>.txt`。要配布的新角色放入 `packs/<角色 ID>/`，在 `.github/releases/characters.json` 登錄角色 ID 和必要檔案，未登錄資料一律不打包。標籤 CI 只建立草稿，公開前須再驗證全部壓縮檔、配套角色包與校驗碼，並記錄實機驗收的提交。保留[0.10.5 驗收表](https://github.com/lamb-liver/desktop-pet/blob/v0.10.5/docs/releases/v0.10.5-acceptance.md)與[發行說明](../.github/releases/v0.10.5.md)。

每次更新同步維護 README、平台指南、更新紀錄與權利聲明。候選文件可按目標版號寫，下載仍以公開發行頁為準；確認公開的 Assets 再更新發行狀態。

CI 的 `preflight` 先執行 `python3 .github/scripts/release_bundle.py check-version` 核對版本、標籤與角色登錄，並執行素材稽核、封裝測試與幾何測試。建置工作沿用它輸出的版本。平台封裝腳本向 `release_bundle.py artifact` 取得檔名。唯讀的 `release-candidate` 僅下載 `desktop-pet-*`，驗證封包並在複製時計算 SHA-256。標籤的 `release` 工作會重新驗證並用 `cmp` 核對清單，通過後才建立草稿。

### v1.1.0

原始碼版號 1.1.0。蕾米埃爾配布包為 768×648，需本版程式。回退：結束桌寵，重裝 [v1.0.1](https://github.com/lamb-liver/desktop-pet/releases/tag/v1.0.1) 對應平台發行檔與 `remielle-shadow-pool-1.0.1.zip`。v1.0.1 不能載入 1.1.0 角色包。

### v1.0.1 正式成果清單

- `DesktopPet-macOS-arm64-1.0.1.zip`
- `DesktopPet-windows-1.0.1.zip`
- `desktop-pet-linux-1.0.1.tar.gz`
- `phoenix-fantasy-1.0.1.zip`
- `remielle-shadow-pool-1.0.1.zip`
- `SHA256SUMS.txt`（以上五個同提交、同版本成品的 SHA-256）

2027-01-01 已[正式發行 v1.0.1](https://github.com/lamb-liver/desktop-pet/releases/tag/v1.0.1)，標籤提交 `9fd4682233b6121d042fa0c7ac65b6f62b810321`。[主線 CI](https://github.com/lamb-liver/desktop-pet/actions/runs/53125115130)與[標籤 CI](https://github.com/lamb-liver/desktop-pet/actions/runs/53125136072)全部通過；從發行草稿獨立下載五個成品，SHA-256 與 GitHub 資產 digest 一致，發行驗證器全部通過。另在 Apple Silicon Mac 驗證套件簽章與三角色原生隔離自測（29、36、25 支宣告動作均無 fallback）。這不是完整實體桌面互動驗收；Windows／Linux 實體桌面仍需另行驗收。

德蕾琪娜已內建，不另發 ZIP。從倉庫根目錄執行 `python3 .github/scripts/release_bundle.py pack <輸出目錄>` 會打包所有登錄角色，可用 `--role <角色 ID>` 單獨建立已登錄角色 ZIP；應用程式發行版號取自 `shared/version.hpp`，不需改每個角色的 CI 命令。角色 ZIP 只含渲染影格、遮罩、必要 metadata 與 README/NOTICE，不包含來源模型／貼圖／動作工程。以實際成品跑匯入、同 ID 更新、取消、失敗回退及跨角色切換。新角色應提供自身校準與配布說明，不在發行流程寫死角色專屬命令。`python3 tools/character-export/audit_effective_pack.py` 驗證實際引用圖、遮罩、同名／未引用素材與校準 digest；未通過不進發行草稿。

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

- v1.0.0 使用 `character.json/bodyScale` 選填本體校準。未提供的舊包保持歷史畫布寬度設定；有校準的角色把原大小設定解釋為相對比例。降版不應混用新的角色 ZIP，先保留原包備份並換回舊版配套素材。

- 從 0.10.5 回退可用 [0.10.2 完整發行檔](https://github.com/lamb-liver/desktop-pet/releases/tag/v0.10.2)。較舊版本可能無法讀取新的複合憑證，詳見[該版連動注意事項](https://github.com/lamb-liver/desktop-pet/blob/v0.10.5/docs/release.md)。需要時在應用程式內重新驗證。
- 0.9.8 回到 0.9.7 時 Windows 使用純英文路徑。0.9.7 與 0.9.5 回退要同時更換主包和 Extras。
- 0.9.6 以前只顯示內建角色，保留 `pet.activePackId`。較舊台詞解析器可能忽略 `return`、`struggle`、`hold`、`beret` 或退回預設。保留 `dialogue.txt`、`pet.dialogue.builtin` 與 `pet.lastMorningGreetDay`。
- 0.8.0 新增 `pack/character.json`，0.7.7 會忽略。0.7.6 的 Linux／Windows 舊表單可能回填已儲存的 Cookie，避免顯示或分享憑證。
